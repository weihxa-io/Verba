import Foundation

/// 逐行差异类型
enum DiffOp {
    case equal
    case delete
    case insert
}

struct DiffLine: Equatable {
    let op: DiffOp
    let text: String
}

/// 纯 Swift 的逐行差异（LCS）。用于修改文件前的预览确认。
enum TextDiff {
    /// 计算逐行差异；超过规模上限时退化为“整体替换”摘要，避免卡顿/爆内存。
    static func diff(old: String, new: String) -> [DiffLine] {
        let a = old.components(separatedBy: "\n")
        let b = new.components(separatedBy: "\n")
        guard a.count * b.count <= 1_000_000 else { return fallback(a: a, b: b) }

        let n = a.count
        let m = b.count
        var dp = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        if n > 0 && m > 0 {
            var i = n - 1
            while i >= 0 {
                var j = m - 1
                while j >= 0 {
                    dp[i][j] = a[i] == b[j] ? dp[i + 1][j + 1] + 1 : max(dp[i + 1][j], dp[i][j + 1])
                    j -= 1
                }
                i -= 1
            }
        }

        var result: [DiffLine] = []
        var i = 0
        var j = 0
        while i < n && j < m {
            if a[i] == b[j] {
                result.append(DiffLine(op: .equal, text: a[i])); i += 1; j += 1
            } else if dp[i + 1][j] >= dp[i][j + 1] {
                result.append(DiffLine(op: .delete, text: a[i])); i += 1
            } else {
                result.append(DiffLine(op: .insert, text: b[j])); j += 1
            }
        }
        while i < n { result.append(DiffLine(op: .delete, text: a[i])); i += 1 }
        while j < m { result.append(DiffLine(op: .insert, text: b[j])); j += 1 }
        return result
    }

    private static func fallback(a: [String], b: [String]) -> [DiffLine] {
        var result: [DiffLine] = []
        result += a.map { DiffLine(op: .delete, text: $0) }
        result += b.map { DiffLine(op: .insert, text: $0) }
        return result
    }

    /// 生成带 +/- 前缀与行号的文本 diff；首尾相同的行折叠为上下文，超长时截断。
    /// 行号列：删除行显示旧行号、新增行显示新行号、上下文行显示新行号。
    static func unified(old: String, new: String, context: Int = 3, maxLines: Int = 400) -> String {
        let lines = diff(old: old, new: new)
        // 标记需要保留的行（变更行及其上下文）
        var keep = [Bool](repeating: false, count: lines.count)
        for (index, line) in lines.enumerated() where line.op != .equal {
            let lo = max(0, index - context)
            let hi = min(lines.count - 1, index + context)
            for k in lo...hi { keep[k] = true }
        }

        var out: [String] = []
        var lastKept = -2
        var oldNo = 1
        var newNo = 1
        for (index, line) in lines.enumerated() {
            if keep[index] {
                if lastKept != -2 && index - lastKept > 1 {
                    out.append("@@ …")
                }
                switch line.op {
                case .equal:
                    out.append(String(format: "  %5d  %@", newNo, line.text))
                case .delete:
                    out.append(String(format: "- %5d  %@", oldNo, line.text))
                case .insert:
                    out.append(String(format: "+ %5d  %@", newNo, line.text))
                }
                lastKept = index
                if out.count >= maxLines {
                    out.append("…（差异过长，已截断）")
                    break
                }
            }
            // 无论是否保留，都推进行号计数
            switch line.op {
            case .equal: oldNo += 1; newNo += 1
            case .delete: oldNo += 1
            case .insert: newNo += 1
            }
        }
        return out.isEmpty ? L("（无变化）") : out.joined(separator: "\n")
    }

    /// 简短统计：+新增 / -删除 行数
    static func summary(old: String, new: String) -> (added: Int, removed: Int) {
        let lines = diff(old: old, new: new)
        var added = 0
        var removed = 0
        for line in lines {
            if line.op == .insert { added += 1 }
            if line.op == .delete { removed += 1 }
        }
        return (added, removed)
    }
}
