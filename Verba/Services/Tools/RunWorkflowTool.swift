import Foundation

/// 内置工具：运行一个已定义的工作流并返回结果
struct RunWorkflowTool: BuiltinTool {
    let name = "run_workflow"
    var displayName: String { L("运行工作流") }
    let defaultsKey = "tools.run_workflow"
    let enabledByDefault = false

    var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            description: toolText("""
            运行一个已定义的工作流（多步骤流水线），并返回其最终输出。
            当用户的请求正好匹配某个工作流时调用，传入工作流名称与输入内容。
            """, """
            Run a defined workflow (a multi-step pipeline) and return its final output. Call it when the user's request
            matches a workflow, passing the workflow name and the input.
            """),
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "workflow": .object([
                        "type": .string("string"),
                        "description": .string("工作流名称")
                    ]),
                    "input": .object([
                        "type": .string("string"),
                        "description": .string("交给工作流的输入")
                    ])
                ]),
                "required": .array([.string("workflow")])
            ])
        )
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void) async -> String {
        guard let workflowName = ToolArguments.string(arguments, "workflow") else {
            return "运行工作流失败：缺少 workflow"
        }
        let input = ToolArguments.string(arguments, "input") ?? ""
        let all = await MainActor.run { WorkflowStore.shared.allWorkflows }
        guard let workflow = all.first(where: { $0.name == workflowName })
                ?? all.first(where: { $0.name.contains(workflowName) }) else {
            return String(format: L("未找到工作流：%@。可用的工作流：%@"), workflowName, all.map(\.name).joined(separator: "、"))
        }
        var inputs: [String: String] = ["input": input]
        if let first = workflow.inputs.first { inputs[first.key] = input }
        await report(String(format: L("运行工作流：%@"), workflow.name))
        let run = await WorkflowRun()
        let output = await run.runInline(workflow, inputs: inputs)
        await report(nil)
        return String(format: L("工作流《%@》的输出：\n\n%@"), workflow.name, output.isEmpty ? L("(空)") : output)
    }
}
