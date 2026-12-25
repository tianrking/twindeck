import Combine
import Foundation
import SwiftUI

public enum AppLanguage: String, CaseIterable, Identifiable, Codable {
    case system = "system"
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case en = "en"
    case ja = "ja"
    case ko = "ko"
    case de = "de"
    case fr = "fr"
    case es = "es"

    public var id: String { rawValue }

    public var nativeDisplayName: String {
        switch self {
        case .system: return L10n.t("lang.system")
        case .zhHans: return "简体中文"
        case .zhHant: return "繁體中文"
        case .en: return "English"
        case .ja: return "日本語"
        case .ko: return "한국어"
        case .de: return "Deutsch"
        case .fr: return "Français"
        case .es: return "Español"
        }
    }

    public static var concreteLanguages: [AppLanguage] {
        [.zhHans, .zhHant, .en, .ja, .ko, .de, .fr, .es]
    }
}

public final class LocalizationManager: ObservableObject {
    public static let shared = LocalizationManager()
    private static let storageKey = "eu.w0x7ce.twindeck.language"

    @Published public var selectedLanguage: AppLanguage {
        didSet {
            UserDefaults.standard.set(selectedLanguage.rawValue, forKey: Self.storageKey)
            rebuildBundle()
        }
    }

    private var activeBundle: Bundle = .main
    private var fallbackBundle: Bundle = .main

    private init() {
        let saved = UserDefaults.standard.string(forKey: Self.storageKey)
        self.selectedLanguage = AppLanguage(rawValue: saved ?? "system") ?? .system
        rebuildBundle()
    }

    public var resolvedLanguageCode: String {
        if selectedLanguage != .system {
            return selectedLanguage.rawValue
        }
        let preferred = Locale.preferredLanguages.first ?? "en"
        if preferred.hasPrefix("zh-Hant") || preferred.hasPrefix("zh-TW") || preferred.hasPrefix("zh-HK") {
            return "zh-Hant"
        }
        if preferred.hasPrefix("zh") { return "zh-Hans" }
        if preferred.hasPrefix("ja") { return "ja" }
        if preferred.hasPrefix("ko") { return "ko" }
        if preferred.hasPrefix("de") { return "de" }
        if preferred.hasPrefix("fr") { return "fr" }
        if preferred.hasPrefix("es") { return "es" }
        return "en"
    }

    public var effectiveLocale: Locale {
        Locale(identifier: resolvedLanguageCode)
    }

    private func rebuildBundle() {
        let code = resolvedLanguageCode
        if let path = Bundle.main.path(forResource: code, ofType: "lproj"),
           let b = Bundle(path: path) {
            activeBundle = b
        } else {
            activeBundle = .main
        }
        if let enPath = Bundle.main.path(forResource: "en", ofType: "lproj"),
           let enB = Bundle(path: enPath) {
            fallbackBundle = enB
        } else {
            fallbackBundle = .main
        }
    }

    public func string(_ key: String, default fallback: String? = nil) -> String {
        let missing = "__MISSING_L10N__"
        let val = activeBundle.localizedString(forKey: key, value: missing, table: nil)
        if val != missing { return val }
        let enVal = fallbackBundle.localizedString(forKey: key, value: missing, table: nil)
        if enVal != missing { return enVal }
        return fallback ?? key
    }

    public func string(forLanguage code: String, key: String) -> String? {
        guard let path = Bundle.main.path(forResource: code, ofType: "lproj"),
              let b = Bundle(path: path) else { return nil }
        let missing = "__MISSING_L10N__"
        let val = b.localizedString(forKey: key, value: missing, table: nil)
        return val == missing ? nil : val
    }
}

public enum L10n {
    public static var isChinese: Bool {
        LocalizationManager.shared.resolvedLanguageCode.hasPrefix("zh")
    }

    public static func t(_ key: String, _ fallback: String? = nil) -> String {
        LocalizationManager.shared.string(key, default: fallback)
    }

    /// Clean bilingual helper for rich descriptive labels & dynamic badges:
    /// returns Chinese in zh-Hans/zh-Hant and polished English in all international locales.
    public static func bi(_ zh: String, _ en: String) -> String {
        isChinese ? zh : en
    }

    public static func fmt(_ key: String, _ args: CVarArg...) -> String {
        let template = LocalizationManager.shared.string(key)
        return String(format: template, locale: LocalizationManager.shared.effectiveLocale, arguments: args)
    }
}
