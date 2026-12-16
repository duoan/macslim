import Foundation

/// 界面语言：默认跟随系统，也可以在设置里固定成中文或英文（重新打开应用后生效）。
/// 选择记在 DeepCleanLanguage 里；真正起作用的是应用自己的 AppleLanguages（和系统设置里"App 语言"用的是同一个）。
public enum AppLanguage: String, CaseIterable, Sendable {
    case system
    case chinese = "zh-Hans"
    case english = "en"

    static let choiceKey = "DeepCleanLanguage"

    public static func current(in defaults: UserDefaults = .standard) -> AppLanguage {
        defaults.string(forKey: choiceKey).flatMap(AppLanguage.init(rawValue:)) ?? .system
    }

    public func apply(to defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.choiceKey)
        if self == .system {
            defaults.removeObject(forKey: "AppleLanguages")
        } else {
            defaults.set([rawValue], forKey: "AppleLanguages")
        }
    }
}
