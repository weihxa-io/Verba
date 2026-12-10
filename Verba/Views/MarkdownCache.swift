import Foundation
import SwiftUI

/// Markdown 解析与行内属性串缓存：避免 LazyVStack 回收后滚回来时重复解析造成卡顿。
/// NSCache 线程安全；带数量与内存上限。
enum MarkdownCache {
    private final class ParsedBox {
        let blocks: [MarkdownBlock]
        init(_ blocks: [MarkdownBlock]) { self.blocks = blocks }
    }
    private final class AttributedBox {
        let value: AttributedString
        init(_ value: AttributedString) { self.value = value }
    }

    private static let parse: NSCache<NSString, ParsedBox> = {
        let cache = NSCache<NSString, ParsedBox>()
        cache.countLimit = 300
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    private static let inline: NSCache<NSString, AttributedBox> = {
        let cache = NSCache<NSString, AttributedBox>()
        cache.countLimit = 1000
        cache.totalCostLimit = 16 * 1024 * 1024
        return cache
    }()

    /// 块级解析（纯函数，可后台预热）
    static func blocks(for text: String) -> [MarkdownBlock] {
        let key = text as NSString
        if let box = parse.object(forKey: key) { return box.blocks }
        let blocks = MarkdownBlock.parse(text)
        parse.setObject(ParsedBox(blocks), forKey: key, cost: text.utf8.count)
        return blocks
    }

    /// 行内 Markdown → AttributedString
    static func inline(_ string: String) -> AttributedString {
        let key = string as NSString
        if let box = inline.object(forKey: key) { return box.value }
        let value = MarkdownText.makeInline(string)
        inline.setObject(AttributedBox(value), forKey: key, cost: string.utf8.count)
        return value
    }
}
