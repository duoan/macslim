import Foundation

/// 苹果自带应用在这台 Mac 上的数据。应用本身在系统卷上删不掉，数据可以一键删掉（先进废纸篓）。
public struct AppleAppData: Identifiable, Sendable {
    public var id: String
    public var name: String
    public var paths: [URL]
    public var bytes: Int64
    /// 删了会怎样，一句话。
    public var consequence: String

    public var item: CleanItem {
        CleanItem(ruleID: "appleApp.\(id)", title: tr("\(name) 的数据"), category: .apps, safety: .review,
                  action: .trash, paths: paths, bytes: bytes, ownerBundleIDs: [id], consequence: consequence)
    }
}

public enum AppleApps {
    struct Definition {
        var id: String
        var name: String
        /// 删这些路径（`*` 不匹配点开头的名字，容器的元数据留着）。文件夹本身尽量留着，只删里面的东西。
        var patterns: [String]
        var consequence: String
    }

    static var definitions: [Definition] {
        [
            Definition(id: "com.apple.mail", name: tr("邮件"),
                       patterns: ["~/Library/Mail/*",
                                  "~/Library/Containers/com.apple.mail/Data/Library/Mail Downloads/*",
                                  "~/Library/Containers/com.apple.mail/Data/Library/Caches/*"],
                       consequence: tr("这台 Mac 上的所有邮件、附件、邮件规则和签名都会删掉。iCloud、Gmail、Exchange 这类账户的邮件还在服务器上，下次打开邮件会重新下载；POP 账户和\"我的 Mac 上\"的邮件只有这一份")),
            Definition(id: "com.apple.MobileSMS", name: tr("信息"),
                       patterns: ["~/Library/Messages/*",
                                  "~/Library/Containers/com.apple.MobileSMS/Data/Library/Caches/*"],
                       consequence: tr("这台 Mac 上的所有聊天记录和附件都会删掉。iPhone 上的不受影响")),
            Definition(id: "com.apple.Music", name: tr("音乐"),
                       patterns: ["~/Music/Music", "~/Music/iTunes", "~/Library/Caches/com.apple.Music/*"],
                       consequence: tr("音乐资料库和这台 Mac 上的所有歌都会删掉，包括你自己导入的。Apple Music 里的和买过的可以重新下载")),
            Definition(id: "com.apple.podcasts", name: tr("播客"),
                       patterns: ["~/Library/Group Containers/243LU875E5.groups.com.apple.podcasts/*",
                                  "~/Library/Containers/com.apple.podcasts/Data/Library/Caches/*"],
                       consequence: tr("下载的节目、订阅和收听记录都会删掉。用 Apple 账户同步过的，下次打开播客会同步回来")),
            Definition(id: "com.apple.TV", name: tr("视频"),
                       patterns: ["~/Movies/TV", "~/Library/Containers/com.apple.TV/Data/Library/Caches/*"],
                       consequence: tr("这台 Mac 上下载的电影和剧集都会删掉，包括你自己导入的视频。买过的可以重新下载")),
        ]
    }

    /// 只读：列出有数据的苹果应用和各自的大小。
    public static func scan(home: URL) -> [AppleAppData] {
        definitions.compactMap { d in
            let paths = d.patterns.flatMap { PathPattern.expand($0, home: home) }
            let bytes = paths.reduce(Int64(0)) { $0 + DiskUsage.allocatedSize(of: $1).bytes }
            guard !paths.isEmpty, bytes > 0 else { return nil }
            return AppleAppData(id: d.id, name: d.name, paths: paths, bytes: bytes, consequence: d.consequence)
        }
    }

    public enum Result: Sendable {
        /// failed：没删的东西，一条一句话：没能移到废纸篓的路径和原因（比如没有完全磁盘访问权限），或者应用还开着。
        case done(freed: Int64, failed: [String])
        /// 应用没能退出（可能有没保存的东西），什么都没删。
        case stillRunning
    }

    /// 先退出应用（开着的时候删，它会马上重新建、甚至写坏），再把数据移到废纸篓。删完不重新打开，不然它又开始下载。
    public static func remove(_ app: AppleAppData, quitter: any AppQuitting, cleaner: Cleaner) async -> Result {
        if quitter.isRunning(app.id), await !quitter.quit(app.id) { return .stillRunning }
        let report = await cleaner.clean([app.item], origin: .appData)
        let failed = report.outcomes.flatMap { outcome -> [String] in
            switch outcome.status {
            case .done: []
            case .partial(_, let failures):
                failures.map { "\(($0.url.path as NSString).abbreviatingWithTildeInPath)：\($0.reason)" }
            case .failed(let why): [why]
            // 退出应用和清理前的检查问的不是同一个来源（假家目录里退出是空操作），这时应用其实还开着
            case .skipped(.appRunning): [tr("\(app.name)正在运行，没有删")]
            case .skipped: [tr("受保护，没有删")]
            }
        }
        return .done(freed: report.bytes, failed: failed)
    }
}
