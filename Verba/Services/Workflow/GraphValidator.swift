import Foundation

/// 图校验：为每个节点给出提示级（error/warn）与信息，用于画布徽标与检查器提示。
@MainActor
enum GraphValidator {
    enum Level: String { case error, warn }
    struct Badge: Equatable { let level: Level; let message: String }

    static func badges(for graph: WorkflowGraph) -> [String: Badge] {
        let hasChatModel = ModelsStore.shared.models.contains { $0.kind == .chat }
        var out: [String: Badge] = [:]

        func put(_ id: String, _ level: Level, _ msg: String) {
            if out[id] == nil { out[id] = Badge(level: level, message: msg) }
        }

        for n in graph.nodes {
            switch n.type {
            case .start, .end:
                break
            case .llm:
                if n.config.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !n.iterates {
                    put(n.id, .warn, L("提示词为空"))
                }
                if !modelAvailable(n, graph: graph, hasChatModel: hasChatModel) {
                    put(n.id, .error, L("未配置模型"))
                }
            case .agent:
                if n.config.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !n.iterates,
                   n.config.agentID == nil {
                    put(n.id, .warn, L("提示词为空且未绑定智能体"))
                }
                if !modelAvailable(n, graph: graph, hasChatModel: hasChatModel) {
                    put(n.id, .error, L("未配置模型"))
                }
            case .tool:
                if n.config.toolName.isEmpty {
                    put(n.id, .error, L("未选择工具"))
                } else if !jsonValid(n.config.toolArguments) {
                    put(n.id, .error, L("参数不是合法 JSON"))
                }
            case .knowledge:
                break
            case .transform:
                if n.config.template.trimmingCharacters(in: .whitespaces).isEmpty, n.config.prompt.trimmingCharacters(in: .whitespaces).isEmpty {
                    put(n.id, .warn, L("模板为空"))
                }
            case .aggregator:
                if (graph.edges.filter { $0.target == n.id }).isEmpty {
                    put(n.id, .warn, L("没有上游连接"))
                }
            case .ifElse:
                if n.config.condition.trimmingCharacters(in: .whitespaces).isEmpty {
                    put(n.id, .error, L("条件为空"))
                }
                let outs = graph.edges.filter { $0.source == n.id }
                if !outs.contains(where: { $0.branch == "true" }) || !outs.contains(where: { $0.branch == "false" }) {
                    put(n.id, .warn, L("建议连好「是 / 否」两个出口"))
                }
            case .approval:
                break
            }
        }
        return out
    }

    private static func modelAvailable(_ n: GraphNode, graph: WorkflowGraph, hasChatModel: Bool) -> Bool {
        if n.config.modelConfigID != nil { return true }
        if graph.modelConfigID != nil { return true }
        return hasChatModel
    }

    private static func jsonValid(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return true }
        return (try? JSONSerialization.jsonObject(with: Data(t.utf8))) != nil
    }
}
