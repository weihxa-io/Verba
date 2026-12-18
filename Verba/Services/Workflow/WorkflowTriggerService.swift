import Foundation
import CoreServices

/// 观察信息：把 FSEvents 回调桥接到主线程
private final class WatchInfo {
    let onEvents: ([String]) -> Void
    init(onEvents: @escaping ([String]) -> Void) { self.onEvents = onEvents }
}

/// 工作流触发器：应用运行期按配置执行「定时 / 每天 / 目录变化」（图式工作流）。
@MainActor
final class WorkflowTriggerService: ObservableObject {
    static let shared = WorkflowTriggerService()

    private var timers: [String: Timer] = [:]
    private var streams: [String: FSEventStreamRef] = [:]
    private var watchInfos: [String: WatchInfo] = [:]
    private var lastFire: [String: Date] = [:]

    private init() {}

    func reload() {
        cancelAll()
        for g in GraphStore.shared.allGraphs {
            guard let trigger = g.trigger, trigger.mode != .off else { continue }
            switch trigger.mode {
            case .off: break
            case .interval: startInterval(g, trigger)
            case .daily: startDaily(g, trigger)
            case .watch: startWatch(g, trigger)
            }
        }
    }

    private func cancelAll() {
        for timer in timers.values { timer.invalidate() }
        timers.removeAll()
        for stream in streams.values {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
        streams.removeAll()
        watchInfos.removeAll()
    }

    // MARK: - 定时

    private func startInterval(_ g: WorkflowGraph, _ trigger: WorkflowTrigger) {
        let seconds = Double(max(1, trigger.intervalMinutes)) * 60
        let timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: true) { _ in
            Task { @MainActor [weak self] in self?.fire(g, triggerValue: nil) }
        }
        timers[g.id] = timer
    }

    private func startDaily(_ g: WorkflowGraph, _ trigger: WorkflowTrigger) {
        let next = Self.nextDaily(hour: trigger.dailyHour, minute: trigger.dailyMinute)
        let timer = Timer(fireAt: next, interval: 0, target: BlockTimerTarget {
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.fire(g, triggerValue: nil)
                self.startDaily(g, trigger)
            }
        }, selector: #selector(BlockTimerTarget.tick), userInfo: nil, repeats: false)
        RunLoop.main.add(timer, forMode: .common)
        timer.fireDate = next
        timers[g.id] = timer
    }

    private static func nextDaily(hour: Int, minute: Int) -> Date {
        let cal = Calendar.current
        var comps = cal.dateComponents([.year, .month, .day], from: Date())
        comps.hour = min(max(hour, 0), 23)
        comps.minute = min(max(minute, 0), 59)
        comps.second = 0
        var date = cal.date(from: comps) ?? Date()
        if date <= Date() { date = cal.date(byAdding: .day, value: 1, to: date) ?? date }
        return date
    }

    // MARK: - 目录变化（FSEvents：递归 + 感知内容修改 + 变动文件）

    private func startWatch(_ g: WorkflowGraph, _ trigger: WorkflowTrigger) {
        let path = (trigger.watchPath as NSString).expandingTildeInPath
        guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else { return }

        let info = WatchInfo { [weak self] changed in
            Task { @MainActor in self?.handleWatch(g, changed) }
        }
        var context = FSEventStreamContext(version: 0,
                                           info: Unmanaged.passUnretained(info).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents)
        let callback: FSEventStreamCallback = { _, ctx, numEvents, eventPaths, eventFlags, _ in
            guard let ctx else { return }
            let box = Unmanaged<WatchInfo>.fromOpaque(ctx).takeUnretainedValue()
            let paths = eventPaths.assumingMemoryBound(to: UnsafePointer<CChar>?.self)
            var changed: [String] = []
            for i in 0..<numEvents {
                let f = eventFlags[i]
                let isFile = (f & UInt32(kFSEventStreamEventFlagItemIsFile)) != 0
                let isDir = (f & UInt32(kFSEventStreamEventFlagItemIsDir)) != 0
                guard isFile, !isDir, let c = paths[i] else { continue }
                let p = String(cString: c)
                if !(p as NSString).lastPathComponent.hasPrefix(".") { changed.append(p) }
            }
            if !changed.isEmpty { box.onEvents(changed) }
        }
        guard let stream = FSEventStreamCreate(nil, callback, &context,
                                               [path] as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                                               0.6, flags) else { return }
        FSEventStreamSetDispatchQueue(stream, DispatchQueue(label: "verba.watch.\(g.id)"))
        FSEventStreamStart(stream)
        streams[g.id] = stream
        watchInfos[g.id] = info
    }

    /// 处理一批变动文件：选“实际变动的那个”（多个取 mtime 最新），稳定后再触发
    private func handleWatch(_ g: WorkflowGraph, _ changed: [String]) {
        guard let target = Self.latestChangedFile(changed) else { return }
        waitStable(g, target, attempt: 0)
    }

    private static func latestChangedFile(_ paths: [String]) -> String? {
        var best: (String, Date)?
        for p in paths {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: p, isDirectory: &isDir), !isDir.boolValue else { continue }
            let m = (try? FileManager.default.attributesOfItem(atPath: p)[.modificationDate] as? Date) ?? Date()
            if best == nil || (m ?? .distantPast) > best!.1 { best = (p, m ?? Date()) }
        }
        return best?.0
    }

    /// 等待文件写入稳定（大小与 mtime 不再变化）再触发，避免读到“写一半”
    private func waitStable(_ g: WorkflowGraph, _ path: String, attempt: Int) {
        let seconds = max(0, g.trigger?.stableWaitSeconds ?? 1)
        if seconds == 0 { fire(g, triggerValue: path); return }
        let a = Self.stat(path)
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(seconds)) { [weak self] in
            guard let self else { return }
            let b = Self.stat(path)
            if a == b || attempt >= 5 {
                self.fire(g, triggerValue: path)
            } else {
                self.waitStable(g, path, attempt: attempt + 1)
            }
        }
    }

    private static func stat(_ path: String) -> String {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path) else { return "missing" }
        let size = (attrs[.size] as? NSNumber)?.stringValue ?? "?"
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(size)-\(mtime)"
    }

    // MARK: - 触发执行

    private func fire(_ g: WorkflowGraph, triggerValue: String?) {
        if let last = lastFire[g.id], Date().timeIntervalSince(last) < 2 { return }
        lastFire[g.id] = Date()

        var inputs: [String: String] = [:]
        for input in g.inputs { inputs[input.key] = input.defaultValue }
        // 触发器预填值（供自动运行）
        if let values = g.trigger?.inputValues {
            for (k, v) in values where !k.isEmpty { inputs[k] = v }
        }
        // 目录变化：仅注入到「路径类型输入」（不覆盖文本/单选等），且优先级最高
        if let value = triggerValue, let key = g.trigger?.inputKey, !key.isEmpty,
           let input = g.inputs.first(where: { $0.key == key }),
           input.type == .filePath || input.type == .dirPath {
            inputs[key] = value
        }
        if inputs["input"] == nil { inputs["input"] = g.inputs.first.flatMap { inputs[$0.key] } ?? "" }

        GraphRunController.shared.start(g, inputs: inputs)
    }
}

/// 供 Timer(target:) 使用的轻量闭包目标
private final class BlockTimerTarget: NSObject {
    private let block: () -> Void
    init(_ block: @escaping () -> Void) { self.block = block }
    @objc func tick() { block() }
}
