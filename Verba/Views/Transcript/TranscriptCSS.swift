import AppKit

/// 把设计令牌映射为 CSS 变量（浅/深色两套）。accent 取系统强调色。
enum TranscriptCSS {
    static func varsCSS() -> String {
        let isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let accent = hex(NSColor.controlAccentColor)

        let values: [(String, String)] = isDark
            ? [
                ("--bg", "#1e1e1e"),
                ("--fg", "#ffffff"),
                ("--accent", accent),
                ("--secondary", "#98989d"),
                ("--sep", "rgba(255,255,255,0.15)"),
                ("--code-bg", "rgba(255,255,255,0.10)"),
                ("--diff-add", "#30d158"),
                ("--diff-del", "#ff453a"),
                ("--hover", "rgba(255,255,255,0.10)")
            ]
            : [
                ("--bg", "#ffffff"),
                ("--fg", "#1d1d1f"),
                ("--accent", accent),
                ("--secondary", "#8a8a8e"),
                ("--sep", "rgba(0,0,0,0.12)"),
                ("--code-bg", "rgba(0,0,0,0.06)"),
                ("--diff-add", "#34c759"),
                ("--diff-del", "#ff3b30"),
                ("--hover", "rgba(0,0,0,0.06)")
            ]

        var css = ":root {\n"
        for (k, v) in values { css += "  \(k): \(v);\n" }
        css += "  --radius: 8px;\n"
        css += "  --fs-body: 13px;\n"
        css += "  --fs-small: 11px;\n"
        css += "  --fs-code: 12px;\n"
        css += "  --line: 1.5;\n"
        css += "  --pad: 20px;\n"
        css += "  --gap: 16px;\n"
        css += "}\n"
        return css
    }

    private static func hex(_ color: NSColor) -> String {
        guard let c = color.usingColorSpace(.sRGB) else { return "#0a84ff" }
        let r = Int((c.redComponent * 255).rounded())
        let g = Int((c.greenComponent * 255).rounded())
        let b = Int((c.blueComponent * 255).rounded())
        return String(format: "#%02x%02x%02x", r, g, b)
    }
}
