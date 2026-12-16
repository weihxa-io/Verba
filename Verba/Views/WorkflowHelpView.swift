import SwiftUI

/// 工作流「填写帮助」窗口：变量、各节点填法、工具参数 JSON 说明。
struct WorkflowHelpView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(L("工作流填写帮助")).font(.title2).bold()

                section(L("可用变量（{{...}}）")) {
                    bullet(L("{{input.键}} 或 {{键}}：开始节点里定义的输入。"))
                    bullet(L("{{输出变量}}：某节点检查器里填的「输出变量」。其它节点用它引用该节点结果。"))
                    bullet(L("迭代节点内：{{item}}（或自定义项变量名）、{{index}}（从 1 开始）。"))
                    bullet(L("变量名只允许 A-Za-z0-9_.-（不支持中文/空格）。"))
                    bullet(L("注意：不支持 {{prev}}；要引用上一步输出，请给上一步设「输出变量」再用 {{那个变量}}。"))
                }

                section(L("各节点怎么填")) {
                    kv(L("开始"), L("输入参数（键/标签/类型/必填/默认）；键就是 {{键}}。"))
                    kv(L("模型"), L("提示词（可含变量）。"))
                    kv(L("智能体"), L("提示词 + 绑定智能体 +（可选）限定工具/技能。"))
                    kv(L("工具"), L("选择工具 → 自动填 JSON 参数；按「参数字段」逐个填，或切到「直接编辑 JSON」。"))
                    kv(L("知识库"), L("检索内容（变量）。"))
                    kv(L("转换"), L("模板：纯文本拼接变量。"))
                    kv(L("聚合"), L("把上游各节点输出合并为一段文本。"))
                    kv(L("条件"), L("表达式：A contains B / A == B / A != B / 真值；可用 and / or（或“且/或”）组合；底部「是/否」两个出口分别连线。"))
                    kv(L("人工确认"), L("确认提示；确认与否会影响走向，运行记录里可见。"))
                    kv(L("逐项执行"), L("任意可执行节点可开「对列表逐项执行」：填列表表达式 + 项变量名。"))
                }

                section(L("工具参数（JSON）")) {
                    bullet(L("工具节点的参数是 JSON，字符串值里可直接写 {{变量}}（多行/引号安全）。"))
                    bullet(L("选择工具后会自动填一份参数骨架；「参数字段」列出每个字段的类型/是否必填/说明。"))
                    bullet(L("常见示例："))
                    code(L(#"{"path": "{{input.path}}"}"#))
                    code(L(#"{"query": "{{input.topic}}"}"#))
                    code(L(#"{"content": "{{final}}", "filename": "{{input.topic}}-报告.md"}"#))
                    bullet(L("自定义工具 / MCP 工具：按其参数定义同理（自定义工具在「工具管理」里能看到你建的字段）。"))
                }

                section(L("删除与编辑")) {
                    bullet(L("删除连线：把鼠标移到线上，点中点的「×」；或选中线按 Delete。"))
                    bullet(L("删除节点：选中节点按 Delete。"))
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 560, minHeight: 520)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(AppTheme.Colors.messageBackground.ignoresSafeArea())
    }

    @ViewBuilder
    private func section<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            content()
        }
    }
    private func bullet(_ s: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("•")
            Text(s).font(AppTheme.Typography.body).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func kv(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(k).font(.system(size: 12, weight: .semibold)).frame(width: 76, alignment: .leading)
            Text(v).font(AppTheme.Typography.body).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func code(_ s: String) -> some View {
        Text(s).font(.system(size: 12, design: .monospaced))
            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.Colors.codeBackground).clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
