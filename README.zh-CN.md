<p align="center">
  <img src="docs/screenshots/icon.png" width="128" alt="Mac瘦身图标">
</p>

<h1 align="center">Mac瘦身 · MacSlim</h1>

<p align="center">
  <b>你的 Mac 里藏着几十 GB 用不上的东西，一键找出来，放心清掉。</b><br>
  免费开源的 Mac 磁盘清理工具：缓存、已卸载应用的残留、开发者垃圾，还有说不清是什么的"系统数据"。
</p>

<p align="center">
  <a href="https://github.com/duoan/macslim/releases/latest"><img src="https://img.shields.io/github/v/release/duoan/macslim?label=%E4%B8%8B%E8%BD%BD&color=2f7cf6" alt="最新版本"></a>
  <a href="https://github.com/duoan/macslim/releases"><img src="https://img.shields.io/github/downloads/duoan/macslim/total?label=%E4%B8%8B%E8%BD%BD%E9%87%8F&color=2f7cf6" alt="下载量"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-black?logo=apple" alt="macOS 26+">
  <img src="https://img.shields.io/badge/Apple%20%E8%8A%AF%E7%89%87%20%2B%20Intel-%E9%80%9A%E7%94%A8-555" alt="通用">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/duoan/macslim?color=555" alt="MIT"></a>
</p>

<p align="center">
  <a href="README.md">English</a> · <b>简体中文</b> · <a href="docs/guide.zh-CN.md">使用手册</a>
</p>

<p align="center">
  <img src="docs/screenshots/smart-scan-zh.png" width="820" alt="Mac瘦身 智能扫描结果">
</p>

```bash
brew install --cask duoan/tap/macslim
```

## 为什么用 Mac瘦身

硬盘不是被照片塞满的，是被一堆没人告诉你的东西塞满的：浏览器缓存、Xcode 编译文件夹、Chrome 自己下载的 4 GB 端侧 AI 模型、去年就做完的项目里的 `node_modules`，还有每一个卸载过的应用留下的数据文件夹。Mac瘦身几秒钟把它们全找出来，每一项用一句大白话说清楚删了会怎样，不用你去猜哪个能删。

- **点一下就行，不用你判断。** 能放心删的已经替你勾好；可能有用的列出来但不勾，并且说明删了会丢什么。
- **删了也能找回来。** 文件都是移到废纸篓，每一次清理都能在"清理记录"里一键恢复。
- **懂开发者。** 认识 Xcode、JetBrains、npm/pnpm/yarn/bun、pip/uv/conda/poetry、Cargo、Go、Gradle/Maven、CocoaPods、Docker、Homebrew、Playwright 等 40 多种工具。
- **免费、不联网。** 不用注册，不用订阅，整个应用没有任何联网代码，你磁盘上的东西不会离开你的 Mac。
- **中英文界面。** 默认跟随系统语言，也可以在设置里切换。

## 能找出什么

| | |
|---|---|
| **智能扫描**：50 多条规则，覆盖浏览器、应用、系统和开发工具的缓存，还有日志和"下载"里的旧安装包。 | **已卸载应用的残留**：已经删掉的应用和工具留下的数据、容器和家目录里的隐藏文件夹（微信、Slack、Zed、Cursor、Codex……）。 |
| <img src="docs/screenshots/smart-scan-zh.png" alt="智能扫描"> | <img src="docs/screenshots/leftovers-zh.png" alt="已卸载应用的残留"> |
| **看懂"系统数据"**：系统设置里那一大块"系统数据"到底是什么，占空间的几项一键处理：应用内缓存、卸载残留、Chrome 端侧 AI 模型、模拟器系统。 | **应用卸载**：连同应用在 `~/Library` 里留下的东西一起删。按 bundle ID 认出来的默认勾选，按名字猜的不勾。 |
| <img src="docs/screenshots/system-data-zh.png" alt="系统数据"> | <img src="docs/screenshots/uninstaller-zh.png" alt="应用卸载"> |

另外还有**开发者垃圾**（Xcode DerivedData、旧的 JetBrains 版本、包管理器缓存、命令行工具的旧版本、一个月没动的项目里的 `node_modules`/`.venv`/`target`）、**空间透视**（环形图一层层看空间去哪了）和**大文件与旧文件**。

## 安装

**用 Homebrew（推荐）**

```bash
brew install --cask duoan/tap/macslim
```

以后更新：`brew upgrade --cask macslim`。

**直接下载**

1. 在 [Releases](https://github.com/duoan/macslim/releases/latest) 下载 `MacSlim-x.y.z.zip`，解压后把 **MacSlim.app** 拖进"应用程序"。
2. 第一次打开时系统会提示"无法验证开发者"（Mac瘦身没有经过苹果公证）。打开"**系统设置 › 隐私与安全性**"，拉到最下面，点"**仍要打开**"。只需要这一次。用 Homebrew 装不会遇到这一步。

需要 macOS 26 Tahoe 或更新，Apple 芯片和 Intel 都支持。

## 第一次使用

1. 点"**开始智能扫描**"。扫描只读，不会改动任何文件。
2. 看一下列表：打勾的是"**建议清理**"；没打勾的写着删了会丢什么。点开任意一项能看到具体路径。
3. 点"**移到废纸篓**"。后悔了？打开"**清理记录**"点"**恢复**"。

想扫得全，给 Mac瘦身打开**完全磁盘访问权限**（系统设置 › 隐私与安全性 › 完全磁盘访问权限）。不开也能用，只是看不到 `~/Library/Containers` 里面，微信、邮件这些沙盒应用的数据都在那里。应用里的"**去设置**"按钮会直接打开对应页面。每个页面怎么用，详见[使用手册](docs/guide.zh-CN.md)。

## 安全设计

- **只勾确定的。** 靠猜的、最近用过的、可能是你自己的东西，都列出来但不替你勾。
- **正在运行的应用不动。** 应用开着时跳过它的缓存，并提示你先退出。
- **永远不删（手动选也不行）：** 钥匙串、邮件、信息、iCloud 云盘、照片图库。**扫描规则永远不碰：** 浏览器的历史记录、Cookie、密码和书签，以及"文稿""桌面""图片"和项目文件夹里除了能重新生成的编译产物以外的任何东西。
- **先进废纸篓。** 文件都是移到废纸篓，"清理记录"能恢复任何一次清理。唯一不能撤销的是由工具自己执行的清理（Homebrew、conda、Docker）和删除模拟器系统：界面上都写着"删了不能恢复"，不只是缓存的那几项从不默认勾选。
- **最近动过的不勾。** 这个月改过的项目，或者"已卸载"应用的文件夹最近几天还有变化（可能应用装在外接磁盘上），都不会默认勾选。

## 常见问题

**真的免费吗？** 真的。MIT 协议，没有内购，不用账号。

**为什么没有苹果公证？** 公证需要付费的苹果开发者账号。每个版本都是 [GitHub Actions](.github/workflows/release.yml) 从这个仓库直接编出来的，你可以查看运行的到底是什么代码，也可以[自己编译](docs/development.md)。

**清理会把应用弄坏吗？** 缓存会自动重建，清理后第一次打开可能稍慢一点。删了你会在意的东西都不会默认勾选，并且写清楚了后果。

**会不会删掉我正在写的项目的 `node_modules`？** 不会。30 天内改过的项目只列出来不勾选；git 管着的文件夹、放在 iCloud 里的项目、里面放了你自己文件的虚拟环境，直接跳过。

**怎么卸载 Mac瘦身？** `brew uninstall --zap --cask macslim`；或者把它拖进废纸篓，再删掉 `~/Library/Application Support/MacSlim`。

## 命令行

`dcscan` 在终端里输出同样的扫描结果，不会删除任何东西：

```bash
swift run dcscan          # 汇总
swift run dcscan --paths  # 连同每一项的路径
```

## 参与开发

编译、测试、规则放在哪、怎么发布，见 [docs/development.md](docs/development.md)。欢迎提 issue 和 PR，尤其是你常用的工具的清理规则。

## 许可证

[MIT](LICENSE)
