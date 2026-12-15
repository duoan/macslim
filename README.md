# Deep Clean

个人用的 macOS 磁盘清理应用，类似 CleanMyMac，只给这台 Mac 自己用（不分发、不公证、不进沙盒）。

清理默认**移到废纸篓**，可以在应用的"清理记录"里按次恢复；只有"清空废纸篓"和少数系统命令（比如删除模拟器）是真正删除，界面上会标"无法恢复"并单独确认。

设计文档：`docs/superpowers/specs/2026-12-15-macos-deep-clean-design.md`
实施计划：`docs/superpowers/plans/2026-12-15-deep-clean.md`

## 需要什么

- macOS 26、Apple 芯片（只编 arm64）
- Xcode 27 或同版本的命令行工具（Swift 6.4）

## 构建和安装

```bash
scripts/build-app.sh
```

它会 release 编译、组装成 `build/Deep Clean.app`、签名，再装到 `/Applications/Deep Clean.app`。

### 固定签名（只需要做一次）

没有证书时，`build-app.sh` 用 ad-hoc 签名，**每次重新编译后都要重新授予权限**。先创建一个本机用的自签名证书，之后签名身份就固定了：

```bash
scripts/create-signing-cert.sh
```

- 会在登录钥匙串里加一个叫 `Deep Clean Local Signing` 的代码签名证书，证书副本放在 `~/Library/Application Support/Deep Clean/signing-cert.pem`
- 证书已经存在时什么都不做
- 如果之后 `codesign` 因为证书不受信任而拒绝签名，执行下面这句（会要求输入密码），再重新跑 `build-app.sh`：

```bash
security add-trusted-cert -p codeSign -k ~/Library/Keychains/login.keychain-db ~/Library/Application\ Support/Deep\ Clean/signing-cert.pem
```

## 授权

在"系统设置 › 隐私与安全性"里给 **Deep Clean** 打开：

- **完全磁盘访问权限**：不开也能用，但读不了 `~/Library/Containers` 等位置，也看不到整个废纸篓的大小
- **App 管理**：卸载应用时要用

应用里的"去设置"按钮会直接打开对应页面。授权后重新打开应用。

## 用法

| 页面 | 做什么 |
|---|---|
| 概览 | 磁盘用量；扫描后显示能清理多少 |
| 智能扫描 | 按规则找缓存和垃圾。"安全"的默认勾选，"需判断"的要自己勾；关联应用在运行的会提示先退出 |
| 开发者垃圾 / 应用缓存 | 智能扫描结果按类别筛选 |
| 大文件与旧文件 | 500 MB 以上，或 100 MB 以上且半年没用的文件；从不自动勾选；iCloud 文件可以"移除下载" |
| 空间透视 | 环形图逐层看空间去哪了；右键可在 Finder 中显示或删除 |
| 应用卸载 | 删除应用和它在 `~/Library` 里的残留（按 bundle ID 匹配的预勾，按名字猜的不勾） |
| 废纸篓 | "清空 Deep Clean 的项目"只删 Deep Clean 放进去的；"清空整个废纸篓"需要完全磁盘访问权限 |
| 清理记录 | 每次清理的明细，按次恢复 |

清理记录存在 `~/Library/Application Support/Deep Clean/history.jsonl`。

## 规则和保护在哪里

- 固定规则（Chrome、Xcode、npm、Homebrew……）：`Sources/DeepCleanCore/Rules/StaticRules.swift` 里的 `BuiltInRules.all`
- 需要动态判断的规则：同目录下的 `JetBrainsProvider`、`LibraryCachesProvider`、`SimulatorProvider`、`DeviceSupportProvider`、`DownloadsInstallersProvider`；启用顺序在 `Environment/VolumeInfo.swift` 的 `Scanner.live`
- 保护名单（钥匙串、邮件、照片图库、Chrome 的 Cookies 和历史记录等）：`Sources/DeepCleanCore/Safety/ProtectionPolicy.swift`。"硬保护"任何时候都不删；"软保护"只有用户手动选择时才能删

所有删除都只经过 `Cleaner`、`Evictor`、`TrashManager` 三个类型，每一次都先过 `ProtectionPolicy`。

## 只读扫描（命令行）

```bash
swift run dcscan          # 汇总
swift run dcscan --paths  # 连同每一项的路径
```

`dcscan` 只扫描、不删除任何东西。

## 开发和测试

```bash
swift test
```

测试只在临时目录里造的假家目录上跑，绝不碰真实的家目录、废纸篓和应用。

在界面上试清理流程时，用假家目录：

```bash
scripts/make-fixture-home.sh /tmp/dc-fixture
DEEPCLEAN_HOME=/tmp/dc-fixture "/Applications/Deep Clean.app/Contents/MacOS/DeepClean"
```

这时窗口标题下面会显示"（测试家目录）"，废纸篓是 `/tmp/dc-fixture/.Trash`，不会运行 `simctl` 之类的命令。
