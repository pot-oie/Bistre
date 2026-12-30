import Foundation

public enum AppLanguage: String, CaseIterable {
    case system = "system"
    case english = "en"
    case chinese = "zh-Hans"

    public var displayName: String {
        switch self {
        case .system:
            return L10n.isChinese ? "跟随系统 (System)" : "System Default"
        case .english:
            return "English"
        case .chinese:
            return "简体中文"
        }
    }
}

public enum L10n {
    public static var isChinese: Bool {
        switch ConfigStore.shared.appLanguage {
        case .chinese:
            return true
        case .english:
            return false
        case .system:
            let preferred = Locale.preferredLanguages.first?.lowercased() ?? "en"
            return preferred.hasPrefix("zh")
        }
    }

    public static func t(_ zh: String, _ en: String) -> String {
        isChinese ? zh : en
    }
}
