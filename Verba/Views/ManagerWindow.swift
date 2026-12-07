import SwiftUI

/// 统一「管理」窗口：用一个窗口承载 工具/技能/智能体/MCP/自定义工具/护栏/工作流/知识库。
struct ManagerWindow: View {
    @ObservedObject private var appLanguage = AppLanguage.shared
    @State private var tab: String

    init(tab: String?) {
        _tab = State(initialValue: ManagerTab.resolve(tab))
    }

    var body: some View {
        NavigationSplitView {
            List(ManagerTab.all, id: \.id, selection: $tab) { item in
                Label(L(item.title), systemImage: item.symbol)
                    .tag(item.id)
            }
            .navigationSplitViewColumnWidth(min: 150, ideal: 170, max: 220)
        } detail: {
            detail
                .frame(minWidth: 560, maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 760, minHeight: 620)
    }

    @ViewBuilder
    private var detail: some View {
        switch tab {
        case "tools": ToolsManagerView()
        case "skills": SkillManagerView()
        case "agents": AgentManagerView()
        case "mcp": MCPManagerView()
        case "customtools": CustomToolManagerView()
        case "guardrails": GuardrailView()
        case "workflows": WorkflowManagerView()
        case "rag": RAGView()
        default: ToolsManagerView()
        }
    }
}

/// 管理窗口的标签定义
enum ManagerTab {
    struct Item: Identifiable { let id: String; let title: String; let symbol: String }

    static let all: [Item] = [
        Item(id: "tools", title: "工具", symbol: "wrench.and.screwdriver"),
        Item(id: "skills", title: "技能", symbol: "wand.and.stars"),
        Item(id: "agents", title: "智能体", symbol: "person.2"),
        Item(id: "mcp", title: "MCP 服务器", symbol: "server.rack"),
        Item(id: "customtools", title: "自定义工具", symbol: "hammer"),
        Item(id: "guardrails", title: "护栏", symbol: "shield"),
        Item(id: "workflows", title: "工作流", symbol: "point.3.connected.trianglepath.dotted"),
        Item(id: "rag", title: "本地知识库", symbol: "books.vertical")
    ]

    static func resolve(_ raw: String?) -> String {
        guard let raw, all.contains(where: { $0.id == raw }) else { return "tools" }
        return raw
    }
}
