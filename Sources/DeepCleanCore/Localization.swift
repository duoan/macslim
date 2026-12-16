import Foundation

/// 界面文字。中文是原文；Deep Clean.app 里的 Localizable.strings 提供英文翻译，按用户选的语言取
/// （默认跟随系统，设置里可以改）。测试和 dcscan 没有翻译表，直接用中文原文。
public func tr(_ value: String.LocalizationValue) -> String {
    String(localized: value, bundle: .main)
}
