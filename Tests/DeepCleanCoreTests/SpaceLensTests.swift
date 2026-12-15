import Foundation
import Testing
@testable import DeepCleanCore

@Suite struct SpaceLensTests {
    private func node(_ name: String, _ bytes: Int64) -> SpaceNode {
        SpaceNode(url: URL(filePath: "/x/\(name)"), name: name, bytes: bytes, isDirectory: true, isPackage: false)
    }

    @Test func childrenSortedBySizeDesc() async throws {
        let h = try TempHome()
        try h.file("a/small.bin", bytes: 10_000)
        try h.file("b/big.bin", bytes: 100_000)
        try h.file("c.bin", bytes: 50_000)
        let (nodes, unreadable) = await SpaceLens.children(of: h.root)
        #expect(nodes.map(\.name) == ["b", "c.bin", "a"])
        #expect(nodes.map(\.canDrillIn) == [true, false, true])
        #expect(unreadable.isEmpty)
    }

    @Test func includesHiddenFolders() async throws {
        let h = try TempHome()
        try h.file(".cache/blob", bytes: 100_000)
        let (nodes, _) = await SpaceLens.children(of: h.root)
        #expect(nodes.map(\.name) == [".cache"])
    }

    @Test func packageNotDrillable() async throws {
        let h = try TempHome()
        try h.file("Foo.app/Contents/MacOS/Foo", bytes: 100_000)
        let (nodes, _) = await SpaceLens.children(of: h.root)
        #expect(nodes.first?.isPackage == true)
        #expect(nodes.first?.canDrillIn == false)
        #expect((nodes.first?.bytes ?? 0) >= 100_000)
    }

    @Test func symlinkIsNotFollowed() async throws {
        let h = try TempHome()
        let outside = try TempHome()
        try outside.file("huge.bin", bytes: 300_000)
        try h.symlink("link", to: outside.root)
        let (nodes, _) = await SpaceLens.children(of: h.root)
        #expect(nodes.map(\.canDrillIn) == [false])
        #expect((nodes.first?.bytes ?? .max) < 100_000)
    }

    @Test func unreadableChildIsReported() async throws {
        let h = try TempHome()
        try h.file("locked/inner/secret.bin", bytes: 10_000)
        try h.file("open.bin", bytes: 10_000)
        try h.chmod("locked/inner", 0o000)
        let (nodes, unreadable) = await SpaceLens.children(of: h.root)
        #expect(Set(nodes.map(\.name)) == ["locked", "open.bin"])
        #expect(unreadable.map(\.lastPathComponent) == ["inner"])
    }

    @Test func slicesGroupRemainderIntoOther() {
        let nodes = (1...15).map { node("n\($0)", Int64(1_000 - $0)) }
        let s = SpaceLens.slices(nodes, maxSlices: 12)
        #expect(s.count == 12)
        #expect(s.last?.name == "其他")
        #expect(s.last?.node == nil)
        #expect(s.reduce(0) { $0 + $1.bytes } == nodes.reduce(0) { $0 + $1.bytes })
        #expect(Set(s.map(\.id)).count == 12)
    }

    @Test func tinyNodesGoToOther() {
        let nodes = [node("big", 10_000), node("mid", 5_000), node("t1", 10), node("t2", 20)]
        let s = SpaceLens.slices(nodes)
        #expect(s.map(\.name) == ["big", "mid", "其他"])
        #expect(s.last?.bytes == 30)
    }

    @Test func noOtherWhenEverythingFits() {
        let s = SpaceLens.slices([node("a", 3), node("b", 2), node("c", 1)])
        #expect(s.map(\.name) == ["a", "b", "c"])
    }
}
