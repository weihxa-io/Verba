import SwiftUI

/// 编辑用户消息：提交后作为新消息追加到对话末尾并重新生成（不改动历史）。
struct UserMessageEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    let original: String
    let onSubmit: (String) -> Void

    @State private var text: String

    init(original: String, onSubmit: @escaping (String) -> Void) {
        self.original = original
        self.onSubmit = onSubmit
        _text = State(initialValue: original)
    }

    private var canSubmit: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "square.and.pencil")
                Text(L("编辑消息")).font(.headline)
                Spacer()
            }
            .padding(14)
            Divider()

            VStack(alignment: .leading, spacing: 8) {
                TextEditor(text: $text)
                    .font(AppTheme.Typography.body)
                    .frame(minHeight: 160)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(AppTheme.Colors.separator, lineWidth: 1)
                    )
                Text(L("将作为新消息追加到对话末尾并重新生成。"))
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            }
            .padding(14)

            Divider()
            HStack {
                Button(L("取消")) { dismiss() }
                Spacer()
                Button(L("重新发送")) {
                    onSubmit(text)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit)
            }
            .padding(14)
        }
        .frame(width: 520, height: 360)
    }
}
