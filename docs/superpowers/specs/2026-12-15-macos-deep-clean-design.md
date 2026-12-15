# Deep Clean：个人 macOS 磁盘清理应用 设计文档

日期：2026-12-15

## 1. 意图

用户的 MacBook（228G 盘）只剩 39G 可用，数据卷占用 81%。用户想要一个类似 CleanMyMac 的工具：能反复使用，看得见空间花在哪，放心地一键清理，不用每次手动去查。

**只给用户自己这台 Mac 用**：Apple Silicon（arm64），macOS 26.6，已装 Xcode 27 和 Swift 6.4，没有代码签名证书。

### 2026-12-15 在这台机器上实测到的占用大户

| 位置 | 大小 | 说明 |
|---|---|---|
| `~/Library/Application Support/Google/Chrome/Default/Service Worker/CacheStorage` | 8.8G | 网站离线缓存，可再生 |
| `~/Library/Application Support/Google/Chrome/OptGuideOnDeviceModel` | 4.0G | Chrome 端侧 AI 模型，会被 Chrome 重新下载 |
| `~/Library/Application Support/Google/Chrome/Profile 1` | 1.5G | 第二个个人资料，**不是**缓存 |
| `~/Library/Application Support/Claude/vm_bundles` | 11G | Claude 本地 agent 用的虚拟机镜像，删了会重新下载 |
| `~/Library/Developer/CoreSimulator/Devices` | 9.8G | 模拟器设备，11 台处于关机状态 |
| `~/Library/Caches/JetBrains/PyCharm2026.2` | 3.5G | 旧版 IDE 缓存（现用 2026.3） |
| `~/Library/Caches/JetBrains/PyCharm2026.3` | 3.5G | 当前版本缓存，删了 IDE 会重建索引 |
| `~/Library/Application Support/JetBrains/PyCharm2025.2`、`PyCharm2026.2` | 合计约 5.4G 的一部分 | 旧版本的配置和插件 |
| `~/Library/Application Support/LarkShell/update` | 2.4G | 飞书更新包（`update.noindex`、`update_downloading`） |
| `~/Library/Application Support/LarkShell/sdk_storage`、`aha` | 3.0G | 很可能是聊天数据，**不碰** |
| `~/Library/Caches/com.microsoft.VSCode.ShipIt` | 939M | VSCode 更新下载缓存 |
| `~/.cache/codex-runtimes` | 1.2G | Codex 运行时，可再生 |
| `~/Downloads` | 3.3G | 用户文件 |
| `/Applications` | 20G | 可能有不用的应用 |

家目录合计 88G。估计第一次运行能回收 25–40G。

## 2. 目标

1. 一键扫描，列出所有能清的项，每项写明**路径、实际占用、安全等级，以及删了之后会怎样**。
2. 第一次运行能回收上表中能安全回收的空间：约 15–20G 默认勾选（主要是 Chrome 缓存、JetBrains 旧版本、飞书更新包、VSCode 更新缓存、已失效的模拟器），另有约 20G 需要用户判断。
3. 默认移到废纸篓，可以恢复。
4. 用"空间透视"找出规则没覆盖到的大户。
5. 卸载应用时，把它在 `~/Library` 里的残留一起清掉。

## 3. 非目标（v1 不做）

- 分发、App Store、沙盒、公证、多语言（界面只做中文）
- 后台定时自动清理、菜单栏常驻
- 需要 root 权限的清理（`/Library/Caches`、`/private/var` 等）：只在概览里显示为"系统数据"
- 重复文件查找、相似照片
- Intel 和 macOS 26 以下的系统

## 4. 反目标（就算能跑，出现这些也算失败）

- **误删用户数据**：文稿、照片、聊天记录、登录状态、Cookie、浏览历史、IDE 设置和插件（当前版本的）、项目源码
- 清理后某个应用**打不开或出错**。只是重新下载缓存、重建索引不算失败
- 扫描卡住界面，或者扫描慢到让人不想用（智能扫描超过约 60 秒）
- 显示能回收 X G，清完之后可用空间却没有变化，而且没有任何解释
- 不可逆的操作事先没有明确提示

## 5. 约束

- **技术栈**：Swift 6.4 + SwiftUI，用 Swift Package Manager 构建，不依赖 Xcode 工程文件。尽量不引入第三方依赖。
- **打包**：由一个构建脚本把编译产物组装成 `Deep Clean.app`（Info.plist、图标），签名后放进 `/Applications`。
- **不进沙盒**：应用直接读写用户目录。
- **只碰用户自己拥有的文件**：不申请管理员权限。
- **签名和完全磁盘访问权限（FDA）**：FDA 授权是跟代码签名绑定的。如果用 ad-hoc 签名，每次重新编译签名都会变，授权就会丢。所以需要在登录钥匙串里**一次性创建一个自签名的代码签名证书**（比如叫 "Deep Clean Local Signing"），构建脚本固定用它签名。创建证书会改动钥匙串，执行前要先问用户。
- **废纸篓不会立刻释放空间**：文件进了 `~/.Trash` 还在同一个卷上，只有清空废纸篓才真正释放。界面必须说清楚这一点，并且提供"清空废纸篓"操作（这是一个单独的、需要确认的永久删除）。
- **APFS 本地快照**：系统更新快照可能让释放出来的空间延迟显示。概览里显示可用空间时用 `volumeAvailableCapacityForImportantUsage`（它包含可清除空间）。如果清理后空间没有变化，提示用户可能是快照的原因。

## 6. 方案对比（已选 A）

| 方案 | 优点 | 缺点 |
|---|---|---|
| **A. 原生 SwiftUI 应用**（选中） | 扫描最快；能用 FDA；就是一个普通的 Mac 应用；自身只有几 MB；机器上已有完整工具链 | 代码量最大 |
| B. 命令行/终端界面（Swift 或 Python） | 一两天就能做完 | 没有可视化的空间透视，用起来像脚本 |
| C. 本机 Web 服务 + 浏览器，或 Electron/Tauri | 界面开发快 | 每次都要先起服务；Electron 自己就占几百 MB，不适合做清理工具；Tauri 需要装 Rust |

用户把"怎么做"交给了助手，助手选了 A。

## 7. 用户看到的样子

### 主窗口

```
┌───────────────┬───────────────────────────────────────────────┐
│ 概览           │  Macintosh HD   228G   已用 189G   可用 39G     │
│ 智能扫描       │  [██应用██开发者██浏览器██其他系统█░░░░可用░░]    │
│ ───────────   │                                               │
│ 开发者垃圾     │            [ 开始智能扫描 ]                     │
│ 应用缓存       │                                               │
│ 大文件与旧文件  │  上次清理：12月15日，回收 23.4G                  │
│ 应用卸载       │  ⚠ 未获得"完全磁盘访问权限"  [去设置]             │
│ 空间透视       │                                               │
│ ───────────   │                                               │
│ 废纸篓  3.2G   │                                               │
│ 清理记录       │                                               │
└───────────────┴───────────────────────────────────────────────┘
```

### 扫描结果

```
浏览器                                                  12.9G
 ☑ Chrome · Service Worker 缓存   8.8G  安全    网站会重新下载离线数据
 ☐ Chrome · 端侧 AI 模型          4.0G  需判断  Chrome 会自动重新下载
开发者                                                  13.3G
 ☑ PyCharm 2026.2 旧缓存          3.5G  安全
 ☐ PyCharm 2026.3 当前缓存        3.5G  需判断  下次打开会重建索引
 ☐ 模拟器 iPhone 16 (iOS 18.2)    2.1G  需判断  删除设备上的应用和数据
 …
应用
 ☐ Claude 虚拟机镜像              11G   需判断  需退出 Claude；用到时重新下载
 ☑ 飞书更新包                     2.4G  安全    需退出飞书
                                ──────────────────────────────
  ⓘ 移到废纸篓后，要清空废纸篓才会真正释放空间
                        已选 15.6G     [ 移到废纸篓 ]
```

每一项都可以展开，看具体路径；可以"在 Finder 中显示"。

## 8. 模块

1. **概览**：显示磁盘总量、已用、可用，以及废纸篓大小、最近一次清理的记录、FDA 状态提示。占用条（*助手决定*）只分"可用"、"已用"两段，并在"已用"里按类别标出**可清理**的部分（数据来自最近一次智能扫描），不去统计全部已用空间的组成。想看全部空间花在哪，去"空间透视"。这样智能扫描只需要测量规则覆盖到的路径，60 秒的目标才守得住。
2. **智能扫描**：跑全部清理规则，结果按类别分组。默认勾选"安全"项，其余不勾。点"移到废纸篓"执行。可以取消。
3. **开发者垃圾 / 应用缓存**：智能扫描结果按类别筛选后的视图，也可以单独只扫这一类。
4. **大文件与旧文件**：扫描家目录（排除 `~/Library` 和点开头的隐藏目录），找出 ≥500MB 的文件，或者 ≥100MB 且超过 180 天没打开的文件。**永远不自动勾选**。把 `.app`、`.photoslibrary` 这类包当作一个整体项。iCloud 上只有占位、本地不占空间的文件不列出来。
5. **应用卸载**：列出 `/Applications` 和 `~/Applications` 里的应用，带大小和最后使用时间（来自 Spotlight 的 `kMDItemLastUsedDate`）。卸载会把 `.app` 和它的残留一起移到废纸篓。查找残留时，按 bundle ID 和应用名去搜 `~/Library` 下的 `Application Support`、`Caches`、`Preferences`、`Containers`、`Group Containers`、`Saved Application State`、`HTTPStorages`、`WebKit`、`Logs`、`LaunchAgents`。按 bundle ID 精确匹配到的默认勾选，只按名字匹配到的不勾选。如果因为没有权限删不掉（比如 App Store 装的、属于 root 的应用），就提示用户去 Finder 里删。
6. **空间透视**：环形图或矩形树图，默认从家目录开始，可以一层层点进去。单个项目可以"在 Finder 中显示"，也可以"移到废纸篓"（需要确认）。
7. **废纸篓**：分别显示"Deep Clean 放进去的"大小和整个废纸篓的大小。"清空 Deep Clean 的项目"和"清空整个废纸篓"都是永久删除，确认框里写明会删多少 G、无法恢复。
8. **清理记录**：按时间列出每次清理，包括删了什么、回收了多少。还在废纸篓里的项目可以一键"恢复"到原位置（见第 10 节）。

## 9. 清理规则（核心）

规则是数据，不写在界面逻辑里。以后加一条规则，就是加一条数据。每条规则包含：

- `id`、显示名、类别（浏览器 / 开发者 / 应用 / 系统缓存 / 日志）
- 要匹配的路径（支持 `~` 和通配符，比如所有 Chrome 个人资料）
- 删什么：删文件夹里的**内容**，还是删整个文件夹；或者执行一条命令（比如 `xcrun simctl delete unavailable`）
- 安全等级：**安全**（默认勾选）或**需判断**（默认不勾）
- 关联应用的 bundle ID：这个应用开着的时候，这一项不能清，界面上显示"需退出 XX"，并给一个"退出 XX"按钮
- 删了之后会怎样（显示给用户的一句话）
- 能不能进废纸篓（执行命令的项不能，界面上要标注"无法恢复"）

### 初始规则

**安全（默认勾选）**
- 所有 Chrome 个人资料里的 `Cache`、`Code Cache`、`GPUCache`、`Service Worker/CacheStorage`、`Service Worker/ScriptCache`。需要先退出 Chrome
- JetBrains：每个产品只保留最新版本，**更旧版本**的 `Caches/JetBrains/<产品><版本>`、`Logs/JetBrains/<产品><版本>`、`Application Support/JetBrains/<产品><版本>` 都可以清
- `~/Library/Caches/com.microsoft.VSCode.ShipIt`
- 飞书 `LarkShell/update/update.noindex`、`update_downloading`。需要先退出飞书
- Xcode：`xcrun simctl delete unavailable`，以及 `~/Library/Developer/Xcode/DerivedData`、旧的 `iOS DeviceSupport`、`CoreSimulator/Caches`
- 包管理器缓存：npm（`~/.npm/_cacache`）、pip、uv、Homebrew（`~/Library/Caches/Homebrew`）
- `~/Library/Logs`
- `~/Library/Caches/*` 和 `~/Library/Containers/*/Data/Library/Caches`：每个子文件夹单独算一项（*助手决定*）。只有**能对应到某个已安装应用**的文件夹（文件夹名就是一个能在 `/Applications` 或 `~/Applications` 里找到的应用的 bundle ID）才默认勾选，而且这个应用要处于退出状态。`com.apple.*`、CloudKit 之类属于后台系统进程、判断不了是否在运行的，以及对应不到任何应用的，都算"需判断"、不默认勾选

**需判断（默认不勾）**
- Chrome `OptGuideOnDeviceModel`：Chrome 会重新下载
- Claude `vm_bundles`：需要先退出 Claude；用到本地 agent 时会重新下载
- JetBrains **当前版本**的缓存：打开 IDE 时会重建索引
- 模拟器设备：每台设备单独一项，写明设备名、系统版本、大小
- `~/.cache/*` 里没有被认定为安全的子文件夹（比如 `codex-runtimes`、huggingface 模型）
- `~/Downloads` 里放了超过 7 天的 `.dmg`、`.pkg`、`.zip` 安装包
- `~/Library/Developer/Xcode/Archives`

**保护名单分两级**（*助手决定*）。每次删除前都按路径前缀检查一遍，不管删除来自规则、手动选择还是卸载。

**第一级：绝对禁止**。用户手动选也删不掉，界面上只给"在 Finder 中显示"：
- `~/Library/Keychains`、`~/Library/Mail`、`~/Library/Messages`
- `~/Library/Mobile Documents`（iCloud 云盘根目录）
- `~/Pictures/*.photoslibrary`：在大文件列表里显示为一个整体项，但不能删。要删请去"照片"应用里删
- 家目录本身，以及 `~/Library`、`~/Documents`、`~/Desktop` 这些顶层文件夹本身（文件夹里面的东西可以删，文件夹本身不行）

**第二级：不能自动勾选，但用户可以手动选**：
- Chrome 里的 `History`、`Cookies`、`Login Data`、`Local Storage`、`IndexedDB`、`Extensions`、`Bookmarks`、`Preferences`
- `LarkShell/sdk_storage`、`LarkShell/aha`
- 当前版本 JetBrains 的配置和插件
- `~/Documents`、`~/Desktop`、`~/Pictures`、`~/Projects` 里的内容

规则匹配到第二级的路径时，一律跳过。手动选第二级的东西要再确认一次。**卸载**某个应用时，它自己的第二级数据（比如卸载 Chrome 时的 Cookie 和历史记录）会列在残留里，但默认不勾选。

## 10. 安全机制

- 默认移到废纸篓。唯一的永久删除是"清空废纸篓"，以及标注了"无法恢复"的命令类规则。
- **在应用内恢复**（*助手决定*）：`FileManager.trashItem` 不一定能用 Finder 的"放回原处"，而且很多同名文件夹（每个 Chrome 个人资料都有 `Cache`）进了废纸篓会被改名成 "Cache 2"、"Cache 3"，手动拖回去不现实。所以日志里要同时记下**原路径**和**在废纸篓里的路径**（`trashItem` 会返回 `resultingItemURL`）。"清理记录"里每次清理都有一个"恢复"按钮，把还在废纸篓里的项目放回原处。如果开发者确认 `NSWorkspace.recycle` 能支持"放回原处"，也可以改用它，但应用内恢复必须要有。
- **"清空废纸篓"只清 Deep Clean 放进去的东西**（*助手决定*），按日志里的废纸篓路径来删。用户自己扔进废纸篓的文件不动。另外有一个单独的"清空整个废纸篓"选项，确认时会写明总大小。
- **iCloud 同步的文件**（*助手决定*）：这台 Mac 的"桌面"和"文稿"是同步到 iCloud 的（2026-12-15 已确认）。把这些文件移到废纸篓，会在**所有设备上**把它们从 iCloud 删掉。所以对 iCloud 里的文件（`isUbiquitousItemKey` 为真），默认操作是"移除下载"（`evictUbiquitousItem`）：释放本地占用，iCloud 里的文件保留。"移到废纸篓"是第二个选项，确认框里写明"会从你所有设备的 iCloud 中删除"。只存在于云端、本地不占空间的文件不列出来。
- 删除前再检查一次：路径还在；路径不在黑名单里；路径在允许的根目录下面；关联应用没有在运行。
- 不跟随符号链接。
- 操作日志：每条删除都追加写入 `~/Library/Application Support/Deep Clean/history.jsonl`，记录时间、路径、大小、规则 id、结果。概览里的"上次清理"就从这里读。
- 扫描本身就是预演：扫描不会改动任何东西。

## 11. 大小计算和性能

- 用**实际分配的大小**（`totalFileAllocatedSizeKey`），不用逻辑大小。虚拟机镜像这类稀疏文件的逻辑大小远大于实际占用。
- APFS 克隆文件共享的空间没法便宜地算出来。接受这个误差，在帮助说明里写一句。
- 用 Swift 结构化并发，每条规则一个任务，界面不卡，可以取消，显示进度。
- 目标：在这台机器上，智能扫描在 60 秒内完成。大文件扫描可以更久，但要显示进度。

## 12. 权限

- 启动时试着读一个受保护的路径（比如 `~/Library/Safari`）来判断有没有 FDA。没有的话，在概览里显示提示，按钮打开 `x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles`。
- 没有 FDA 时应用也能用，只是读不到的路径会被跳过，并且在结果里注明"无权限，已跳过"。
- **"App 管理"权限**：要删除其他应用（用于应用卸载），macOS 还需要单独的"App 管理"权限（`Privacy_AppBundles`），FDA 不包括这一项。处理方式和 FDA 一样：检测，提示，给一个打开对应设置页的按钮。

## 13. 构建、安装和测试

- `scripts/build-app.sh`：执行 `swift build -c release`，组装 `.app`，用固定的本地证书签名（没有证书时退回 ad-hoc 签名并给出警告），然后复制到 `/Applications`。
- 一次性的 `scripts/create-signing-cert.sh`：创建自签名代码签名证书。执行前要先问用户。
- 规则引擎要有单元测试（Swift Testing），在临时目录里搭出假的目录结构来测：通配符匹配、黑名单拦截、JetBrains 的"最新版本"判断、分配大小的计算、正在运行的应用的拦截。界面不做单元测试，靠在这台机器上手动跑一遍验收。
- **在真机上验收能做到哪一步**（用户 2026-12-15 确认）：开发者**只在真实数据上跑扫描**（扫描是只读的），用来核对扫出的项目和大小是否和第 1 节的实测一致。移到废纸篓、恢复、清空废纸篓、退出应用这些操作，**只在临时目录里搭的假文件夹上测**。在真实数据上的第一次清理，由用户自己在应用里点。开发者不退出用户正在用的应用，也不改动真实的废纸篓。
- 项目目录目前不是 git 仓库，建议开工时先 `git init`。

## 14. 留给开发者决定的部分

- SwiftUI 的具体布局和视觉细节；空间透视用 Swift Charts 的 `SectorMark` 还是自己用 `Canvas` 画
- 规则写成 Swift 代码里的数组，还是打包一个 JSON 文件
- 代码内部的模块划分
- 应用图标
- 大文件扫描的具体实现，比如要不要用 Spotlight 加速
