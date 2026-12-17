import Foundation

/// 在别的页面清理、卸载、恢复之后，一键瘦身的结果会过时。这里是更新结果用到的几件小事。
extension CleanItem {
    /// 要移到废纸篓、但路径一个都不在了（多半在别的页面已经清掉了）。
    /// 跑命令的（brew cleanup 之类）从路径看不出来，一律当作还在。
    public var isGone: Bool {
        guard case .trash = action else { return false }
        // 查不了（上一层读不到）的不算不在：留给清理时报"读不到"
        return paths.allSatisfy(FileSystem.isMissing)
    }
}

extension ScanResult {
    /// 先把整个已经不在的项目拿掉（只查文件在不在，很快），完整的结果等重新扫描。
    public func droppingGoneItems() -> ScanResult {
        var copy = self
        copy.items = items.filter { !$0.isGone }
        return copy
    }

    /// 重新扫描后的勾选：以前就有的项目照用户原来的勾法，新冒出来的按建议勾；关联应用正在运行的不勾。
    /// - known：重新扫描前列出来的项目。
    public func selection(keeping previous: Set<CleanItem.ID>, known: Set<CleanItem.ID>,
                          running: Set<String>) -> Set<CleanItem.ID> {
        Set(items.filter { item in
            guard item.runningOwners(in: running).isEmpty else { return false }
            return known.contains(item.id) ? previous.contains(item.id) : item.isDefaultSelected(running: running)
        }.map(\.id))
    }
}
