import Foundation

/// 工作流运行产物仓库：内存中按 runID 归集本次运行生成/保存的文件，
/// 供运行页实时展示、并在运行结束时写入历史记录。
@MainActor
final class ArtifactStore: ObservableObject {
    static let shared = ArtifactStore()

    @Published private(set) var byRun: [UUID: [WorkflowArtifact]] = [:]

    private init() {}

    /// 记录一个产物（同一路径在一次运行内只记一次）
    func record(_ url: URL, runID: UUID?, kind: WorkflowArtifact.Kind) {
        guard let runID else { return }
        var list = byRun[runID] ?? []
        guard !list.contains(where: { $0.path == url.path }) else { return }
        list.append(WorkflowArtifact(url: url, kind: kind))
        byRun[runID] = list
    }

    func artifacts(for runID: UUID) -> [WorkflowArtifact] { byRun[runID] ?? [] }

    /// 丢弃某次运行的全部产物（用于终止运行）
    func discard(_ runID: UUID) { byRun[runID] = nil }
}
