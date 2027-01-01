# Keeb Shelf – Release-Ablauf

So entstehen die Releases dieses Forks (`Dub76/keeb-shelf`). Ein Debug-Bundle aus `script/build_and_run.sh` ist **nicht** auslieferbar.

## Was ein Release ist

- **Mac:** Tag `vX.Y.Z`, ein DMG `Keeb-Shelf-X.Y.Z-arm64.dmg` mit `Keeb Shelf.app` (nur Apple Silicon, ab macOS 14) und die Datei `Keeb-Shelf-X.Y.Z-arm64.dmg.sha256`. Die App ist nur ad hoc signiert und nicht notarisiert.
- **Windows/Linux:** eigenes Repository [Dub76/keeb-shelf-desktop](https://github.com/Dub76/keeb-shelf-desktop) mit eigenem Release-Ablauf (siehe dessen README). Hier liegen nur die Desktop-Releases bis 0.6.0.
- Die Bundle-ID bleibt dauerhaft `de.r3d42.KeyboardManagerV2`. Daran hängen Daten, Einstellungen und der iCloud-Ordner.

## Update-Vertrag

Die Mac-App fragt `releases/latest` ab und akzeptiert nur Tags `vX.Y.Z`. Installierbar ist ein Update nur, wenn das Release ein DMG mit Endung `-arm64.dmg` **und** die passende `.sha256`-Datei enthält. Deshalb:

- Das Mac-Release muss „Latest“ sein.
- Der Tag muss zu `MARKETING_VERSION` passen. Sonst bietet die App bei jedem Start dasselbe Update an.

## 1. Version vorbereiten (per PR nach `main`)

- `KeyboardManager.xcodeproj/project.pbxproj`: `MARKETING_VERSION` und `CURRENT_PROJECT_VERSION` (+1) in allen Konfigurationen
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
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
  CLANG_COVERAGE_MAPPING=NO
```

`CLANG_COVERAGE_MAPPING=NO` muss im Befehl stehen: Über das Scheme schaltet Xcode sonst auch für Release Code zur Messung der Testabdeckung ein, und eine Einstellung im Projekt oder Scheme hilft dagegen nicht.

```bash
APP=".build/release/Build/Products/Release/Keeb Shelf.app"
mkdir -p dist/release
python3 -m venv .build/dmgenv && .build/dmgenv/bin/pip install -q dmgbuild==1.6.5
.build/dmgenv/bin/dmgbuild -s script/dmg/settings.py -D app="$APP" "Keeb Shelf $VERSION" \
  "dist/release/Keeb-Shelf-$VERSION-arm64.dmg"
(cd dist/release && shasum -a 256 "Keeb-Shelf-$VERSION-arm64.dmg" > "Keeb-Shelf-$VERSION-arm64.dmg.sha256")
```

Fenster und Hintergrund des DMG stehen in `script/dmg/`. Das Bild zeichnet `swift script/dmg/background.swift script/dmg/background.tiff`. Nach einer Änderung das DMG im Finder öffnen und ansehen.

Vor dem Veröffentlichen das gemountete DMG prüfen: Die App zeigt Version `$VERSION`, `lipo -archs` meldet `arm64`, `codesign --verify --deep --strict` ist ok, und im App-Bundle liegen `LICENSE`, `LICENSE-MIT`, `LICENSING.md` und `THIRD_PARTY_NOTICES.md`.

Das Binary darf keine Build-Pfade mit dem Benutzernamen enthalten. Dafür sorgen `DEPLOYMENT_POSTPROCESSING`/`STRIP_INSTALLED_PRODUCT` (Symbole entfernen) und `-file-prefix-map` in der Release-Konfiguration; die CI prüft es ebenfalls. Code zur Testabdeckung (Abschnitte `__llvm_*`) darf auch nicht enthalten sein, denn seine Daten sind komprimiert und für `strings` unsichtbar. Beide Prüfungen müssen leer bleiben:

```bash
strings -a "$APP/Contents/MacOS/Keeb Shelf" | grep -E '/Users/|/private/var/|/Volumes/'
otool -l "$APP/Contents/MacOS/Keeb Shelf" | grep 'sectname __llvm_'
```

## 3. Tags und Releases

```bash
COMMIT=$(git rev-parse HEAD)
git tag "v$VERSION" "$COMMIT"
git push origin "v$VERSION"
```

```bash
gh release create "v$VERSION" \
  "dist/release/Keeb-Shelf-$VERSION-arm64.dmg" "dist/release/Keeb-Shelf-$VERSION-arm64.dmg.sha256" \
  --repo Dub76/keeb-shelf --verify-tag --title "Keeb Shelf $VERSION" \
  --notes-file "RELEASE_NOTES/$VERSION.md" --latest
```

## 4. Nachprüfen

- Das DMG frisch vom Release laden und mit `shasum -a 256 -c` gegen die `.sha256`-Datei prüfen.
- `gh api repos/Dub76/keeb-shelf/releases/latest --jq .tag_name` muss `vX.Y.Z` zeigen.
