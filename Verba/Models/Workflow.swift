import Foundation

/// 工作流输入参数类型
enum WorkflowInputType: String, Codable, CaseIterable, Identifiable {
    case text
    case longText
    case filePath
    case dirPath
    case select

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .text: return L("文本")
        case .longText: return L("长文本")
        case .filePath: return L("文件路径")
        case .dirPath: return L("目录路径")
        case .select: return L("单选")
        }
    }
}

/// 工作流的输入参数
struct WorkflowInput: Identifiable, Codable, Equatable {
    var id: UUID
    var key: String
    var label: String
    var type: WorkflowInputType
    var required: Bool
    var defaultValue: String
    var options: [String]
    var description: String

    init(id: UUID = UUID(), key: String = "", label: String = "", type: WorkflowInputType = .text,
         required: Bool = true, defaultValue: String = "", options: [String] = [], description: String = "") {
        self.id = id; self.key = key; self.label = label; self.type = type
        self.required = required; self.defaultValue = defaultValue; self.options = options; self.description = description
    }

    private enum CodingKeys: String, CodingKey {
        case id, key, label, type, required, defaultValue, options, description
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        key = try c.decodeIfPresent(String.self, forKey: .key) ?? ""
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        type = try c.decodeIfPresent(WorkflowInputType.self, forKey: .type) ?? .text
        required = try c.decodeIfPresent(Bool.self, forKey: .required) ?? true
        defaultValue = try c.decodeIfPresent(String.self, forKey: .defaultValue) ?? ""
        options = try c.decodeIfPresent([String].self, forKey: .options) ?? []
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
    }
}

/// 节点相关的普通配置结构（聚合字段，供 GraphNode 使用）
struct StepConfig: Codable, Equatable {
    var prompt: String
    var agentID: UUID?
    var modelConfigID: UUID?
    var toolName: String
    var toolArguments: String
    var template: String
    var message: String
    var itemsExpression: String
    var itemVar: String
    var condition: String
    /// 迭代节点是否并行执行各 item（受全局并发上限约束）
    var parallelIteration: Bool

    init(prompt: String = "", agentID: UUID? = nil, modelConfigID: UUID? = nil,
         toolName: String = "", toolArguments: String = "", template: String = "",
         message: String = "", itemsExpression: String = "", itemVar: String = "item",
         condition: String = "", parallelIteration: Bool = false) {
        self.prompt = prompt; self.agentID = agentID; self.modelConfigID = modelConfigID
        self.toolName = toolName; self.toolArguments = toolArguments; self.template = template
        self.message = message; self.itemsExpression = itemsExpression; self.itemVar = itemVar
        self.condition = condition; self.parallelIteration = parallelIteration
    }

    private enum CodingKeys: String, CodingKey {
        case prompt, agentID, modelConfigID, toolName, toolArguments, template, message, itemsExpression, itemVar, condition, parallelIteration
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        prompt = try c.decodeIfPresent(String.self, forKey: .prompt) ?? ""
        agentID = try c.decodeIfPresent(UUID.self, forKey: .agentID)
        modelConfigID = try c.decodeIfPresent(UUID.self, forKey: .modelConfigID)
        toolName = try c.decodeIfPresent(String.self, forKey: .toolName) ?? ""
        toolArguments = try c.decodeIfPresent(String.self, forKey: .toolArguments) ?? ""
        template = try c.decodeIfPresent(String.self, forKey: .template) ?? ""
        message = try c.decodeIfPresent(String.self, forKey: .message) ?? ""
        itemsExpression = try c.decodeIfPresent(String.self, forKey: .itemsExpression) ?? ""
        itemVar = try c.decodeIfPresent(String.self, forKey: .itemVar) ?? "item"
        condition = try c.decodeIfPresent(String.self, forKey: .condition) ?? ""
        parallelIteration = try c.decodeIfPresent(Bool.self, forKey: .parallelIteration) ?? false
    }
}

/// 工作流触发器
enum WorkflowTriggerMode: String, Codable, CaseIterable, Identifiable {
    case off
    case interval
    case daily
    case watch

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .off: return L("关闭")
        case .interval: return L("每隔 N 分钟")
        case .daily: return L("每天定时")
        case .watch: return L("目录变化时")
        }
    }
}

struct WorkflowTrigger: Codable, Equatable {
    var mode: WorkflowTriggerMode
    var intervalMinutes: Int
    var dailyHour: Int
    var dailyMinute: Int
    var watchPath: String
    /// 目录变化时把「最新文件路径」写入的输入键（空 = 不写）
    var inputKey: String
    /// 自动触发时为开始节点各输入预填的值（键 = 输入 key）
    var inputValues: [String: String]
    /// 目录变化：等文件写入稳定多少秒后再触发（0 = 立即）
    var stableWaitSeconds: Int

    init(mode: WorkflowTriggerMode = .off, intervalMinutes: Int = 60, dailyHour: Int = 9,
         dailyMinute: Int = 0, watchPath: String = "", inputKey: String = "",
         inputValues: [String: String] = [:], stableWaitSeconds: Int = 1) {
        self.mode = mode; self.intervalMinutes = intervalMinutes; self.dailyHour = dailyHour
        self.dailyMinute = dailyMinute; self.watchPath = watchPath; self.inputKey = inputKey
        self.inputValues = inputValues; self.stableWaitSeconds = stableWaitSeconds
    }

    private enum CodingKeys: String, CodingKey {
        case mode, intervalMinutes, dailyHour, dailyMinute, watchPath, inputKey, inputValues, stableWaitSeconds
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = try c.decodeIfPresent(WorkflowTriggerMode.self, forKey: .mode) ?? .off
        intervalMinutes = try c.decodeIfPresent(Int.self, forKey: .intervalMinutes) ?? 60
        dailyHour = try c.decodeIfPresent(Int.self, forKey: .dailyHour) ?? 9
        dailyMinute = try c.decodeIfPresent(Int.self, forKey: .dailyMinute) ?? 0
        watchPath = try c.decodeIfPresent(String.self, forKey: .watchPath) ?? ""
        inputKey = try c.decodeIfPresent(String.self, forKey: .inputKey) ?? ""
        inputValues = try c.decodeIfPresent([String: String].self, forKey: .inputValues) ?? [:]
        stableWaitSeconds = try c.decodeIfPresent(Int.self, forKey: .stableWaitSeconds) ?? 1
    }
}

/// 工作流运行产物：一次运行中生成或保存的文件。
struct WorkflowArtifact: Identifiable, Codable, Equatable, Hashable {
    enum Kind: String, Codable {
        case saved    // save_file 导出
        case created  // write_file 新建
        case edited   // write_file/edit_file 修改
    }

    var id: UUID
    var path: String
    var name: String
    var kind: Kind
    var createdAt: Date

    init(id: UUID = UUID(), url: URL, kind: Kind, createdAt: Date = Date()) {
        self.id = id
        self.path = url.path
        self.name = url.lastPathComponent
        self.kind = kind
        self.createdAt = createdAt
    }

    var url: URL { URL(fileURLWithPath: path) }

    private enum CodingKeys: String, CodingKey { case id, path, name, kind, createdAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        path = try c.decodeIfPresent(String.self, forKey: .path) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? (path as NSString).lastPathComponent
        kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .saved
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }
}
