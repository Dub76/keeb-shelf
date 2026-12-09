# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Keeb Shelf: inventory app for mechanical keyboards (boards, keycap sets, artisans, switches, PCBs, with photos). Two independent apps share one data format:

- `KeyboardManager/`: native macOS app (SwiftUI, Swift 6, macOS 14+, Apple Silicon). Xcode project, only dependency ZIPFoundation (SPM).
- `desktop/`: Windows/Linux app (Tauri 2: TypeScript frontend in `desktop/src`, Rust backend in `desktop/src-tauri/src`).

The apps exchange data only through ZIP backups (schema 6). Changes to backup/manifest fields usually need both sides: `KeyboardManager/Services/Backup/*` and `desktop/src-tauri/src/store.rs` (which mirrors the macOS size limits).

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
```

Desktop app (run in `desktop/`; needs Node 24+, Rust stable):

```bash
npm ci
npm run tauri dev
npm run build                       # tsc --noEmit + vite build
node --test src/*.test.ts           # frontend tests (single file: node --test src/csv.test.ts)
cd src-tauri && cargo test          # Rust tests (single: cargo test <name>)
KM_REAL_BACKUP=/path/backup.zip cargo test -- --ignored   # round trip with a real macOS backup
```

## Architecture

### macOS app

- `Stores/InventoryStore.swift`: the single `@MainActor @Observable` store. Holds the whole `InventorySnapshot`, routing, selection, filters, editor state, and the state machines for backup export/restore, automatic backups and report export. Views call into it; writes are serialized through `writeChain`.
- Persistence (`Services/Persistence`): `InventoryRepository` loads/saves the whole snapshot. `SQLiteInventoryRepository` stores it as one JSON blob in table `app_snapshot` (raw `SQLite3`, no ORM). Edits go through `InventoryEditingService`, not direct snapshot mutation.
- `Support/InventoryStorageLayout.swift`: data folder layout (`Current/inventory.sqlite`, `Current/Photos`, `Current/Thumbnails`, `Staging`, `Backups`). The root is Application Support `de.r3d42.KeyboardManagerV2` or a user-chosen folder (e.g. iCloud Drive) stored in UserDefaults `dataFolderPath`. `InstanceLock` prevents two app instances on one data folder.
- Backups (`Services/Backup`): `BackupExportService` writes ZIPs, `BackupArchiveReader` validates them (size/count limits), `BackupRestoreService` restores via `Staging` and keeps the previous state in `Backups/<restore-id>-previous`.
- Photos: `PhotoImportService` strips GPS metadata on import; backups also strip it. Do not weaken this (see PRIVACY.md).
- Reports/CSV in `Services/Reports` (PDF/XLSX export, CSV import/export).
- `AppUpdateService`: checks GitHub `releases/latest`, accepts only tags `vX.Y.Z`, requires an `-arm64.dmg` plus matching `.sha256` asset.
- Localization: German is the source language (keys are the German text). Runtime strings use `L10n.text("…")`. Every `L10n.text` key needs an English entry in the `translations` map in `tools/update_localizations.cjs`; the script fails otherwise.
- Test hooks: `KEYBOARD_MANAGER_UI_TEST_ROOT` redirects data and UserDefaults for UI tests and disables update checks; under XCTest no instance lock is taken.
- The Xcode project does not use synchronized folders: new Swift files must be added to `project.pbxproj`.

### Desktop app

- Rust (`main.rs`) exposes Tauri commands (`load`, `save`, photo add/remove, clipboard, backup status/mirror, file and XLSX writing). `store.rs` keeps the collection as `Current/manifest.json` plus `Current/photos/`, and handles backup import/export; before each import the old data goes to `Backups/before-import-<millis>`. `gps.rs` strips GPS from images.
- Frontend: `main.ts` is the UI; logic lives in small tested modules (`csv`, `query`, `relations`, `report`, `stats`, `bulk`, `update`, `i18n`). Same German-source scheme as macOS: English texts in `en.ts`; the language is stored in the collection (`meta.language`) so it travels with backups.

## Fixed identifiers

Never change the bundle ID `de.r3d42.KeyboardManagerV2` or the data folder name: existing collections, settings and the iCloud folder depend on them. The desktop data folder is `de.r3d42.KeyboardManagerDesktop`.

## Releases

Follow RELEASE.md. Key constraints:
- Version bump: `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in all configurations of `project.pbxproj`; desktop version in `package.json`, `tauri.conf.json` and `Cargo.toml` (then refresh both lockfiles); add `RELEASE_NOTES/X.Y.Z.md`.
- Mac tag `vX.Y.Z` must match `MARKETING_VERSION` and its release must be "Latest". Desktop tag `desktop-vX.Y.Z` triggers `.github/workflows/desktop.yml`, which creates its release with `--latest=false`.
- `script/build_and_run.sh` output is a Debug build and never shippable.
- CI: `ci.yml` (macOS unit tests, skips `desktop/**` and Markdown changes) and `desktop.yml` (Windows/Linux tests and installers).
