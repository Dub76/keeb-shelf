# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Keeb Shelf: inventory app for mechanical keyboards (boards, keycap sets, artisans, switches, PCBs, with photos). This repository holds the native macOS app in `KeyboardManager/` (SwiftUI, Swift 6, macOS 14+, Apple Silicon; Xcode project, only dependency ZIPFoundation via SPM).

The Windows/Linux app (Tauri 2) lives in its own repository, Dub76/keeb-shelf-desktop. The apps exchange data only through ZIP backups (export writes schema 6, import accepts 3–6). Changes to backup/manifest fields usually need both repositories: `KeyboardManager/Services/Backup/*` here and `src-tauri/src/store.rs` there (which mirrors the macOS size limits). A local `desktop/` folder is an untracked leftover of the moved app; ignore it.

README, RELEASE.md, release notes and UI source strings are written in German.

## Commands

macOS app:

```bash
xcodebuild -project KeyboardManager.xcodeproj -scheme KeyboardManager -configuration Debug test   # all tests
# CI runs unit tests only (UI tests need an unlocked interactive session with local signing):
xcodebuild test -project KeyboardManager.xcodeproj -scheme KeyboardManager -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -only-testing:KeyboardManagerTests CODE_SIGNING_ALLOWED=NO
# single test class / method:
#   -only-testing:KeyboardManagerTests/BackupRestoreServiceTests
#   -only-testing:KeyboardManagerTests/BackupRestoreServiceTests/testName
./script/build_and_run.sh          # build Debug into dist/Keeb Shelf.app and launch (kills a running dev instance)
./script/build_and_run.sh --build  # build only
node tools/update_localizations.cjs  # sync English translations into Localizable.xcstrings
./script/check_consistency.sh        # Linux-safe checks also run in CI: translations, versions, release notes, pbxproj entries, bundle ID
```


## Architecture

### macOS app

- `Stores/InventoryStore.swift`: the single `@MainActor @Observable` store. Holds the whole `InventorySnapshot`, routing, selection, filters, editor state, and the state machines for backup export/restore, automatic backups and report export. Views call into it; writes are serialized through `writeChain`.
- Persistence (`Services/Persistence`): `InventoryRepository` loads/saves the whole snapshot. `SQLiteInventoryRepository` stores it as one JSON blob in table `app_snapshot` (raw `SQLite3`, no ORM). Edits go through `InventoryEditingService`, not direct snapshot mutation.
- `Support/InventoryStorageLayout.swift`: data folder layout (`Current/inventory.sqlite`, `Current/Photos`, `Current/Thumbnails`, `Staging`, `Backups`). The root is Application Support `de.r3d42.KeyboardManagerV2` or a user-chosen folder (e.g. iCloud Drive) stored in UserDefaults `dataFolderPath`. `InstanceLock` prevents two app instances on one data folder, but only on the same Mac (not across Macs sharing iCloud Drive).
- Backups (`Services/Backup`): `BackupExportService` writes ZIPs, `BackupArchiveReader` validates them (size/count limits), `BackupRestoreService` restores via `Staging` and keeps the previous state in `Backups/<restore-id>-previous`.
- Photos: `PhotoImportService` strips GPS metadata on import; backups also strip it. Do not weaken this (see PRIVACY.md).
- Reports/CSV in `Services/Reports` (PDF/XLSX export, CSV import/export).
- `AppUpdateService`: checks GitHub `releases/latest`, accepts only tags `vX.Y.Z`, requires an `-arm64.dmg` plus matching `.sha256` asset.
- Localization: German is the source language (keys are the German text). Runtime strings use `L10n.text("…")`. Every `L10n.text` key needs an English entry in the `translations` map in `tools/update_localizations.cjs`; the script fails otherwise.
- Test hooks: `KEYBOARD_MANAGER_UI_TEST_ROOT` redirects data and UserDefaults for UI tests and disables update checks; under XCTest no instance lock is taken.
- The Xcode project does not use synchronized folders: new Swift files must be added to `project.pbxproj`.


## Fixed identifiers

Never change the bundle ID `de.r3d42.KeyboardManagerV2` or the data folder name: existing collections, settings and the iCloud folder depend on them.

## Releases

Follow RELEASE.md. Key constraints:
- Version bump: `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in all configurations of `project.pbxproj`, and add `RELEASE_NOTES/X.Y.Z.md`.
- Mac tag `vX.Y.Z` must match `MARKETING_VERSION` and its release must be "Latest".
- `script/build_and_run.sh` output is a Debug build and never shippable.
- CI: `ci.yml` (macOS unit tests, skips Markdown changes), `consistency.yml` (Linux, `script/check_consistency.sh`), `ci-rerun.yml` (re-runs a `ci.yml` run once when it was cancelled without ever getting a macOS runner).
