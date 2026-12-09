# Keeb Shelf – Release-Ablauf

So entstehen die Releases dieses Forks (`Dub76/keeb-shelf`). Ein Debug-Bundle aus `script/build_and_run.sh` ist **nicht** auslieferbar.

## Was ein Release ist

- **Mac:** Tag `vX.Y.Z`, ein DMG `Keeb-Shelf-X.Y.Z-arm64.dmg` mit `Keeb Shelf.app` (nur Apple Silicon, ab macOS 14) und die Datei `Keeb-Shelf-X.Y.Z-arm64.dmg.sha256`. Die App ist nur ad hoc signiert und nicht notarisiert.
- **Windows/Linux:** Tag `desktop-vX.Y.Z`. Den Rest erledigt der Workflow `.github/workflows/desktop.yml`.
- Die Bundle-ID bleibt dauerhaft `de.r3d42.KeyboardManagerV2`. Daran hängen Daten, Einstellungen und der iCloud-Ordner.

## Update-Vertrag

Die Mac-App fragt `releases/latest` ab und akzeptiert nur Tags `vX.Y.Z`. Installierbar ist ein Update nur, wenn das Release ein DMG mit Endung `-arm64.dmg` (ersatzweise `-universal.dmg`) **und** die passende `.sha256`-Datei enthält. Deshalb:

- Das Mac-Release muss „Latest“ sein. Desktop-Releases legt der Workflow mit `--latest=false` an.
- Der Tag muss zu `MARKETING_VERSION` passen. Sonst bietet die App bei jedem Start dasselbe Update an.

## 1. Version vorbereiten (per PR nach `main`)

- `KeyboardManager.xcodeproj/project.pbxproj`: `MARKETING_VERSION` und `CURRENT_PROJECT_VERSION` (+1) in allen Konfigurationen
- Desktop: `version` in `desktop/package.json`, `desktop/src-tauri/tauri.conf.json` und `desktop/src-tauri/Cargo.toml`; danach die Lockfiles mit `npm install` (in `desktop/`) und `cargo update -p keyboard-manager-desktop` (in `desktop/src-tauri/`) nachziehen
- `RELEASE_NOTES/X.Y.Z.md` schreiben
- Den PR erst mergen, wenn die CI grün ist

## 2. DMG bauen (lokal, vom gemergten `main`)

```bash
git switch main && git pull --ff-only
VERSION=X.Y.Z
grep -E '^[[:space:]]*MARKETING_VERSION = ' KeyboardManager.xcodeproj/project.pbxproj | sort -u   # muss $VERSION zeigen
```

```bash
xcodebuild build -project KeyboardManager.xcodeproj -scheme KeyboardManager \
  -configuration Release -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath .build/release ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=
```

```bash
APP=".build/release/Build/Products/Release/Keeb Shelf.app"
rm -rf .build/stage && mkdir -p .build/stage dist/release
ditto "$APP" ".build/stage/Keeb Shelf.app"
ln -s /Applications .build/stage/Applications
hdiutil create -volname "Keeb Shelf $VERSION" -srcfolder .build/stage -fs HFS+ -format UDZO \
  "dist/release/Keeb-Shelf-$VERSION-arm64.dmg"
(cd dist/release && shasum -a 256 "Keeb-Shelf-$VERSION-arm64.dmg" > "Keeb-Shelf-$VERSION-arm64.dmg.sha256")
```

Vor dem Veröffentlichen das gemountete DMG prüfen: Die App zeigt Version `$VERSION`, `lipo -archs` meldet `arm64`, `codesign --verify --deep --strict` ist ok, und im App-Bundle liegen `LICENSE`, `LICENSE-MIT`, `LICENSING.md` und `THIRD_PARTY_NOTICES.md`.

## 3. Tags und Releases

```bash
COMMIT=$(git rev-parse HEAD)
git tag "v$VERSION" "$COMMIT"
git tag "desktop-v<DESKTOP-VERSION>" "$COMMIT"
git push origin "v$VERSION" "desktop-v<DESKTOP-VERSION>"
```

```bash
gh release create "v$VERSION" \
  "dist/release/Keeb-Shelf-$VERSION-arm64.dmg" "dist/release/Keeb-Shelf-$VERSION-arm64.dmg.sha256" \
  --repo Dub76/keeb-shelf --verify-tag --title "Keeb Shelf $VERSION" \
  --notes-file "RELEASE_NOTES/$VERSION.md" --latest
```

Der Tag `desktop-v…` startet `desktop.yml`: Windows- und Linux-Builds, danach legt der Job `release` das Desktop-Release samt `SHA256SUMS.txt` an.

## 4. Nachprüfen

- Das DMG frisch vom Release laden und mit `shasum -a 256 -c` gegen die `.sha256`-Datei prüfen.
- `gh api repos/Dub76/keeb-shelf/releases/latest --jq .tag_name` muss `vX.Y.Z` zeigen.
- Beim Desktop-Release alle Dateien laden und gegen `SHA256SUMS.txt` prüfen.
