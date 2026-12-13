import Foundation

/// 工作流触发器：按工作流配置，在应用运行期执行"定时"或"目录变化"触发。
/// 触发时以 `runInline` 运行工作流（人工确认走工具审批弹窗），并轻提示结果。
@MainActor
final class WorkflowTriggerService: ObservableObject {
    static let shared = WorkflowTriggerService()

    private var timers: [UUID: Timer] = [:]
    private var watchers: [UUID: DispatchSourceFileSystemObject] = [:]
    private var lastFire: [UUID: Date] = [:]

    private init() {}

    /// 重新按当前工作流配置装载触发器（工作流增删改后调用）
    func reload() {
        cancelAll()
        let list = WorkflowStore.shared.allWorkflows
        for i in 0..<list.count {
            let wf = list[i]
            guard let trigger = wf.trigger, trigger.mode != .off else { continue }
            switch trigger.mode {
            case .off:
                break
            case .interval:
                startInterval(wf, trigger)
            case .daily:
                startDaily(wf, trigger)
            case .watch:
                startWatch(wf, trigger)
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

    private func startInterval(_ wf: Workflow, _ trigger: WorkflowTrigger) {
        let seconds = Double(max(1, trigger.intervalMinutes)) * 60
        let timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: true) { _ in
            Task { @MainActor [weak self] in
                self?.fire(wf, triggerValue: nil)
            }
        }
        timers[wf.id] = timer
    }

    private func startDaily(_ wf: Workflow, _ trigger: WorkflowTrigger) {
        let next = Self.nextDaily(hour: trigger.dailyHour, minute: trigger.dailyMinute)
        let timer = Timer(fireAt: next, interval: 0, target: BlockTimerTarget {
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.fire(wf, triggerValue: nil)
                self.startDaily(wf, trigger)   // 重新排下一次
            }
        }, selector: #selector(BlockTimerTarget.tick), userInfo: nil, repeats: false)
        RunLoop.main.add(timer, forMode: .common)
        timer.fireDate = next
        timers[wf.id] = timer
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

    private func startWatch(_ wf: Workflow, _ trigger: WorkflowTrigger) {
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
                self?.fire(wf, triggerValue: newest ?? path)
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        watchers[wf.id] = source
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

    private func fire(_ wf: Workflow, triggerValue: String?) {
        // 去抖：同一工作流 2 秒内不重复触发
        if let last = lastFire[wf.id], Date().timeIntervalSince(last) < 2 { return }
        lastFire[wf.id] = Date()

        var inputs: [String: String] = [:]
        for i in 0..<wf.inputs.count { inputs[wf.inputs[i].key] = wf.inputs[i].defaultValue }
        if let value = triggerValue, let key = wf.trigger?.inputKey, !key.isEmpty {
            inputs[key] = value
        }
        if inputs["input"] == nil { inputs["input"] = wf.inputs.first.flatMap { inputs[$0.key] } ?? "" }

        let name = wf.name
        Task {
            let output = await WorkflowRun().runInline(wf, inputs: inputs)
            let preview = output.count > 60 ? String(output.prefix(60)) + "…" : output
            ToolNotice.shared.show(message: String(format: L("已运行工作流《%@》：%@"), name, preview))
        }
    }
}

/// 供 Timer(target:) 使用的轻量闭包目标
private final class BlockTimerTarget: NSObject {
    private let block: () -> Void
    init(_ block: @escaping () -> Void) { self.block = block }
    @objc func tick() { block() }
}
