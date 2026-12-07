import Foundation

/// 自定义工具类型
enum CustomToolKind: String, Codable, CaseIterable, Identifiable {
    case http
    case shell

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .http: return L("HTTP 请求")
        case .shell: return L("本地命令")
        }
    }
}

/// 用户自建的工具（无代码）：HTTP 请求或本地命令。
struct CustomTool: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var description: String
    var kind: CustomToolKind
    /// 参数 JSON Schema（字符串形式）
    var parametersSchema: String
    var enabled: Bool

    // HTTP
    var method: String
    var urlTemplate: String
    var headers: [String: String]
    var bodyTemplate: String

    // Shell
    var command: String
    var argsTemplate: [String]

    init(id: UUID = UUID(),
         name: String = "",
         description: String = "",
         kind: CustomToolKind = .http,
         parametersSchema: String = "{\n  \"type\": \"object\",\n  \"properties\": {}\n}",
         enabled: Bool = true,
         method: String = "GET",
         urlTemplate: String = "",
         headers: [String: String] = [:],
         bodyTemplate: String = "",
         command: String = "",
         argsTemplate: [String] = []) {
        self.id = id
        self.name = name
        self.description = description
        self.kind = kind
        self.parametersSchema = parametersSchema
        self.enabled = enabled
        self.method = method
        self.urlTemplate = urlTemplate
        self.headers = headers
        self.bodyTemplate = bodyTemplate
        self.command = command
        self.argsTemplate = argsTemplate
    }

    /// 面向模型的工具名（安全化，带前缀）
    var exposedName: String { "custom__" + Self.sanitizedName(name) }

    static func sanitizedName(_ raw: String) -> String {
        var out = ""
        for scalar in raw.lowercased().unicodeScalars {
            let v = scalar.value
            if (v >= 97 && v <= 122) || (v >= 48 && v <= 57) || scalar == "_" {
                out.unicodeScalars.append(scalar)
            } else if scalar == " " || scalar == "-" {
                out.append("_")
            }
        }
        while out.contains("__") { out = out.replacingOccurrences(of: "__", with: "_") }
        out = out.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        if out.isEmpty { out = "tool" }
        return String(out.prefix(40))
    }
}
