import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// 图片会话中的助手消息展示：生成中占位 / 成功图片 / 失败重试 / 已删除占位
struct MessageImageView: View {
    let message: Message
    /// 图片最大宽度（由消息区按容器宽度计算后传入）
    var maxWidth: CGFloat = .infinity
    /// 图片最大高度（由消息区按窗口高度比例计算后传入）
    var maxImageHeight: CGFloat = .infinity
    /// 生成该图片的提示词（用于「另存为…」默认文件名）
    var imagePrompt: String?
    /// 失败时的重试回调（由 ChatDetail 接线到 ImageViewModel.retry）
    var onRetry: (() -> Void)?
    /// 删除图片回调（由 ChatDetail 接线到 ImageViewModel.deleteImage）
    var onDelete: (() -> Void)?

    @State private var image: NSImage?
    @State private var isLoading = true
    @State private var isZoomed = false
    @State private var showDeleteConfirm = false

    private var status: MessageStatus {
        message.status ?? (message.imageLocalPath == nil ? .failed : .done)
    }

    var body: some View {
        Group {
            switch status {
            case .generating:
                placeholder
            case .failed:
                failureView
            case .done:
                loadedImage
            }
        }
        .task(id: message.imageLocalPath) { load() }
    }

    // MARK: - 生成中占位

    private var placeholder: some View {
        VStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
            Text(L("正在生成图片……"))
                .font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
        }
        .frame(width: maxWidth, height: maxWidth)
        .background(AppTheme.Colors.imagePlaceholder)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.imagePlaceholder))
        .allowsHitTesting(false)
    }

    // MARK: - 成功图片

    @ViewBuilder
    private var loadedImage: some View {
        if let image {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: maxWidth, maxHeight: maxImageHeight, alignment: .leading)
                .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.image))
                .contentShape(Rectangle())
                .onTapGesture { isZoomed = true }
                .contextMenu { contextMenuItems(image) }
                .sheet(isPresented: $isZoomed) {
                    ImageViewer(image: image, sizeInfo: sizeInfo) { isZoomed = false }
                }
                .confirmationDialog(L("删除图片？"), isPresented: $showDeleteConfirm) {
                    Button(L("删除"), role: .destructive) { onDelete?() }
                    Button(L("取消"), role: .cancel) {}
                } message: {
                    Text(L("此操作无法撤销"))
                }
        } else if isLoading {
            placeholderLoading
        } else {
            missingView
        }
    }

    private var placeholderLoading: some View {
        ProgressView()
            .controlSize(.small)
            .frame(width: maxWidth, height: maxWidth)
            .background(AppTheme.Colors.imagePlaceholder)
            .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.imagePlaceholder))
    }

    /// 已标记完成但文件缺失（例如被手动删除）
    private var missingView: some View {
        Label {
            Text(message.content.isEmpty ? L("[图片已丢失]") : message.content)
        } icon: {
            Image(systemName: "photo.badge.exclamationmark")
        }
        .font(AppTheme.Typography.small)
        .foregroundStyle(AppTheme.Colors.secondaryText)
        .frame(maxWidth: maxWidth, alignment: .leading)
    }

    // MARK: - 失败

    private var failureView: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(message.content.isEmpty ? L("图片生成失败") : message.content)
            } icon: {
                Image(systemName: "exclamationmark.triangle")
            }
            .font(AppTheme.Typography.body)
            .foregroundStyle(AppTheme.Colors.danger)
            .textSelection(.enabled)

            if let onRetry {
                Button(L("重试"), action: onRetry)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .frame(maxWidth: maxWidth, alignment: .leading)
    }

    // MARK: - 右键菜单

    @ViewBuilder
    private func contextMenuItems(_ image: NSImage) -> some View {
        Button(L("复制图片")) { copyImage(image) }
        Button(L("另存为…")) { saveAs() }
        Button(L("在 Finder 中显示")) { revealInFinder() }
        Divider()
        Button(L("删除图片"), role: .destructive) { showDeleteConfirm = true }
    }

    // MARK: - 操作

    private func copyImage(_ image: NSImage) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([image])
    }

    private func saveAs() {
        guard let fileName = message.imageLocalPath,
              let data = ImageStore.shared.load(named: fileName) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = defaultFileName
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            try? data.write(to: url, options: .atomic)
        }
    }

    private var defaultFileName: String {
        let prefix = String((imagePrompt ?? "").prefix(20))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return prefix.isEmpty ? L("图片.png") : prefix + ".png"
    }

    private func revealInFinder() {
        guard let fileName = message.imageLocalPath else { return }
        NSWorkspace.shared.activateFileViewerSelecting([ImageStore.shared.url(for: fileName)])
    }

    private var sizeInfo: String {
        if let width = message.imageWidth, let height = message.imageHeight {
            return "\(width) × \(height)"
        }
        if let image {
            return "\(Int(image.size.width)) × \(Int(image.size.height))"
        }
        return ""
    }

    private func load() {
        guard let fileName = message.imageLocalPath else {
            isLoading = false
            image = nil
            return
        }
        isLoading = true
        image = ImageStore.shared.image(named: fileName)
        isLoading = false
    }
}

/// 图片放大查看器：深色背景、可缩放、Esc 关闭、底部显示尺寸信息
private struct ImageViewer: View {
    let image: NSImage
    let sizeInfo: String
    var onClose: () -> Void

    @State private var scale: CGFloat = 1
    private let minScale: CGFloat = 0.25
    private let maxScale: CGFloat = 5

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topTrailing) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .scaleEffect(scale)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(16)
                    .gesture(
                        MagnificationGesture()
                            .onChanged { value in
                                scale = clamp(scale * value)
                            }
                    )

                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help(L("关闭"))
                .padding(12)
            }

            Divider()

            HStack(spacing: 12) {
                Text(sizeInfo)
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                Spacer()
                Text("\(Int(scale * 100))%")
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                Button { scale = clamp(scale / 1.25) } label: {
                    Image(systemName: "minus.magnifyingglass")
                }
                .buttonStyle(.borderless)
                .keyboardShortcut("-", modifiers: .command)
                .help(L("缩小 (⌘-)"))
                Button { scale = 1 } label: {
                    Image(systemName: "1.magnifyingglass")
                }
                .buttonStyle(.borderless)
                .keyboardShortcut("0", modifiers: .command)
                .help(L("重置 (⌘0)"))
                Button { scale = clamp(scale * 1.25) } label: {
                    Image(systemName: "plus.magnifyingglass")
                }
                .buttonStyle(.borderless)
                .keyboardShortcut("=", modifiers: .command)
                .help(L("放大 (⌘=)"))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .frame(minWidth: 560, minHeight: 420)
        .background(AppTheme.Colors.viewerBackground.ignoresSafeArea())
    }

    private func clamp(_ value: CGFloat) -> CGFloat {
        min(max(value, minScale), maxScale)
    }
}
