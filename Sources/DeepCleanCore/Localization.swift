import Foundation

/// 界面文字。中文是原文；MacSlim.app 里的 Localizable.strings 提供英文翻译，按用户选的语言取
/// （默认跟随系统，设置里可以改）。测试没有翻译表，直接用中文原文。
public func tr(_ value: String.LocalizationValue) -> String {
    String(localized: value, bundle: localizationBundle)
}

/// 翻译从哪个包里取。应用里是它自己；命令行工具 macslim 在 MacSlim.app/Contents/Helpers 里，启动时改成外面的应用。
nonisolated(unsafe) public var localizationBundle: Bundle = .main

/// 界面上的日期，全应用一种写法：本地化的中等长度日期（"2025年11月28日"、"Nov 28, 2025"）。
/// 不用数字日期：中文界面、美国地区时它会写成"11/28/2025"，和别处的中文日期对不上。
public func formatDate(_ date: Date, locale: Locale = .autoupdatingCurrent) -> String {
    date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale))
}

/// 带时间的：日期写法和 formatDate 一样，后面加上时间。
public func formatDateTime(_ date: Date, locale: Locale = .autoupdatingCurrent) -> String {
    date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale))
}
