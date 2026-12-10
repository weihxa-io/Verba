import SwiftUI
import AppKit

/// 会话图片全屏查看器：悬浮在 App 上层，支持缩放、左右轮播、键盘、点背景关闭。
struct TranscriptImageViewer: View {
    private let images: [String]
    private let onClose: () -> Void

    @State private var index: Int
    @State private var scale: CGFloat = 1
    @State private var nsImage: NSImage?
    @State private var failed = false

    private let minScale: CGFloat = 0.25
    private let maxScale: CGFloat = 6

    init(images: [String], index: Int, onClose: @escaping () -> Void) {
        self.images = images
        self.onClose = onClose
        _index = State(initialValue: max(0, min(index, max(images.count - 1, 0))))
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.92)
                .ignoresSafeArea()
                .onTapGesture { onClose() }

            if let nsImage {
                Image(nsImage: nsImage)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(scale)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(28)
            } else if failed {
                Image(systemName: "photo")
                    .font(.system(size: 40))
                    .foregroundStyle(.white.opacity(0.6))
            } else {
                ProgressView().controlSize(.large)
            }

            // 顶部：关闭
            VStack {
                HStack {
                    Spacer()
                    Button { onClose() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .help(L("关闭"))
                    .padding(14)
                }
                Spacer()
                bottomBar
            }

            // 左右轮播
            if images.count > 1 {
                HStack {
                    navButton("chevron.left") { step(-1) }
                        .keyboardShortcut(.leftArrow, modifiers: [])
                    Spacer()
                    navButton("chevron.right") { step(1) }
                        .keyboardShortcut(.rightArrow, modifiers: [])
                }
                .padding(.horizontal, 8)
            }
        }
        .task(id: index) { await load() }
    }

    private var bottomBar: some View {
        HStack(spacing: 18) {
            Button { zoom(1 / 1.3) } label: { icon("minus.magnifyingglass") }
                .buttonStyle(.plain).help(L("缩小")).disabled(scale <= minScale)
            Button { scale = 1 } label: { icon("arrow.counterclockwise") }
                .buttonStyle(.plain).help(L("重置"))
            Button { zoom(1.3) } label: { icon("plus.magnifyingglass") }
                .buttonStyle(.plain).help(L("放大")).disabled(scale >= maxScale)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: Capsule())
        .padding(.bottom, 16)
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

    private func zoom(_ factor: CGFloat) {
        scale = min(max(scale * factor, minScale), maxScale)
    }

    private func step(_ delta: Int) {
        guard !images.isEmpty else { return }
        index = (index + delta + images.count) % images.count
        scale = 1
    }

    private func load() async {
        guard images.indices.contains(index) else { return }
        nsImage = nil
        failed = false
        let ref = images[index]
        let loaded: NSImage?
        if ref.lowercased().hasPrefix("http") {
            if let url = URL(string: ref), let (data, _) = try? await URLSession.shared.data(from: url) {
                loaded = NSImage(data: data)
            } else { loaded = nil }
        } else {
            loaded = NSImage(contentsOfFile: ref)
        }
        guard !Task.isCancelled else { return }
        nsImage = loaded
        failed = loaded == nil
    }
}
