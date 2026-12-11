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

/// 本地命令的工作目录策略
enum CustomWorkingDirMode: String, Codable, CaseIterable, Identifiable {
    /// 跟随会话工作区；无工作区时回退
    case followWorkspace
    /// 固定目录
    case fixed
    /// 主目录
    case home

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .followWorkspace: return L("跟随会话工作区")
        case .fixed: return L("固定目录")
        case .home: return L("主目录")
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
    /// 响应提取路径（简单子集：`a.b.c` / `a[0].b`）；留空 = 返回原始响应
    var responsePath: String
    /// 返回给模型的响应长度上限（字符）
    var responseLimit: Int

    // Shell
    var command: String
    var argsTemplate: [String]
    var workingDirMode: CustomWorkingDirMode
    var fixedWorkingDir: String
    /// 是否经 /bin/bash -lc 执行（支持管道 / 重定向）
    var useShell: Bool
    var timeout: Int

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
         responsePath: String = "",
         responseLimit: Int = 8000,
         command: String = "",
         argsTemplate: [String] = [],
         workingDirMode: CustomWorkingDirMode = .followWorkspace,
         fixedWorkingDir: String = "",
         useShell: Bool = false,
         timeout: Int = 60) {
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
        self.responsePath = responsePath
        self.responseLimit = responseLimit
        self.command = command
        self.argsTemplate = argsTemplate
        self.workingDirMode = workingDirMode
        self.fixedWorkingDir = fixedWorkingDir
        self.useShell = useShell
        self.timeout = timeout
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, description, kind, parametersSchema, enabled
        case method, urlTemplate, headers, bodyTemplate, responsePath, responseLimit
        case command, argsTemplate, workingDirMode, fixedWorkingDir, useShell, timeout
    }

    /// 容错解码：旧配置缺少的新字段回退默认值
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        kind = try c.decodeIfPresent(CustomToolKind.self, forKey: .kind) ?? .http
        parametersSchema = try c.decodeIfPresent(String.self, forKey: .parametersSchema)
            ?? "{\n  \"type\": \"object\",\n  \"properties\": {}\n}"
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        method = try c.decodeIfPresent(String.self, forKey: .method) ?? "GET"
        urlTemplate = try c.decodeIfPresent(String.self, forKey: .urlTemplate) ?? ""
        headers = try c.decodeIfPresent([String: String].self, forKey: .headers) ?? [:]
        bodyTemplate = try c.decodeIfPresent(String.self, forKey: .bodyTemplate) ?? ""
        responsePath = try c.decodeIfPresent(String.self, forKey: .responsePath) ?? ""
        responseLimit = try c.decodeIfPresent(Int.self, forKey: .responseLimit) ?? 8000
        command = try c.decodeIfPresent(String.self, forKey: .command) ?? ""
        argsTemplate = try c.decodeIfPresent([String].self, forKey: .argsTemplate) ?? []
        workingDirMode = try c.decodeIfPresent(CustomWorkingDirMode.self, forKey: .workingDirMode) ?? .followWorkspace
        fixedWorkingDir = try c.decodeIfPresent(String.self, forKey: .fixedWorkingDir) ?? ""
        useShell = try c.decodeIfPresent(Bool.self, forKey: .useShell) ?? false
        timeout = try c.decodeIfPresent(Int.self, forKey: .timeout) ?? 60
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
