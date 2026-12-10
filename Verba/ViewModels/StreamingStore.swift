import Foundation

/// 流式输出的独立状态容器（增量 + 分块）。
///
/// 目的：既能在流式期间**逐步排版**（已完成的块即时渲染），又保持每帧开销有界，
/// 避免整段文本 O(N) 重排导致的"越写越卡"。
/// 只让"正在输出的那一行"订阅本对象，从而逐 token 只重绘该行。
@MainActor
final class StreamingStore: ObservableObject {
    /// 已完成的块（可渲染为 Markdown）
    @Published private(set) var blocks: [String] = []
    /// 已完成块的版本号（每追加一个完成块 +1；用于流式渲染跳过未变的已完成块）
    @Published private(set) var blocksVersion = 0
    /// 进行中的尾部（纯文本）
    @Published private(set) var tail: String = ""
    /// 当前正在流式输出的消息 ID
    @Published private(set) var messageID: UUID?

    /// 尚未成块的累积（tail 的来源）
    private var pending = ""
    /// pending 的字符数（增量维护，避免每帧 O(N) 计数）
    private var pendingLength = 0
    /// 无空行/围栏时的强制断块阈值
    private static let maxBlockChars = 2000

    func begin(messageID: UUID) {
        self.messageID = messageID
        blocks = []
        blocksVersion = 0
        tail = ""
        pending = ""
        pendingLength = 0
    }

    /// 追加一段增量文本（由调用方节流后传入）
    func append(_ delta: String) {
        guard !delta.isEmpty else { return }
        pending += delta
        pendingLength += delta.count
        extractCompletedBlocks()
        tail = pending
    }

    /// 结束指定消息的流式态（若仍是当前消息）
    func finish(messageID: UUID) {
        if self.messageID == messageID {
            self.messageID = nil
            blocks = []
            blocksVersion = 0
            tail = ""
            pending = ""
            pendingLength = 0
        }
    }

    // MARK: - 分块

    private func extractCompletedBlocks() {
        var appended = false
        while let cut = nextBoundaryIndex() {
            let block = String(pending[pending.startIndex..<cut])
            pending = String(pending[cut...])
            pendingLength = pending.count
            if !block.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                blocks.append(block)
                appended = true
            }
        }
        if appended { blocksVersion += 1 }
    }

    /// 找到下一个"块结束"的位置：空行（非代码块内）或闭合围栏之后；过长则按换行/上限兜底
    private func nextBoundaryIndex() -> String.Index? {
        // 长度兜底：避免 pending 无限增长（含未闭合的代码块）
        if pendingLength > Self.maxBlockChars {
            let capIndex = pending.index(pending.startIndex,
                                         offsetBy: Self.maxBlockChars,
                                         limitedBy: pending.endIndex) ?? pending.endIndex
            if let newline = pending[pending.startIndex..<capIndex].lastIndex(of: "\n") {
                return pending.index(after: newline)
            }
            return capIndex
        }

        var index = pending.startIndex
        var inCode = false
        while index < pending.endIndex {
            let lineEnd = pending[index...].firstIndex(of: "\n") ?? pending.endIndex
            let line = pending[index..<lineEnd]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let after = lineEnd < pending.endIndex ? pending.index(after: lineEnd) : pending.endIndex

            if trimmed.hasPrefix("```") {
                if inCode { return after }        // 闭合围栏 → 块结束
                inCode = true
            } else if !inCode && trimmed.isEmpty && index != pending.startIndex {
                return after                       // 空行 → 段落结束
            }
            index = after
        }
        return nil
    }
}
