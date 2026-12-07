import Foundation

/// 一条本地知识库分块（含向量）
struct RAGChunk: Codable {
    let id: UUID
    let source: String
    let text: String
    let vector: [Float]
}

/// 本地 RAG：导入文本 → 分块 → 用配置的向量模型嵌入 → 检索注入。
/// 需要用户配置一个「向量(embedding)」类型的模型；未配置则不可用。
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
    @Published private(set) var chunks: [RAGChunk] = []
    @Published private(set) var isIndexing = false
    @Published var statusMessage: String?

    private static let enabledKey = "rag.enabled"
    private static let modelKey = "rag.embeddingModelID"
    private var saveTask: Task<Void, Never>?

    private init() {
        isEnabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? false
        if let raw = UserDefaults.standard.string(forKey: Self.modelKey) { embeddingModelID = UUID(uuidString: raw) }
        load()
    }

    // MARK: - 配置

    var embeddingModels: [ModelConfig] {
        ModelsStore.shared.models.filter { $0.kind == .embedding }
    }

    /// 是否可检索（启用 + 配好向量模型 + 有内容）
    var isAvailable: Bool {
        isEnabled && embeddingContext != nil && !chunks.isEmpty
    }

    private var embeddingContext: (baseURL: String, apiKey: String, model: String)? {
        guard let id = embeddingModelID,
              let model = ModelsStore.shared.model(for: id),
              let provider = ModelsStore.shared.provider(for: model.providerID) else { return nil }
        let key = ModelsStore.shared.getKey(for: provider) ?? ""
        guard !key.isEmpty else { return nil }
        return (ModelsStore.embeddingsEndpoint(for: provider), key, model.modelID)
    }

    var sourceSummaries: [(source: String, count: Int)] {
        var dict: [String: Int] = [:]
        for chunk in chunks { dict[chunk.source, default: 0] += 1 }
        return dict.map { (source: $0.key, count: $0.value) }.sorted { $0.source < $1.source }
    }

    // MARK: - 导入

    func addDocuments(_ urls: [URL]) {
        guard let context = embeddingContext else {
            statusMessage = "请先在设置里配置一个「向量」类型的模型并填写其 API Key。"
            return
        }
        isIndexing = true
        statusMessage = nil
        Task {
            var added = 0
            for url in urls {
                do {
                    let text = try FileContentLoader.loadText(from: url)
                    let pieces = Self.chunk(text)
                    guard !pieces.isEmpty else { continue }
                    let vectors = try await EmbeddingService.embed(pieces, baseURL: context.baseURL, apiKey: context.apiKey, model: context.model)
                    let source = url.lastPathComponent
                    // 覆盖同来源
                    chunks.removeAll { $0.source == source }
                    for (index, piece) in pieces.enumerated() {
                        let vector = index < vectors.count ? vectors[index] : []
                        chunks.append(RAGChunk(id: UUID(), source: source, text: piece, vector: vector))
                    }
                    added += 1
                } catch {
                    statusMessage = String(format: L("《%@》导入失败：%@"), url.lastPathComponent, (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
                }
            }
            isIndexing = false
            if added > 0 { statusMessage = String(format: L("已导入 %d 个文档，共 %d 段。"), added, chunks.count) }
            sortAndSave()
        }
    }

    func remove(source: String) {
        chunks.removeAll { $0.source == source }
        sortAndSave()
    }

    func clear() {
        chunks.removeAll()
        statusMessage = "已清空知识库。"
        sortAndSave()
    }

    // MARK: - 检索

    /// 为查询返回注入 system 的参考资料；不可用或无命中返回 nil
    func context(for query: String, topK: Int = 4) async -> String? {
        guard isAvailable, let context = embeddingContext else { return nil }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        do {
            let vector = try await EmbeddingService.embed([trimmed], baseURL: context.baseURL, apiKey: context.apiKey, model: context.model).first
            guard let queryVector = vector, !queryVector.isEmpty else { return nil }
            let scored = chunks
                .filter { !$0.vector.isEmpty }
                .map { (chunk: $0, score: Self.cosine(queryVector, $0.vector)) }
                .sorted { $0.score > $1.score }
                .prefix(topK)
            let hits = scored.filter { $0.score > 0.2 }
            guard !hits.isEmpty else { return nil }
            var lines = [toolText("参考资料（来自本地知识库，按相关度）：",
                                  "Reference material (from the local knowledge base, by relevance):")]
            for (index, hit) in hits.enumerated() {
                lines.append("[\(index + 1)]（\(hit.chunk.source)）\(hit.chunk.text)")
            }
            VerbaLog.search.notice("RAG 检索命中 \(hits.count, privacy: .public) 段")
            return lines.joined(separator: "\n\n")
        } catch {
            VerbaLog.search.error("RAG 检索失败：\(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    // MARK: - 分块 / 相似度

    private static func chunk(_ text: String, size: Int = 800, overlap: Int = 120) -> [String] {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count > size else { return cleaned.isEmpty ? [] : [cleaned] }
        var result: [String] = []
        let chars = Array(cleaned)
        var start = 0
        while start < chars.count {
            let end = min(start + size, chars.count)
            result.append(String(chars[start..<end]))
            if end == chars.count { break }
            start = max(start + size - overlap, start + 1)
        }
        return result
    }

    private static func cosine(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count else { return 0 }
        var dot: Float = 0, na: Float = 0, nb: Float = 0
        for i in 0..<a.count {
            dot += a[i] * b[i]; na += a[i] * a[i]; nb += b[i] * b[i]
        }
        let denom = sqrt(na) * sqrt(nb)
        return denom > 0 ? dot / denom : 0
    }

    // MARK: - 持久化

    private static func fileURL() -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let bundleID = Bundle.main.bundleIdentifier ?? "com.verba.verba"
        return base.appendingPathComponent(bundleID, isDirectory: true).appendingPathComponent("rag.json")
    }

    private func load() {
        guard let data = try? Data(contentsOf: Self.fileURL()),
              let decoded = try? JSONDecoder().decode([RAGChunk].self, from: data) else { return }
        chunks = decoded
    }

    private func sortAndSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            guard let data = try? JSONEncoder().encode(chunks) else { return }
            let url = Self.fileURL()
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }
}
