import Foundation

/// 图式工作流仓库：内置模板（由图 JSON 生成，只读）+ 用户工作流（JSON 持久化）。
@MainActor
final class GraphStore: ObservableObject {
    static let shared = GraphStore()

    @Published private(set) var userGraphs: [WorkflowGraph] = []
    private var saveTask: Task<Void, Never>?

    private init() {
        Self.migrateFromLegacyIfNeeded()
        load()
    }

    /// 一次性迁移：切换为图式模型，清空旧的用户工作流与运行历史（存量不保留）。
    private static func migrateFromLegacyIfNeeded() {
        let key = "workflow.graphModel.v1"
        let ud = UserDefaults.standard
        guard !ud.bool(forKey: key) else { return }
        // 清空旧「扁平」用户工作流（旧键，现模型已不再使用）
        PersistKV.save([Int](), store: "workflows", encoder: JSONEncoder())
        // 清空旧运行历史
        VerbaDB.shared.clearWorkflowRuns()
        WorkflowRunStore.shared.reload()
        ud.set(true, forKey: key)
    }

    var allGraphs: [WorkflowGraph] {
        (Self.builtin + userGraphs)
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    func graph(for id: String) -> WorkflowGraph? { allGraphs.first { $0.id == id } }

    func add(_ g: WorkflowGraph) { userGraphs.append(g); sortAndSave() }

    func update(_ g: WorkflowGraph) {
        guard let i = userGraphs.firstIndex(where: { $0.id == g.id }) else { return }
        userGraphs[i] = g
        sortAndSave()
    }

    func remove(_ id: String) { userGraphs.removeAll { $0.id == id }; sortAndSave() }

    // MARK: - 内置模板（旧扁平模板转换 + 手绘综合示例）

    private static var builtinCache: (code: String, list: [WorkflowGraph])?

    static var builtin: [WorkflowGraph] {
        let code = AppLanguage.shared.resolvedCode
        if let c = builtinCache, c.code == code { return c.list }
        // 防御：按 id 去重，避免误用重复 id 导致列表身份冲突（空白/点不到）
        var seen = Set<String>()
        let v = [writingPipelineGraph, meetingActionsGraph, knowledgeReportGraph, singleFileOrganizeGraph,
                 pictureBookGraph, sampleGraph, sampleIterateGraph].filter { seen.insert($0.id).inserted }
        builtinCache = (code, v)
        return v
    }

    /// 内置图 id 集合（非隔离，供 isBuiltinGraph 使用，避免反复重建）
    nonisolated static let builtinIDs: Set<String> = [
        writingPipelineGraph.id, meetingActionsGraph.id, knowledgeReportGraph.id, singleFileOrganizeGraph.id,
        pictureBookGraph.id, sampleGraph.id, sampleIterateGraph.id
    ]

    // MARK: 手绘内置模板

    /// 写作流水线：起草 → 润色 → 审校
    nonisolated static var writingPipelineGraph: WorkflowGraph {
        func p(_ x: Double, _ y: Double) -> GraphPoint { GraphPoint(x: x, y: y) }
        return WorkflowGraph(
            id: "B0A1C000-0000-4000-8000-000000000001",
            name: L("写作流水线"),
            description: L("起草 → 润色 → 审校"),
            inputs: [WorkflowInput(key: "topic", label: L("主题"), type: .longText, required: true)],
            nodes: [
                GraphNode(id: "start", type: .start, title: L("开始"), position: p(0, 0)),
                GraphNode(id: "draft", type: .llm, title: L("起草"), position: p(0, 170), outputVar: "draft",
                          config: StepConfig(prompt: toolText("请围绕下面的主题起草一篇文章的初稿，结构清晰、内容充实：\n\n{{input.topic}}",
                                                              "Draft an article on the topic below: clear structure, substantial content.\n\n{{input.topic}}"))),
                GraphNode(id: "polish", type: .llm, title: L("润色"), position: p(0, 340), outputVar: "polished",
                          config: StepConfig(prompt: toolText("请对下面的稿件做润色，保持原意，去掉冗余、让表达更自然：\n\n{{draft}}",
                                                              "Polish the following draft, preserving meaning and making prose more natural:\n\n{{draft}}"))),
                GraphNode(id: "review", type: .llm, title: L("审校"), position: p(0, 510), outputVar: "final",
                          config: StepConfig(prompt: toolText("请以审校者视角检查下面文字的事实、逻辑与语病，只输出最终成稿：\n\n{{polished}}",
                                                              "As a proofreader, check facts, logic and grammar, output only the final text:\n\n{{polished}}"))),
                GraphNode(id: "end", type: .end, title: L("结束"), position: p(0, 680))
            ],
            edges: [
                GraphEdge(id: "e1", source: "start", target: "draft"),
                GraphEdge(id: "e2", source: "draft", target: "polish"),
                GraphEdge(id: "e3", source: "polish", target: "review"),
                GraphEdge(id: "e4", source: "review", target: "end")
            ])
    }

    /// 会议纪要 → 行动项：提取要点 → 整理行动项 →（确认）→ 保存
    nonisolated static var meetingActionsGraph: WorkflowGraph {
        func p(_ x: Double, _ y: Double) -> GraphPoint { GraphPoint(x: x, y: y) }
        return WorkflowGraph(
            id: "B0A1C000-0000-4000-8000-000000000002",
            name: L("会议纪要 → 行动项"),
            description: L("转录文本 → 要点 → 行动项 →（确认）→ 保存文件"),
            inputs: [WorkflowInput(key: "minutes", label: L("会议转录文本"), type: .longText, required: true)],
            nodes: [
                GraphNode(id: "start", type: .start, title: L("开始"), position: p(0, 0)),
                GraphNode(id: "extract", type: .llm, title: L("提取要点"), position: p(0, 170), outputVar: "points",
                          config: StepConfig(prompt: toolText("从下面的会议记录中提取要点（结构化、简洁）：\n\n{{input.minutes}}",
                                                              "Extract the key points from the meeting notes below:\n\n{{input.minutes}}"))),
                GraphNode(id: "actions", type: .llm, title: L("整理行动项"), position: p(0, 340), outputVar: "todos",
                          config: StepConfig(prompt: toolText("根据以下要点整理「行动项」清单（负责人 / 事项 / 截止）：\n\n{{points}}",
                                                              "Turn the points below into an action-item list (owner / task / due):\n\n{{points}}"))),
                GraphNode(id: "confirm", type: .approval, title: L("确认写入"), position: p(0, 510),
                          config: StepConfig(message: L("将把行动项保存为文件 actions.md，确认继续？"))),
                GraphNode(id: "save", type: .tool, title: L("保存文件"), position: p(0, 680),
                          config: StepConfig(toolName: "save_file",
                                             toolArguments: "{\"content\": \"{{todos}}\", \"filename\": \"actions.md\"}")),
                GraphNode(id: "end", type: .end, title: L("结束"), position: p(0, 850))
            ],
            edges: [
                GraphEdge(id: "e1", source: "start", target: "extract"),
                GraphEdge(id: "e2", source: "extract", target: "actions"),
                GraphEdge(id: "e3", source: "actions", target: "confirm"),
                GraphEdge(id: "e4", source: "confirm", target: "save"),
                GraphEdge(id: "e5", source: "save", target: "end")
            ])
    }

    /// 资料型报告：知识库 ∥ 联网检索 → 聚合 → 撰写 → 保存
    nonisolated static var knowledgeReportGraph: WorkflowGraph {
        func p(_ x: Double, _ y: Double) -> GraphPoint { GraphPoint(x: x, y: y) }
        return WorkflowGraph(
            id: "B0A1C000-0000-4000-8000-000000000003",
            name: L("资料型报告"),
            description: L("知识库 + 联网检索（并行）→ 汇总 → 撰写报告 → 保存文件"),
            inputs: [WorkflowInput(key: "topic", label: L("主题"), type: .longText, required: true)],
            nodes: [
                GraphNode(id: "start", type: .start, title: L("开始"), position: p(0, 0)),
                GraphNode(id: "kb", type: .knowledge, title: L("检索知识库"), position: p(-170, 170), outputVar: "kb",
                          config: StepConfig(prompt: "{{input.topic}}")),
                GraphNode(id: "web", type: .tool, title: L("联网检索"), position: p(170, 170), outputVar: "web",
                          config: StepConfig(toolName: "search_web", toolArguments: "{\"query\": \"{{input.topic}}\"}")),
                GraphNode(id: "agg", type: .aggregator, title: L("汇总资料"), position: p(0, 340), outputVar: "refs"),
                GraphNode(id: "write", type: .llm, title: L("撰写报告"), position: p(0, 510), outputVar: "report",
                          config: StepConfig(prompt: toolText("基于以下参考资料，撰写一份结构清晰的《{{input.topic}}》资料报告：\n\n{{refs}}",
                                                              "Based on the references below, write a well-structured report on \"{{input.topic}}\":\n\n{{refs}}"))),
                GraphNode(id: "save", type: .tool, title: L("保存文件"), position: p(0, 680),
                          config: StepConfig(toolName: "save_file",
                                             toolArguments: "{\"content\": \"{{report}}\", \"filename\": \"{{input.topic}}-报告.md\"}")),
                GraphNode(id: "end", type: .end, title: L("结束"), position: p(0, 850))
            ],
            edges: [
                GraphEdge(id: "e1", source: "start", target: "kb"),
                GraphEdge(id: "e2", source: "start", target: "web"),
                GraphEdge(id: "e3", source: "kb", target: "agg"),
                GraphEdge(id: "e4", source: "web", target: "agg"),
                GraphEdge(id: "e5", source: "agg", target: "write"),
                GraphEdge(id: "e6", source: "write", target: "save"),
                GraphEdge(id: "e7", source: "save", target: "end")
            ])
    }

    /// 单文件整理：读文件 → 整理 →（确认）→ 写回
    nonisolated static var singleFileOrganizeGraph: WorkflowGraph {
        func p(_ x: Double, _ y: Double) -> GraphPoint { GraphPoint(x: x, y: y) }
        return WorkflowGraph(
            id: "B0A1C000-0000-4000-8000-000000000004",
            name: L("单文件整理"),
            description: L("读取文件 → 摘要/改写 →（确认）→ 写回（需工作区）"),
            inputs: [WorkflowInput(key: "path", label: L("文件（相对工作区）"), type: .filePath, required: true)],
            nodes: [
                GraphNode(id: "start", type: .start, title: L("开始"), position: p(0, 0)),
                GraphNode(id: "read", type: .tool, title: L("读取文件"), position: p(0, 170), outputVar: "content",
                          config: StepConfig(toolName: "read_file", toolArguments: "{\"path\": \"{{input.path}}\"}")),
                GraphNode(id: "organize", type: .llm, title: L("整理"), position: p(0, 340), outputVar: "organized",
                          config: StepConfig(prompt: toolText("请把下面的内容整理得更清晰、结构更好（保持原意与事实）：\n\n{{content}}",
                                                              "Reorganize the content below to be clearer and better structured (preserve meaning and facts):\n\n{{content}}"))),
                GraphNode(id: "confirm", type: .approval, title: L("确认写回"), position: p(0, 510),
                          config: StepConfig(message: L("将把整理后的内容写回原文件，确认继续？"))),
                GraphNode(id: "write", type: .tool, title: L("写回文件"), position: p(0, 680),
                          config: StepConfig(toolName: "write_file",
                                             toolArguments: "{\"path\": \"{{input.path}}\", \"content\": \"{{organized}}\"}")),
                GraphNode(id: "end", type: .end, title: L("结束"), position: p(0, 850))
            ],
            edges: [
                GraphEdge(id: "e1", source: "start", target: "read"),
                GraphEdge(id: "e2", source: "read", target: "organize"),
                GraphEdge(id: "e3", source: "organize", target: "confirm"),
                GraphEdge(id: "e4", source: "confirm", target: "write"),
                GraphEdge(id: "e5", source: "write", target: "end")
            ])
    }

    /// 手绘综合示例：用上全部节点类型（并行/汇聚/分支/逐项/人工确认/产物）。
    nonisolated static var sampleGraph: WorkflowGraph {
        let inputs = [
            WorkflowInput(key: "topic", label: L("主题"), type: .longText, required: true),
            WorkflowInput(key: "items", label: L("关注点（每行一个）"), type: .longText)
        ]

        func p(_ x: Double, _ y: Double) -> GraphPoint { GraphPoint(x: x, y: y) }

        let nodes: [GraphNode] = [
            GraphNode(id: "start", type: .start, title: L("开始"), position: p(0, 0)),
            GraphNode(id: "kb", type: .knowledge, title: L("检索知识库"), position: p(-160, 150),
                      outputVar: "kb", config: StepConfig(prompt: "{{input.topic}}")),
            GraphNode(id: "web", type: .tool, title: L("联网检索"), position: p(160, 150),
                      outputVar: "web", config: StepConfig(toolName: "search_web",
                                                           toolArguments: "{\"query\": \"{{input.topic}}\"}")),
            GraphNode(id: "agg", type: .aggregator, title: L("汇总资料"), position: p(0, 290),
                      outputVar: "refs"),
            GraphNode(id: "agent", type: .agent, title: L("逐项调研"), position: p(0, 410),
                      outputVar: "findings",
                      config: StepConfig(prompt: "针对「{{item}}」，结合参考要点给出该关注点的调研结论（要点式）：\n\n{{refs}}",
                                         itemsExpression: "{{input.items}}", itemVar: "item"),
                      iterates: true),
            GraphNode(id: "branch", type: .ifElse, title: L("是否有参考资料"), position: p(0, 540),
                      config: StepConfig(condition: "{{refs}}")),
            GraphNode(id: "draftTrue", type: .llm, title: L("撰写报告"), position: p(-200, 670),
                      outputVar: "report",
                      config: StepConfig(prompt: "基于以下调研要点，撰写一份结构清晰的《{{input.topic}} 竞品调研报告》：\n\n{{findings}}")),
            GraphNode(id: "appr", type: .approval, title: L("人工确认"), position: p(220, 670),
                      config: StepConfig(message: L("未检索到参考资料，将基于已有信息直接撰写，确认继续？"))),
            GraphNode(id: "draftFalse", type: .llm, title: L("保守撰写"), position: p(220, 800),
                      outputVar: "report",
                      config: StepConfig(prompt: "在参考资料较少的情况下，基于以下要点撰写一份《{{input.topic}} 竞品调研报告》（对不确定处标注）：\n\n{{findings}}")),
            GraphNode(id: "transform", type: .transform, title: L("拼装成稿"), position: p(0, 930),
                      outputVar: "final",
                      config: StepConfig(template: "# {{input.topic}} 竞品调研报告\n\n{{report}}")),
            GraphNode(id: "save", type: .tool, title: L("保存文件"), position: p(0, 1050),
                      config: StepConfig(toolName: "save_file",
                                         toolArguments: "{\"content\": \"{{final}}\", \"filename\": \"{{input.topic}}-竞品调研.md\"}")),
            GraphNode(id: "end", type: .end, title: L("结束"), position: p(0, 1170))
        ]

        let edges: [GraphEdge] = [
            GraphEdge(id: "e-start-kb", source: "start", target: "kb"),
            GraphEdge(id: "e-start-web", source: "start", target: "web"),
            GraphEdge(id: "e-kb-agg", source: "kb", target: "agg"),
            GraphEdge(id: "e-web-agg", source: "web", target: "agg"),
            GraphEdge(id: "e-agg-agent", source: "agg", target: "agent"),
            GraphEdge(id: "e-agent-branch", source: "agent", target: "branch"),
            GraphEdge(id: "e-branch-true", source: "branch", target: "draftTrue",
                      sourceHandle: "true", branch: "true"),
            GraphEdge(id: "e-branch-false", source: "branch", target: "appr",
                      sourceHandle: "false", branch: "false"),
            GraphEdge(id: "e-appr-draftFalse", source: "appr", target: "draftFalse"),
            GraphEdge(id: "e-draftTrue-transform", source: "draftTrue", target: "transform"),
            GraphEdge(id: "e-draftFalse-transform", source: "draftFalse", target: "transform"),
            GraphEdge(id: "e-transform-save", source: "transform", target: "save"),
            GraphEdge(id: "e-save-end", source: "save", target: "end")
        ]

        return WorkflowGraph(
            id: "B0A1C000-0000-4000-8000-000000000099",
            name: L("综合示例 · 竞品调研报告"),
            description: L("联网+知识库并行检索 → 汇总 → 智能体逐项调研 → 条件分支（有无资料）→ 人工确认 → 起草 → 拼装 → 保存文件（演示全部节点类型）"),
            inputs: inputs, nodes: nodes, edges: edges)
    }

    /// 绘本/批量配图：故事 → 分页文字 → 画面提示词 → 迭代生成插图 → 写 HTML（图文并茂）→ 保存
    nonisolated static var pictureBookGraph: WorkflowGraph {
        func p(_ x: Double, _ y: Double) -> GraphPoint { GraphPoint(x: x, y: y) }
        return WorkflowGraph(
            id: "B0A1C000-0000-4000-8000-000000000097",
            name: L("绘本 / 批量配图"),
            description: L("故事 → 分页文字 → 每页画面提示词 → 逐页生成插图 → 写 HTML（图 + 文字）→ 保存文件（需在设置中配置默认图片模型）"),
            inputs: [WorkflowInput(key: "story", label: L("故事 / 主题"), type: .longText, required: true)],
            nodes: [
                GraphNode(id: "start", type: .start, title: L("开始"), position: p(0, 0)),
                GraphNode(id: "pages", type: .llm, title: L("拆分每页文字"), position: p(0, 170), outputVar: "story_pages",
                          config: StepConfig(prompt: toolText("""
                          请把下面的故事改写成一本儿童绘本，为**每一页**写一段简短文字（每页 1-2 句、口语化、适合小朋友）。
                          页与页之间用单独一行 `===` 分隔。不要输出标题、编号或其它内容。
                          
                          故事：
                          {{input.story}}
                          """, """
                          Rewrite the story below as a children's picture book, one short passage **per page**
                          (1-2 sentences, plain and kid-friendly). Separate pages with a line containing only `===`.
                          Output nothing else (no title, no numbering).

                          Story:
                          {{input.story}}
                          """))),
                GraphNode(id: "scenes", type: .llm, title: L("每页画面提示词"), position: p(0, 340), outputVar: "scenes",
                          config: StepConfig(prompt: toolText("""
                          下面是一本绘本**每一页的文字**（用 `===` 分隔）。请为每一页输出一条「画面提示词」：
                          中文、具体，包含主体/风格/构图/色彩/氛围；**顺序与页数完全一致，每行一条，不要编号、不要其它内容**。
                          
                          每页文字：
                          {{story_pages}}
                          """, """
                          Below is the **per-page text** of a picture book (separated by `===`). For each page output one
                          "scene description": specific, including subject/style/composition/colors/mood; **same order and
                          count, one per line, no numbering, nothing else**.

                          Per-page text:
                          {{story_pages}}
                          """))),
                GraphNode(id: "gen", type: .tool, title: L("逐页生成插图"), position: p(0, 510), outputVar: "images",
                          config: StepConfig(toolName: "generate_image",
                                             toolArguments: "{\"prompt\": \"{{item}}\", \"count\": 1}",
                                             itemsExpression: "{{scenes}}", itemVar: "item",
                                             parallelIteration: true),
                          iterates: true),
                GraphNode(id: "font", type: .tool, title: L("下载儿童体字体"), position: p(0, 680), outputVar: "font",
                          config: StepConfig(toolName: "fetch_font",
                                             toolArguments: "{\"family\": \"站酷快乐体\"}")),
                GraphNode(id: "compose", type: .llm, title: L("编写绘本 HTML"), position: p(0, 850), outputVar: "html",
                          config: StepConfig(prompt: toolText("""
                          请用「每页文字 + 对应插图」编写一份**精装儿童绘本**的自包含 HTML（**只输出完整 HTML，不要任何解释或代码围栏**）：
                          - 版式：A4 横版，`<style>` 里写 `@page{size:A4 landscape;margin:0}`；每页一个 `<div class="page">`，尺寸 297mm×210mm、`page-break-after:always`、`position:relative`、`overflow:hidden`。
                          - 插图：每页一张**满幅铺满整页**的大图（`position:absolute; inset:0; width:100%; height:100%; object-fit:cover`），图片用 `<img src="{{img:文件名}}">` 引用（文件名见下方插图清单，**清单顺序即页序**：第 1 项=封面后第 1 页，依此类推）。
                          - 文字：**悬浮在图片之上**——页面底部叠一层渐变半透明遮罩（如 `linear-gradient(transparent, rgba(0,0,0,.55))`），文字用白色/米白、合适字号与行高，确保可读。
                          - 每页**右下角显示页码**；开头是**封面页**（书名+主图），最后是**封底页**（「完」+ 装饰）。
                          - 字体：若下方「字体」步骤返回了 `@font-face` 片段，**原样**放进 `<style>`，全站 `font-family` 优先用它；不可用则回退系统字体（"PingFang SC"、"STYuanti"、"YouYuan"）。
                          - 统一柔和配色与留白，适合儿童阅读。

                          【每页文字】
                          {{story_pages}}

                          【插图（含文件名清单）】
                          {{images}}

                          【字体（可能含 @font-face 片段；失败时忽略）】
                          {{font}}
                          """, """
                          Using the per-page text and the matching illustrations, write a **beautiful children's picture book** as
                          self-contained HTML (**output the full HTML only — no explanation, no code fences**):
                          - Layout: A4 landscape — put `@page{size:A4 landscape;margin:0}` in `<style>`; one `<div class="page">` per
                            page, 297mm×210mm, `page-break-after:always`, `position:relative`, `overflow:hidden`.
                          - Art: one **full-bleed** illustration per page (`position:absolute; inset:0; width:100%; height:100%;
                            object-fit:cover`), referenced as `<img src="{{img:filename}}">` (filenames in the list below;
                            **list order = page order**: item 1 = first page after the cover, and so on).
                          - Text: **overlaid on the image** — add a bottom gradient scrim
                            (e.g. `linear-gradient(transparent, rgba(0,0,0,.55))`) and white/cream text with a readable size/leading.
                          - **Page number at the bottom-right of every page**; start with a **cover page** (title + hero art) and end
                            with a **back cover** ("The End" + decoration).
                          - Font: if the Font step below returned an `@font-face` snippet, paste it **as-is** into `<style>` and make it
                            the primary `font-family`; if unavailable fall back to system fonts ("PingFang SC", "STYuanti", "YouYuan").
                          - Consistent soft palette and whitespace, kid-friendly.

                          [Per-page text]
                          {{story_pages}}

                          [Illustrations (with filename list)]
                          {{images}}

                          [Font (may contain an @font-face snippet; ignore on failure)]
                          {{font}}
                          """))),
                GraphNode(id: "save", type: .tool, title: L("保存文件"), position: p(0, 1020),
                          config: StepConfig(toolName: "compose_document",
                                             toolArguments: "{\"html\": \"{{html}}\", \"filename\": \"绘本.html\"}")),
                GraphNode(id: "end", type: .end, title: L("结束"), position: p(0, 1190))
            ],
            edges: [
                GraphEdge(id: "e1", source: "start", target: "pages"),
                GraphEdge(id: "e2", source: "pages", target: "scenes"),
                GraphEdge(id: "e3", source: "scenes", target: "gen"),
                GraphEdge(id: "e4", source: "gen", target: "font"),
                GraphEdge(id: "e4b", source: "font", target: "compose"),
                GraphEdge(id: "e5", source: "compose", target: "save"),
                GraphEdge(id: "e6", source: "save", target: "end")
            ])
    }

    /// 手绘示例：演示「迭代子图（多步 body）」——对列表每项跑「模型→转换」两步。
    nonisolated static var sampleIterateGraph: WorkflowGraph {
        func p(_ x: Double, _ y: Double) -> GraphPoint { GraphPoint(x: x, y: y) }

        let nodes: [GraphNode] = [
            GraphNode(id: "start", type: .start, title: L("开始"), position: p(0, 0)),
            GraphNode(id: "iter", type: .llm, title: L("逐项整理"), position: p(0, 170),
                      outputVar: "result",
                      config: StepConfig(prompt: "整理这一项：{{item}}",
                                         itemsExpression: "{{input.items}}", itemVar: "item"),
                      iterates: true),
            GraphNode(id: "summary", type: .transform, title: L("汇总"), position: p(0, 340),
                      outputVar: "final",
                      config: StepConfig(template: "整理结果：\n\n{{result}}")),
            GraphNode(id: "end", type: .end, title: L("结束"), position: p(0, 510))
        ]
        let edges: [GraphEdge] = [
            GraphEdge(id: "e-start-iter", source: "start", target: "iter"),
            GraphEdge(id: "e-iter-summary", source: "iter", target: "summary"),
            GraphEdge(id: "e-summary-end", source: "summary", target: "end")
        ]

        // 迭代体的「多步」子流程：模型 → 转换
        let bodyNodes: [GraphNode] = [
            GraphNode(id: "b-model", type: .llm, title: L("整理并润色"), position: p(0, 0),
                      outputVar: "one",
                      config: StepConfig(prompt: "把下面这一项整理并润色成更简洁通顺的一句话：\n\n{{item}}")),
            GraphNode(id: "b-trans", type: .transform, title: L("要点化"), position: p(0, 170),
                      outputVar: "bullet",
                      config: StepConfig(template: "• {{one}}"))
        ]
        let bodyEdges: [GraphEdge] = [
            GraphEdge(id: "e-b-model-trans", source: "b-model", target: "b-trans")
        ]

        return WorkflowGraph(
            id: "B0A1C000-0000-4000-8000-000000000098",
            name: L("逐项整理（迭代子图示例）"),
            description: L("对「清单」的每一项，跑子流程「模型→转换」两步，再把结果汇总（演示迭代子图/多步 body）"),
            inputs: [WorkflowInput(key: "items", label: L("待整理清单（每行一项）"), type: .longText, required: true)],
            nodes: nodes, edges: edges,
            subgraphs: ["iter": SubGraph(nodes: bodyNodes, edges: bodyEdges)])
    }

    // MARK: - 持久化

    private static func fileURL() -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let bundleID = Bundle.main.bundleIdentifier ?? "com.verba.verba"
        return base.appendingPathComponent(bundleID, isDirectory: true).appendingPathComponent("workflow-graphs.json")
    }

    private func load() {
        let decoded = PersistKV.load(store: "workflowGraphs", legacy: Self.fileURL(), as: [WorkflowGraph].self, decoder: JSONDecoder()) ?? []
        userGraphs = decoded.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    private func sortAndSave() {
        userGraphs.sort { $0.name.localizedCompare($1.name) == .orderedAscending }
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            PersistKV.save(userGraphs, store: "workflowGraphs", encoder: JSONEncoder())
            WorkflowTriggerService.shared.reload()
        }
    }
}

extension WorkflowGraph {
    /// 是否为内置模板
    var isBuiltinGraph: Bool { GraphStore.builtinIDs.contains(id) }
}
