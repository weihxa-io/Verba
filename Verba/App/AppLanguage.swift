import Foundation
import SwiftUI

/// 应用语言：首次跟随系统，用户可切换（持久化）。
/// - SwiftUI 视图：通过根视图注入 `.environment(\.locale, resolvedLocale)` 实时切换。
/// - 非视图字符串（errorDescription/提示词等）：用全局 `L(_:)` 按当前语言解析。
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

    private init() {
        selection = UserDefaults.standard.string(forKey: Self.key) ?? "system"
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

    /// 按当前语言查表；找不到返回原 key（中文）
    func string(_ key: String) -> String {
        guard let path = Bundle.main.path(forResource: resolvedCode, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return key }
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }
}

/// 全局本地化助手：`L("中文")` → 当前语言对应字符串
func L(_ key: String) -> String { AppLanguage.shared.string(key) }

/// 直接按语言二选一（用于较长的提示词/说明，避免在 .strings 里放大段文本）
func toolText(_ zh: String, _ en: String) -> String {
    AppLanguage.shared.isEnglish ? en : zh
}
