import Foundation

/// 无服务端 usage 时的 token 估算：CJK 按较高权重、其余按较低权重
enum TokenEstimator {
    /// 估算一段文本的 token 数
    static func estimate(_ text: String) -> Int {
        var tokens = 0.0
        for scalar in text.unicodeScalars {
            if isCJK(scalar) {
                tokens += 1.5
            } else if scalar.properties.isWhitespace {
                tokens += 0.25
            } else {
                tokens += 0.25
            }
        }
        return max(1, Int(tokens.rounded()))
    }

    /// 估算一组消息（拼接各条内容）的 token 数
    static func estimate(_ messages: [Message]) -> Int {
        estimate(messages.map(\.content).joined(separator: "\n"))
    }

    private static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3400...0x4DBF,   // CJK 扩展 A
             0x4E00...0x9FFF,   // CJK 基本区
             0xF900...0xFAFF,   // CJK 兼容表意
             0x3040...0x30FF,   // 日文假名
             0xAC00...0xD7AF:   // 韩文
            return true
        default:
            return false
        }
    }
}
