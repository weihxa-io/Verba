import Foundation
import SQLite3

/// RAG 的 SQLite 持久层（系统 libsqlite3，无第三方依赖）。
/// 逐文件增量读写；向量以 Float32 BLOB 存储。
final class RAGSQLite {
    private var db: OpaquePointer?
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init?(path: String) {
        guard sqlite3_open(path, &db) == SQLITE_OK else { return nil }
        exec("PRAGMA journal_mode=WAL;")
        exec("""
        CREATE TABLE IF NOT EXISTS roots(id TEXT PRIMARY KEY, path TEXT, kind TEXT, addedAt REAL);
        CREATE TABLE IF NOT EXISTS files(source TEXT PRIMARY KEY, rootID TEXT, relativePath TEXT, hash TEXT, chunkCount INTEGER);
        CREATE TABLE IF NOT EXISTS chunks(id TEXT PRIMARY KEY, source TEXT, ord INTEGER, text TEXT, dim INTEGER, vector BLOB);
        CREATE INDEX IF NOT EXISTS idx_chunks_source ON chunks(source);
        CREATE TABLE IF NOT EXISTS file_images(source TEXT, ord INTEGER, ref TEXT);
        CREATE INDEX IF NOT EXISTS idx_file_images_source ON file_images(source);
        CREATE TABLE IF NOT EXISTS notes(source TEXT PRIMARY KEY, title TEXT, content TEXT, created_at REAL);
        """)
    }

    deinit { sqlite3_close(db) }

    // MARK: - 读取

    func hasData() -> Bool {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM chunks;", -1, &stmt, nil) == SQLITE_OK,
              sqlite3_step(stmt) == SQLITE_ROW else { return false }
        return sqlite3_column_int(stmt, 0) > 0
    }

    func load() -> (roots: [RAGRoot], files: [RAGFileMeta], chunks: [RAGChunk]) {
        var roots: [RAGRoot] = []
        var files: [RAGFileMeta] = []
        var chunks: [RAGChunk] = []

        if let stmt = prepare("SELECT id, path, kind, addedAt FROM roots;") {
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let id = UUID(uuidString: text(stmt, 0) ?? ""),
                      let path = text(stmt, 1),
                      let kind = RAGRootKind(rawValue: text(stmt, 2) ?? "") else { continue }
                roots.append(RAGRoot(id: id, path: path, kind: kind,
                                     addedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 3))))
            }
            sqlite3_finalize(stmt)
        }

        if let stmt = prepare("SELECT source, rootID, relativePath, hash, chunkCount FROM files;") {
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let source = text(stmt, 0),
                      let rootID = UUID(uuidString: text(stmt, 1) ?? "") else { continue }
                files.append(RAGFileMeta(source: source,
                                         rootID: rootID,
                                         relativePath: text(stmt, 2) ?? source,
                                         hash: text(stmt, 3) ?? "",
                                         chunkCount: Int(sqlite3_column_int(stmt, 4))))
            }
            sqlite3_finalize(stmt)
        }

        if let stmt = prepare("SELECT id, source, text, dim, vector FROM chunks ORDER BY source, ord;") {
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let id = UUID(uuidString: text(stmt, 0) ?? ""),
                      let source = text(stmt, 1),
                      let chunkText = text(stmt, 2) else { continue }
                let dim = Int(sqlite3_column_int(stmt, 3))
                let vector = Self.floatBlobToArray(sqlite3_column_blob(stmt, 4), dim, sqlite3_column_bytes(stmt, 4))
                chunks.append(RAGChunk(id: id, source: source, text: chunkText, vector: vector))
            }
            sqlite3_finalize(stmt)
        }
        return (roots, files, chunks)
    }

    // MARK: - 写入

    func upsertRoot(_ root: RAGRoot) {
        run("INSERT OR REPLACE INTO roots(id, path, kind, addedAt) VALUES(?,?,?,?);",
            bind: { st in
                self.bindText(st, 1, root.id.uuidString)
                self.bindText(st, 2, root.path)
                self.bindText(st, 3, root.kind.rawValue)
                sqlite3_bind_double(st, 4, root.addedAt.timeIntervalSince1970)
            })
    }

    func deleteRoot(id: UUID) {
        let idString = id.uuidString
        run("DELETE FROM chunks WHERE source IN (SELECT source FROM files WHERE rootID=?);", bind: { self.bindText($0, 1, idString) })
        run("DELETE FROM files WHERE rootID=?;", bind: { self.bindText($0, 1, idString) })
        run("DELETE FROM roots WHERE id=?;", bind: { self.bindText($0, 1, idString) })
    }

    /// 更新一个文件的元信息（不重嵌内容）
    func updateFileMeta(source: String, rootID: UUID, relativePath: String, hash: String, chunkCount: Int) {
        run("INSERT OR REPLACE INTO files(source, rootID, relativePath, hash, chunkCount) VALUES(?,?,?,?,?);",
            bind: { st in
                self.bindText(st, 1, source)
                self.bindText(st, 2, rootID.uuidString)
                self.bindText(st, 3, relativePath)
                self.bindText(st, 4, hash)
                sqlite3_bind_int(st, 5, Int32(chunkCount))
            })
    }

    /// 替换一个文件的全部分块（先删后插，事务）
    func replaceFile(source: String, rootID: UUID, relativePath: String, hash: String, chunks: [(text: String, vector: [Float])]) {
        exec("BEGIN IMMEDIATE;")
        run("DELETE FROM chunks WHERE source=?;", bind: { self.bindText($0, 1, source) })
        run("INSERT OR REPLACE INTO files(source, rootID, relativePath, hash, chunkCount) VALUES(?,?,?,?,?);",
            bind: { st in
                self.bindText(st, 1, source)
                self.bindText(st, 2, rootID.uuidString)
                self.bindText(st, 3, relativePath)
                self.bindText(st, 4, hash)
                sqlite3_bind_int(st, 5, Int32(chunks.count))
            })
        if let stmt = prepare("INSERT INTO chunks(id, source, ord, text, dim, vector) VALUES(?,?,?,?,?,?);") {
            for (index, chunk) in chunks.enumerated() {
                sqlite3_reset(stmt)
                sqlite3_clear_bindings(stmt)
                self.bindText(stmt, 1, UUID().uuidString)
                self.bindText(stmt, 2, source)
                sqlite3_bind_int(stmt, 3, Int32(index))
                self.bindText(stmt, 4, chunk.text)
                sqlite3_bind_int(stmt, 5, Int32(chunk.vector.count))
                Self.bindFloatArray(stmt, 6, chunk.vector)
                sqlite3_step(stmt)
            }
            sqlite3_finalize(stmt)
        }
        exec("COMMIT;")
    }

    func deleteFile(source: String) {
        run("DELETE FROM chunks WHERE source=?;", bind: { self.bindText($0, 1, source) })
        run("DELETE FROM files WHERE source=?;", bind: { self.bindText($0, 1, source) })
    }

    func clearAll() {
        exec("DELETE FROM chunks; DELETE FROM files; DELETE FROM roots; DELETE FROM file_images; DELETE FROM notes;")
    }

    // MARK: - 文件图片引用

    func loadImages() -> [String: [String]] {
        var result: [String: [String]] = [:]
        if let stmt = prepare("SELECT source, ref FROM file_images ORDER BY source, ord;") {
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let source = text(stmt, 0), let ref = text(stmt, 1) else { continue }
                result[source, default: []].append(ref)
            }
            sqlite3_finalize(stmt)
        }
        return result
    }

    func replaceImages(source: String, refs: [String]) {
        exec("BEGIN IMMEDIATE;")
        run("DELETE FROM file_images WHERE source=?;", bind: { self.bindText($0, 1, source) })
        if let stmt = prepare("INSERT INTO file_images(source, ord, ref) VALUES(?,?,?);") {
            for (index, ref) in refs.enumerated() {
                sqlite3_reset(stmt); sqlite3_clear_bindings(stmt)
                self.bindText(stmt, 1, source)
                sqlite3_bind_int(stmt, 2, Int32(index))
                self.bindText(stmt, 3, ref)
                sqlite3_step(stmt)
            }
            sqlite3_finalize(stmt)
        }
        exec("COMMIT;")
    }

    func deleteImages(source: String) {
        run("DELETE FROM file_images WHERE source=?;", bind: { self.bindText($0, 1, source) })
    }

    // MARK: - 虚拟笔记

    func loadNotes() -> [String: (title: String, content: String)] {
        var result: [String: (title: String, content: String)] = [:]
        if let stmt = prepare("SELECT source, title, content FROM notes;") {
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let source = text(stmt, 0) else { continue }
                result[source] = (text(stmt, 1) ?? "", text(stmt, 2) ?? "")
            }
            sqlite3_finalize(stmt)
        }
        return result
    }

    func upsertNote(source: String, title: String, content: String) {
        run("INSERT OR REPLACE INTO notes(source, title, content, created_at) VALUES(?,?,?,?);",
            bind: { st in
                self.bindText(st, 1, source)
                self.bindText(st, 2, title)
                self.bindText(st, 3, content)
                sqlite3_bind_double(st, 4, Date().timeIntervalSince1970)
            })
    }

    func deleteNote(source: String) {
        run("DELETE FROM notes WHERE source=?;", bind: { self.bindText($0, 1, source) })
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

    private func run(_ sql: String, bind: (OpaquePointer?) -> Void) {
        guard let stmt = prepare(sql) else { return }
        bind(stmt)
        sqlite3_step(stmt)
        sqlite3_finalize(stmt)
    }

    private func bindText(_ stmt: OpaquePointer?, _ index: Int32, _ value: String) {
        sqlite3_bind_text(stmt, index, value, -1, transient)
    }

    private func text(_ stmt: OpaquePointer?, _ index: Int32) -> String? {
        guard let cString = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: cString)
    }

    private static func bindFloatArray(_ stmt: OpaquePointer?, _ index: Int32, _ values: [Float]) {
        guard !values.isEmpty else { sqlite3_bind_null(stmt, index); return }
        values.withUnsafeBytes { raw in
            _ = sqlite3_bind_blob(stmt, index, raw.baseAddress, Int32(raw.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
    }

    private static func floatBlobToArray(_ blob: UnsafeRawPointer?, _ dim: Int, _ bytes: Int32) -> [Float] {
        guard let blob, bytes > 0 else { return [] }
        let count = Int(bytes) / MemoryLayout<Float>.size
        let typed = blob.bindMemory(to: Float.self, capacity: count)
        return Array(UnsafeBufferPointer(start: typed, count: count))
    }
}
