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
