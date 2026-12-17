import Foundation

/// 工作流触发器：按工作流配置，在应用运行期执行"定时"或"目录变化"触发（图式工作流）。
@MainActor
final class WorkflowTriggerService: ObservableObject {
    static let shared = WorkflowTriggerService()

    private var timers: [String: Timer] = [:]
    private var watchers: [String: DispatchSourceFileSystemObject] = [:]
    private var lastFire: [String: Date] = [:]

    private init() {}

    /// 重新按当前工作流配置装载触发器（工作流增删改后调用）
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
        for source in watchers.values { source.cancel() }
        watchers.removeAll()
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

    // MARK: - 目录变化

    private func startWatch(_ g: WorkflowGraph, _ trigger: WorkflowTrigger) {
        let path = (trigger.watchPath as NSString).expandingTildeInPath
        guard !path.isEmpty else { return }
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else {
            VerbaLog.general.notice("工作流监视目录打开失败：\(path, privacy: .public)")
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
                                                               eventMask: [.write, .rename, .delete],
                                                               queue: .main)
        source.setEventHandler {
            Task { @MainActor [weak self] in
                let newest = Self.newestFile(in: path)
                self?.fire(g, triggerValue: newest ?? path)
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        watchers[g.id] = source
    }

    private static func newestFile(in dir: String) -> String? {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(atPath: dir) else { return nil }
        var newest: (path: String, date: Date)?
        for name in items where !name.hasPrefix(".") {
            let full = (dir as NSString).appendingPathComponent(name)
            guard let attrs = try? fm.attributesOfItem(atPath: full),
                  let type = attrs[.type] as? FileAttributeType, type == .typeRegular,
                  let date = attrs[.modificationDate] as? Date else { continue }
            if newest == nil || date > newest!.date { newest = (full, date) }
        }
        return newest?.path
    }

    // MARK: - 触发执行

    private func fire(_ g: WorkflowGraph, triggerValue: String?) {
        if let last = lastFire[g.id], Date().timeIntervalSince(last) < 2 { return }
        lastFire[g.id] = Date()

        var inputs: [String: String] = [:]
        for input in g.inputs { inputs[input.key] = input.defaultValue }
        // 触发器预填值覆盖默认
        if let values = g.trigger?.inputValues {
            for (k, v) in values where !k.isEmpty { inputs[k] = v }
        }
        // 目录变化：把最新文件路径写入指定输入
        if let value = triggerValue, let key = g.trigger?.inputKey, !key.isEmpty { inputs[key] = value }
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
