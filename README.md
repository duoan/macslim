# MacSlim · Mac瘦身

A free, open-source disk cleaner for macOS. It finds what quietly fills your disk — app caches, data left behind by apps you already deleted, `node_modules` and `.venv` in projects you stopped touching, old tool versions, Docker/Homebrew/conda leftovers, the mysterious "System Data" — and moves it to the Trash only when you say so.

免费开源的 Mac 磁盘清理工具：应用缓存、已卸载应用的残留、项目里的依赖和编译产物、开发工具的缓存和旧版本、"系统数据"，一次找出来，你点了才清。

## Install · 安装

```bash
brew install --cask duoan/tap/macslim
```

Or download `MacSlim-*.zip` from [Releases](https://github.com/duoan/macslim/releases), unzip, and move **MacSlim.app** to Applications. MacSlim isn't notarized by Apple, so the first time you open a downloaded copy macOS blocks it: open **System Settings › Privacy & Security**, scroll down, click **Open Anyway**. Homebrew installs skip this step.

也可以在 [Releases](https://github.com/duoan/macslim/releases) 下载 zip，解压后把 **MacSlim.app** 拖进"应用程序"。第一次打开会被系统拦下：到"系统设置 › 隐私与安全性"最下面点**仍要打开**。用 Homebrew 装不需要这一步。

Requires macOS 26 or later, Apple silicon or Intel. · 需要 macOS 26 或更新。

## Safe by design · 安全

- **Everything goes to the Trash** and can be restored from the app's history, per cleanup. Only a few things are truly deleted (emptying the Trash, `docker system prune`, simulator removal); those are marked and confirmed separately.
- **Recommended items are pre-selected; everything else you tick yourself.** Data of apps that are running is skipped.
- **Hard-protected data is never touched**: Keychains, Mail, Photos libraries, Messages, browser cookies and history, and more.
- 清理默认**移到废纸篓**，可以在"清理记录"里按次恢复；真正删除的只有少数几项，界面上单独标出、单独确认。
- "建议清理"的默认勾选，其余的要你自己勾；正在运行的应用，它的数据跳过不动。

## 授权

在"系统设置 › 隐私与安全性"里给 **MacSlim** 打开：

- **完全磁盘访问权限**：不开也能用，但读不了 `~/Library/Containers` 等位置，也看不到整个废纸篓的大小
- **App 管理**：卸载应用时要用

应用里的"去设置"按钮会直接打开对应页面。授权后重新打开应用。

## 用法

| 页面 | 做什么 |
|---|---|
| 概览 | 磁盘用量；扫描后显示能清理多少 |
| 智能扫描 | 按规则找缓存和垃圾。"建议清理"的默认勾选，"不建议清理"的要自己勾；关联应用在运行的会提示先退出 |
| 开发者垃圾 / 应用缓存 | 智能扫描结果按类别筛选 |
| 大文件与旧文件 | 500 MB 以上，或 100 MB 以上且半年没用的文件；从不自动勾选；iCloud 文件可以"移除下载" |
| 空间透视 | 环形图逐层看空间去哪了；右键可在 Finder 中显示或删除 |
| 应用卸载 | 删除应用和它在 `~/Library` 里的残留（按 bundle ID 匹配的预勾，按名字猜的不勾） |
| 废纸篓 | "清空 MacSlim 的项目"只删 MacSlim 放进去的；"清空整个废纸篓"需要完全磁盘访问权限 |
| 清理记录 | 每次清理的明细，按次恢复 |

清理记录存在 `~/Library/Application Support/MacSlim/history.jsonl`。

## Build from source · 从源码构建

需要 Xcode 27（Swift 6.4）。

```bash
scripts/build-app.sh
```

release 编译、组装成 `build/MacSlim.app`、签名，再装到 `/Applications/MacSlim.app`。没有证书时用 ad-hoc 签名，每次重新编译后都要重新授予权限；先跑一次 `scripts/create-signing-cert.sh`，在登录钥匙串里建一个本机用的自签名证书 `MacSlim Local Signing`，签名身份就固定了。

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
DEEPCLEAN_HOME=/tmp/dc-fixture "/Applications/MacSlim.app/Contents/MacOS/MacSlim"
```

这时窗口标题下面会显示"（测试家目录）"，废纸篓是 `/tmp/dc-fixture/.Trash`，不会运行 `simctl` 之类的命令。

## Releasing · 发布

推一个 `v` 开头的 tag，GitHub Actions 会跑测试、编 Apple 芯片 + Intel 通用版、打 zip、建 Release，并更新 Homebrew tap：

```bash
git tag v0.1.0 && git push origin v0.1.0
```

仓库需要这几个 secret（没有也能发布，只是少了对应的步骤）：

| Secret | 用途 |
|---|---|
| `SIGNING_P12` / `SIGNING_P12_PASSWORD` | 固定的自签名证书（base64 的 p12）。签名固定，用户更新后不用重新授予完全磁盘访问权限 |
| `TAP_DEPLOY_KEY` | `homebrew-tap` 仓库的部署密钥（可写），用来更新 `Casks/macslim.rb` |

## License

MIT
