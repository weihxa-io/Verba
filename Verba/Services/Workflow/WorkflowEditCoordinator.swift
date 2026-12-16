import Foundation

/// 工作流编辑器「未保存」协调器：标记脏状态，供切换时提示保存/放弃。
@MainActor
final class WorkflowEditCoordinator: ObservableObject {
    static let shared = WorkflowEditCoordinator()

    @Published private(set) var dirty = false

    private var saveAction: (() -> Void)?
    private var discardAction: (() -> Void)?

    private init() {}

    func configure(save: @escaping () -> Void, discard: @escaping () -> Void) {
        saveAction = save
        discardAction = discard
    }

    func setDirty(_ value: Bool) { dirty = value }

    /// 保存当前编辑
    func save() { saveAction?(); dirty = false }

    /// 放弃当前编辑（还原）
    func discard() { discardAction?(); dirty = false }

    /// 离开编辑器时清理
    func clear() { saveAction = nil; discardAction = nil; dirty = false }
}
