import DeepCleanCore
import Foundation

// macslim：在终端里扫描磁盘，只输出，不改动任何文件。清理在 Mac瘦身 应用里做。

let app = Bundle.main.executableURL.flatMap(CommandLineTool.appBundle(containing:)).flatMap { Bundle(url: $0) }
if let app { localizationBundle = app }

switch CommandLineTool.parse(Array(CommandLine.arguments.dropFirst())) {
case .help:
    print(CommandLineTool.usage())
case .version:
    print("macslim \(app?.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev")")
case .invalid(let argument):
    FileHandle.standardError.write(Data((CommandLineTool.unknownOption(argument) + "\n").utf8))
    exit(2)
case .scan(let showPaths):
    let setup: (env: ScanEnvironment, scanner: DeepCleanCore.Scanner)
    do {
        setup = try CommandLineTool.scanSetup()
    } catch {
        FileHandle.standardError.write(Data((CommandLineTool.message(for: error) + "\n").utf8))
        exit(1)
    }
    let env = setup.env
    let policy = ProtectionPolicy(home: env.home, applicationsDirs: env.applicationsDirs)
    let result = await setup.scanner.scan(env: env, basePolicy: policy)
    print(CommandLineTool.report(result, home: env.home, running: env.runningBundleIDs,
                                 showPaths: showPaths, hasFullDiskAccess: env.hasFullDiskAccess))
}
