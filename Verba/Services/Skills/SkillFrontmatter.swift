import Foundation

/// 解析 / 生成 SKILL.md 的 YAML frontmatter。
/// 仅支持简单标量（name/description），手写解析，不引入第三方 YAML 库。
enum SkillFrontmatter {
    struct Parsed {
        var name: String?
        var description: String?
        /// 可选：声明技能只使用这些工具（只收窄，不能授予）
        var tools: [String]?
        /// frontmatter 之后的正文（指令）
        var body: String
    }

    /// 解析文本：无 frontmatter 时整体视为正文
    static func parse(_ text: String) -> Parsed {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else {
            return Parsed(name: nil, description: nil, tools: nil, body: text)
        }

        var name: String?
        var description: String?
        var tools: [String]?
        var endIndex: Int?
        for index in 1..<lines.count {
            let line = lines[index]
            if line.trimmingCharacters(in: .whitespaces) == "---" {
                endIndex = index
                break
            }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            var value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
                value = String(value.dropFirst().dropLast())
            }
            switch key {
            case "name": name = value
            case "description": description = value
            case "tools": tools = parseList(value)
            default: break
            }
        }

        guard let end = endIndex else {
            return Parsed(name: nil, description: nil, tools: nil, body: text)
        }
        let body = lines[(end + 1)...].joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Parsed(name: name, description: description, tools: tools, body: body)
    }

    /// 解析 `[a, b]` 或 `a, b` 形式的列表
    private static func parseList(_ raw: String) -> [String] {
        var value = raw
        if value.hasPrefix("[") { value = String(value.dropFirst()) }
        if value.hasSuffix("]") { value = String(value.dropLast()) }
        let items = value.split(separator: ",").map {
            $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        }.filter { !$0.isEmpty }
        return items.isEmpty ? [] : items
    }

    /// 生成包含 frontmatter 的 SKILL.md 文本
    static func render(name: String, description: String, instructions: String, tools: [String]? = nil) -> String {
        var out = "---\n"
        out += "name: \(name)\n"
        out += "description: \(description)\n"
        if let tools, !tools.isEmpty {
            out += "tools: \(tools.joined(separator: ", "))\n"
        }
        out += "---\n\n"
        out += instructions
        return out
    }
}
