import SwiftUI

/// 「整理进知识库」进度浮窗（右上角浮动卡片，非模态）。
struct KnowledgeIngestHUD: View {
    @ObservedObject private var store = KnowledgeIngestStore.shared

    var body: some View {
        switch store.phase {
        case .idle, .done:
            EmptyView()
        case .organizing:
            card(text: L("正在整理…"), spinner: true)
        case .saving:
            card(text: L("正在存入知识库…"), spinner: true)
        case .failed(let message):
            card(text: message, spinner: false)
        }
    }

    private func card(text: String, spinner: Bool) -> some View {
        HStack(spacing: 8) {
            if spinner {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: AppTheme.Typography.smallSize))
                    .foregroundStyle(AppTheme.Colors.danger)
            }
            Text(text)
                .font(AppTheme.Typography.small)
                .lineLimit(2)
                .frame(maxWidth: 260, alignment: .leading)
            if store.isRunning {
                Button(L("取消")) { store.cancel() }
                    .buttonStyle(.borderless)
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.assistantAccent)
            }
        }
        .padding(.horizontal, AppTheme.Spacing.bubbleHorizontal)
        .padding(.vertical, 8)
        .background(AppTheme.Colors.floatingBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.control))
        .overlay(RoundedRectangle(cornerRadius: AppTheme.Radius.control).strokeBorder(AppTheme.Colors.separator, lineWidth: 1))
        .shadow(color: AppTheme.Colors.floatingShadow, radius: 5, y: 1)
    }
}
