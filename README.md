<p align="center">
  <img src="docs/screenshots/icon.png" width="128" alt="MacSlim icon">
</p>

<h1 align="center">MacSlim</h1>

<p align="center">
  <b>Slim down your Mac. Know exactly what you're deleting.</b><br>
  MacSlim finds the caches, app leftovers and developer junk that quietly fill your disk,<br>
  explains each one in a single sentence, and cleans only what you choose.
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
  <img src="docs/screenshots/scan-en.png" width="820" alt="MacSlim scan results">
</p>

<p align="center">
  <code>brew install --cask duoan/tap/macslim</code><br>
  <sub>Free and open source · No account · No network access · Every release built in public by GitHub Actions</sub>
</p>

## Why MacSlim

Disks rarely fill up with your own files. They fill up with things nobody mentioned: browser caches, Xcode build folders, an AI model a browser downloaded on its own, `node_modules` in last year's projects, and the data of every app you ever uninstalled. MacSlim finds them in seconds and tells you, item by item, what happens if you remove them.

- **One click, no guesswork.** Safe items are ticked for you. Anything that could matter is listed but left unticked, with one sentence on what you'd lose.
- **Undo built in.** Files go to the Trash, and you can put them back from **History** with one click.
- **Made for developers too.** It understands Xcode, JetBrains IDEs, npm, pnpm, Yarn, Bun, pip, uv, conda, Poetry, Cargo, Go, Gradle, Maven, CocoaPods, Docker, Homebrew, Playwright and dozens more.
- **Private by design.** MacSlim has no network code at all. Nothing about your disk leaves your Mac.
- **English and 简体中文.** It follows your system language; switch any time in Settings.

How much space you get back depends on your Mac.

## Features

| | |
|---|---|
| **Slim Down in one click**<br>One scan covers browser, app and system caches, logs, old installers in Downloads, Messages attachments, Apple Music and podcast downloads, old iPhone backups and updates, and developer tools. | **Apps you deleted, finally gone**<br>Finds what removed apps and tools left behind, including hidden folders like `~/.cursor` in your home folder. |
| <img src="docs/screenshots/scan-en.png" alt="Slim Down"> | <img src="docs/screenshots/leftovers-en.png" alt="Leftovers of uninstalled apps"> |
| **"System Data", explained**<br>See what macOS counts as System Data, and fix the biggest parts with one button each. Don't use Mail, Music or Podcasts? Delete their data in one click. | **Made for developers**<br>Build output, package caches, old IDE and CLI versions, and dependencies of projects you stopped working on. |
| <img src="docs/screenshots/system-data-en.png" alt="System Data"> | <img src="docs/screenshots/developer-en.png" alt="Developer Junk"> |
| **Uninstall apps completely**<br>Removes an app together with what it left in `~/Library`. Matches by bundle ID are ticked; guesses by name are not. | **See where your space went**<br>Disk Map shows your whole disk as a ring, folder by folder, with a one-click jump to your home folder. Big Files finds the large files you forgot. |
| <img src="docs/screenshots/uninstaller-en.png" alt="Uninstaller"> | <img src="docs/screenshots/disk-map-en.png" alt="Disk Map"> |

## Safe by design

- **Only sure things are ticked.** Anything that's a guess, was used recently, or might be your own work is listed but never pre-selected.
- **Running apps are left alone.** If an app is open, its caches are skipped and MacSlim offers to quit it first.
- **Never deleted, not even by hand:** Keychains, iCloud Drive and Photos libraries. Your mail and Messages chats are deleted only when you click **Delete Data…** for that app on the System Data page.
- **Never deleted by a scan rule:** browser history, cookies, passwords and bookmarks, or anything in Documents, Desktop, Pictures and your projects other than rebuildable build output.
- **Trash first.** Files go to the Trash, and History restores any of them. The only exceptions are cleanups run by the tools themselves (Homebrew, conda, Docker) and removing simulator runtimes. Those are marked "can't be undone", and the ones that touch more than pure cache are never pre-selected.
- **Recently changed things stay unticked.** A project you edited this month, or a removed app's folder that changed in the last few days, is never pre-selected.

## Install

**Homebrew (recommended)**

```bash
brew install --cask duoan/tap/macslim
```

This also installs the `macslim` command. Update later with `brew upgrade --cask macslim`.

**Download**

1. Download `MacSlim-x.y.z.zip` from [Releases](https://github.com/duoan/macslim/releases/latest), unzip it, and drag **MacSlim.app** into Applications.
2. The first time you open it, macOS says it can't verify the developer (MacSlim isn't notarized by Apple). Open **System Settings › Privacy & Security**, scroll down, and click **Open Anyway**. You only do this once.

Requires macOS 26 Tahoe or later, on Apple silicon or Intel.

## First run

1. Click **Scan My Mac**. Scanning only reads; it never changes a file.
2. Look through the list. Ticked items are **Recommended**. Unticked ones say what you'd lose. Expand any item to see its exact paths.
3. Click **Move to Trash**. Changed your mind? Open **History** and click **Restore**.

For a complete scan, give MacSlim **Full Disk Access** (System Settings › Privacy & Security › Full Disk Access). Without it, MacSlim can't see inside `~/Library/Containers`, where sandboxed apps keep their data. The **Open Settings** button in the app takes you there. Every page is explained in the [user guide](docs/guide.md).

## Command line

The `macslim` command runs the same scan in your terminal. It only reads; cleaning happens in the app.

```bash
macslim            # what can be cleaned, by category
macslim --paths    # with every path (your home folder is shown as ~)
macslim --help
```

Homebrew installs it for you. If you downloaded the zip, link it onto your PATH once:

```bash
sudo ln -sf /Applications/MacSlim.app/Contents/Helpers/macslim /usr/local/bin/macslim
```

The command uses your terminal's permissions: give your terminal Full Disk Access for a complete scan.

## FAQ

**Is it really free?** Yes. MIT-licensed, no in-app purchases, no account.

**Why isn't it notarized?** Notarization needs a paid Apple Developer account. Every release is built from this repository by [GitHub Actions](.github/workflows/release.yml), so you can see exactly what you run, or [build it yourself](docs/development.md).

**Will cleaning break my apps?** Caches are rebuilt automatically; the first launch after cleaning may be a little slower. Anything whose loss you would notice is unticked and says so.

**Will it delete `node_modules` while I'm working?** No. Projects you changed in the last 30 days are listed but not ticked. Folders that git tracks, projects in iCloud, and virtual environments holding your own files are skipped entirely.

**How do I uninstall MacSlim?** `brew uninstall --zap --cask macslim`, or drag it to the Trash and delete `~/Library/Application Support/MacSlim`.

## Contributing

Building, testing, where the rules live, and how releases work: see [docs/development.md](docs/development.md). Issues and pull requests are welcome, especially cleanup rules for tools you use.

## License

[MIT](LICENSE). MacSlim is an independent project, not affiliated with Apple or with any app it cleans up after. Product names mentioned here belong to their owners and are used only to say what MacSlim works with.
