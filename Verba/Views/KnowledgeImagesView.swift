import SwiftUI
import AppKit

/// 知识库命中文件中的图片缩略图网格（本地路径或远程 URL）；点击看大图。
struct KnowledgeImagesView: View {
    let images: [String]

    private static let maxVisible = 12

    @State private var showAll = false
    @State private var viewerImage: NSImage?

    var body: some View {
        let visible = showAll ? images : Array(images.prefix(Self.maxVisible))
        VStack(alignment: .leading, spacing: 6) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84, maximum: 120), spacing: 6)], alignment: .leading, spacing: 6) {
                ForEach(Array(visible.enumerated()), id: \.offset) { _, ref in
                    KnowledgeThumbnail(ref: ref) { viewerImage = $0 }
                }
            }
            if !showAll, images.count > Self.maxVisible {
                Button {
                    showAll = true
                } label: {
                    Text(String(format: L("更多（%d）"), images.count - Self.maxVisible))
                        .font(AppTheme.Typography.small)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
            }
        }
        .sheet(isPresented: viewerBinding) {
            if let image = viewerImage {
                ImageViewer(image: image, sizeInfo: "", onClose: { viewerImage = nil })
            }
        }
    }

    private var viewerBinding: Binding<Bool> {
        Binding(get: { viewerImage != nil }, set: { if !$0 { viewerImage = nil } })
    }
}

/// 单个缩略图：本地/远程异步加载（带缓存）
private struct KnowledgeThumbnail: View {
    let ref: String
    let onOpen: (NSImage) -> Void

    @State private var image: NSImage?
    @State private var failed = false

    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 200
        cache.totalCostLimit = 16 * 1024 * 1024
        return cache
    }()

    var body: some View {
        Button {
            if let image { onOpen(image) }
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: AppTheme.Radius.control)
                    .fill(AppTheme.Colors.imagePlaceholder)
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                } else if failed {
                    Image(systemName: "photo")
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: 100, height: 100)
            .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.control))
            .overlay(RoundedRectangle(cornerRadius: AppTheme.Radius.control).strokeBorder(AppTheme.Colors.separator, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .task { await load() }
    }

    private func load() async {
        let key = ref as NSString
        if let cached = Self.cache.object(forKey: key) {
            image = cached
            return
        }
        let loaded: NSImage?
        if ref.lowercased().hasPrefix("http") {
            if let url = URL(string: ref),
               let (data, _) = try? await URLSession.shared.data(from: url) {
                loaded = NSImage(data: data)
            } else {
                loaded = nil
            }
        } else {
            // 本地图片同步读取（缩略图足够快），消除首帧占位
            loaded = NSImage(contentsOfFile: ref)
        }
        if let loaded { Self.cache.setObject(loaded, forKey: key) }
        await MainActor.run {
            image = loaded
            failed = loaded == nil
        }
    }
}
