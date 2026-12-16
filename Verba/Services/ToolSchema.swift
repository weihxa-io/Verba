import Foundation

/// 统一读取任意工具（内置 / 自定义 / MCP）的参数 JSON Schema，供节点助手生成参数表与示例。
@MainActor
enum ToolSchema {
    struct Param: Identifiable {
        let name: String
        let type: String
        let required: Bool
        let desc: String
        let isEnum: Bool
        var id: String { name }
    }

    /// 取工具定义（内置 → 自定义 → MCP）
    static func definition(named name: String) -> ToolDefinition? {
        if let t = BuiltinToolRegistry.tool(named: name) { return t.definition }
        if let d = CustomToolStore.shared.toolDefinitions.first(where: { $0.function.name == name }) { return d }
        if let d = MCPManager.shared.toolDefinitions.first(where: { $0.function.name == name }) { return d }
        return nil
    }

    static func params(named name: String) -> [Param] {
        guard let def = definition(named: name),
              case let .object(schema) = def.function.parameters else { return [] }
        let required: [String] = {
            if case let .array(a) = schema["required"] ?? .null {
                return a.compactMap { if case let .string(s) = $0 { return s } else { return nil } }
            }
            return []
        }()
        guard case let .object(props) = schema["properties"] ?? .null else { return [] }
        return props.keys.sorted().map { k in
            var type = "string", desc = "", isEnum = false
            if case let .object(meta) = props[k] ?? .null {
                if case let .string(t) = meta["type"] ?? .null { type = t }
                if case let .string(d) = meta["description"] ?? .null { desc = d }
                if case .array = meta["enum"] ?? .null { isEnum = true; type = "enum" }
            }
            return Param(name: k, type: type, required: required.contains(k), desc: desc, isEnum: isEnum)
        }
    }

    /// 生成 JSON 骨架；prefill 里给的键用其值（如 `{{input.path}}`）
    static func skeleton(named name: String, prefill: [String: String] = [:]) -> String {
        var obj: [String: JSONValue] = [:]
        for p in params(named: name) {
            if let v = prefill[p.name] { obj[p.name] = .string(v); continue }
            switch p.type {
            case "number", "integer": obj[p.name] = .number(0)
            case "boolean": obj[p.name] = .bool(false)
            case "array": obj[p.name] = .array([])
            case "object": obj[p.name] = .object([:])
            default: obj[p.name] = .string("")
            }
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let data = try? enc.encode(JSONValue.object(obj)), let s = String(data: data, encoding: .utf8) {
            return s
        }
        return "{}"
    }

    /// 智能预填：字段名命中开始节点输入 → `{{input.<键>}}`；常见别名回落到第一个输入
    static func prefill(named name: String, inputKeys: [String]) -> [String: String] {
        let first = inputKeys.first
        var out: [String: String] = [:]
        for p in params(named: name) {
            if inputKeys.contains(p.name) {
                out[p.name] = "{{input.\(p.name)}}"
            } else if ["query", "topic", "content", "text", "input", "prompt", "path", "file"].contains(p.name), let first {
                out[p.name] = "{{input.\(first)}}"
            }
        }
        return out
    }
}
