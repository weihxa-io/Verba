import SwiftUI

/// 底部「运行面板」：实时显示当前/最近一次命令的输出，可停止、清空、关闭。
struct RunPanelView: View {
    @ObservedObject private var store = RunSessionStore.shared

    var body: some View {
        if let session = store.session {
            VStack(spacing: 0) {
                header(session)
                Divider()
                output(session)
            }
            .background(AppTheme.Colors.codeBlockBackground)
            .overlay(alignment: .top) {
                Rectangle().fill(AppTheme.Colors.separator).frame(height: 1)
            }
        }
    }

    private func header(_ session: RunSessionStore.Session) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "terminal")
                .font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
            Text(session.command)
                .font(.system(size: AppTheme.Typography.codeFontSize, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Text(statusText(session))
                .font(AppTheme.Typography.small)
                .foregroundStyle(statusColor(session))
            if session.isRunning {
                Button {
                    store.cancelCurrent()
                } label: {
                    Label(L("停止"), systemImage: "stop.fill")
                        .labelStyle(.iconOnly)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("停止"))
            }
            Button {
                store.clear()
            } label: {
                Image(systemName: "xmark")
                    .font(AppTheme.Typography.small)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("关闭面板"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private func output(_ session: RunSessionStore.Session) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                Text(session.output.isEmpty ? L("（无输出）") : session.output)
                    .font(.system(size: AppTheme.Typography.codeFontSize, design: .monospaced))
                    .textSelection(.enabled)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .id("runBottom")
            }
            .frame(height: 180)
            .onChange(of: session.output) { _ in
                proxy.scrollTo("runBottom", anchor: .bottom)
            }
        }
    }

    private func statusText(_ session: RunSessionStore.Session) -> String {
        if session.isRunning { return L("运行中…") }
        if let code = session.exitCode {
            return code == 0 ? L("完成") : String(format: L("退出码 %d"), code)
        }
        return ""
    }

    private func statusColor(_ session: RunSessionStore.Session) -> Color {
        if session.isRunning { return AppTheme.Colors.secondaryText }
        if let code = session.exitCode, code != 0 { return AppTheme.Colors.danger }
        return AppTheme.Colors.secondaryText
    }
}
