import Foundation
import Testing
@testable import DeepCleanCore

@Suite struct LargeFileScannerTests {
    private static let criteria: LargeFileCriteria = {
        var c = LargeFileCriteria()
        c.minBytes = 200_000
        c.staleMinBytes = 50_000
        return c
    }()

    private func scan(_ h: TempHome, ubiquity: FakeUbiquity = FakeUbiquity(), now: Date = Date(),
                      lastUsed: @escaping @Sendable (URL) -> Date? = { _ in nil }) async -> [LargeFile] {
        await LargeFileScanner(criteria: Self.criteria, ubiquity: ubiquity, lastUsed: lastUsed)
            .scan(home: h.root, policy: testPolicy(h), now: now)
    }

    @Test func findsBigFiles() async throws {
        let h = try TempHome()
        try h.file("Movies/big.mov", bytes: 300_000)
        try h.file("Movies/small.mov", bytes: 40_000)
        let found = await scan(h)
        #expect(found.map(\.url.lastPathComponent) == ["big.mov"])
        #expect((found.first?.bytes ?? 0) >= 300_000)
    }

    @Test func sortedBySizeDescending() async throws {
        let h = try TempHome()
        try h.file("Movies/a.mov", bytes: 250_000)
        try h.file("Downloads/b.zip", bytes: 400_000)
        #expect(await scan(h).map(\.url.lastPathComponent) == ["b.zip", "a.mov"])
    }

    @Test func staleMediumFilesByDate() async throws {
        let h = try TempHome()
        let now = Date()
        try h.file("Movies/old.mov", bytes: 60_000, modified: now.addingTimeInterval(-200 * 86_400))
        try h.file("Movies/new.mov", bytes: 60_000, modified: now.addingTimeInterval(-86_400))
        #expect(await scan(h, now: now).map(\.url.lastPathComponent) == ["old.mov"])
    }

    @Test func recentSpotlightUseKeepsOldFileOut() async throws {
        let h = try TempHome()
        let now = Date()
        try h.file("Movies/old.mov", bytes: 60_000, modified: now.addingTimeInterval(-200 * 86_400))
        let found = await scan(h, now: now, lastUsed: { _ in now.addingTimeInterval(-86_400) })
        #expect(found.isEmpty)
    }

    @Test func skipsLibraryAndDotDirs() async throws {
        let h = try TempHome()
        try h.file("Library/big.bin", bytes: 300_000)
        try h.file(".cache/big.bin", bytes: 300_000)
        try h.file("Movies/.hidden/big.bin", bytes: 300_000)
        try h.file("Movies/.big.bin", bytes: 300_000)
        #expect(await scan(h).isEmpty)
    }

    @Test func packageIsOneItem() async throws {
        let h = try TempHome()
        try h.file("Downloads/Foo.app/Contents/MacOS/Foo", bytes: 300_000)
        let found = await scan(h)
        #expect(found.map(\.url.lastPathComponent) == ["Foo.app"])
        #expect(found.first?.isPackage == true)
    }

    @Test func photosLibraryMarkedHard() async throws {
        let h = try TempHome()
        try h.file("Pictures/X.photoslibrary/database/Photos.sqlite", bytes: 300_000)
        let found = await scan(h)
        #expect(!found.isEmpty)
        #expect(found.allSatisfy { $0.protection == .hard })
    }

    @Test func documentsMarkedSoft() async throws {
        let h = try TempHome()
        try h.file("Documents/big.bin", bytes: 300_000)
        #expect(await scan(h).map(\.protection) == [.soft])
    }

    @Test func ubiquityFlagPassedThrough() async throws {
        let h = try TempHome()
        let cloud = try h.file("Documents/cloud.mov", bytes: 300_000)
        try h.file("Documents/local.mov", bytes: 300_000)
        let u = FakeUbiquity()
        u.ubiquitousPaths = [cloud.path]
        let found = await scan(h, ubiquity: u)
        let flags = Dictionary(uniqueKeysWithValues: found.map { ($0.url.lastPathComponent, $0.isUbiquitous) })
        #expect(flags == ["cloud.mov": true, "local.mov": false])
    }

    @Test func doesNotFollowSymlinkedFolders() async throws {
        let h = try TempHome()
        let outside = try TempHome()
        try outside.file("huge.bin", bytes: 300_000)
        try h.symlink("Movies/link", to: outside.root)
        #expect(await scan(h).isEmpty)
    }

    @Test func reportsProgress() async throws {
        let h = try TempHome()
        for i in 0..<3 { try h.file("Movies/f\(i).txt", bytes: 10) }
        let counter = Counter()
        _ = await LargeFileScanner(criteria: Self.criteria, ubiquity: FakeUbiquity(), lastUsed: { _ in nil })
            .scan(home: h.root, policy: testPolicy(h), now: Date()) { counter.set($0) }
        #expect(counter.value == 3)
    }

    @Test func evictorRecordsHistory() async throws {
        let h = try TempHome()
        let u = FakeUbiquity()
        let store = HistoryStore(fileURL: h.url("history.jsonl"))
        let file = LargeFile(url: h.url("Documents/a.mov"), bytes: 1_000, lastUsed: Date(), isPackage: false,
                             isUbiquitous: true, protection: .soft)
        let report = await Evictor(ubiquity: u, history: store).evict([file])
        #expect(u.evicted == [file.url])
        #expect(report.bytes == 1_000)
        #expect(try await store.all().map(\.kind) == [.evicted])
    }

    @Test func evictorFailureIsReportedAndLogged() async throws {
        let h = try TempHome()
        let u = FakeUbiquity()
        u.failing = true
        let store = HistoryStore(fileURL: h.url("history.jsonl"))
        let file = LargeFile(url: h.url("Documents/a.mov"), bytes: 1_000, lastUsed: Date(), isPackage: false,
                             isUbiquitous: true, protection: .soft)
        let report = await Evictor(ubiquity: u, history: store).evict([file])
        #expect(report.bytes == 0)
        guard case .failed = report.outcomes.first?.status else {
            Issue.record("expected failure, got \(String(describing: report.outcomes.first?.status))")
            return
        }
        #expect(try await store.all().map(\.kind) == [.failed])
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var _value = 0
    var value: Int { lock.withLock { _value } }
    func set(_ v: Int) { lock.withLock { _value = v } }
}
