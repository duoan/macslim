import DeepCleanCore
import Foundation

// 只读扫描报告：不会改动任何文件。

func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

let env = ScanEnvironment.live()
let policy = ProtectionPolicy(home: env.home, applicationsDirs: env.applicationsDirs)
let result = await Scanner.live().scan(env: env, basePolicy: policy)
let running = WorkspaceRunningApps().runningBundleIDs()

for category in CleanCategory.allCases {
    let items = result.items.filter { $0.category == category }
    guard !items.isEmpty else { continue }
    print("\n== \(category.displayName)  \(size(items.reduce(0) { $0 + $1.bytes }))")
    for item in items {
        let safety = item.safety == .safe ? "[建议清理]" : "[不建议]  "
        let irreversible = item.isReversible ? "" : " [无法恢复]"
        let runningOwners = item.runningOwners(in: running)
        let busy = runningOwners.isEmpty ? "" : " (需退出 \(runningOwners.joined(separator: ", ")))"
        let pad = String(repeating: " ", count: max(0, 10 - size(item.bytes).count))
        print("  \(safety)\(irreversible) \(pad)\(size(item.bytes))  \(item.title)  (\(item.paths.count) 个路径)\(busy)")
        if CommandLine.arguments.contains("--paths") {
            for p in item.paths { print("        \(p.path)") }
        }
    }
}

let selected = result.items.filter { $0.isDefaultSelected(running: running) }.reduce(Int64(0)) { $0 + $1.bytes }
let review = result.items.filter { $0.safety == .review }.reduce(Int64(0)) { $0 + $1.bytes }
print("\n默认勾选合计：\(size(selected))")
print("不建议清理合计：\(size(review))")
print("跳过的位置：\(result.skipped.count)")
print("完全磁盘访问权限：\(env.hasFullDiskAccess ? "有" : "没有")")
print("扫描耗时：\(result.duration.formatted(.units(allowed: [.seconds, .milliseconds], width: .abbreviated)))")
