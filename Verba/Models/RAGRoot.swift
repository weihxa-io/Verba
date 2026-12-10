import Foundation

/// 知识库来源类型
enum RAGRootKind: String, Codable {
    /// 单个文件
    case file
    /// 普通文件夹（递归导入所有受支持文本）
    case folder
    /// Obsidian 仓库（仅导入 .md / .txt）
    case obsidian
    /// 虚拟笔记（会话整理，无磁盘文件）
    case note
}

/// 一个导入来源（单文件 / 目录 / Obsidian 仓库）
struct RAGRoot: Identifiable, Codable, Equatable {
    var id: UUID
    /// 绝对路径
    var path: String
    var kind: RAGRootKind
    var addedAt: Date
}
