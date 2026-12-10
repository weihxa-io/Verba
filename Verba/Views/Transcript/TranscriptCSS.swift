import AppKit

/// 把设计令牌映射为 CSS 变量（浅/深色两套）。accent 取系统强调色。
enum TranscriptCSS {
    /// 仅注入系统强调色；浅/深色调色板由 style.css 的 prefers-color-scheme 负责。
    static func varsCSS() -> String {
        ":root { --accent: \(hex(NSColor.controlAccentColor)); }"
    }

    private static func hex(_ color: NSColor) -> String {
        guard let c = color.usingColorSpace(.sRGB) else { return "#0a84ff" }
        let r = Int((c.redComponent * 255).rounded())
        let g = Int((c.greenComponent * 255).rounded())
        let b = Int((c.blueComponent * 255).rounded())
        return String(format: "#%02x%02x%02x", r, g, b)
    }
}
