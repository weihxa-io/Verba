import Foundation
import AppKit

/// 单个会话的输入态与生成态。
/// 从 ChatViewModel 下沉出来，使多个会话可以各自独立地输入与生成（互不干扰）。
@MainActor
final class ConversationGeneration: ObservableObject {
    // MARK: - 输入态（按会话）
    @Published var inputText: String = ""
    /// 附件处理中（OCR / 读取文件）
    @Published var isProcessingAttachment = false
    /// 附件处理的轻量提示，展示后由视图清空
    @Published var attachmentNotice: String?
    /// 待用户选择截断方式的文件
    @Published var pendingTruncation: PendingFile?
    /// 手动选中的技能 id（一次性，下一条消息使用后清除）；nil 表示不强制
    @Published var forcedSkillID: String?
    /// 智能体模式下的当前计划（由 todo_write 工具维护，不持久化）
    @Published var todos: [TodoItem] = []
    /// 本次运行的轨迹 id（可观测时间线，不持久化）
    var traceRunID: UUID?
    /// 本轮是否调用了 knowledge 检索工具（用于把命中回写到最终回答）
    var usedKnowledgeSearch = false

    // MARK: - 生成态（按会话）
    @Published var isGenerating = false
    @Published var errorMessage: String?
    /// 正在执行的工具状态文本（搜索/保存/读取/打开…）
    @Published var toolStatus: String?
    /// 本轮开始时刻（从提交起计时）
    @Published var turnStart: Date?
    /// 正在流式输出的消息 ID；用于判断某行是否处于流式（不随 token 变化）
    @Published var generatingMessageID: UUID?
    /// 流式文本（独立对象，避免逐 token 触发整个消息区重算）
    let streaming = StreamingStore()
    var task: Task<Void, Never>?

    /// 文件内容超过该字符数时弹出截断选择
    static let fileContentLimit = 20000

    /// 待截断的文件
    struct PendingFile: Identifiable {
        let id = UUID()
        let fileName: String
        let content: String
        let totalChars: Int
    }

    /// 停止本会话的生成，保留已生成内容
    func cancelTask() {
        task?.cancel()
        task = nil
        isGenerating = false
        toolStatus = nil
        generatingMessageID = nil
    }

    // MARK: - 附件摄取（图片 OCR / 文件内容）

    /// 粘贴/拖拽/选择的图片：OCR 后把文字插入输入框
    func ingestImage(_ data: Data) {
        guard let image = NSImage(data: data) else {
            attachmentNotice = "无法读取图片"
            return
        }
        isProcessingAttachment = true
        Task {
            let text = await ImageTextRecognizer.recognize(image)
            isProcessingAttachment = false
            guard !text.isEmpty else {
                attachmentNotice = "图片中未识别到文字"
                return
            }
            appendAttachmentText(text)
        }
    }

    /// 图片文件：读取数据后 OCR
    private func ingestImageFile(_ url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            attachmentNotice = "无法读取图片"
            return
        }
        ingestImage(data)
    }

    /// 粘贴/拖拽/选择的文件：图片走 OCR，文本走内容读取；超长则请求用户选择截断方式
    func ingestFile(_ url: URL) {
        if FileContentLoader.isImage(url) {
            ingestImageFile(url)
            return
        }
        guard FileContentLoader.isSupported(url) else {
            attachmentNotice = FileContentLoader.LoadError.unsupported.errorDescription
            return
        }
        isProcessingAttachment = true
        let name = url.lastPathComponent
        Task {
            defer { isProcessingAttachment = false }
            do {
                let content = try FileContentLoader.loadText(from: url)
                if content.count > Self.fileContentLimit {
                    pendingTruncation = PendingFile(fileName: name,
                                                    content: content,
                                                    totalChars: content.count)
                } else {
                    appendAttachmentText(content, fileName: name, truncation: nil)
                }
            } catch let error as FileContentLoader.LoadError {
                attachmentNotice = error.errorDescription
            } catch {
                attachmentNotice = "无法读取文件内容"
            }
        }
    }

    /// 用户在截断对话框中选择取开头/末尾/合并后确认
    func resolveTruncation(_ mode: PasteTruncationMode) {
        guard let pending = pendingTruncation else { return }
        pendingTruncation = nil
        let truncated = mode.apply(to: pending.content, limit: Self.fileContentLimit)
        appendAttachmentText(truncated, fileName: pending.fileName, truncation: mode)
    }

    func cancelTruncation() {
        pendingTruncation = nil
    }

    /// 把附件文本追加到输入框末尾
    private func appendAttachmentText(_ text: String,
                                      fileName: String? = nil,
                                      truncation: PasteTruncationMode? = nil) {
        var block = ""
        if let fileName {
            let suffix = truncation.map { String(format: L("（已截断·%@）"), $0.displayName) } ?? ""
            block = String(format: L("【文件：%@%@】\n%@\n\n"), fileName, suffix, text)
        } else {
            block = text + "\n\n"
        }
        if inputText.isEmpty {
            inputText = block
        } else if inputText.hasSuffix("\n") {
            inputText += block
        } else {
            inputText += "\n" + block
        }
    }
}
