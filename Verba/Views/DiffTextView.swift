import SwiftUI

/// 等宽文本视图：对以 +/-/@@ 开头的行着色（用于 diff 展示）。
struct DiffTextView: View {
    let text: String

    var body: some View {
        Text(Self.attributed(text))
            .font(.system(size: AppTheme.Typography.codeFontSize, design: .monospaced))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 是否看起来像一段 diff（含 +/- 变更行或 @@ 标记）
    static func isDiffLike(_ text: String) -> Bool {
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("+ ") || line.hasPrefix("- ") || line.hasPrefix("@@") {
                return true
            }
        }
        return false
    }

    /// 按 +/-/@@ 前缀着色
    static func attributed(_ text: String) -> AttributedString {
        var result = AttributedString()
        for (index, line) in text.components(separatedBy: "\n").enumerated() {
            var segment = AttributedString((index == 0 ? "" : "\n") + line)
            if line.hasPrefix("+ ") {
                segment.foregroundColor = AppTheme.Colors.diffAddition
            } else if line.hasPrefix("- ") {
                segment.foregroundColor = AppTheme.Colors.diffDeletion
            } else if line.hasPrefix("@@") {
                segment.foregroundColor = AppTheme.Colors.diffContext
            }
            result.append(segment)
        }
        return result
    }
}
