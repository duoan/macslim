import Foundation
import Testing
@testable import DeepCleanCore

@Suite struct AppLanguageTests {
    private func defaults() -> UserDefaults {
        let name = "deepclean.test.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    @Test func followsSystemUntilChosen() {
        let d = defaults()
        #expect(AppLanguage.current(in: d) == .system)
        AppLanguage.english.apply(to: d)
        #expect(d.array(forKey: "AppleLanguages") as? [String] == ["en"])
        #expect(AppLanguage.current(in: d) == .english)
        AppLanguage.chinese.apply(to: d)
        #expect(d.array(forKey: "AppleLanguages") as? [String] == ["zh-Hans"])
        #expect(AppLanguage.current(in: d) == .chinese)
        AppLanguage.system.apply(to: d)
        #expect(AppLanguage.current(in: d) == .system)
    }
}

/// 全应用一种日期写法：本地化的中等长度日期。中文界面、美国地区时数字日期会写成"11/28/2025"，这种不会。
@Suite struct DateFormatTests {
    let date = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2025, month: 11, day: 28, hour: 14, minute: 5))!

    @Test func datesUseTheLocalizedMediumStyle() {
        #expect(formatDate(date, locale: Locale(identifier: "zh-Hans_US")) == "2025年11月28日")
        #expect(formatDate(date, locale: Locale(identifier: "zh-Hans_CN")) == "2025年11月28日")
        #expect(formatDate(date, locale: Locale(identifier: "en_US")) == "Nov 28, 2025")
    }

    @Test func dateTimesStartWithTheSameDate() {
        for id in ["zh-Hans_US", "en_US", "en_GB"] {
            let locale = Locale(identifier: id)
            #expect(formatDateTime(date, locale: locale).hasPrefix(formatDate(date, locale: locale)))
            #expect(formatDateTime(date, locale: locale) != formatDate(date, locale: locale))
        }
    }
}
