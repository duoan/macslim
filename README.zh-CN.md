<p align="center">
  <img src="docs/screenshots/icon.png" width="128" alt="Mac瘦身图标">
</p>

<h1 align="center">Mac瘦身 · MacSlim</h1>

<p align="center">
  <b>给 Mac 瘦身，删得明明白白。</b><br>
  缓存、卸载残留、开发者垃圾、看不懂的"系统数据"，一键找全；<br>
  每一项都用一句话说清删了会怎样，只清你选的。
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
  <img src="docs/screenshots/scan-zh.png" width="820" alt="Mac瘦身 扫描结果">
</p>

<p align="center">
  <code>brew install --cask duoan/tap/macslim</code><br>
  <sub>免费开源 · 不用注册 · 不联网 · 每个版本都由 GitHub Actions 公开编译</sub>
</p>

## 为什么用 Mac瘦身

硬盘很少是被你自己的文件塞满的，而是被一堆没人告诉你的东西：浏览器缓存、Xcode 编译文件夹、浏览器自己下载的 AI 模型、去年项目里的 `node_modules`，还有每一个卸载过的应用留下的数据。Mac瘦身几秒钟就能找全，并且逐项告诉你删了会怎样。

- **点一下就行，不用猜。** 能放心删的已经替你勾好；可能有用的列出来但不勾，并写明删了会丢什么。
- **删了能找回。** 文件都是移到废纸篓，在"清理记录"里点一下就能放回原处。
- **也懂开发者。** 认识 Xcode、JetBrains IDE、npm、pnpm、Yarn、Bun、pip、uv、conda、Poetry、Cargo、Go、Gradle、Maven、CocoaPods、Docker、Homebrew、Playwright 等几十种工具。
- **不联网。** 应用里没有任何联网代码，你磁盘上的东西不会离开你的 Mac。
- **中英文界面。** 默认跟随系统语言，随时可以在设置里切换。

能腾出多少空间，因每台 Mac 而异。

## 功能

| | |
|---|---|
| **一键瘦身**<br>一次扫描覆盖浏览器、应用和系统缓存、日志、"下载"里的旧安装包、信息里的图片视频、Apple Music 和播客的下载、旧的 iPhone 备份和更新包，以及各种开发工具。 | **卸载了的应用，这次真的没了**<br>找出已删除的应用和工具留下的东西，包括家目录里 `~/.cursor` 这样的隐藏文件夹。 |
| <img src="docs/screenshots/scan-zh.png" alt="一键瘦身"> | <img src="docs/screenshots/leftovers-zh.png" alt="已卸载应用的残留"> |
| **看懂"系统数据"**<br>系统设置里那一大块"系统数据"到底是什么，占地方的几项各有一个按钮直接处理。不用邮件、音乐、播客？一键删掉它们的数据。 | **干净地卸载应用**<br>连同应用在 `~/Library` 里留下的东西一起删。按 bundle ID 认出来的默认勾选，按名字猜的不勾。 |
| <img src="docs/screenshots/system-data-zh.png" alt="系统数据"> | <img src="docs/screenshots/uninstaller-zh.png" alt="应用卸载"> |

另外还有**开发者垃圾**（编译产物、包管理器缓存、旧版本的 IDE 和命令行工具、不再做的项目的依赖）、**空间地图**（环形图从整个磁盘开始一层层看空间去哪了，一键跳到家目录）和**大文件**。

## 安全设计

- **只勾确定的。** 靠猜的、最近用过的、可能是你自己的东西，都列出来但不替你勾。
- **正在运行的应用不动。** 应用开着时跳过它的缓存，并提示你先退出。
- **永远不删（手动选也不行）：** 钥匙串、iCloud 云盘、照片图库。邮件和信息的聊天记录，只有你在"系统数据"页给那个应用点了"**删除数据…**"才会删。
- **扫描规则永远不碰：** 浏览器的历史记录、Cookie、密码和书签，以及"文稿""桌面""图片"和项目文件夹里除了能重新生成的编译产物以外的任何东西。
- **先进废纸篓。** 文件都是移到废纸篓，"清理记录"能恢复。例外只有工具自己执行的清理（Homebrew、conda、Docker）和删除模拟器系统：都标着"不能恢复"，不只是缓存的那几项从不默认勾选。
- **最近动过的不勾。** 这个月改过的项目，或者已删除应用的文件夹最近几天还有变化，都不会默认勾选。

## 安装

**用 Homebrew（推荐）**

```bash
brew install --cask duoan/tap/macslim
```

同时会装上 `macslim` 命令。以后更新：`brew upgrade --cask macslim`。

**直接下载**

1. 在 [Releases](https://github.com/duoan/macslim/releases/latest) 下载 `MacSlim-x.y.z.zip`，解压后把 **MacSlim.app** 拖进"应用程序"。
2. 第一次打开时系统会提示"无法验证开发者"（Mac瘦身没有经过苹果公证）。打开"**系统设置 › 隐私与安全性**"，拉到最下面，点"**仍要打开**"。只需要这一次。

需要 macOS 26 Tahoe 或更新，Apple 芯片和 Intel 都支持。

## 第一次使用

1. 点"**扫描我的 Mac**"。扫描只读，不会改动任何文件。
2. 看一下列表：打勾的是"**建议清理**"；没打勾的写着删了会丢什么。点开任意一项能看到具体路径。
3. 点"**移到废纸篓**"。后悔了？打开"**清理记录**"点"**恢复**"。

想扫得全，给 Mac瘦身打开**完全磁盘访问权限**（系统设置 › 隐私与安全性 › 完全磁盘访问权限）。不开的话看不到 `~/Library/Containers` 里面，沙盒应用的数据都在那里。应用里的"**去设置**"按钮会直接打开对应页面。每个页面怎么用，详见[使用手册](docs/guide.zh-CN.md)。

## 命令行

`macslim` 命令在终端里跑同样的扫描。只读，清理在应用里做。

```bash
macslim            # 按类别列出能清理的东西
macslim --paths    # 连同每一个路径（家目录显示成 ~）
macslim --help
```

用 Homebrew 装会自动带上。直接下载 zip 的，链接到 PATH 里一次就行：

```bash
sudo ln -sf /Applications/MacSlim.app/Contents/Helpers/macslim /usr/local/bin/macslim
```

命令用的是终端的权限：想扫得全，给你的终端打开完全磁盘访问权限。

## 常见问题

**真的免费吗？** 真的。MIT 协议，没有内购，不用账号。

**为什么没有苹果公证？** 公证需要付费的苹果开发者账号。每个版本都是 [GitHub Actions](.github/workflows/release.yml) 从这个仓库直接编出来的，你可以看到运行的到底是什么代码，也可以[自己编译](docs/development.md)。

**清理会把应用弄坏吗？** 缓存会自动重建，清理后第一次打开可能稍慢一点。删了你会在意的东西都不会默认勾选，并且写清楚了后果。

**会不会删掉我正在写的项目的 `node_modules`？** 不会。30 天内改过的项目只列出来不勾选；git 管着的文件夹、放在 iCloud 里的项目、里面放了你自己文件的虚拟环境，直接跳过。

**怎么卸载 Mac瘦身？** `brew uninstall --zap --cask macslim`；或者把它拖进废纸篓，再删掉 `~/Library/Application Support/MacSlim`。

## 参与开发

编译、测试、规则放在哪、怎么发布，见 [docs/development.md](docs/development.md)。欢迎提 issue 和 PR，尤其是你常用的工具的清理规则。

## 许可证

[MIT](LICENSE)。Mac瘦身是独立项目，与苹果公司以及它所清理的任何应用都没有关联。文中提到的产品名称归各自所有者，只用来说明 Mac瘦身支持哪些软件。
