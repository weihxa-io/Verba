import Foundation
import SwiftUI

/// 应用语言：首次跟随系统，用户可切换（持久化）。
/// - SwiftUI 视图：显式用 `L(...)` 包裹，切语言即时生效。
/// - 为提升性能：启动时把两种语言的 `.strings` 一次性读成字典，`L()` 只做 O(1) 查表（不再每次访问 Bundle/文件系统）。
final class AppLanguage: ObservableObject {
    static let shared = AppLanguage()

    /// "system" | "zh-Hans" | "en"
    @Published var selection: String {
        didSet {
            guard selection != oldValue else { return }
            UserDefaults.standard.set(selection, forKey: Self.key)
            // 语言切换后重新加载技能（内置技能按语言读取 SKILL.md / SKILL.en.md）
            Task { @MainActor in SkillStore.shared.reload() }
        }
    }

    static let key = "app.language"

    /// langCode → (key → value)，初始化后只读
    private let tables: [String: [String: String]]

    private init() {
        selection = UserDefaults.standard.string(forKey: Self.key) ?? "system"
        tables = [
            "en": Self.loadTable("en"),
            "zh-Hans": Self.loadTable("zh-Hans")
        ]
    }

    /// 解析后的语言代码（用于加载 .lproj）
    var resolvedCode: String {
        switch selection {
        case "en": return "en"
        case "zh-Hans": return "zh-Hans"
        default:
            let code = Locale.current.language.languageCode?.identifier ?? "en"
            return code == "zh" ? "zh-Hans" : "en"
        }
    }

    var resolvedLocale: Locale { Locale(identifier: resolvedCode) }

    var isEnglish: Bool { resolvedCode == "en" }

    /// 按当前语言 O(1) 查表；找不到返回原 key（中文）
    func string(_ key: String) -> String {
        tables[resolvedCode]?[key] ?? key
    }

    private static func loadTable(_ code: String) -> [String: String] {
        guard let path = Bundle.main.path(forResource: code, ofType: "lproj"),
              let bundle = Bundle(path: path),
              let url = bundle.url(forResource: "Localizable", withExtension: "strings"),
              let dict = NSDictionary(contentsOf: url) as? [String: String] else {
            return [:]
        }
        return dict
    }
}

/// 全局本地化助手：`L("中文")` → 当前语言对应字符串
func L(_ key: String) -> String { AppLanguage.shared.string(key) }

/// 直接按语言二选一（用于较长的提示词/说明，避免在 .strings 里放大段文本）
func toolText(_ zh: String, _ en: String) -> String {
    AppLanguage.shared.isEnglish ? en : zh
}
