import SwiftUI

/// 工作区设置：查看项目类型、编辑 build/test/run/lint 命令、重新探测。
struct WorkspaceSettingsSheet: View {
    let path: String

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var workspaceStore = WorkspaceStore.shared

    @State private var detectedType = ""
    @State private var build = ""
    @State private var test = ""
    @State private var run = ""
    @State private var lint = ""

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.messageGap) {
            Text(L("工作区设置"))
                .font(.headline)
            Text(path)
                .font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
                .lineLimit(1)
                .truncationMode(.middle)

            Form {
                HStack {
                    Text(L("项目类型"))
                    Spacer()
                    Text(detectedType.isEmpty ? L("未探测到") : detectedType)
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                }
                TextField(L("构建命令"), text: $build)
                    .textFieldStyle(.roundedBorder)
                TextField(L("测试命令"), text: $test)
                    .textFieldStyle(.roundedBorder)
                TextField(L("运行命令"), text: $run)
                    .textFieldStyle(.roundedBorder)
                TextField(L("静态检查命令"), text: $lint)
                    .textFieldStyle(.roundedBorder)
            }
            .formStyle(.grouped)

            HStack {
                Button(L("重新探测")) { detect() }
                Spacer()
                Button(L("取消")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L("保存")) { save(); dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 480)
        .onAppear { load() }
    }

    private func load() {
        let config = workspaceStore.commandConfig(for: path)
        apply(config)
    }

    private func detect() {
        apply(WorkspaceCommandConfig.detected(root: URL(fileURLWithPath: WorkspaceStore.normalize(path))))
    }

    private func apply(_ config: WorkspaceCommandConfig) {
        detectedType = config.detectedType
        build = config.build ?? ""
        test = config.test ?? ""
        run = config.run ?? ""
        lint = config.lint ?? ""
    }

    private func save() {
        let config = WorkspaceCommandConfig(detectedType: detectedType,
                                            build: normalized(build),
                                            test: normalized(test),
                                            run: normalized(run),
                                            lint: normalized(lint))
        workspaceStore.setCommandConfig(config, for: path)
    }

    private func normalized(_ text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
