import Foundation

/// 界面文字。中文是原文；MacSlim.app 里的 Localizable.strings 提供英文翻译，按用户选的语言取
/// （默认跟随系统，设置里可以改）。测试没有翻译表，直接用中文原文。
public func tr(_ value: String.LocalizationValue) -> String {
    String(localized: value, bundle: localizationBundle)
}

/// 翻译从哪个包里取。应用里是它自己；命令行工具 macslim 在 MacSlim.app/Contents/Helpers 里，启动时改成外面的应用。
nonisolated(unsafe) public var localizationBundle: Bundle = .main
