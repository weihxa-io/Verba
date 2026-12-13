import Foundation

/// 一次工作流运行的历史记录
struct WorkflowRunRecord: Identifiable {
    struct StepRecord: Codable {
        let title: String
        let status: String
        let output: String?
        let depth: Int

        init(title: String, status: String, output: String?, depth: Int = 0) {
            self.title = title; self.status = status; self.output = output; self.depth = depth
        }

        private enum CodingKeys: String, CodingKey { case title, status, output, depth }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
            status = try c.decodeIfPresent(String.self, forKey: .status) ?? "done"
            output = try c.decodeIfPresent(String.self, forKey: .output)
            depth = try c.decodeIfPresent(Int.self, forKey: .depth) ?? 0
        }
    }

    let id: UUID
    let workflowID: UUID
    let name: String
    let startedAt: Date
    let finishedAt: Date
    /// "done" / "error"
    let status: String
    /// 输入摘要（键=值，换行）
    let inputSummary: String
    let finalOutput: String
    let steps: [StepRecord]
}

/// 工作流运行历史仓库：内存缓存 + 落库（workflow_runs 表）。
@MainActor
final class WorkflowRunStore: ObservableObject {
    static let shared = WorkflowRunStore()

    @Published private(set) var records: [WorkflowRunRecord] = []
    private let keep = 200

    private init() { load() }

    func record(workflow: Workflow, inputs: [String: String], steps: [WorkflowRun.StepState],
                finalOutput: String, error: String?) {
        let now = Date()
        let inputSummary = workflow.inputs
            .map { "\($0.label.isEmpty ? $0.key : $0.label)：\(inputs[$0.key] ?? "")" }
            .joined(separator: "\n")
        let stepRecords = steps.map {
            WorkflowRunRecord.StepRecord(title: $0.title, status: Self.statusText($0.status), output: $0.output, depth: $0.depth)
        }
        let record = WorkflowRunRecord(id: UUID(), workflowID: workflow.id, name: workflow.name,
                                       startedAt: now, finishedAt: now,
                                       status: error == nil ? "done" : "error",
                                       inputSummary: inputSummary, finalOutput: finalOutput, steps: stepRecords)
        records.insert(record, at: 0)
        if records.count > keep { records = Array(records.prefix(keep)) }
        persist(record)
    }

    func delete(_ id: UUID) {
        records.removeAll { $0.id == id }
        VerbaDB.shared.deleteWorkflowRun(id: id)
    }

    func clear() {
        records = []
        VerbaDB.shared.clearWorkflowRuns()
    }

    func reload() { load() }

    private func load() {
        let rows = VerbaDB.shared.loadWorkflowRuns(limit: keep)
        let decoder = JSONDecoder()
        records = rows.map { row in
            let steps = (row.stepsJSON.data(using: .utf8)).flatMap { try? decoder.decode([WorkflowRunRecord.StepRecord].self, from: $0) } ?? []
            let inputs = (row.inputJSON.data(using: .utf8)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] } ?? [:]
            let inputSummary = inputs.map { "\($0.key)：\($0.value)" }.sorted().joined(separator: "\n")
            return WorkflowRunRecord(id: row.id, workflowID: row.workflowID, name: row.name,
                                     startedAt: row.startedAt, finishedAt: row.finishedAt,
                                     status: row.status, inputSummary: inputSummary,
                                     finalOutput: row.finalOutput, steps: steps)
        }
    }

    private func persist(_ record: WorkflowRunRecord) {
        let encoder = JSONEncoder()
        let stepsJSON = (try? encoder.encode(record.steps)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        let inputJSON = (try? JSONSerialization.data(withJSONObject: Self.inputsFromSummary(record.inputSummary)))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        VerbaDB.shared.saveWorkflowRun(id: record.id, workflowID: record.workflowID, name: record.name,
                                       startedAt: record.startedAt, finishedAt: record.finishedAt,
                                       status: record.status, inputJSON: inputJSON,
                                       stepsJSON: stepsJSON, finalOutput: record.finalOutput)
    }

    private static func inputsFromSummary(_ summary: String) -> [String: String] {
        var dict: [String: String] = [:]
        for line in summary.split(separator: "\n") {
            let parts = line.split(separator: "：", maxSplits: 1).map(String.init)
            if parts.count == 2 { dict[parts[0]] = parts[1] }
        }
        return dict
    }

    private static func statusText(_ status: WorkflowRun.StepStatus) -> String {
        switch status {
        case .pending: return "pending"
        case .running: return "running"
        case .done: return "done"
        case .failed: return "failed"
        case .waitingApproval: return "waiting"
        case .skipped: return "skipped"
        }
    }
}
