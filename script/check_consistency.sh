#!/usr/bin/env bash
# Schnelle Prüfungen ohne Xcode (laufen in der CI auf Linux und lokal):
# Übersetzungen, Versionsnummern, Release-Notes, Projektdateien, Bundle-ID.
set -euo pipefail
cd "$(dirname "$0")/.."

pbx=KeyboardManager.xcodeproj/project.pbxproj
fail=0
error() { echo "::error::$1"; fail=1; }

# 1. Jeder L10n.text-Schlüssel hat eine englische Übersetzung, und der Katalog
#    ist mit tools/update_localizations.cjs synchron.
catalog=KeyboardManager/Localizable.xcstrings
before="$(mktemp)"
cp "$catalog" "$before"
if ! node tools/update_localizations.cjs; then
  error "tools/update_localizations.cjs ist fehlgeschlagen (fehlende englische Übersetzung?)"
fi
if ! cmp -s "$before" "$catalog"; then
  cp "$before" "$catalog"   # lokale Arbeitskopie nicht verändert zurücklassen
  error "Localizable.xcstrings ist nicht synchron: node tools/update_localizations.cjs ausführen und committen"
fi
rm -f "$before"

# 2. Version in allen Konfigurationen gleich, Release-Notes vorhanden.
versions="$(grep -E '^[[:space:]]*MARKETING_VERSION = ' "$pbx" | sed -E 's/.*= ([^;]+);/\1/' | sort -u)"
builds="$(grep -E '^[[:space:]]*CURRENT_PROJECT_VERSION = ' "$pbx" | sed -E 's/.*= ([^;]+);/\1/' | sort -u)"
if [ "$(printf '%s\n' "$versions" | wc -l)" -ne 1 ] || [ -z "$versions" ]; then
  error "MARKETING_VERSION unterscheidet sich zwischen Konfigurationen: $(echo $versions)"
elif [ ! -f "RELEASE_NOTES/$versions.md" ]; then
  error "RELEASE_NOTES/$versions.md fehlt (MARKETING_VERSION = $versions)"
fi
if [ "$(printf '%s\n' "$builds" | wc -l)" -ne 1 ] || [ -z "$builds" ]; then
  error "CURRENT_PROJECT_VERSION unterscheidet sich zwischen Konfigurationen: $(echo $builds)"
fi

# 3. Das Projekt nutzt keine synchronisierten Ordner: jede Swift-Datei muss
#    in project.pbxproj als Quelle eingetragen sein.
while IFS= read -r file; do
  name="$(basename "$file")"
  grep -qF "/* $name in Sources */" "$pbx" || error "$file ist nicht in $pbx eingetragen"
done < <(find KeyboardManager KeyboardManagerTests KeyboardManagerUITests -name '*.swift' | sort)

# 4. Feste Kennungen: Bundle-ID und Datenordner dürfen sich nie ändern.
app_ids="$(grep -E 'PRODUCT_BUNDLE_IDENTIFIER = ' "$pbx" | grep -vE 'Tests;' | sed -E 's/.*= ([^;]+);/\1/' | sort -u)"
[ "$app_ids" = "de.r3d42.KeyboardManagerV2" ] || error "Bundle-ID der App ist nicht de.r3d42.KeyboardManagerV2: $(echo $app_ids)"
grep -qF 'applicationDirectoryName = "de.r3d42.KeyboardManagerV2"' KeyboardManager/Support/InventoryStorageLayout.swift \
  || error "Datenordner-Name in InventoryStorageLayout.swift wurde geändert"

if [ "$fail" -ne 0 ]; then
  exit 1
fi
echo "Alle Konsistenzprüfungen bestanden (Version $versions, Build $builds)."
