import Foundation
import Testing
@testable import DeepCleanCore

@Suite struct PathPatternTests {
    @Test func expandsTildeAndLiteral() throws {
        let h = try TempHome()
        try h.dir("Library/Logs")
        #expect(paths(PathPattern.expand("~/Library/Logs", home: h.root)) == [h.url("Library/Logs").path])
        #expect(PathPattern.expand("~/Library/Nope", home: h.root).isEmpty)
    }

    @Test func starMatchesEachChildSorted() throws {
        let h = try TempHome()
        let chrome = "Library/Application Support/Google/Chrome"
        try h.file("\(chrome)/Profile 1/Cache/a")
        try h.file("\(chrome)/Default/Cache/a")
        try h.dir("\(chrome)/OptGuideOnDeviceModel")
        let found = PathPattern.expand("~/\(chrome)/*/Cache", home: h.root)
        #expect(paths(found) == [h.url("\(chrome)/Default/Cache").path, h.url("\(chrome)/Profile 1/Cache").path])
    }

    @Test func starSkipsHiddenNames() throws {
        let h = try TempHome()
        try h.dir(".cache/uv")
        try h.file(".cache/.DS_Store")
        #expect(paths(PathPattern.expand("~/.cache/*", home: h.root)) == [h.url(".cache/uv").path])
    }

    @Test func starDoesNotDescendIntoSymlinkedDirs() throws {
        let h = try TempHome()
        let outside = try h.dir("outside")
        try h.file("outside/Cache/a")
        try h.file("Chrome/Default/Cache/a")
        try h.symlink("Chrome/Link", to: outside)
        #expect(paths(PathPattern.expand("~/Chrome/*/Cache", home: h.root)) == [h.url("Chrome/Default/Cache").path])
    }
}
