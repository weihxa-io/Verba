import Foundation

/// 一次工作流运行的历史记录
struct WorkflowRunRecord: Identifiable {
    struct StepRecord: Codable {
        let title: String
        let status: String
        let output: String?
        let depth: Int
        /// 节点类型（图式运行；旧记录为空）
        let kind: String?

        init(title: String, status: String, output: String?, depth: Int = 0, kind: String? = nil) {
            self.title = title; self.status = status; self.output = output; self.depth = depth; self.kind = kind
        }

        private enum CodingKeys: String, CodingKey { case title, status, output, depth, kind }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
            status = try c.decodeIfPresent(String.self, forKey: .status) ?? "done"
            output = try c.decodeIfPresent(String.self, forKey: .output)
            depth = try c.decodeIfPresent(Int.self, forKey: .depth) ?? 0
            kind = try c.decodeIfPresent(String.self, forKey: .kind)
        }
    }

    let id: UUID
    let workflowID: UUID
    let name: String
    let startedAt: Date
    let finishedAt: Date
    /// "done" / "error" / "cancelled"
    let status: String
    /// 输入摘要（键=值，换行）
    let inputSummary: String
    let finalOutput: String
    let steps: [StepRecord]
    /// 本次运行产生/保存的文件（终止运行的空）
    let artifacts: [WorkflowArtifact]
    /// 运行时刻的图快照（图式运行；旧记录为空）
    let graph: WorkflowGraph?

    init(id: UUID, workflowID: UUID, name: String, startedAt: Date, finishedAt: Date,
         status: String, inputSummary: String, finalOutput: String,
         steps: [StepRecord], artifacts: [WorkflowArtifact] = [], graph: WorkflowGraph? = nil) {
        self.id = id; self.workflowID = workflowID; self.name = name
        self.startedAt = startedAt; self.finishedAt = finishedAt; self.status = status
        self.inputSummary = inputSummary; self.finalOutput = finalOutput
        self.steps = steps; self.artifacts = artifacts; self.graph = graph
    }
}

/// 工作流运行历史仓库：内存缓存 + 落库（workflow_runs 表）。
@MainActor
final class WorkflowRunStore: ObservableObject {
    static let shared = WorkflowRunStore()

    @Published private(set) var records: [WorkflowRunRecord] = []
    private let keep = 200

    private init() { load() }

    func record(workflow: Workflow, inputs: [String: String], steps: [WorkflowRun.StepState],
                finalOutput: String, error: String?, artifacts: [WorkflowArtifact] = []) {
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
                                       inputSummary: inputSummary, finalOutput: finalOutput,
                                       steps: stepRecords, artifacts: artifacts)
        records.insert(record, at: 0)
        if records.count > keep { records = Array(records.prefix(keep)) }
        persist(record)
    }

    /// 记录一次图式工作流运行（记录 id 用运行 id，便于运行视图按 id 回看）
    func recordGraph(id: UUID, graphID: String, name: String, inputs: [String: String],
                     steps: [WorkflowRunRecord.StepRecord], finalOutput: String,
                     status: String, artifacts: [WorkflowArtifact], graph: WorkflowGraph?) {
        records.insert(WorkflowRunRecord(id: id, workflowID: UUID(uuidString: graphID) ?? UUID(),
                                         name: name, startedAt: Date(), finishedAt: Date(),
                                         status: status, inputSummary: Self.summary(inputs),
                                         finalOutput: finalOutput, steps: steps,
                                         artifacts: artifacts, graph: graph), at: 0)
        if records.count > keep { records = Array(records.prefix(keep)) }
        persist(records[0])
    }

    private static func summary(_ inputs: [String: String]) -> String {
        inputs.map { "\($0.key)：\($0.value)" }.sorted().joined(separator: "\n")
    }

    func records(forGraph graphID: String) -> [WorkflowRunRecord] {
        guard let id = UUID(uuidString: graphID) else { return [] }
        return records.filter { $0.workflowID == id }.sorted { $0.finishedAt > $1.finishedAt }
    }

    /// 记录一次被终止的运行：只保留基本信息与状态，无产物、无最终输出。
    func recordCancelled(workflow: Workflow, inputs: [String: String], steps: [WorkflowRun.StepState]) {
        let now = Date()
        let inputSummary = workflow.inputs
            .map { "\($0.label.isEmpty ? $0.key : $0.label)：\(inputs[$0.key] ?? "")" }
            .joined(separator: "\n")
        let stepRecords = steps.map {
            WorkflowRunRecord.StepRecord(title: $0.title, status: "skipped", output: nil, depth: $0.depth)
        }
        let record = WorkflowRunRecord(id: UUID(), workflowID: workflow.id, name: workflow.name,
                                       startedAt: now, finishedAt: now,
                                       status: "cancelled",
                                       inputSummary: inputSummary, finalOutput: "",
                                       steps: stepRecords, artifacts: [])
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
            let artifacts = (row.artifactsJSON.data(using: .utf8)).flatMap { try? decoder.decode([WorkflowArtifact].self, from: $0) } ?? []
            let inputs = (row.inputJSON.data(using: .utf8)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] } ?? [:]
            let graph = (row.graphJSON.data(using: .utf8)).flatMap { try? decoder.decode(WorkflowGraph.self, from: $0) }
            let inputSummary = inputs.map { "\($0.key)：\($0.value)" }.sorted().joined(separator: "\n")
            return WorkflowRunRecord(id: row.id, workflowID: row.workflowID, name: row.name,
                                     startedAt: row.startedAt, finishedAt: row.finishedAt,
                                     status: row.status, inputSummary: inputSummary,
                                     finalOutput: row.finalOutput, steps: steps, artifacts: artifacts, graph: graph)
        }
    }

    private func persist(_ record: WorkflowRunRecord) {
        let encoder = JSONEncoder()
        let stepsJSON = (try? encoder.encode(record.steps)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        let artifactsJSON = (try? encoder.encode(record.artifacts)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        let graphJSON = (try? encoder.encode(record.graph)).flatMap { String(data: $0, encoding: .utf8) } ?? "null"
        let inputJSON = (try? JSONSerialization.data(withJSONObject: Self.inputsFromSummary(record.inputSummary)))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        VerbaDB.shared.saveWorkflowRun(id: record.id, workflowID: record.workflowID, name: record.name,
                                       startedAt: record.startedAt, finishedAt: record.finishedAt,
                                       status: record.status, inputJSON: inputJSON,
                                       stepsJSON: stepsJSON, finalOutput: record.finalOutput,
                                       artifactsJSON: artifactsJSON, graphJSON: graphJSON)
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
