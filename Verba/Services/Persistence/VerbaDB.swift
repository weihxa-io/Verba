import Foundation
import SQLite3

/// 应用统一 SQLite 库（系统 libsqlite3，无第三方）。
/// 存：会话（规范化 conversations/messages 两表）、用量（usage 表）、其余冷配置（kv 单表）。
/// 与知识库 `rag.sqlite` 分开。
/// 所有公共方法经串行队列，保证线程安全；调用方无需关心线程。
final class VerbaDB {
    static let shared = VerbaDB()

    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "com.verba.verba.db")
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private init() {
        let url = Self.fileURL()
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        sqlite3_open(url.path, &db)
        exec("PRAGMA journal_mode=WAL;")
        exec("PRAGMA synchronous=NORMAL;")
        exec("PRAGMA busy_timeout=5000;")
        createSchema()
    }

    private func createSchema() {
        exec("""
        CREATE TABLE IF NOT EXISTS kv(store TEXT PRIMARY KEY, data BLOB);

        CREATE TABLE IF NOT EXISTS conversations(
            id TEXT PRIMARY KEY, title TEXT, kind TEXT, model_config_id TEXT,
            created_at REAL, updated_at REAL, summary TEXT, summary_cutoff_message_id TEXT,
            agent_mode INTEGER, agent_id TEXT, workspace_path TEXT, workspace_mode TEXT, knowledge_enabled INTEGER);

        CREATE TABLE IF NOT EXISTS messages(
            id TEXT PRIMARY KEY, conversation_id TEXT, ord INTEGER, role TEXT, content TEXT,
            tool_calls BLOB, tool_call_id TEXT, name TEXT, created_at REAL,
            image_local_path TEXT, image_width INTEGER, image_height INTEGER, status TEXT,
            duration REAL, derived_from_message_id TEXT, derivation TEXT, trace_run_id TEXT,
            tool_detail TEXT, reasoning TEXT, reasoning_tokens INTEGER,
            knowledge_sources BLOB, knowledge_scores BLOB, knowledge_images BLOB, knowledge_source_names BLOB);
        CREATE INDEX IF NOT EXISTS idx_messages_conv ON messages(conversation_id, ord);

        CREATE TABLE IF NOT EXISTS usage(
            id TEXT PRIMARY KEY, day REAL, provider_id TEXT, provider_name TEXT,
            model_config_id TEXT, model_name TEXT, prompt_tokens INTEGER, completion_tokens INTEGER, estimated INTEGER);
            CREATE INDEX IF NOT EXISTS idx_usage_day ON usage(day);

        CREATE TABLE IF NOT EXISTS traces(
            id TEXT PRIMARY KEY, conversation_id TEXT,
            started_at REAL, finished_at REAL, data BLOB);
        CREATE INDEX IF NOT EXISTS idx_traces_conv ON traces(conversation_id, started_at);

        CREATE TABLE IF NOT EXISTS workflow_runs(
            id TEXT PRIMARY KEY, workflow_id TEXT, name TEXT,
            started_at REAL, finished_at REAL, status TEXT,
            input_json TEXT, steps_json TEXT, final_output TEXT, artifacts_json TEXT, graph_json TEXT);
        CREATE INDEX IF NOT EXISTS idx_wfrun_wf ON workflow_runs(workflow_id, started_at);
        """)
        // 旧库补齐新增列
        ensureColumn(table: "messages", column: "knowledge_images", definition: "BLOB")
        ensureColumn(table: "messages", column: "knowledge_source_names", definition: "BLOB")
        ensureColumn(table: "workflow_runs", column: "artifacts_json", definition: "TEXT")
        ensureColumn(table: "workflow_runs", column: "graph_json", definition: "TEXT")
        ensureColumn(table: "conversations", column: "workspace_mode", definition: "TEXT")
    }

    private func ensureColumn(table: String, column: String, definition: String) {
        var exists = false
        if let stmt = prepare("PRAGMA table_info(\(table));") {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let name = text(stmt, 1), name == column { exists = true; break }
            }
            sqlite3_finalize(stmt)
        }
        if !exists {
            exec("ALTER TABLE \(table) ADD COLUMN \(column) \(definition);")
        }
    }

    private static func fileURL() -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let bundleID = Bundle.main.bundleIdentifier ?? "com.verba.verba"
        return base.appendingPathComponent(bundleID, isDirectory: true).appendingPathComponent("verba.sqlite")
    }

    // MARK: - KV（冷配置）

    func data(for store: String) -> Data? {
        queue.sync {
            guard let stmt = prepare("SELECT data FROM kv WHERE store=?;") else { return nil }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, store)
            if sqlite3_step(stmt) == SQLITE_ROW {
                return blob(stmt, 0)
            }
            return nil
        }
    }

    func setData(_ data: Data?, for store: String) {
        queue.sync {
            guard let stmt = prepare("INSERT OR REPLACE INTO kv(store, data) VALUES(?,?);") else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, store)
            bindBlob(stmt, 2, data)
            sqlite3_step(stmt)
        }
    }

    // MARK: - 会话

    /// 全量读取会话（含消息），按 updatedAt 降序
    func loadConversations() -> [Conversation] {
        queue.sync {
            var conversations: [Conversation] = []
            guard let stmt = prepare("SELECT id, title, kind, model_config_id, created_at, updated_at, summary, summary_cutoff_message_id, agent_mode, agent_id, workspace_path, knowledge_enabled, workspace_mode FROM conversations;") else { return [] }
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let id = UUID(uuidString: text(stmt, 0) ?? "") else { continue }
                var c = Conversation(id: id,
                                     title: text(stmt, 1) ?? "新对话",
                                     messages: [],
                                     modelConfigID: UUID(uuidString: text(stmt, 3) ?? "") ?? UUID(),
                                     createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4)),
                                     updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5)),
                                     summary: text(stmt, 6),
                                     summaryCutoffMessageID: text(stmt, 7).flatMap(UUID.init(uuidString:)),
                                     agentMode: sqlite3_column_int(stmt, 8) != 0,
                                     agentID: text(stmt, 9).flatMap(UUID.init(uuidString:)),
                                     workspacePath: text(stmt, 10),
                                     workspaceMode: text(stmt, 12).flatMap(WorkspaceMode.init(rawValue:)),
                                     knowledgeEnabled: sqlite3_column_type(stmt, 11) == SQLITE_NULL ? nil : sqlite3_column_int(stmt, 11) != 0)
                c.messages = loadMessages(conversationID: id)
                conversations.append(c)
            }
            sqlite3_finalize(stmt)
            return conversations.sorted { $0.updatedAt > $1.updatedAt }
        }
    }

    private func loadMessages(conversationID: UUID) -> [Message] {
        var result: [Message] = []
        guard let stmt = prepare("SELECT id, role, content, tool_calls, tool_call_id, name, created_at, image_local_path, image_width, image_height, status, duration, derived_from_message_id, derivation, trace_run_id, tool_detail, reasoning, reasoning_tokens, knowledge_sources, knowledge_scores, knowledge_images, knowledge_source_names FROM messages WHERE conversation_id=? ORDER BY ord;") else { return [] }
        bindText(stmt, 1, conversationID.uuidString)
        let decoder = JSONDecoder()
        while sqlite3_step(stmt) == SQLITE_ROW {
            var m = Message(id: UUID(uuidString: text(stmt, 0) ?? "") ?? UUID(),
                            role: MessageRole(rawValue: text(stmt, 1) ?? "") ?? .assistant,
                            content: text(stmt, 2) ?? "")
            m.toolCalls = blob(stmt, 3).flatMap { try? decoder.decode([ToolCall].self, from: $0) }
            m.toolCallID = text(stmt, 4)
            m.name = text(stmt, 5)
            m.createdAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 6))
            m.imageLocalPath = text(stmt, 7)
            m.imageWidth = sqlite3_column_type(stmt, 8) == SQLITE_NULL ? nil : Int(sqlite3_column_int(stmt, 8))
            m.imageHeight = sqlite3_column_type(stmt, 9) == SQLITE_NULL ? nil : Int(sqlite3_column_int(stmt, 9))
            m.status = text(stmt, 10).flatMap(MessageStatus.init(rawValue:))
            m.duration = sqlite3_column_type(stmt, 11) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, 11)
            m.derivedFromMessageID = text(stmt, 12).flatMap(UUID.init(uuidString:))
            m.derivation = text(stmt, 13).flatMap(DerivationKind.init(rawValue:))
            m.traceRunID = text(stmt, 14).flatMap(UUID.init(uuidString:))
            m.toolDetail = text(stmt, 15)
            m.reasoning = text(stmt, 16)
            m.reasoningTokens = sqlite3_column_type(stmt, 17) == SQLITE_NULL ? nil : Int(sqlite3_column_int(stmt, 17))
            m.knowledgeSources = blob(stmt, 18).flatMap { try? decoder.decode([String].self, from: $0) }
            m.knowledgeScores = blob(stmt, 19).flatMap { try? decoder.decode([Float].self, from: $0) }
            m.knowledgeImages = blob(stmt, 20).flatMap { try? decoder.decode([String].self, from: $0) }
            m.knowledgeSourceNames = blob(stmt, 21).flatMap { try? decoder.decode([String].self, from: $0) }
            result.append(m)
        }
        sqlite3_finalize(stmt)
        return result
    }

    /// 会话标量字段 upsert（不含消息）
    func upsertConversation(_ c: Conversation) {
        queue.sync {
            guard let stmt = prepare("INSERT OR REPLACE INTO conversations(id, title, kind, model_config_id, created_at, updated_at, summary, summary_cutoff_message_id, agent_mode, agent_id, workspace_path, knowledge_enabled, workspace_mode) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?);") else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, c.id.uuidString)
            bindText(stmt, 2, c.title)
            bindText(stmt, 3, "chat")
            bindText(stmt, 4, c.modelConfigID.uuidString)
            sqlite3_bind_double(stmt, 5, c.createdAt.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 6, c.updatedAt.timeIntervalSince1970)
            bindText(stmt, 7, c.summary)
            bindText(stmt, 8, c.summaryCutoffMessageID?.uuidString)
            sqlite3_bind_int(stmt, 9, c.agentMode ? 1 : 0)
            bindText(stmt, 10, c.agentID?.uuidString)
            bindText(stmt, 11, c.workspacePath)
            if let k = c.knowledgeEnabled { sqlite3_bind_int(stmt, 12, k ? 1 : 0) } else { sqlite3_bind_null(stmt, 12) }
            bindText(stmt, 13, c.workspaceMode?.rawValue)
            sqlite3_step(stmt)
        }
    }

    func deleteConversation(id: UUID) {
        queue.sync {
            var stmt = prepare("DELETE FROM messages WHERE conversation_id=?;")
            bindText(stmt, 1, id.uuidString); sqlite3_step(stmt); sqlite3_finalize(stmt)
            stmt = prepare("DELETE FROM traces WHERE conversation_id=?;")
            bindText(stmt, 1, id.uuidString); sqlite3_step(stmt); sqlite3_finalize(stmt)
            stmt = prepare("DELETE FROM conversations WHERE id=?;")
            bindText(stmt, 1, id.uuidString); sqlite3_step(stmt); sqlite3_finalize(stmt)
        }
    }

    func deleteAllConversations() {
        queue.sync { exec("DELETE FROM messages; DELETE FROM traces; DELETE FROM conversations;") }
    }

    // MARK: - 运行轨迹

    func saveTrace(id: UUID, conversationID: UUID, startedAt: Date, finishedAt: Date?, data: Data) {
        queue.sync {
            guard let stmt = prepare("INSERT OR REPLACE INTO traces(id, conversation_id, started_at, finished_at, data) VALUES(?,?,?,?,?);") else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, id.uuidString)
            bindText(stmt, 2, conversationID.uuidString)
            sqlite3_bind_double(stmt, 3, startedAt.timeIntervalSince1970)
            if let finishedAt { sqlite3_bind_double(stmt, 4, finishedAt.timeIntervalSince1970) } else { sqlite3_bind_null(stmt, 4) }
            bindBlob(stmt, 5, data)
            sqlite3_step(stmt)
        }
    }

    func traceData(id: UUID) -> Data? {
        queue.sync {
            guard let stmt = prepare("SELECT data FROM traces WHERE id=?;") else { return nil }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, id.uuidString)
            return sqlite3_step(stmt) == SQLITE_ROW ? blob(stmt, 0) : nil
        }
    }

    /// 每个会话仅保留最近 keep 条轨迹
    func pruneTraces(conversationID: UUID, keep: Int) {
        queue.sync {
            guard let stmt = prepare("""
            DELETE FROM traces WHERE conversation_id=?1
              AND id NOT IN (SELECT id FROM traces WHERE conversation_id=?1
                             ORDER BY started_at DESC, rowid DESC LIMIT ?2);
            """) else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, conversationID.uuidString)
            sqlite3_bind_int(stmt, 2, Int32(keep))
            sqlite3_step(stmt)
        }
    }

    // MARK: - 工作流运行历史

    func saveWorkflowRun(id: UUID, workflowID: UUID, name: String,
                         startedAt: Date, finishedAt: Date, status: String,
                         inputJSON: String, stepsJSON: String, finalOutput: String,
                         artifactsJSON: String, graphJSON: String) {
        queue.sync {
            guard let stmt = prepare("INSERT OR REPLACE INTO workflow_runs(id, workflow_id, name, started_at, finished_at, status, input_json, steps_json, final_output, artifacts_json, graph_json) VALUES(?,?,?,?,?,?,?,?,?,?,?);") else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, id.uuidString)
            bindText(stmt, 2, workflowID.uuidString)
            bindText(stmt, 3, name)
            sqlite3_bind_double(stmt, 4, startedAt.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 5, finishedAt.timeIntervalSince1970)
            bindText(stmt, 6, status)
            bindText(stmt, 7, inputJSON)
            bindText(stmt, 8, stepsJSON)
            bindText(stmt, 9, finalOutput)
            bindText(stmt, 10, artifactsJSON)
            bindText(stmt, 11, graphJSON)
            sqlite3_step(stmt)
        }
    }

    func loadWorkflowRuns(limit: Int) -> [(id: UUID, workflowID: UUID, name: String, startedAt: Date, finishedAt: Date, status: String, inputJSON: String, stepsJSON: String, finalOutput: String, artifactsJSON: String, graphJSON: String)] {
        queue.sync {
            var out: [(UUID, UUID, String, Date, Date, String, String, String, String, String, String)] = []
            guard let stmt = prepare("SELECT id, workflow_id, name, started_at, finished_at, status, input_json, steps_json, final_output, artifacts_json, graph_json FROM workflow_runs ORDER BY started_at DESC LIMIT ?;") else { return [] }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int(stmt, 1, Int32(max(1, limit)))
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let id = UUID(uuidString: text(stmt, 0) ?? ""),
                      let wfid = UUID(uuidString: text(stmt, 1) ?? "") else { continue }
                out.append((id, wfid, text(stmt, 2) ?? "",
                            Date(timeIntervalSince1970: sqlite3_column_double(stmt, 3)),
                            Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4)),
                            text(stmt, 5) ?? "", text(stmt, 6) ?? "", text(stmt, 7) ?? "", text(stmt, 8) ?? "", text(stmt, 9) ?? "", text(stmt, 10) ?? ""))
            }
            return out
        }
    }

    func deleteWorkflowRun(id: UUID) {
        queue.sync {
            guard let stmt = prepare("DELETE FROM workflow_runs WHERE id=?;") else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, id.uuidString)
            sqlite3_step(stmt)
        }
    }

    func clearWorkflowRuns() {
        queue.sync { exec("DELETE FROM workflow_runs;") }
    }

    func upsertMessage(_ m: Message, conversationID: UUID, ord: Int) {
        queue.sync {
            guard let stmt = prepare("INSERT OR REPLACE INTO messages(id, conversation_id, ord, role, content, tool_calls, tool_call_id, name, created_at, image_local_path, image_width, image_height, status, duration, derived_from_message_id, derivation, trace_run_id, tool_detail, reasoning, reasoning_tokens, knowledge_sources, knowledge_scores, knowledge_images, knowledge_source_names) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?);") else { return }
            defer { sqlite3_finalize(stmt) }
            let encoder = JSONEncoder()
            bindText(stmt, 1, m.id.uuidString)
            bindText(stmt, 2, conversationID.uuidString)
            sqlite3_bind_int(stmt, 3, Int32(ord))
            bindText(stmt, 4, m.role.rawValue)
            bindText(stmt, 5, m.content)
            bindBlob(stmt, 6, m.toolCalls.flatMap { try? encoder.encode($0) })
            bindText(stmt, 7, m.toolCallID)
            bindText(stmt, 8, m.name)
            sqlite3_bind_double(stmt, 9, m.createdAt.timeIntervalSince1970)
            bindText(stmt, 10, m.imageLocalPath)
            if let w = m.imageWidth { sqlite3_bind_int(stmt, 11, Int32(w)) } else { sqlite3_bind_null(stmt, 11) }
            if let h = m.imageHeight { sqlite3_bind_int(stmt, 12, Int32(h)) } else { sqlite3_bind_null(stmt, 12) }
            bindText(stmt, 13, m.status?.rawValue)
            if let d = m.duration { sqlite3_bind_double(stmt, 14, d) } else { sqlite3_bind_null(stmt, 14) }
            bindText(stmt, 15, m.derivedFromMessageID?.uuidString)
            bindText(stmt, 16, m.derivation?.rawValue)
            bindText(stmt, 17, m.traceRunID?.uuidString)
            bindText(stmt, 18, m.toolDetail)
            bindText(stmt, 19, m.reasoning)
            if let rt = m.reasoningTokens { sqlite3_bind_int(stmt, 20, Int32(rt)) } else { sqlite3_bind_null(stmt, 20) }
            bindBlob(stmt, 21, m.knowledgeSources.flatMap { try? encoder.encode($0) })
            bindBlob(stmt, 22, m.knowledgeScores.flatMap { try? encoder.encode($0) })
            bindBlob(stmt, 23, m.knowledgeImages.flatMap { try? encoder.encode($0) })
            bindBlob(stmt, 24, m.knowledgeSourceNames.flatMap { try? encoder.encode($0) })
            sqlite3_step(stmt)
        }
    }

    func messageCount(conversationID: UUID) -> Int {
        queue.sync {
            guard let stmt = prepare("SELECT COUNT(*) FROM messages WHERE conversation_id=?;") else { return 0 }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, conversationID.uuidString)
            return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int(stmt, 0)) : 0
        }
    }

    /// 仅更新消息内容与状态（流式高频写入）
    func updateMessageContent(id: UUID, content: String, status: MessageStatus?) {
        queue.sync {
            guard let stmt = prepare("UPDATE messages SET content=?, status=? WHERE id=?;") else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, content)
            bindText(stmt, 2, status?.rawValue)
            bindText(stmt, 3, id.uuidString)
            sqlite3_step(stmt)
        }
    }

    func deleteMessage(id: UUID) {
        queue.sync {
            guard let stmt = prepare("DELETE FROM messages WHERE id=?;") else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, id.uuidString)
            sqlite3_step(stmt)
        }
    }

    func hasConversations() -> Bool {
        queue.sync {
            guard let stmt = prepare("SELECT COUNT(*) FROM conversations;") else { return false }
            defer { sqlite3_finalize(stmt) }
            return sqlite3_step(stmt) == SQLITE_ROW && sqlite3_column_int(stmt, 0) > 0
        }
    }

    // MARK: - 用量

    func loadUsage() -> [UsageRecord] {
        queue.sync {
            var result: [UsageRecord] = []
            guard let stmt = prepare("SELECT id, day, provider_id, provider_name, model_config_id, model_name, prompt_tokens, completion_tokens, estimated FROM usage;") else { return [] }
            while sqlite3_step(stmt) == SQLITE_ROW {
                result.append(UsageRecord(id: UUID(uuidString: text(stmt, 0) ?? "") ?? UUID(),
                                          day: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 1)),
                                          providerID: UUID(uuidString: text(stmt, 2) ?? "") ?? UUID(),
                                          providerName: text(stmt, 3) ?? "",
                                          modelConfigID: UUID(uuidString: text(stmt, 4) ?? "") ?? UUID(),
                                          modelName: text(stmt, 5) ?? "",
                                          promptTokens: Int(sqlite3_column_int(stmt, 6)),
                                          completionTokens: Int(sqlite3_column_int(stmt, 7)),
                                          estimated: sqlite3_column_int(stmt, 8) != 0))
            }
            sqlite3_finalize(stmt)
            return result
        }
    }

    func upsertUsage(_ r: UsageRecord) {
        queue.sync {
            guard let stmt = prepare("INSERT OR REPLACE INTO usage(id, day, provider_id, provider_name, model_config_id, model_name, prompt_tokens, completion_tokens, estimated) VALUES(?,?,?,?,?,?,?,?,?);") else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, r.id.uuidString)
            sqlite3_bind_double(stmt, 2, r.day.timeIntervalSince1970)
            bindText(stmt, 3, r.providerID.uuidString)
            bindText(stmt, 4, r.providerName)
            bindText(stmt, 5, r.modelConfigID.uuidString)
            bindText(stmt, 6, r.modelName)
            sqlite3_bind_int(stmt, 7, Int32(r.promptTokens))
            sqlite3_bind_int(stmt, 8, Int32(r.completionTokens))
            sqlite3_bind_int(stmt, 9, r.estimated ? 1 : 0)
            sqlite3_step(stmt)
        }
    }

    func hasUsage() -> Bool {
        queue.sync {
            guard let stmt = prepare("SELECT COUNT(*) FROM usage;") else { return false }
            defer { sqlite3_finalize(stmt) }
            return sqlite3_step(stmt) == SQLITE_ROW && sqlite3_column_int(stmt, 0) > 0
        }
    }

    // MARK: - 低层封装

    private func exec(_ sql: String) {
        sqlite3_exec(db, sql, nil, nil, nil)
    }

    private func prepare(_ sql: String) -> OpaquePointer? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        return stmt
    }

    private func bindText(_ stmt: OpaquePointer?, _ index: Int32, _ value: String?) {
        if let value { sqlite3_bind_text(stmt, index, value, -1, transient) }
        else { sqlite3_bind_null(stmt, index) }
    }

    private func bindBlob(_ stmt: OpaquePointer?, _ index: Int32, _ data: Data?) {
        guard let data, !data.isEmpty else { sqlite3_bind_null(stmt, index); return }
        data.withUnsafeBytes { raw in
            _ = sqlite3_bind_blob(stmt, index, raw.baseAddress, Int32(raw.count), transient)
        }
    }

    private func text(_ stmt: OpaquePointer?, _ index: Int32) -> String? {
        guard let cString = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: cString)
    }

    private func blob(_ stmt: OpaquePointer?, _ index: Int32) -> Data? {
        guard let pointer = sqlite3_column_blob(stmt, index) else { return nil }
        let count = Int(sqlite3_column_bytes(stmt, index))
        guard count > 0 else { return nil }
        return Data(bytes: pointer, count: count)
    }
}
