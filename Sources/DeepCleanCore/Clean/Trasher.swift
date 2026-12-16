import Foundation

public protocol Trasher: Sendable {
    /// 把 url 移到废纸篓，返回它在废纸篓里的位置。
    func trash(_ url: URL) throws -> URL
}

/// 系统废纸篓（~/.Trash）。
public struct SystemTrasher: Trasher {
    public init() {}

    public func trash(_ url: URL) throws -> URL {
        var result: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &result)
        // 不知道它进了废纸篓的哪里，就不能记录原路径冒充废纸篓位置（以后"清空"会删掉原位置上新长出来的东西）。
        guard let result else { throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: url.path]) }
        return result as URL
    }
}

/// 移进指定目录。用于测试和 DEEPCLEAN_HOME 假家目录，绝不碰真实废纸篓。重名时在扩展名前加 " 2"、" 3"。
public struct DirectoryTrasher: Trasher {
    public let trashDirectory: URL

    public init(trashDirectory: URL) {
        self.trashDirectory = trashDirectory
    }

    public func trash(_ url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: trashDirectory, withIntermediateDirectories: true)
        let name = url.lastPathComponent
        // 文件夹（比如 PyCharm2026.2）不拆扩展名，只有文件才在扩展名前加编号。
        let ext = FileSystem.isRealDirectory(url) ? "" : (name as NSString).pathExtension
        let stem = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        var destination = trashDirectory.appending(path: name, directoryHint: .inferFromPath)
        var n = 2
        while FileSystem.lexists(destination) {
            let candidate = ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)"
            destination = trashDirectory.appending(path: candidate, directoryHint: .inferFromPath)
            n += 1
        }
        try FileManager.default.moveItem(at: url, to: destination)
        return destination
    }
}
