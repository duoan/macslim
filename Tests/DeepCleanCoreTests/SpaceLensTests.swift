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
        let (nodes, unreadable, _) = await SpaceLens.children(of: h.root)
        #expect(nodes.map(\.name) == ["b", "c.bin", "a"])
        #expect(nodes.map(\.canDrillIn) == [true, false, true])
        #expect(unreadable.isEmpty)
    }

    /// 整个磁盘：/dev、自动挂载的 /home /net、外接盘 /Volumes 不量（会卡住或者重复算）。
    @Test func skipsListedPaths() async throws {
        let h = try TempHome()
        try h.file("Users/me/a.bin", bytes: 100_000)
        try h.file("Volumes/External/b.bin", bytes: 100_000)
        let (nodes, _, _) = await SpaceLens.children(of: h.root, skipping: [h.url("Volumes").path])
        #expect(nodes.map(\.name) == ["Users"])
    }

    /// macOS 上 /、/System、/System/Volumes/Data 报的设备号一样，"不跨卷"拦不住：
    /// 要跳过的路径在任何一层都得跳过，不然 /System 会把整个数据卷再算一遍。
    @Test func skippedPathsAreSkippedAtAnyDepth() async throws {
        let h = try TempHome()
        try h.file("System/Library/core.bin", bytes: 100_000)
        try h.file("System/Volumes/Data/Users/me/huge.bin", bytes: 900_000)
        let (nodes, _, _) = await SpaceLens.children(of: h.root, skipping: [h.url("System/Volumes").path])
        let system = try #require(nodes.first { $0.name == "System" })
        #expect(system.bytes >= 100_000)
        #expect(system.bytes < 900_000)
    }

    /// 量完一个就先显示一个，不用等整个磁盘量完。
    @Test func reportsEachChildAsItFinishes() async throws {
        let h = try TempHome()
        try h.file("a/x.bin", bytes: 10_000)
        try h.file("b/x.bin", bytes: 20_000)
        try h.file("c/x.bin", bytes: 30_000)
        let calls = Calls()
        _ = await SpaceLens.children(of: h.root, progressInterval: .zero) { done, pending in
            await calls.add(done.count, pending.count)
        }
        let seen = await calls.list
        #expect(seen.map(\.0) == [1, 2, 3])
        #expect(seen.map(\.1) == [2, 1, 0])
    }

    actor Calls {
        var list: [(Int, Int)] = []
        func add(_ done: Int, _ pending: Int) { list.append((done, pending)) }
    }

    /// 整个磁盘的地图每一层都跳过这些路径：点进 /System 时不列出、不量 /System/Volumes
    /// （它和 / 报的设备号一样，会把数据卷再算一遍，又慢又多出一百多 GB）。测试家目录的地图不跳过。
    @Test func diskMapSkipsAtEveryLevel() async throws {
        #expect(SpaceLens.skips(mapRoot: URL(filePath: "/", directoryHint: .isDirectory)) == SpaceLens.diskRootSkips)
        #expect(SpaceLens.skips(mapRoot: URL(filePath: "/")) == SpaceLens.diskRootSkips)
        let h = try TempHome()
        #expect(SpaceLens.skips(mapRoot: h.root).isEmpty)
        try h.file("System/Library/core.bin", bytes: 100_000)
        try h.file("System/Volumes/Data/Users/me/huge.bin", bytes: 900_000)
        let (nodes, _, _) = await SpaceLens.children(of: h.url("System"), skipping: [h.url("System/Volumes").path])
        #expect(nodes.map(\.name) == ["Library"])
    }

    /// 空文件、空文件夹、读不到的文件夹是 0 字节：环形图里不画，也不合成一块 0 字节的"其他"；
    /// 点到最末尾也不会落在看不见的一块上。
    @Test func zeroByteChildrenGetNoSlice() {
        let s = SpaceLens.slices([node("a", 100), node("empty", 0)])
        #expect(s.map(\.name) == ["a"])
        #expect(SpaceLens.slice(atFraction: 1.0, in: s)?.name == "a")
        let many = (1...15).map { node("n\($0)", 1_000) } + [node("empty", 0)]
        #expect(!SpaceLens.slices(many).contains { $0.bytes == 0 })
        #expect(SpaceLens.slices([node("empty", 0)]).isEmpty)
        let given = [SpaceSlice(id: "a", name: "a", bytes: 100, node: nil), SpaceSlice(id: "z", name: "z", bytes: 0, node: nil)]
        #expect(SpaceLens.slice(atFraction: 1.0, in: given)?.id == "a")
    }

    @Test func emptyFoldersAreNotListed() {
        let listed = SpaceLens.listed([node("big", 500), node("cache", 0), node("small", 1), node("npm", 0)])
        #expect(listed.map(\.name) == ["big", "small"])
        #expect(SpaceLens.listed([node("cache", 0)]).isEmpty)
    }

    @Test func diskRootSkipsTheMirrorEntries() {
        for path in ["/.nofollow", "/.resolve", "/.vol", "/System/Volumes", "/dev", "/Volumes"] {
            #expect(SpaceLens.diskRootSkips.contains(path))
        }
    }

    /// 读不到的（快照、系统保留、没权限的）合成一块灰色，加起来正好是磁盘已用的空间。
    @Test func hiddenSpaceIsItsOwnSlice() {
        let slices = SpaceLens.slices([node("Users", 600), node("System", 300)], hidden: 100)
        #expect(slices.map(\.bytes) == [600, 300, 100])
        #expect(slices.last?.node == nil)
        #expect(slices.last?.id == SpaceLens.hiddenSliceID)
        #expect(SpaceLens.slices([node("Users", 600)], hidden: 0).count == 1)
    }

    /// 点环形图：从 12 点钟方向顺时针，按点到的位置找到那一块。
    @Test func clickPositionPicksTheSlice() {
        let slices = SpaceLens.slices([node("Users", 600), node("System", 300)], hidden: 100)
        #expect(SpaceLens.slice(atFraction: 0.1, in: slices)?.name == "Users")
        #expect(SpaceLens.slice(atFraction: 0.65, in: slices)?.name == "System")
        #expect(SpaceLens.slice(atFraction: 0.95, in: slices)?.id == SpaceLens.hiddenSliceID)
        #expect(SpaceLens.slice(atFraction: 0.5, in: []) == nil)
    }

    /// "家目录"按钮：从磁盘根一路点进家目录要经过的每一层。
    @Test func stepsFromRootToHome() {
        #expect(SpaceLens.steps(from: URL(filePath: "/"), to: URL(filePath: "/Users/me")).map(\.path) == ["/Users", "/Users/me"])
        #expect(SpaceLens.steps(from: URL(filePath: "/Users/me"), to: URL(filePath: "/Users/me")).isEmpty)
        #expect(SpaceLens.steps(from: URL(filePath: "/tmp/x"), to: URL(filePath: "/Users/me")).isEmpty)
    }

    /// 面包屑放不下时：留根、上一层和当前这一层，中间的收进"…"菜单（按从上到下的顺序）。
    @Test func collapsedBreadcrumbKeepsRootParentAndCurrent() {
        let deep = SpaceLens.breadcrumb(depth: 6, collapsed: true)
        #expect(deep.leading == [0])
        #expect(deep.hidden == [1, 2, 3, 4])
        #expect(deep.trailing == [5, 6])
        let three = SpaceLens.breadcrumb(depth: 3, collapsed: true)
        #expect(three == SpaceBreadcrumb(leading: [0], hidden: [1], trailing: [2, 3]))
    }

    /// 没有中间层可收（根、上一层、当前）或者放得下时，每一层都直接显示，没有菜单。
    @Test func breadcrumbShowsEveryLevelWhenNothingToHide() {
        for depth in 0...2 {
            #expect(SpaceLens.breadcrumb(depth: depth, collapsed: true)
                == SpaceBreadcrumb(leading: Array(0...depth), hidden: [], trailing: []))
        }
        #expect(SpaceLens.breadcrumb(depth: 6, collapsed: false)
            == SpaceBreadcrumb(leading: Array(0...6), hidden: [], trailing: []))
    }

    @Test func includesHiddenFolders() async throws {
        let h = try TempHome()
        try h.file(".cache/blob", bytes: 100_000)
        let (nodes, _, _) = await SpaceLens.children(of: h.root)
        #expect(nodes.map(\.name) == [".cache"])
    }

    @Test func packageNotDrillable() async throws {
        let h = try TempHome()
        try h.file("Foo.app/Contents/MacOS/Foo", bytes: 100_000)
        let (nodes, _, _) = await SpaceLens.children(of: h.root)
        #expect(nodes.first?.isPackage == true)
        #expect(nodes.first?.canDrillIn == false)
        #expect((nodes.first?.bytes ?? 0) >= 100_000)
    }

    @Test func symlinkIsNotFollowed() async throws {
        let h = try TempHome()
        let outside = try TempHome()
        try outside.file("huge.bin", bytes: 300_000)
        try h.symlink("link", to: outside.root)
        let (nodes, _, _) = await SpaceLens.children(of: h.root)
        #expect(nodes.map(\.canDrillIn) == [false])
        #expect((nodes.first?.bytes ?? .max) < 100_000)
    }

    @Test func unreadableChildIsReported() async throws {
        let h = try TempHome()
        try h.file("locked/inner/secret.bin", bytes: 10_000)
        try h.file("open.bin", bytes: 10_000)
        try h.chmod("locked/inner", 0o000)
        let (nodes, unreadable, _) = await SpaceLens.children(of: h.root)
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

    // MARK: 空的、读不到的、不在了的

    /// 在别处删掉的文件夹：说它不在了，不是没有权限。
    @Test func deletedFolderIsGoneNotUnreadable() async throws {
        let h = try TempHome()
        try h.file("a/x.bin", bytes: 10_000)
        try FileManager.default.removeItem(at: h.url("a"))
        let (nodes, unreadable, gone) = await SpaceLens.children(of: h.url("a"))
        #expect(nodes.isEmpty)
        #expect(unreadable.isEmpty)
        #expect(gone)
        #expect(SpaceLens.emptyState(nodes: nodes, unreadable: unreadable, gone: gone) == .gone)
    }

    /// 删掉以后路径还要认得出在谁里面：临时目录在 /private/var 下，系统把还在的路径写成 /var、删掉的写成 /private/var。
    @Test func deletedFolderIsStillInsideItsParent() async throws {
        let h = try TempHome()
        try h.file("QA/del2/sub/x.bin", bytes: 100_000)
        try h.file("QA/del2/keep.bin", bytes: 10_000)
        let qa = try #require(await SpaceLens.children(of: h.root).nodes.first { $0.name == "QA" })
        let del2 = try #require(await SpaceLens.children(of: qa.url).nodes.first { $0.name == "del2" })
        let level = await SpaceLens.children(of: del2.url).nodes
        let sub = try #require(level.first { $0.name == "sub" })
        try FileManager.default.removeItem(at: sub.url)
        #expect(SpaceLens.isInside(sub.url, del2.url))
        #expect(SpaceLens.isInside(sub.url, qa.url))
        #expect(SpaceLens.adjusting(level, for: sub.url, by: -sub.bytes, removing: true).map(\.name) == ["keep.bin"])
        #expect(SpaceLens.samePath(sub.url.deletingLastPathComponent(), del2.url))
    }

    /// 整个磁盘那一层：/var 是指向 /private/var 的链接（不是文件夹），变化要加在 /private 上。
    @Test func adjustingAtDiskRootSkipsTheVarLink() {
        let root = [SpaceNode(url: URL(filePath: "/private"), name: "private", bytes: 5_000, isDirectory: true, isPackage: false),
                    SpaceNode(url: URL(filePath: "/var"), name: "var", bytes: 0, isDirectory: false, isPackage: false)]
        let changed = URL(filePath: "/private/var/folders/x", directoryHint: .isDirectory)
        let adjusted = SpaceLens.adjusting(root, for: changed, by: -1_000)
        #expect(adjusted.first { $0.name == "private" }?.bytes == 4_000)
        #expect(adjusted.first { $0.name == "var" }?.bytes == 0)
    }

    @Test func unreadableFolderIsNotGone() async throws {
        let h = try TempHome()
        try h.file("locked/x.bin", bytes: 10_000)
        try h.chmod("locked", 0o000)
        let (nodes, unreadable, gone) = await SpaceLens.children(of: h.url("locked"))
        #expect(!gone)
        #expect(unreadable.map(\.lastPathComponent) == ["locked"])
        #expect(SpaceLens.emptyState(nodes: nodes, unreadable: unreadable, gone: gone) == .unreadable)
    }

    /// 真的什么都没有才说"这个文件夹是空的"；有东西、只是都不占空间（空文件、空文件夹），换一种说法。
    @Test func emptyFolderVersusNothingTakingSpace() async throws {
        let h = try TempHome()
        try h.dir("empty")
        let empty = await SpaceLens.children(of: h.url("empty"))
        #expect(SpaceLens.emptyState(nodes: empty.nodes, unreadable: empty.unreadable, gone: empty.gone) == .empty)

        try h.file("zeros/blank.txt", bytes: 0)
        try h.dir("zeros/sub")
        let zeros = await SpaceLens.children(of: h.url("zeros"))
        #expect(zeros.nodes.count == 2)
        #expect(SpaceLens.emptyState(nodes: zeros.nodes, unreadable: zeros.unreadable, gone: zeros.gone) == .nothingTakesSpace)

        try h.file("full/data.bin", bytes: 10_000)
        let full = await SpaceLens.children(of: h.url("full"))
        #expect(SpaceLens.emptyState(nodes: full.nodes, unreadable: full.unreadable, gone: full.gone) == nil)
        // 整个磁盘那一层只有读不到的部分，也照样画出来
        #expect(SpaceLens.emptyState(nodes: [], unreadable: [], gone: false, hidden: 1_000) == nil)
    }

    /// 只放着符号链接的文件夹（比如 ~/.local/bin）不是空的：链接不占空间，但它们在。
    @Test func folderWithOnlySymlinksIsNotEmpty() async throws {
        let h = try TempHome()
        let target = try h.file("tools/real-tool", bytes: 50_000)
        try h.symlink("bin/tool", to: target)
        let (nodes, unreadable, gone) = await SpaceLens.children(of: h.url("bin"))
        #expect(nodes.map(\.name) == ["tool"])
        let state = SpaceLens.emptyState(nodes: nodes, unreadable: unreadable, gone: gone)
        #expect(state != .empty)
        #expect(state == .nothingTakesSpace || state == nil)
    }

    /// 点进去的那一层不在了：退回到还在的最近一层。
    @Test func backUpToNearestExistingFolder() throws {
        let h = try TempHome()
        try h.dir("a/b/c")
        let stack = [h.url("a"), h.url("a/b"), h.url("a/b/c")]
        #expect(SpaceLens.existing(stack) == stack)
        try FileManager.default.removeItem(at: h.url("a/b"))
        #expect(SpaceLens.existing(stack) == [h.url("a")])
        try FileManager.default.removeItem(at: h.url("a"))
        #expect(SpaceLens.existing(stack).isEmpty)
    }

    /// 重新计算一层时，它下面各层的缓存过时了（要重新量）；旁边的和上面的不算在里面。
    @Test func foldersInsideARemeasuredFolder() {
        let folder = URL(filePath: "/u/Library/Caches", directoryHint: .isDirectory)
        for inside in ["/u/Library/Caches/x", "/u/Library/Caches/x/y"] {
            #expect(SpaceLens.isInside(URL(filePath: inside, directoryHint: .isDirectory), folder), "\(inside)")
        }
        for outside in ["/", "/u", "/u/Library", "/u/Library/Caches", "/u/Library/Cache", "/u/Library/CachesOld", "/v"] {
            #expect(!SpaceLens.isInside(URL(filePath: outside, directoryHint: .isDirectory), folder), "\(outside)")
        }
    }

    /// 上面各层不用重新量（整个磁盘要量很久）：把这一层变了多少加到路过它的那一项上，再重新排序。
    @Test func ancestorsAreAdjustedByTheChange() {
        let caches = URL(filePath: "/u/Library/Caches", directoryHint: .isDirectory)
        let library = [node("Caches", 0), node("Logs", 0)].enumerated().map { i, n in
            SpaceNode(url: URL(filePath: "/u/Library/" + n.name), name: n.name, bytes: i == 0 ? 900 : 300,
                      isDirectory: true, isPackage: false)
        }
        let shrunk = SpaceLens.adjusting(library, for: caches, by: -800)
        #expect(shrunk.map(\.name) == ["Logs", "Caches"])
        #expect(shrunk.map(\.bytes) == [300, 100])
        // 再上一层：路过 Caches 的是 Library 这一项
        let home = [SpaceNode(url: URL(filePath: "/u/Library"), name: "Library", bytes: 1200, isDirectory: true, isPackage: false),
                    SpaceNode(url: URL(filePath: "/u/Movies"), name: "Movies", bytes: 500, isDirectory: true, isPackage: false)]
        #expect(SpaceLens.adjusting(home, for: caches, by: -800).map(\.bytes) == [500, 400])
        // 不会变成负数；在别处删掉了的那一项直接去掉
        #expect(SpaceLens.adjusting(library, for: caches, by: -5000).first { $0.name == "Caches" }?.bytes == 0)
        #expect(SpaceLens.adjusting(library, for: caches, by: -900, removing: true).map(\.name) == ["Logs"])
        // 不相干的路径：原样
        #expect(SpaceLens.adjusting(home, for: URL(filePath: "/v/x"), by: -100) == home)
    }

    /// /private/var/folders 在 /private 里面（standardizedFileURL 会把前一个写成 /var/folders，后一个不变）。
    @Test func privateVarIsInsidePrivate() {
        #expect(SpaceLens.isInside(URL(filePath: "/private/var/folders"), URL(filePath: "/private")))
    }

    /// 测试家目录里的空间地图（DEEPCLEAN_HOME 是 /var/… 或 /tmp/…，列出来的子项却写成 /private/var/…）：
    /// 在别处删掉的文件夹也要算在列出它的那一层里面，不然上面几层不会把它去掉（留着旧的大小）。
    @Test func goneChildIsInsideTheLevelThatListsIt() async throws {
        let h = try TempHome()
        try h.file("a/b/data", bytes: 10_000)
        let top = await SpaceLens.children(of: h.root)
        let a = try #require(top.nodes.first { $0.name == "a" })
        let level = await SpaceLens.children(of: a.url)
        let b = try #require(level.nodes.first { $0.name == "b" })
        try FileManager.default.removeItem(at: h.url("a/b"))
        let rescan = await SpaceLens.children(of: b.url)
        #expect(rescan.gone)
        #expect(SpaceLens.isInside(b.url, a.url), "a=\(a.url.path) b=\(b.url.path)")
        #expect(SpaceLens.isInside(b.url, h.root), "root=\(h.root.path) b=\(b.url.path)")
    }

    /// 整个磁盘那一层重新量 /private/var/folders：改的是 /private 那一项，不是指向它的 /var 链接。
    @Test func adjustingAtDiskRootHitsPrivateNotVarSymlink() {
        let nodes = [
            SpaceNode(url: URL(filePath: "/private"), name: "private", bytes: 1_000, isDirectory: true, isPackage: false),
            SpaceNode(url: URL(filePath: "/var"), name: "var", bytes: 0, isDirectory: false, isPackage: false),
        ]
        let adjusted = SpaceLens.adjusting(nodes, for: URL(filePath: "/private/var/folders"), by: -400)
        #expect(adjusted.first { $0.name == "private" }?.bytes == 600, "\(adjusted.map { ($0.name, $0.bytes) })")
    }

    /// 根目录、末尾的 /、只是前缀相同的名字。
    @Test func rootAndTrailingSlashes() {
        #expect(SpaceLens.isInside(URL(filePath: "/Users"), URL(filePath: "/")))
        #expect(!SpaceLens.isInside(URL(filePath: "/"), URL(filePath: "/")))
        #expect(SpaceLens.isInside(URL(filePath: "/a/b/"), URL(filePath: "/a/")))
        #expect(!SpaceLens.isInside(URL(filePath: "/a/"), URL(filePath: "/a")))
        #expect(!SpaceLens.isInside(URL(filePath: "/ab"), URL(filePath: "/a")))
        let nodes = [SpaceNode(url: URL(filePath: "/a/b/", directoryHint: .isDirectory), name: "b", bytes: 10, isDirectory: true, isPackage: false)]
        #expect(SpaceLens.adjusting(nodes, for: URL(filePath: "/a/b"), by: 0, removing: true).isEmpty)
        #expect(SpaceLens.adjusting(nodes, for: URL(filePath: "/a/b/c"), by: -50).first?.bytes == 0)
        #expect(SpaceLens.emptyState(nodes: [], unreadable: [], gone: false, hidden: 5) == nil)
        let zero = SpaceNode(url: URL(filePath: "/a/z"), name: "z", bytes: 0, isDirectory: true, isPackage: false)
        #expect(SpaceLens.emptyState(nodes: [zero], unreadable: [URL(filePath: "/a/z/x")], gone: false) == .unreadable)
        #expect(SpaceLens.emptyState(nodes: [zero], unreadable: [], gone: false) == .nothingTakesSpace)
    }

    /// 同一个位置的几种写法：/var 和 /private/var、..、é 合成不合成；名字只是开头一样的不算。
    @Test func samePathForms() {
        func u(_ p: String) -> URL { URL(filePath: p) }
        #expect(SpaceLens.samePath(u("/var/folders/x"), u("/private/var/folders/x/")))
        #expect(SpaceLens.samePath(u("/tmp/a/../b"), u("/private/tmp/b")))
        #expect(SpaceLens.samePath(u("/Users/q/Caf\u{E9}"), u("/Users/q/Cafe\u{301}")))
        #expect(!SpaceLens.samePath(u("/Users/q/private/var/x"), u("/Users/q/var/x")))
        #expect(SpaceLens.isInside(u("/var/x"), u("/private")))
        #expect(SpaceLens.isInside(u("/"), u("/")) == false)
        #expect(SpaceLens.isInside(u("/a"), u("/")))
        #expect(!SpaceLens.isInside(u("/Users/q/privatestuff/x"), u("/Users/q/private")))
    }

    /// APFS 默认不分大小写：规则里写的 Homebrew 和地图列出来的 homebrew 是同一个文件夹，地图要跟着减。
    @Test func adjustingIgnoresCaseLikeTheDisk() {
        let node = SpaceNode(url: URL(filePath: "/Users/q/Library/Caches/homebrew"), name: "homebrew", bytes: 100,
                             isDirectory: true, isPackage: false)
        let adjusted = SpaceLens.adjusting([node], for: URL(filePath: "/Users/q/Library/Caches/Homebrew/downloads"), by: -60)
        #expect(adjusted.first?.bytes == 40)
        #expect(SpaceLens.samePath(URL(filePath: "/Users/q/Caf\u{C9}"), URL(filePath: "/users/Q/cafe\u{301}")))
    }

    /// 减不到 0 以下；文件不会"包含"别的路径。
    @Test func adjustingNeverGoesNegativeAndFilesDoNotAbsorb() {
        let file = SpaceNode(url: URL(filePath: "/q/a"), name: "a", bytes: 10, isDirectory: false, isPackage: false)
        let dir = SpaceNode(url: URL(filePath: "/q/b"), name: "b", bytes: 10, isDirectory: true, isPackage: false)
        #expect(SpaceLens.adjusting([file, dir], for: URL(filePath: "/q/a/x"), by: -5).map(\.bytes) == [10, 10])
        #expect(SpaceLens.adjusting([file, dir], for: URL(filePath: "/q/b/x"), by: -50).first { $0.name == "b" }?.bytes == 0)
    }
}
