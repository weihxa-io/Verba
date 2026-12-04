import Foundation

/// 内置工具：联网搜索（迁移自原 SearchTool）
struct SearchWebTool: BuiltinTool {
    let name = "web_search"
    let displayName = "联网搜索"
    let defaultsKey = "tools.web_search"
    let enabledByDefault = true
    let gatedBySearchToggle = true

    var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            description: """
            当需要最新信息、实时数据、或用户问题涉及具体事实但你无把握时，调用本工具进行网络搜索。用户明确说'搜索'、'查一下'时必须调用。
            注意：query 必须是搜索引擎能命中的关键词，不要直接照搬用户的完整疑问句。应把疑问句改写为精简的关键词组合，并补上必要的地点、日期或年份。
            例如：
            - "今天北京天气怎么样" → "北京 天气 今天 天气预报"
            - "马斯克最新消息" → "马斯克 2026 最新 新闻"
            """,
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "query": .object([
                        "type": .string("string"),
                        "description": .string("搜索关键词，尽量精简准确")
                    ])
                ]),
                "required": .array([.string("query")])
            ])
        )
    }

    /// 前 N 条结果抓取正文的条数
    private static let fetchBodyCount = 2
    /// 单条正文截断字符数
    private static let fetchBodyLimit = 2000
    /// 搜索 + 抓正文的整体时间上限（秒），超时则直接用已有 snippet
    private static let fetchBodyDeadline: TimeInterval = 30

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void) async -> String {
        await execute(arguments: arguments, report: report, contextLimit: 8000)
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void,
                 contextLimit: Int) async -> String {
        guard let query = ToolArguments.string(arguments, "query") else {
            return "搜索失败：查询参数为空"
        }

        await report("正在联网搜索：\(query)")
        let output: String
        do {
            let service = try await SearchConfigStore.shared.current()
            let count = await SearchConfigStore.shared.resultCount
            let results = try await service.search(query: query, count: count)
            output = await Self.formatResults(results, contextLimit: contextLimit)
        } catch let error as SearchError {
            output = "搜索失败：\(error.errorDescription ?? "未知错误")"
        } catch {
            output = "搜索失败：\(error.localizedDescription)"
        }
        await report(nil)
        return output
    }

    /// 将搜索结果格式化为给模型阅读的文本。
    /// 尽量保留引擎返回的正文，但整体受模型上下文预算约束：占预算的 60%（下限 4000、上限 60000 字），
    /// 在展示条数间均分，单条超出才截断。内置引擎（starry）已带正文，不再重复抓取。
    static func formatResults(_ results: [SearchResult], contextLimit: Int) async -> String {
        guard !results.isEmpty else { return "未找到相关结果" }

        let count = await SearchConfigStore.shared.resultCount
        let providerKind = await SearchConfigStore.shared.providerKind
        let shown = Array(results.prefix(count))
        guard !shown.isEmpty else { return "未找到相关结果" }

        let searchBudget = min(max(Int(Double(contextLimit) * 0.6), 4000), 60000)
        let perResult = max(800, searchBudget / shown.count)

        // 内置引擎已返回正文，跳过 Firecrawl 正文抓取
        let fetchEnabled = WebContentLoader.isEnabled && providerKind != .bundled
        let deadline = Date().addingTimeInterval(fetchBodyDeadline)

        var lines: [String] = ["搜索到 \(shown.count) 条结果，供你参考："]
        for (index, result) in shown.enumerated() {
            var content = result.snippet.trimmingCharacters(in: .whitespacesAndNewlines)
            if content.count > perResult {
                content = String(content.prefix(perResult)) + "…"
            }
            var block = "[\(index + 1)] \(result.title)\n\(result.url)\n\(content)"
            if fetchEnabled, index < fetchBodyCount, Date() < deadline {
                // 仅在抓取成功时附加正文；失败（如 403）直接跳过，避免把失败信息喂给模型
                if let body = await fetchBody(for: result.url) {
                    block += "\n--- 正文摘要 ---\n" + body
                }
            }
            lines.append(block)
        }
        return lines.joined(separator: "\n\n")
    }

    /// 抓取单条结果正文；失败返回 nil（静默跳过），绝不中断整体流程
    private static func fetchBody(for urlString: String) async -> String? {
        try? await WebContentLoader.shared.fetch(urlString: urlString, limit: fetchBodyLimit)
    }
}
