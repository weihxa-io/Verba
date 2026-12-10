import Foundation

/// 知识库中一个已索引文件的元信息
struct RAGFileMeta: Identifiable, Codable, Equatable {
    /// 绝对文件路径（唯一标识）
    var source: String
    /// 所属来源 id
    var rootID: UUID
    /// 相对来源根目录的路径（单文件来源即文件名）
    var relativePath: String
    /// 内容哈希（用于“刷新”时判断是否变化）
    var hash: String
    /// 分块数量
    var chunkCount: Int

    var id: String { source }
}
