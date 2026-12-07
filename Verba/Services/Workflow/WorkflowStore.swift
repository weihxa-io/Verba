import Foundation

/// 工作流仓库：内置预设（只读）+ 用户工作流（JSON 持久化）。
@MainActor
final class WorkflowStore: ObservableObject {
    static let shared = WorkflowStore()

    @Published private(set) var userWorkflows: [Workflow] = []
    private var saveTask: Task<Void, Never>?

    var allWorkflows: [Workflow] {
        (WorkflowPresets.builtin + userWorkflows)
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    func workflow(for id: UUID) -> Workflow? { allWorkflows.first { $0.id == id } }

    private init() { load() }

    func add(_ workflow: Workflow) { userWorkflows.append(workflow); sortAndSave() }
    func update(_ workflow: Workflow) {
        guard let index = userWorkflows.firstIndex(where: { $0.id == workflow.id }) else { return }
        userWorkflows[index] = workflow
        sortAndSave()
    }
    func remove(_ id: UUID) { userWorkflows.removeAll { $0.id == id }; sortAndSave() }

    @discardableResult
    func duplicateAsUser(_ workflow: Workflow) -> Workflow {
        var copy = workflow
        copy.id = UUID()
        copy.isBuiltin = false
        copy.name = workflow.name + L("（副本）")
        add(copy)
        return copy
    }

    private static func fileURL() -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let bundleID = Bundle.main.bundleIdentifier ?? "com.verba.verba"
        return base.appendingPathComponent(bundleID, isDirectory: true).appendingPathComponent("workflows.json")
    }

    private func load() {
        guard let data = try? Data(contentsOf: Self.fileURL()),
              let decoded = try? JSONDecoder().decode([Workflow].self, from: data) else { return }
        userWorkflows = decoded.filter { !$0.isBuiltin }
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    private func sortAndSave() {
        userWorkflows.sort { $0.name.localizedCompare($1.name) == .orderedAscending }
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            guard let data = try? encoder.encode(userWorkflows) else { return }
            let url = Self.fileURL()
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }
}
