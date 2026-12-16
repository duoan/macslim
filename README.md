<p align="center">
  <img src="docs/screenshots/icon.png" width="128" alt="MacSlim icon">
</p>

<h1 align="center">MacSlim</h1>

<p align="center">
  <b>Find the 40 GB your Mac is hiding, and get it back safely.</b><br>
  A free, open-source disk cleaner for macOS: caches, leftovers of apps you already deleted, developer junk, and the mysterious "System Data".
</p>

<p align="center">
  <a href="https://github.com/duoan/macslim/releases/latest"><img src="https://img.shields.io/github/v/release/duoan/macslim?label=download&color=2f7cf6" alt="Latest release"></a>
  <a href="https://github.com/duoan/macslim/releases"><img src="https://img.shields.io/github/downloads/duoan/macslim/total?color=2f7cf6" alt="Downloads"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-black?logo=apple" alt="macOS 26+">
  <img src="https://img.shields.io/badge/Apple%20silicon%20%2B%20Intel-universal-555" alt="Universal">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/duoan/macslim?color=555" alt="MIT license"></a>
</p>

<p align="center">
  <b>English</b> · <a href="README.zh-CN.md">简体中文</a> · <a href="docs/guide.md">User guide</a>
</p>

<p align="center">
  <img src="docs/screenshots/smart-scan-en.png" width="820" alt="MacSlim Smart Scan results">
</p>

```bash
brew install --cask duoan/tap/macslim
```

## Why MacSlim

Your disk didn't fill up with photos. It filled up with things nobody told you about: browser caches, Xcode build folders, a 4 GB AI model Chrome downloaded on its own, `node_modules` in projects you finished last year, and the settings folder of every app you ever uninstalled. MacSlim finds all of it in seconds and explains each item in one plain sentence, so you never have to guess what's safe.

- **One click, no judgment calls.** Items that are safe to remove are ticked for you. Anything that might matter is listed but left unticked, with one sentence on what you'd lose.
- **Everything can be undone.** Files go to the Trash, and every cleanup can be restored from **History** with one click.
- **Built for people who code.** It knows Xcode, JetBrains, npm/pnpm/yarn/bun, pip/uv/conda/poetry, Cargo, Go, Gradle/Maven, CocoaPods, Docker, Homebrew, Playwright and 40+ other tools.
- **Free and private.** No account, no subscription, no network access at all: nothing about your disk ever leaves your Mac.
- **English and Chinese.** It follows your system language, and you can switch in Settings.

## What it finds

| | |
|---|---|
| **Smart Scan**: 50+ rules for browser, app, system and developer caches, plus logs and old installers in Downloads. | **Leftovers of deleted apps**: data, containers and hidden `~/.something` folders left by apps and tools you already removed (WeChat, Slack, Zed, Cursor, Codex…). |
| <img src="docs/screenshots/smart-scan-en.png" alt="Smart Scan"> | <img src="docs/screenshots/leftovers-en.png" alt="Leftovers of uninstalled apps"> |
| **System Data, explained**: what macOS lumps into "System Data", with one-click fixes for the space hogs: in-app caches, leftovers, Chrome's on-device AI model, simulator runtimes. | **Developer Junk**: Xcode DerivedData and device symbols, old JetBrains versions, package caches, old CLI versions, and `node_modules`/`.venv`/`target` in projects you haven't touched for a month. |
| <img src="docs/screenshots/system-data-en.png" alt="System Data"> | <img src="docs/screenshots/developer-en.png" alt="Developer Junk"> |
| **Uninstaller**: removes an app together with everything it left in `~/Library`. Files matched by bundle ID are ticked; files guessed by name are not. | **Space Lens and Large & Old Files**: see where the space went, folder by folder, and find big files you forgot about. |
| <img src="docs/screenshots/uninstaller-en.png" alt="Uninstaller"> | <img src="docs/screenshots/space-lens-en.png" alt="Space Lens"> |

## Install

**Homebrew (recommended)**

```bash
brew install --cask duoan/tap/macslim
```

Update later with `brew upgrade --cask macslim`.

**Download**

1. Download `MacSlim-x.y.z.zip` from [Releases](https://github.com/duoan/macslim/releases/latest), unzip it, and drag **MacSlim.app** into Applications.
2. The first time you open it, macOS says it can't verify the developer (MacSlim isn't notarized by Apple). Open **System Settings › Privacy & Security**, scroll down, and click **Open Anyway**. You only do this once. Homebrew installs skip this step.

Requires macOS 26 Tahoe or later, on Apple silicon or Intel.

## First run

1. Click **Start Smart Scan**. Scanning only reads; it never changes a file.
2. Look through the list. Ticked items are **Recommended**. Unticked ones say what you'd lose. Expand any item to see its exact paths.
3. Click **Move to Trash**. Changed your mind? Open **History** and click **Restore**.

For a complete scan, give MacSlim **Full Disk Access** (System Settings › Privacy & Security › Full Disk Access). Without it MacSlim still works, but it can't see inside `~/Library/Containers`, where WeChat, Mail and other sandboxed apps keep their data. The in-app **Open Settings** button takes you straight there. Step-by-step instructions for every page are in the [user guide](docs/guide.md).

## Safe by design

- **Only sure things are ticked.** Anything that's a guess, was used recently, or might hold your own work is listed but never pre-selected.
- **Running apps are left alone.** If an app is open, its caches are skipped and MacSlim offers to quit it first.
- **Never deleted, not even by hand:** Keychains, Mail, Messages, iCloud Drive and Photos libraries. **Never deleted by a scan rule:** browser history, cookies, passwords and bookmarks, or anything in Documents, Desktop, Pictures and your projects other than rebuildable build output.
- **Trash first.** Files go to the Trash, and History restores any cleanup. The only things that can't be undone are cleanups run by the tools themselves (Homebrew, conda, Docker) and removing simulator runtimes. Those say "can't be undone", and the ones that touch more than pure cache are never pre-selected.
- **Recently changed things stay unticked.** A project you edited this month, or an "uninstalled" app's folder that changed in the last few days (maybe the app lives on an external disk), is never pre-selected.

## FAQ

**Is it really free?** Yes. MIT-licensed, no in-app purchases, no account.

**Why isn't it notarized?** Notarization needs a paid Apple Developer account. Every release is built from this repository by [GitHub Actions](.github/workflows/release.yml), so you can check exactly what you're running, or [build it yourself](docs/development.md).

**Will cleaning break my apps?** Caches are rebuilt automatically; the first launch after cleaning may be a little slower. Anything whose loss you would notice is unticked and says so.

**Will it delete `node_modules` while I'm working?** No. Projects you changed in the last 30 days are listed but not ticked. Folders that git tracks, projects in iCloud, and virtual environments holding your own files are skipped entirely.

**How do I uninstall MacSlim?** `brew uninstall --zap --cask macslim`, or drag it to the Trash and delete `~/Library/Application Support/MacSlim`.

## Command line

`dcscan` prints the same scan in the terminal and never deletes anything:

```bash
swift run dcscan          # summary
swift run dcscan --paths  # with every path
```

## Contributing

Building, testing, where the rules live, and how releases work: see [docs/development.md](docs/development.md). Issues and pull requests are welcome, especially cleanup rules for tools you use.

## License

[MIT](LICENSE)
