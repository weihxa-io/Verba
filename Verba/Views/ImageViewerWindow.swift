import SwiftUI
import AppKit

/// 独立图片查看窗口：轮播 + 缩放 + 保存；供知识库命中图与生成图片共用。
struct ImageViewerWindow: View {
    @ObservedObject private var store = ImageViewerStore.shared

    @State private var scale: CGFloat = 1
    @State private var nsImage: NSImage?
    @State private var failed = false
    @State private var savedNotice = false

    private let minScale: CGFloat = 0.25
    private let maxScale: CGFloat = 6

    private var images: [String] { store.images }

    var body: some View {
        ZStack {
            Color.black.opacity(0.96).ignoresSafeArea()

            if let nsImage {
                Image(nsImage: nsImage)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(scale)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(24)
            } else if failed {
                VStack(spacing: 8) {
                    Image(systemName: "photo").font(.system(size: 40))
                    Text(L("无法加载图片")).font(AppTheme.Typography.small)
                }
                .foregroundStyle(.white.opacity(0.6))
            } else {
                ProgressView().controlSize(.large)
            }

            // 顶部：文件名 + 关闭
            VStack {
                HStack {
                    Text(currentName)
                        .font(AppTheme.Typography.small)
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if savedNotice {
                        Text(L("已保存")).font(AppTheme.Typography.small)
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    Button { close() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .help(L("关闭"))
                }
                .padding(14)
                Spacer()
                bottomBar
            }

            if images.count > 1 {
                HStack {
                    navButton("chevron.left") { step(-1) }.keyboardShortcut(.leftArrow, modifiers: [])
                    Spacer()
                    navButton("chevron.right") { step(1) }.keyboardShortcut(.rightArrow, modifiers: [])
                }
                .padding(.horizontal, 10)
            }
        }
        .frame(minWidth: 520, minHeight: 420)
        .task(id: store.index) { await load() }
        .onChange(of: store.images) { _ in scale = 1 }
    }

    private var bottomBar: some View {
        HStack(spacing: 18) {
            Button { zoom(1 / 1.3) } label: { icon("minus.magnifyingglass") }
                .buttonStyle(.plain).help(L("缩小")).disabled(scale <= minScale)
            Button { scale = 1 } label: { icon("arrow.counterclockwise") }
                .buttonStyle(.plain).help(L("重置"))
            Button { zoom(1.3) } label: { icon("plus.magnifyingglass") }
                .buttonStyle(.plain).help(L("放大")).disabled(scale >= maxScale)
            Divider().frame(height: 18).overlay(.white.opacity(0.25))
            Button { save() } label: { icon("square.and.arrow.down") }
                .buttonStyle(.plain).help(L("保存图片"))
            if images.count > 1 {
                Text("\(store.index + 1) / \(images.count)")
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(.white.opacity(0.8))
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: Capsule())
        .padding(.bottom, 16)
    }

    private var currentName: String {
        guard images.indices.contains(store.index) else { return "" }
        return URL(fileURLWithPath: images[store.index]).lastPathComponent
    }

    private func navButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 40, height: 40)
                .background(.ultraThinMaterial, in: Circle())
        }
        .buttonStyle(.plain)
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 15))
            .foregroundStyle(.white.opacity(0.9))
    }

    private func zoom(_ factor: CGFloat) { scale = min(max(scale * factor, minScale), maxScale) }

    private func step(_ delta: Int) {
        guard !images.isEmpty else { return }
        store.index = (store.index + delta + images.count) % images.count
        scale = 1
    }

    private func save() {
        guard images.indices.contains(store.index) else { return }
        ImageExporter.saveWithPanel(images[store.index])
    }

    private func close() {
        (NSApp.keyWindow ?? NSApp.mainWindow)?.performClose(nil)
    }

    private func load() async {
        guard images.indices.contains(store.index) else { nsImage = nil; return }
        nsImage = nil
        failed = false
        let loaded = await ImageExporter.data(for: images[store.index]).flatMap { NSImage(data: $0) }
        guard !Task.isCancelled else { return }
        nsImage = loaded
        failed = loaded == nil
    }
}
