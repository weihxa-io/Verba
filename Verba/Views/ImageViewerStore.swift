import Foundation

/// 图片查看窗口的共享数据：知识库命中图与生成的图片统一在此打开。
@MainActor
final class ImageViewerStore: ObservableObject {
    static let shared = ImageViewerStore()

    @Published var images: [String] = []
    @Published var index: Int = 0

    private init() {}

    /// 打开一组图片（refs 为本地绝对路径或 http 地址）
    func open(_ images: [String], index: Int) {
        self.images = images
        self.index = max(0, min(index, max(images.count - 1, 0)))
    }
}
