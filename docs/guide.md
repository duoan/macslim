# MacSlim user guide

[简体中文](guide.zh-CN.md) · [Back to README](../README.md)

- [Install](#install)
- [Permissions](#permissions)
- [Overview](#overview)
- [Slim Down](#slim-down)
- [System Data](#system-data)
- [Developer Junk and App Caches](#developer-junk-and-app-caches)
- [Big Files](#big-files)
- [Uninstaller](#uninstaller)
- [Disk Map](#disk-map)
- [Trash](#trash)
- [History: undo a cleanup](#history-undo-a-cleanup)
- [Settings](#settings)
- [Command line](#command-line)
- [Updating and removing MacSlim](#updating-and-removing-macslim)
- [Troubleshooting](#troubleshooting)

## Install

**Homebrew**

```bash
brew install --cask duoan/tap/macslim
```

**Download**

1. Download `MacSlim-x.y.z.zip` from [Releases](https://github.com/duoan/macslim/releases/latest).
2. Unzip it and drag **MacSlim.app** into **Applications**.
3. Open it. macOS says it can't verify the developer, because MacSlim isn't notarized by Apple. Click **Done**.
4. Open **System Settings › Privacy & Security**, scroll to the bottom, and click **Open Anyway** next to MacSlim. Confirm with your password or Touch ID.

You only do this once. Homebrew installs open right away.

MacSlim needs macOS 26 Tahoe or later and runs natively on Apple silicon and Intel.

## Permissions

MacSlim works without any permission, but two make it complete:

| Permission | What it's for | Without it |
|---|---|---|
| **Full Disk Access** | Reading `~/Library/Containers` and `~/Library/Group Containers`, where sandboxed apps (WeChat, Mail, Podcasts…) keep their data; measuring the whole Trash | Those folders are skipped, so leftovers of sandboxed apps aren't found |
| **App Management** | Moving apps from Applications to the Trash in the Uninstaller | macOS asks for it the first time you uninstall an app |

To turn on Full Disk Access:

1. Click **Open Settings** on the Overview page (or open **System Settings › Privacy & Security › Full Disk Access**).
2. Switch on **MacSlim**. If it isn't listed, click **+** and choose `/Applications/MacSlim.app`.
3. Quit and reopen MacSlim.

Updates keep the permission: every release is signed with the same certificate.

## Overview

The disk bar shows your startup disk: what's used and what's free. After a scan, the part MacSlim can clean is colored by category (browsers, developer, apps, system caches, logs). Click **ⓘ** for an explanation of how macOS counts space.

## Slim Down

Click **Scan My Mac**. Scanning only reads files and usually takes a few seconds.

Results are grouped by category. Each row shows:

- a **title** and its size;
- a **badge**: **Recommended** items are ticked for you; **Not recommended** items are listed but unticked;
- one sentence on **what happens if you delete it** ("Downloaded again as needed", "Your own modules installed with mvn install exist only here"…);
- an arrow **›** that expands the row to show every path. You can tick or untick single paths.

When you're ready, click **Move to Trash** at the bottom. The footer shows how much is selected.

Things to know:

- **"Quit X first"**: an app that's running keeps its caches open, so MacSlim skips them. Click **Quit** next to the row, or quit the app yourself, then scan again.
- **Items cleaned by the tool itself** (Homebrew, conda, Docker) run that tool's own cleanup command. They can't be undone, and the row says so. Only pure caches among them (conda's downloaded packages, Docker's build cache) are ticked.
- **Leftovers of uninstalled apps** are found by bundle ID and by known folder names, including hidden folders in your home folder (`~/.codex`, `~/.cursor`, `~/.config/zed`…). If MacSlim can still find the app, any app with that name, or its command-line tool (also when installed through pyenv, mise, asdf, fnm or `pip install --user`), the folder isn't listed. Anything that changed in the last 3 days stays unticked, in case the app lives on an external disk. Browser data (saved passwords, bookmarks, history) and hidden tool folders in your home folder (settings, logins, history) are listed but never ticked.
- **Projects**: `node_modules`, `.venv`, `target`, `.build`, `build`, `__pycache__` and similar folders are grouped per project. Projects untouched for 30 days are ticked; projects you're working on are listed but unticked. Folders tracked by git, projects in iCloud, and virtual environments holding your own files are never listed.
- **Apple apps**: Podcasts episodes you downloaded, Messages preview thumbnails, old iTunes library backups and iPhone/iPad software updates are ticked. Photos, videos and files from Messages chats, Apple Music downloads, iPhone/iPad backups and attachment copies Mail saved are listed unticked, because each one says what you would lose. Your mail itself and your Messages chat history are never touched.

Space is freed when the Trash is emptied (see [Trash](#trash)).

## System Data

"System Data" in System Settings is a catch-all for everything that isn't an app, a document or a photo. This page shows what's actually in it.

**Turn off space-hungry features** (top):

| Row | What the button does |
|---|---|
| **In-app caches** | Web and graphics caches that apps like Slack and VS Code keep in their own folders. **Clean** moves them to the Trash. |
| **Data left by uninstalled apps** | The same leftovers Slim Down finds. **Clean** moves them to the Trash. |
| **Chrome on-device AI (Gemini Nano)** | Chrome downloads a ~4 GB model in the background. **Turn Off & Delete** turns the feature off in Chrome and deletes the model, so it isn't downloaded again. |
| **iOS simulator runtimes** | Simulator systems downloaded by Xcode. Each can be removed (Xcode downloads it again when needed). |
| **Apple Intelligence** | Shown for information. The models sit in a protected system area that no app can delete; macOS removes them itself when it needs space. |

**Data of built-in Apple apps**: Mail, Messages, Music, Podcasts and TV come with macOS and can't be removed, but if you don't use them you can delete all their data on this Mac. **Delete Data…** says exactly what you'd lose, quits the app, then moves its data to the Trash. Mail in iCloud, Gmail or Exchange downloads again next time you open Mail; mail in POP accounts and "On My Mac" mailboxes exists only on this Mac. Keychains, iCloud Drive and Photos libraries are never touched.

**What's in System Data** (bottom) measures the rest: app data, caches, logs, temporary files, and more. Click **Measure Again** after cleaning.

## Developer Junk and App Caches

These pages show the Slim Down results for one category. **Developer Junk** includes:

- Xcode DerivedData, Archives, old device symbols, simulator caches;
- old JetBrains IDE versions (PyCharm 2025.2 when you use 2026.3), and the current version's caches if you haven't opened the IDE for a while. Local History (the IDE's record of your edits) is always kept, for Android Studio too;
- package-manager caches: npm, pnpm, yarn, bun, deno, pip, uv, poetry, conda, Cargo, Go, Gradle, Maven, CocoaPods, Composer, Bundler, NuGet and more;
- old versions of command-line tools (Claude Code, Cursor Agent) and the backups tools leave next to themselves when they update;
- project build output (see [Slim Down](#slim-down));
- Homebrew, conda and Docker cleanups.

## Big Files

Click **Scan** (on an empty page) or **Scan Again** to find files in your home folder that are over 500 MB, or over 100 MB and not opened for six months. `~/Library` and hidden folders are skipped; apps and libraries count as one item.

Nothing here is ever ticked for you. Tick what you don't need and click **Move to Trash**. For files stored in iCloud Drive, **Remove Download** frees the local copy and keeps the file in iCloud.

## Uninstaller

Lists apps that didn't come with macOS. Sort **By Size**, **By Last Used** or **By Name**.

Select an app to see:

- **The app itself**: always removed;
- **Leftover files** in `~/Library`: files that match the app's bundle ID are ticked; files that only match its name are marked **Guessed by name** and unticked.

If another copy of the same app is installed (same bundle ID, for example `Slack 2.app`), the files in `~/Library` that both copies share aren't listed, and the page says why.

Click **Uninstall**. The app and the ticked files go to the Trash; you can restore them from History. If the app is running, quit it first.

For JetBrains IDEs, the IDE's versioned folders are found too. Caches and logs are ticked; settings, plugins and scratch files are listed unticked. Data used by another JetBrains IDE you still have, or by JetBrains Toolbox, is never touched.

## Disk Map

A ring chart of your whole disk (Macintosh HD). Folders appear as soon as each one is measured; the whole disk takes a little while the first time. Click a slice or a row to go inside; use **‹** to go back, or **Home folder** to jump straight to yours. The gray slice is used space no folder accounts for: local snapshots, virtual memory, system updates, the recovery system and folders MacSlim may not read. Only things in your home folder and Applications can be moved to the Trash from here. Right-click a row to **Show in Finder**, **Move to Trash…**, or, for iCloud files, **Remove Download**. **Recalculate** measures again.

## Trash

Shows what's in the Trash and how much space it takes.

- **Empty MacSlim's Items** deletes only what MacSlim put there.
- **Empty Entire Trash** deletes everything in the Trash (needs Full Disk Access).

Emptying is permanent. To get something back, restore it from History first.

## History: undo a cleanup

Every cleanup is recorded with what it moved. Click **Restore** to put a whole cleanup back where it was, or expand it and click **Put Back** next to a single item. Items deleted by a tool's own command (Homebrew, conda, Docker) are shown as "Deleted (can't be restored)".

The history file lives at `~/Library/Application Support/MacSlim/history.jsonl`.

## Settings

Open **MacSlim › Settings** (⌘,). **Language** is **Same as System** by default; choose English or 简体中文 and click **Reopen Now**. **Full Disk Access** shows whether MacSlim has it, with a button to open the right System Settings page.

After any cleanup, restore or uninstall, the other pages update on their own: Slim Down rescans quietly in the background and Disk Map measures again.

## Command line

The `macslim` command runs the same scan in your terminal and never changes a file:

```bash
macslim            # what can be cleaned, by category
macslim --paths    # with every path (your home folder is shown as ~)
```

Homebrew installs it. With the downloaded zip, link it once: `sudo ln -sf /Applications/MacSlim.app/Contents/Helpers/macslim /usr/local/bin/macslim`. It runs with your terminal's permissions, so give the terminal Full Disk Access for a complete scan.

## Updating and removing MacSlim

- **Update**: `brew upgrade --cask macslim`, or download the new zip and replace the app.
- **Remove**: `brew uninstall --zap --cask macslim`, or drag MacSlim to the Trash and delete `~/Library/Application Support/MacSlim`.

## Troubleshooting

**"MacSlim can't be opened because Apple cannot check it for malicious software."**
See [Install](#install), step 4. Or install with Homebrew.

**I turned on Full Disk Access but MacSlim still says it doesn't have it.**
Quit and reopen MacSlim; macOS applies the permission at launch. If MacSlim isn't in the list, add `/Applications/MacSlim.app` with **+**.

**My disk didn't get any emptier.**
Files moved to the Trash still take space. Empty the Trash on the Trash page. macOS also reports free space with some delay, and local Time Machine snapshots can hold on to deleted files for a while.

**A row says "Quit X first" and can't be ticked.**
That app is running. Click **Quit**, or quit it yourself, and scan again.

**Something was cleaned that I wanted to keep.**
Open History and click **Restore** on that cleanup, before you empty the Trash.

**I found a bug or a folder MacSlim should know about.**
[Open an issue](https://github.com/duoan/macslim/issues). The output of `macslim --paths` helps, but check it for private paths first.
