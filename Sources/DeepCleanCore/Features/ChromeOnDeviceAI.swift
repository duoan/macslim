import Foundation

/// Chrome 的端侧 AI（Gemini Nano，约 4 GB）。Chrome 设置里"端侧 AI"开关写的是 Local State 里的这个偏好；
/// 关掉后 Chrome 会删掉模型、不再下载。只删文件夹没用，Chrome 会再下载回来。
public struct ChromeOnDeviceAI: Sendable {
    public static let bundleID = "com.google.Chrome"
    static let prefPath = ["optimization_guide", "on_device_foundational_model_user_settings"]

    public let home: URL

    public init(home: URL) {
        self.home = home
    }

    var chromeDir: URL { home.appending(path: "Library/Application Support/Google/Chrome", directoryHint: .isDirectory) }
    public var localState: URL { chromeDir.appending(path: "Local State", directoryHint: .notDirectory) }
    public var modelDir: URL { chromeDir.appending(path: "OptGuideOnDeviceModel", directoryHint: .isDirectory) }

    /// 装了 Chrome（有用户数据目录）。
    public var isPresent: Bool { FileSystem.lexists(localState) }

    /// 用户已经在 Chrome 里关掉端侧 AI（偏好明确为 false）。
    public var isDisabled: Bool {
        guard let data = try? Data(contentsOf: localState),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let section = json[Self.prefPath[0]] as? [String: Any],
              let value = section[Self.prefPath[1]] as? Bool else { return false }
        return value == false
    }

    /// 把开关关掉（Chrome 必须已经退出，否则它退出时会把 Local State 写回去）。原文件先备份到 backupDir。
    public func disable(backupDir: URL) throws {
        let data = try Data(contentsOf: localState)
        guard var json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: localState.path])
        }
        try FileManager.default.createDirectory(at: backupDir, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        try data.write(to: backupDir.appending(path: "Chrome Local State \(stamp).json"))
        var section = json[Self.prefPath[0]] as? [String: Any] ?? [:]
        section[Self.prefPath[1]] = false
        json[Self.prefPath[0]] = section
        let out = try JSONSerialization.data(withJSONObject: json, options: [.withoutEscapingSlashes])
        try out.write(to: localState, options: .atomic)
    }
}
