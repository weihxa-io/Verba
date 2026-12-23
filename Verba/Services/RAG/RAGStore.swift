import Foundation
import CryptoKit
import Accelerate
import AppKit

/// 一条本地知识库分块（含向量）
struct RAGChunk: Codable {
    let id: UUID
    /// 所属文件的绝对路径
    let source: String
    let text: String
    let vector: [Float]
}

/// 旧版 JSON 持久化结构（仅用于迁移）
private struct RAGJSONDatabase: Codable {
    var roots: [RAGRoot]
    var files: [RAGFileMeta]
    var chunks: [RAGChunk]
}

/// 本地 RAG：导入文本 → 分块 → 用配置的向量模型嵌入 → 检索注入。
/// 支持单文件 / 目录（递归）/ Obsidian 仓库导入，目录可刷新。
/// 存储：SQLite（系统 libsqlite3，逐文件增量）；检索：连续缓冲 + vDSP（后台线程）。
@MainActor
final class RAGStore: ObservableObject {
    static let shared = RAGStore()

    @Published var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey) }
    }
    @Published var embeddingModelID: UUID? {
        didSet {
            if let id = embeddingModelID { UserDefaults.standard.set(id.uuidString, forKey: Self.modelKey) }
            else { UserDefaults.standard.removeObject(forKey: Self.modelKey) }
        }
    }
    @Published private(set) var roots: [RAGRoot] = []
    @Published private(set) var files: [RAGFileMeta] = []
    @Published private(set) var chunks: [RAGChunk] = []
    /// 最近一次检索命中的文件（供工具路径回写到消息）
    private(set) var lastHits: [RAGHit] = []
    /// source → 图片引用（本地绝对路径或远程 URL）
    private var imagesBySource: [String: [String]] = [:]
    /// source → 笔记原文（仅虚拟笔记）
    private var notesBySource: [String: (title: String, content: String)] = [:]
    /// 是否对本地图片做 OCR（导入时；图片文字可被检索）
    @Published var ocrImages: Bool {
        didSet { UserDefaults.standard.set(ocrImages, forKey: Self.ocrKey) }
    }
    /// 自动检索的相似度阈值（0–1）；越高越严格
    @Published var minScore: Double {
        didSet { UserDefaults.standard.set(minScore, forKey: Self.minScoreKey) }
    }
    @Published private(set) var isIndexing = false
    @Published var statusMessage: String?

    private static let enabledKey = "rag.enabled"
    private static let modelKey = "rag.embeddingModelID"
    private static let ocrKey = "rag.ocrImages"
    private static let minScoreKey = "rag.minScore"

    private var db: RAGSQLite?

    // 连续向量缓冲（检索用）
    private var flat: [Float] = []
    private var flatChunks: [RAGChunk] = []
    private var flatDim = 0
    private var flatDirty = true

    private init() {
        isEnabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? false
        ocrImages = UserDefaults.standard.object(forKey: Self.ocrKey) as? Bool ?? true
        minScore = UserDefaults.standard.object(forKey: Self.minScoreKey) as? Double ?? 0.5
        if let raw = UserDefaults.standard.string(forKey: Self.modelKey) { embeddingModelID = UUID(uuidString: raw) }
        db = RAGSQLite(path: Self.sqliteURL().path)
        load()
    }

    // MARK: - 配置

    var embeddingModels: [ModelConfig] {
        ModelsStore.shared.models.filter { $0.kind == .embedding }
    }

    var isAvailable: Bool { isEnabled && embeddingContext != nil && !chunks.isEmpty }

    private var embeddingContext: (baseURL: String, apiKey: String, model: String,
                                   providerID: UUID, modelConfigID: UUID,
                                   providerName: String, modelName: String)? {
        guard let id = embeddingModelID,
              let model = ModelsStore.shared.model(for: id),
              let provider = ModelsStore.shared.provider(for: model.providerID) else { return nil }
        let key = ModelsStore.shared.getKey(for: provider) ?? ""
        guard !key.isEmpty else { return nil }
        return (ModelsStore.embeddingsEndpoint(for: provider), key, model.modelID,
                provider.id, model.id, provider.name, model.displayName)
    }

    /// 记录嵌入调用用量（服务端返回 usage 才记；缺失则忽略）
    private func recordEmbeddingUsage(_ result: EmbeddingService.EmbeddingResult,
                                      ctx: (baseURL: String, apiKey: String, model: String,
                                            providerID: UUID, modelConfigID: UUID,
                                            providerName: String, modelName: String)) {
        guard let tokens = result.promptTokens, tokens > 0 else { return }
        UsageStore.shared.record(providerID: ctx.providerID,
                                 providerName: ctx.providerName,
                                 modelConfigID: ctx.modelConfigID,
                                 modelName: ctx.modelName,
                                 promptTokens: tokens,
                                 completionTokens: 0,
                                 estimated: false)
    }

    // MARK: - 树形展示数据

    func files(inRoot id: UUID) -> [RAGFileMeta] {
        files.filter { $0.rootID == id }.sorted { $0.relativePath.localizedCompare($1.relativePath) == .orderedAscending }
    }

    var totalChunkCount: Int { chunks.count }

    // MARK: - 导入

    func addFiles(_ urls: [URL]) {
        guard embeddingContext != nil else { requireModel(); return }
        guard !isIndexing else { return }
        isIndexing = true
        statusMessage = nil
        Task {
            var added = 0
            for url in urls {
                let path = url.standardizedFileURL.path
                if let existing = roots.first(where: { $0.kind == .file && $0.path == path }) {
                    removeRoot(existing.id)
                }
                let root = RAGRoot(id: UUID(), path: path, kind: .file, addedAt: Date())
                roots.append(root)
                db?.upsertRoot(root)
                let index = Self.imageIndex(in: url.deletingLastPathComponent(), recursive: false)
                if await indexFile(url, root: root, relativePath: url.lastPathComponent, imageIndex: index) { added += 1 }
            }
            cleanupOrphanFileRoots()
            isIndexing = false
            statusMessage = String(format: L("已导入 %d 个文件，共 %d 段。"), added, chunks.count)
        }
    }

    func addFolder(_ url: URL, kind: RAGRootKind) {
        guard embeddingContext != nil else { requireModel(); return }
        guard !isIndexing else { return }
        let rootPath = url.standardizedFileURL.path
        if let existing = roots.first(where: { $0.path == rootPath }) { removeRoot(existing.id) }
        let root = RAGRoot(id: UUID(), path: rootPath, kind: kind, addedAt: Date())
        roots.append(root)
        db?.upsertRoot(root)
        isIndexing = true
        statusMessage = nil
        Task {
            let entries = Self.enumerate(rootPath: rootPath, kind: kind)
            let index = Self.imageIndex(in: url, recursive: true)
            var added = 0
            for (fileURL, rel) in entries {
                if await indexFile(fileURL, root: root, relativePath: rel, imageIndex: index) { added += 1 }
            }
            isIndexing = false
            statusMessage = String(format: L("已导入 %d 个文件，共 %d 段。"), added, chunks.count)
        }
    }

    // MARK: - 刷新

    func refresh(rootID: UUID) {
        guard embeddingContext != nil else { requireModel(); return }
        guard !isIndexing else { return }
        guard let root = roots.first(where: { $0.id == rootID }) else { return }
        isIndexing = true
        statusMessage = nil
        Task {
            await refreshRoot(root)
            isIndexing = false
            statusMessage = L("刷新完成。")
        }
    }

    func refreshAll() {
        guard embeddingContext != nil else { requireModel(); return }
        guard !isIndexing else { return }
        isIndexing = true
        statusMessage = nil
        Task {
            for root in roots { await refreshRoot(root) }
            isIndexing = false
            statusMessage = L("已刷新全部来源。")
        }
    }

    @discardableResult
    private func refreshRoot(_ root: RAGRoot) async -> Int {
        if root.kind == .note { return 0 } // 虚拟笔记无磁盘来源
        var changed = 0
        if root.kind == .file {
            let url = URL(fileURLWithPath: root.path)
            let rel = files.first(where: { $0.rootID == root.id })?.relativePath ?? url.lastPathComponent
            let index = await Task.detached { Self.imageIndex(in: url.deletingLastPathComponent(), recursive: false) }.value
            if await indexFile(url, root: root, relativePath: rel, imageIndex: index) { changed += 1 }
            return changed
        }
        let rootURL = URL(fileURLWithPath: root.path)
        let kind = root.kind
        let entries = await Task.detached { Self.enumerate(rootPath: root.path, kind: kind) }.value
        let index = await Task.detached { Self.imageIndex(in: rootURL, recursive: true) }.value
        let currentSources = Set(entries.map { $0.0.standardizedFileURL.path })
        for meta in files.filter({ $0.rootID == root.id && !currentSources.contains($0.source) }) {
            removeFileChunks(meta.source)
            db?.deleteFile(source: meta.source)
            imagesBySource[meta.source] = nil
            db?.deleteImages(source: meta.source)
            changed += 1
        }
        for (fileURL, rel) in entries {
            if await indexFile(fileURL, root: root, relativePath: rel, imageIndex: index) { changed += 1 }
        }
        return changed
    }

    /// 启动时自动扫描（后台执行；仅在总开关开、配好向量模型、且有磁盘来源时）
    func autoScanIfNeeded() {
        guard isEnabled, embeddingContext != nil, !isIndexing else { return }
        guard roots.contains(where: { $0.kind == .folder || $0.kind == .obsidian || $0.kind == .file }) else { return }
        isIndexing = true
        statusMessage = nil
        Task {
            var changed = 0
            for root in roots { changed += await refreshRoot(root) }
            isIndexing = false
            statusMessage = L("自动扫描完成。")
            if changed > 0 {
                ToolNotice.shared.show(message: String(format: L("知识库自动扫描完成：更新 %d 个文件"), changed))
            }
        }
    }

    // MARK: - 删除

    func removeRoot(_ id: UUID, saveNow: Bool = true) {
        let sources = files.filter { $0.rootID == id }.map(\.source)
        for source in sources {
            removeFileChunks(source)
            imagesBySource[source] = nil
            notesBySource[source] = nil
            db?.deleteImages(source: source)
            db?.deleteNote(source: source)
        }
        files.removeAll { $0.rootID == id }
        roots.removeAll { $0.id == id }
        db?.deleteRoot(id: id)
    }

    func removeFile(source: String) {
        let rootID = files.first { $0.source == source }?.rootID
        removeFileChunks(source)
        files.removeAll { $0.source == source }
        imagesBySource[source] = nil
        notesBySource[source] = nil
        db?.deleteFile(source: source)
        db?.deleteImages(source: source)
        db?.deleteNote(source: source)
        if let rootID, roots.first(where: { $0.id == rootID })?.kind == .file {
            removeRoot(rootID)
        }
    }

    func clear() {
        roots.removeAll(); files.removeAll(); chunks.removeAll()
        imagesBySource.removeAll(); notesBySource.removeAll()
        flatDirty = true
        db?.clearAll()
        statusMessage = L("已清空知识库。")
    }

    private func removeFileChunks(_ source: String) {
        chunks.removeAll { $0.source == source }
        flatDirty = true
    }

    // MARK: - 检索

    struct RetrieveResult {
        let context: String?
        let hits: [RAGHit]
    }

    struct RAGHit {
        let path: String        // 文件绝对路径或 note://
        let name: String
        let score: Float
        let images: [String]    // 命中文件中的图片（本地路径或 URL）
        let isNote: Bool
    }

    func resetLastHits() { lastHits = [] }

    /// 工具/显式查询用：best-effort（不过滤阈值）
    func context(for query: String, topK: Int = 4) async -> String? {
        await retrieve(for: query, topK: topK, threshold: 0).context
    }

    /// - Parameter threshold: nil = 使用配置的 minScore（自动检索）；传入值则覆盖
    func retrieve(for query: String, topK: Int = 4, threshold: Float? = nil) async -> RetrieveResult {
        guard isAvailable, let context = embeddingContext else { return RetrieveResult(context: nil, hits: []) }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return RetrieveResult(context: nil, hits: []) }
        let minT = threshold ?? Float(minScore)
        do {
            let result = try await EmbeddingService.embed([trimmed], baseURL: context.baseURL, apiKey: context.apiKey, model: context.model)
            recordEmbeddingUsage(result, ctx: context)
            guard let queryVector = result.vectors.first, !queryVector.isEmpty else { return RetrieveResult(context: nil, hits: []) }
            let hits = await search(queryVector: queryVector, topK: topK, threshold: minT)
            guard !hits.isEmpty else { return RetrieveResult(context: nil, hits: []) }

            var lines = [toolText("参考资料（来自本地知识库，按相关度）：",
                                  "Reference material (from the local knowledge base, by relevance):")]
            lines.append(toolText("（如需完整内容，可用 read_file 读取下面带路径的文件；否则依据以下片段作答。）",
                                  "(If you need the full content, use read_file on the paths shown; otherwise answer from the excerpts below.)"))
            for (index, hit) in hits.enumerated() {
                let source = hit.chunk.source
                if source.hasPrefix("note://") {
                    lines.append("[\(index + 1)] \(displayName(for: source))\n\(hit.chunk.text)")
                } else {
                    lines.append("[\(index + 1)] \(displayName(for: source)) — \(source)\n\(hit.chunk.text)")
                }
            }
            var bestByFile: [String: Float] = [:]
            for hit in hits {
                bestByFile[hit.chunk.source] = max(bestByFile[hit.chunk.source] ?? 0, hit.score)
            }
            let fileHits: [RAGHit] = bestByFile
                .map { source, score -> RAGHit in
                    let isNote = source.hasPrefix("note://")
                    let meta = files.first { $0.source == source }
                    let name = isNote ? (notesBySource[source]?.title ?? meta?.relativePath ?? L("笔记"))
                                      : URL(fileURLWithPath: source).lastPathComponent
                    return RAGHit(path: source, name: name, score: score,
                                  images: imagesBySource[source] ?? [], isNote: isNote)
                }
                .sorted { $0.score > $1.score }
            VerbaLog.search.notice("RAG 检索命中 \(hits.count, privacy: .public) 段 / \(fileHits.count, privacy: .public) 文件")
            lastHits = fileHits
            return RetrieveResult(context: lines.joined(separator: "\n\n"), hits: fileHits)
        } catch {
            VerbaLog.search.error("RAG 检索失败：\(error.localizedDescription, privacy: .public)")
            return RetrieveResult(context: nil, hits: [])
        }
    }

    // MARK: - 来源显示 / 虚拟笔记

    /// 来源的显示名（文件为文件名，笔记为标题）
    func displayName(for source: String) -> String {
        if source.hasPrefix("note://") { return notesBySource[source]?.title ?? L("笔记") }
        return URL(fileURLWithPath: source).lastPathComponent
    }

    func isNoteSource(_ source: String) -> Bool { source.hasPrefix("note://") }

    /// 笔记原文（用于「另存为文件」）
    func noteContent(for source: String) -> String? { notesBySource[source]?.content }

    /// 保存一篇虚拟笔记（会话整理）：分块嵌入并存入知识库
    func saveNote(title: String, content: String) async -> Bool {
        guard embeddingContext != nil else { requireModel(); return false }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard let ctx = embeddingContext else { return false }
        let noteTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? L("未命名笔记") : title.trimmingCharacters(in: .whitespacesAndNewlines)

        // 确保存在「会话整理」笔记来源
        let root: RAGRoot
        if let existing = roots.first(where: { $0.kind == .note }) {
            root = existing
        } else {
            root = RAGRoot(id: UUID(), path: "note://notes", kind: .note, addedAt: Date())
            roots.append(root)
            db?.upsertRoot(root)
        }

        // 同名笔记覆盖：复用 source
        let source: String
        if let existing = notesBySource.first(where: { $0.value.title == noteTitle })?.key {
            source = existing
        } else {
            source = "note://\(UUID().uuidString)"
        }

        let pieces = Self.chunkMarkdown(trimmed)
        guard !pieces.isEmpty else { return false }
        do {
            let result = try await EmbeddingService.embed(pieces, baseURL: ctx.baseURL, apiKey: ctx.apiKey, model: ctx.model)
            recordEmbeddingUsage(result, ctx: ctx)
            let vectors = result.vectors
            removeFileChunks(source)
            files.removeAll { $0.source == source }
            var stored: [(text: String, vector: [Float])] = []
            for (index, piece) in pieces.enumerated() {
                let vector = index < vectors.count ? vectors[index] : []
                chunks.append(RAGChunk(id: UUID(), source: source, text: piece, vector: vector))
                stored.append((text: piece, vector: vector))
            }
            files.append(RAGFileMeta(source: source, rootID: root.id, relativePath: noteTitle, hash: Self.hash(trimmed), chunkCount: pieces.count))
            notesBySource[source] = (title: noteTitle, content: trimmed)
            flatDirty = true
            db?.replaceFile(source: source, rootID: root.id, relativePath: noteTitle, hash: Self.hash(trimmed), chunks: stored)
            db?.upsertNote(source: source, title: noteTitle, content: trimmed)
            return true
        } catch {
            statusMessage = String(format: L("保存笔记失败：%@"), (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            return false
        }
    }

    // MARK: - 图片解析

    nonisolated static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "bmp", "tiff", "tif"]

    /// 索引管线版本：分块/图片/OCR 等处理逻辑变化时 +1，触发一次性重索引
    nonisolated static let pipelineVersion = "3"

    nonisolated static func isLocalImage(_ ref: String) -> Bool {
        guard !ref.lowercased().hasPrefix("http://"), !ref.lowercased().hasPrefix("https://") else { return false }
        return imageExtensions.contains(URL(fileURLWithPath: ref).pathExtension.lowercased())
    }

    /// 建立目录内图片索引：文件名（小写）→ 绝对路径
    nonisolated static func imageIndex(in directory: URL, recursive: Bool) -> [String: String] {
        let fm = FileManager.default
        var result: [String: String] = [:]
        if recursive {
            guard let en = fm.enumerator(at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return [:] }
            for case let url as URL in en {
                if imageExtensions.contains(url.pathExtension.lowercased()) {
                    result[url.lastPathComponent.lowercased()] = url.path
                }
            }
        } else {
            for url in (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [] {
                if imageExtensions.contains(url.pathExtension.lowercased()) {
                    result[url.lastPathComponent.lowercased()] = url.path
                }
            }
        }
        return result
    }

    /// 解析 Markdown 中的图片引用 → 本地绝对路径或远程 URL
    nonisolated static func imageRefs(in md: String, mdURL: URL, imageIndex: [String: String]) -> [String] {
        var refs: [String] = []
        var seen = Set<String>()
        func add(_ ref: String) { if seen.insert(ref).inserted { refs.append(ref) } }

        let ns = md as NSString
        let patterns = [
            "!\\[\\[[^\\]]+\\]\\]",            // ![[name|size]]
            "!\\[[^\\]]*\\]\\(([^)]+)\\)",     // ![alt](path)
            "<img[^>]*src=\"([^\"]+)\""        // <img src="...">
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            for match in regex.matches(in: md, range: NSRange(location: 0, length: ns.length)) {
                let full = ns.substring(with: match.range)
                let inner: String
                if match.numberOfRanges > 1, match.range(at: 1).location != NSNotFound {
                    inner = ns.substring(with: match.range(at: 1))
                } else {
                    inner = full.replacingOccurrences(of: "![[", with: "").replacingOccurrences(of: "]]", with: "")
                        .components(separatedBy: "|").first ?? ""
                }
                let candidate = inner.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !candidate.isEmpty else { continue }
                if candidate.lowercased().hasPrefix("http://") || candidate.lowercased().hasPrefix("https://") {
                    add(candidate)
                } else if candidate.hasPrefix("/") {
                    if FileManager.default.fileExists(atPath: candidate) { add(candidate) }
                } else {
                    // 先按文件名在索引中查找（Obsidian 附件）
                    if let hit = imageIndex[(candidate as NSString).lastPathComponent.lowercased()] {
                        add(hit)
                    } else {
                        let resolved = mdURL.deletingLastPathComponent().appendingPathComponent(candidate)
                        if FileManager.default.fileExists(atPath: resolved.path) { add(resolved.standardizedFileURL.path) }
                    }
                }
            }
        }
        return refs
    }

    // MARK: - 检索核心（连续缓冲 + vDSP + 后台）

    private func rebuildBufferIfNeeded() {
        guard flatDirty else { return }
        var f: [Float] = []
        var refs: [RAGChunk] = []
        var dim = 0
        for chunk in chunks where !chunk.vector.isEmpty {
            if dim == 0 { dim = chunk.vector.count }
            guard chunk.vector.count == dim else { continue }
            refs.append(chunk)
            f.append(contentsOf: Self.normalized(chunk.vector))
        }
        flat = f; flatChunks = refs; flatDim = dim; flatDirty = false
    }

    private func search(queryVector: [Float], topK: Int, threshold: Float) async -> [(chunk: RAGChunk, score: Float)] {
        rebuildBufferIfNeeded()
        let dim = flatDim
        guard dim > 0, queryVector.count == dim else { return [] }
        let q = Self.normalized(queryVector)
        let flat = self.flat
        let refs = self.flatChunks
        let limit = topK
        let minScoreLocal = threshold

        let ranked: [(Int, Float)] = await Task.detached(priority: .userInitiated) {
            let count = refs.count
            var scores = [Float](repeating: 0, count: count)
            q.withUnsafeBufferPointer { qp in
                flat.withUnsafeBufferPointer { fp in
                    guard let qBase = qp.baseAddress, let fBase = fp.baseAddress else { return }
                    for i in 0..<count {
                        var dot: Float = 0
                        vDSP_dotpr(qBase, 1, fBase + i * dim, 1, &dot, vDSP_Length(dim))
                        scores[i] = dot
                    }
                }
            }
            return scores.enumerated()
                .filter { $0.element > minScoreLocal }
                .sorted { $0.element > $1.element }
                .prefix(limit)
                .map { ($0.offset, $0.element) }
        }.value
        return ranked.map { (chunk: refs[$0.0], score: $0.1) }
    }

    // MARK: - 单文件索引

    /// 索引（或更新）一个文件；内容未变则跳过。返回是否新嵌入了内容。
    /// - Parameter imageIndex: 文件名（小写）→ 绝对路径，用于解析 Markdown 图片引用。
    private func indexFile(_ url: URL, root: RAGRoot, relativePath: String, imageIndex: [String: String]) async -> Bool {
        let source = url.standardizedFileURL.path
        let isMarkdown = url.pathExtension.lowercased() == "md"
        // 读取 + 哈希放到后台，避免大文件阻塞主线程。
        // 哈希包含「管线版本」：内容未变且管线未变 → 才跳过；管线升级时只需 bump 版本即一次性重索引。
        guard let loaded = await Task.detached(priority: .userInitiated) { () -> (text: String, hash: String)? in
            guard let text = try? FileContentLoader.loadText(from: url) else { return nil }
            return (text, Self.hash(text + "|pipeline:" + Self.pipelineVersion))
        }.value else { return false }
        let text = loaded.text
        let hash = loaded.hash

        if let existing = files.first(where: { $0.source == source }), existing.hash == hash {
            if let index = files.firstIndex(where: { $0.source == source }) {
                files[index].rootID = root.id
                files[index].relativePath = relativePath
                db?.updateFileMeta(source: source, rootID: root.id, relativePath: relativePath, hash: hash, chunkCount: files[index].chunkCount)
            }
            return false
        }

        guard let ctx = embeddingContext else { return false }

        // 解析图片引用（仅 Markdown）
        var refs: [String] = []
        if isMarkdown { refs = Self.imageRefs(in: text, mdURL: url, imageIndex: imageIndex) }

        // 文本块
        var embedInputs = isMarkdown ? Self.chunkMarkdown(text) : Self.chunk(text)

        // 本地图片 OCR → 作为额外文本块（同源）
        if isMarkdown, ocrImages {
            for ref in refs where Self.isLocalImage(ref) {
                guard let image = NSImage(contentsOfFile: ref) else { continue }
                let ocr = await ImageTextRecognizer.recognize(image)
                if !ocr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    embedInputs.append(String(format: L("[图片文字 %@] %@"), URL(fileURLWithPath: ref).lastPathComponent, ocr))
                }
            }
        }

        removeFileChunks(source)
        files.removeAll { $0.source == source }
        guard !embedInputs.isEmpty else { return false }
        do {
            let result = try await EmbeddingService.embed(embedInputs, baseURL: ctx.baseURL, apiKey: ctx.apiKey, model: ctx.model)
            recordEmbeddingUsage(result, ctx: ctx)
            let vectors = result.vectors
            var stored: [(text: String, vector: [Float])] = []
            for (index, piece) in embedInputs.enumerated() {
                let vector = index < vectors.count ? vectors[index] : []
                chunks.append(RAGChunk(id: UUID(), source: source, text: piece, vector: vector))
                stored.append((text: piece, vector: vector))
            }
            files.append(RAGFileMeta(source: source, rootID: root.id, relativePath: relativePath, hash: hash, chunkCount: embedInputs.count))
            flatDirty = true
            db?.replaceFile(source: source, rootID: root.id, relativePath: relativePath, hash: hash, chunks: stored)
            imagesBySource[source] = refs
            db?.replaceImages(source: source, refs: refs)
            return true
        } catch {
            statusMessage = String(format: L("《%@》导入失败：%@"), url.lastPathComponent, (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            return false
        }
    }

    // MARK: - 分块 / 相似度 / 哈希

    nonisolated private static func charSplit(_ text: String, size: Int, overlap: Int) -> [String] {
        var result: [String] = []
        let chars = Array(text)
        var start = 0
        while start < chars.count {
            let end = min(start + size, chars.count)
            result.append(String(chars[start..<end]))
            if end == chars.count { break }
            start = max(start + size - overlap, start + 1)
        }
        return result
    }

    nonisolated private static func chunk(_ text: String, size: Int = 800, overlap: Int = 120) -> [String] {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return [] }
        guard cleaned.count > size else { return [cleaned] }
        return charSplit(cleaned, size: size, overlap: overlap)
    }

    nonisolated private static func chunkMarkdown(_ text: String, size: Int = 800, overlap: Int = 120) -> [String] {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return [] }
        let lines = cleaned.components(separatedBy: "\n")
        var sections: [String] = []
        var buffer: [String] = []
        func flush() {
            let section = buffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !section.isEmpty { sections.append(section) }
            buffer.removeAll()
        }
        for line in lines {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("#"), !buffer.isEmpty { flush() }
            buffer.append(line)
        }
        flush()

        var result: [String] = []
        for section in sections {
            if section.count > size { result.append(contentsOf: charSplit(section, size: size, overlap: overlap)) }
            else if !section.isEmpty { result.append(section) }
        }
        return result
    }

    /// 归一化（使余弦相似度 = 点积）
    nonisolated private static func normalized(_ v: [Float]) -> [Float] {
        var sumSq: Float = 0
        vDSP_svesq(v, 1, &sumSq, vDSP_Length(v.count))
        let norm = sqrt(sumSq)
        guard norm > 0 else { return v }
        var out = v
        var inv = 1 / norm
        vDSP_vsmul(v, 1, &inv, &out, 1, vDSP_Length(v.count))
        return out
    }

    nonisolated private static func hash(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - 目录枚举

    nonisolated private static func enumerate(rootPath: String, kind: RAGRootKind) -> [(URL, String)] {
        let rootURL = URL(fileURLWithPath: rootPath)
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: rootURL,
                                             includingPropertiesForKeys: [.isDirectoryKey],
                                             options: [.skipsHiddenFiles]) else { return [] }
        let skipDirs: Set<String> = [".obsidian", ".trash", ".git", ".svn"]
        var result: [(URL, String)] = []
        for case let url as URL in enumerator {
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir {
                if skipDirs.contains(url.lastPathComponent) { enumerator.skipDescendants() }
                continue
            }
            let ext = url.pathExtension.lowercased()
            let ok: Bool
            switch kind {
            case .obsidian: ok = (ext == "md" || ext == "txt")
            case .folder: ok = FileContentLoader.isSupported(url)
            case .file: ok = true
            case .note: ok = false
            }
            if !ok { continue }
            let rel = url.path.hasPrefix(rootPath + "/") ? String(url.path.dropFirst(rootPath.count + 1)) : url.lastPathComponent
            result.append((url, rel))
        }
        return result
    }

    // MARK: - 清理 / 提示

    private func cleanupOrphanFileRoots() {
        let rootIDs = Set(files.map(\.rootID))
        for orphan in roots where orphan.kind == .file && !rootIDs.contains(orphan.id) {
            db?.deleteRoot(id: orphan.id)
        }
        roots.removeAll { $0.kind == .file && !rootIDs.contains($0.id) }
    }

    private func requireModel() {
        statusMessage = L("请先在设置里配置一个「向量」类型的模型并填写其 API Key。")
    }

    // MARK: - 持久化 / 迁移

    private static func supportDirectory() -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let bundleID = Bundle.main.bundleIdentifier ?? "com.verba.verba"
        return base.appendingPathComponent(bundleID, isDirectory: true)
    }

    private static func sqliteURL() -> URL { supportDirectory().appendingPathComponent("rag.sqlite") }
    private static func legacyJSONURL() -> URL { supportDirectory().appendingPathComponent("rag.json") }

    private func load() {
        if let db, db.hasData() {
            let data = db.load()
            roots = data.roots; files = data.files; chunks = data.chunks
            imagesBySource = db.loadImages()
            notesBySource = db.loadNotes()
            flatDirty = true
            return
        }
        migrateLegacyJSONIfNeeded()
    }

    /// 迁移旧 JSON（新格式 RAGJSONDatabase 或更旧的纯 [RAGChunk]）
    private func migrateLegacyJSONIfNeeded() {
        let url = Self.legacyJSONURL()
        guard let data = try? Data(contentsOf: url) else { return }
        let decoder = JSONDecoder()
        var loadedRoots: [RAGRoot] = []
        var loadedFiles: [RAGFileMeta] = []
        var loadedChunks: [RAGChunk] = []

        if let dbJSON = try? decoder.decode(RAGJSONDatabase.self, from: data) {
            loadedRoots = dbJSON.roots; loadedFiles = dbJSON.files; loadedChunks = dbJSON.chunks
        } else if let legacy = try? decoder.decode([RAGChunk].self, from: data) {
            loadedChunks = legacy
            for source in Set(legacy.map(\.source)) {
                let root = RAGRoot(id: UUID(), path: source, kind: .file, addedAt: Date())
                loadedRoots.append(root)
                loadedFiles.append(RAGFileMeta(source: source, rootID: root.id, relativePath: source, hash: "", chunkCount: legacy.filter { $0.source == source }.count))
            }
        } else {
            return
        }

        roots = loadedRoots; files = loadedFiles; chunks = loadedChunks
        flatDirty = true
        // 写入 SQLite
        for root in roots { db?.upsertRoot(root) }
        for meta in files {
            let chunksForFile = chunks.filter { $0.source == meta.source }.map { (text: $0.text, vector: $0.vector) }
            db?.replaceFile(source: meta.source, rootID: meta.rootID, relativePath: meta.relativePath, hash: meta.hash, chunks: chunksForFile)
        }
        // 保留旧文件为 .bak，避免下次重复迁移
        try? FileManager.default.moveItem(at: url, to: url.appendingPathExtension("bak"))
        VerbaLog.general.notice("RAG 数据已从 rag.json 迁移到 SQLite")
    }
}
