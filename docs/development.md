# Developing MacSlim

[Back to README](../README.md)

## Build from source

Needs Xcode 27 (Swift 6.4) on macOS 26 or later.

```bash
scripts/build-app.sh
```

This builds in release mode, assembles `build/MacSlim.app`, signs it, and installs it to `/Applications/MacSlim.app`. Set `MACSLIM_NO_INSTALL=1` to skip the install, `ARCHS="arm64 x86_64"` for a universal build, and `VERSION=1.2.3` to set the version.

Without a certificate the app is signed ad hoc, and macOS asks for Full Disk Access again after every build. Run `scripts/create-signing-cert.sh` once to create a self-signed **MacSlim Local Signing** certificate in your login keychain; from then on the signature, and so the permission, stays the same.

## Layout

| Target | What it is |
|---|---|
| `DeepCleanCore` | Everything that scans, decides and deletes. No UI. |
| `DeepClean` | The SwiftUI app (the binary is named MacSlim). |
| `macslim` | The read-only command-line scan. `build-app.sh` puts it in `MacSlim.app/Contents/Helpers/macslim` and the cask links it onto the PATH. From source: `swift run macslim [--paths]`. Its output is formatted by `CommandLineTool` in DeepCleanCore, so it's tested and translated like the app. |
| `DeepCleanCoreTests` | Swift Testing tests. |

## Where the rules live

- Fixed rules (Chrome, Xcode, npm, Homebrew…): `BuiltInRules.all` in `Sources/DeepCleanCore/Rules/StaticRules.swift`. Each rule has an id, a title, a category, `.safe` (Recommended, ticked) or `.review` (Not recommended, unticked), glob patterns, the bundle IDs whose running app should block it, and a one-sentence consequence.
- Rules that need to look around: the providers in the same folder: `JetBrainsProvider`, `LibraryCachesProvider`, `AppDataCachesProvider`, `UninstalledLeftoversProvider`, `ProjectArtifactsProvider`, `OldToolVersionsProvider`, `DevToolCommandsProvider`, `SimulatorProvider`, `DeviceSupportProvider`, `DownloadsInstallersProvider`. They're enabled in `Scanner.live` in `Environment/VolumeInfo.swift`.
- Protection: `Sources/DeepCleanCore/Safety/ProtectionPolicy.swift`. **Hard** protection (Keychains, Mail, Messages, iCloud Drive, Photos libraries) is never deleted. **Soft** protection (browser history and cookies, Documents, Desktop, project folders…) is never deleted by a rule, only when the user picks it by hand.

Every deletion goes through `Cleaner`, `Evictor` or `TrashManager`, and each of them checks `ProtectionPolicy` first.

### Adding a rule

1. Write a test in `Tests/DeepCleanCoreTests/` that builds the folder in a `TempHome` and expects the item (and expects that the user's own data next to it is *not* listed).
2. Add the rule. Use `.safe` only when deleting it can't lose anything the user would miss; otherwise `.review`, with a consequence that says what would be lost.
3. Write the title and consequence in Chinese inside `tr()` (the source language), then add English:

```bash
scripts/extract-strings.sh
python3 scripts/apply-translations.py   # lists strings that still need English
# add them to Localization/en.json and run it again
```

## Tests

```bash
swift test
```

Tests only ever run on a fake home folder built in a temporary directory (`TempHome`), with `DirectoryTrasher` instead of the real Trash and fake runners instead of real commands. They never touch your real home folder, Trash or apps.

## Trying cleanups safely

Point the app at a fake home folder with `DEEPCLEAN_HOME`:

```bash
scripts/make-fixture-home.sh /tmp/macslim-fixture
DEEPCLEAN_HOME=/tmp/macslim-fixture /Applications/MacSlim.app/Contents/MacOS/MacSlim
```

The window title then says "test home folder", the Trash is `/tmp/macslim-fixture/.Trash`, and no command (brew, conda, docker, simctl) is ever run.

### Screenshots

`scripts/make-demo-home.sh` builds a realistic-looking home folder for README screenshots. Big files are APFS clones, so tens of GB on screen take about 1.3 GB of disk:

```bash
scripts/make-demo-home.sh /tmp/macslim-demo
open -n /Applications/MacSlim.app --env DEEPCLEAN_HOME=/tmp/macslim-demo --args -AppleLanguages "(en)"
```

A demo home behaves like a test home, but the window doesn't say so and Big Files uses the real size limits. Delete `/tmp/macslim-demo` and `/tmp/macslim-demo.bases` afterwards.

## Releasing

Push a tag that starts with `v`. GitHub Actions runs the tests, builds a universal (Apple silicon + Intel) app, zips it, creates the GitHub Release, and updates the Homebrew tap:

```bash
git tag v0.2.0 && git push origin v0.2.0
```

Repository secrets (each is optional; without it, its step is skipped):

| Secret | Used for |
|---|---|
| `SIGNING_P12` / `SIGNING_P12_PASSWORD` | A fixed self-signed certificate (base64 p12) named **MacSlim Release Signing**. A fixed signature means users keep Full Disk Access across updates. |
| `TAP_DEPLOY_KEY` | A write deploy key for [duoan/homebrew-tap](https://github.com/duoan/homebrew-tap), used to update `Casks/macslim.rb`. |

The cask template is `packaging/macslim.rb.template`; release notes start from `packaging/release-notes.md`.
