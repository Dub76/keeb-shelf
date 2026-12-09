# Keyboard Manager Desktop (Windows/Linux) – Entwurf

Stand: 2026-11-29 · Branch `feature/tauri-desktop` · Ordner `desktop/`

## Ziel

Eine zweite App für Windows und Linux neben der nativen macOS-App. Die macOS-App bleibt unverändert.
Beide Apps tauschen Daten über das vorhandene ZIP-Backup (Schema 6) aus:

- macOS „Backup exportieren“ → Desktop „Backup importieren“
- Desktop „Backup exportieren“ → macOS „Backup wiederherstellen …“ (liest ZIP-Schema 3–6)

Die Desktop-App läuft technisch auch auf macOS (zum Entwickeln und Testen), wird dort aber nicht ausgeliefert.

## Technik

- Tauri 2: Rust-Kern, Oberfläche in TypeScript + Vite, ohne UI-Framework.
- Installer per GitHub Actions: Windows `.msi`/`.exe`, Linux `.AppImage`/`.deb`.

## Datenhaltung

Die App speichert ihren Bestand direkt im Schema-6-Format:

```
<App-Datenordner>/
  manifest.json      # exakt das Manifest des ZIP-Backups
  photos/<id>.<ext>  # Fotodateien
```

App-Datenordner: Windows `%APPDATA%\de.r3d42.KeyboardManagerDesktop`, Linux `~/.local/share/de.r3d42.KeyboardManagerDesktop`.

Gründe:

- Export = Ordner zippen, Import = ZIP prüfen und entpacken. Keine Umrechnung, also kein Verlust.
- Unbekannte Felder bleiben erhalten: Die Oberfläche ändert nur die Felder, die sie kennt.
- Bestand ist klein (Dutzende Einträge). SQLite bringt hier nichts.

Speichern ist atomar: `manifest.json.tmp` schreiben, flushen, umbenennen. Vor jedem Import wird der alte Ordner nach `Backups/vor-import-<Zeit>/` verschoben.

## Rust-Befehle (klein halten)

| Befehl | Aufgabe |
|---|---|
| `load()` | `manifest.json` lesen, leeres Manifest wenn keins da |
| `save(manifest)` | atomar schreiben |
| `add_photo(path)` | Bild prüfen (Typ per Inhalt, max. 30 MiB), als `photos/<uuid>.<ext>` kopieren, Metadaten zurückgeben |
| `remove_photo(id)` | Datei löschen |
| `export_zip(dest)` | ZIP mit `manifest.json` + `photos/` |
| `import_zip(src)` | Grenzen wie die macOS-App prüfen: ZIP ≤ 500 MiB, Manifest ≤ 10 MiB, Foto ≤ 30 MiB, Fotos gesamt ≤ 500 MiB, nur Pfade `manifest.json` und `photos/<id>.<ext>`, CRC, `schemaVersion == 6`, `format == "keyboard-manager-zip"` |

## Oberfläche (erste Version „Kern“)

- Seitenleiste: Keyboards, Keycap-Sets, Artisans, Switches, PCBs.
- Je Typ: Tabelle mit Suche, Galerie mit Hauptfoto, Editor.
- Editor wird aus einer Felddefinition je Typ erzeugt (Text, Zahl, Auswahl, Liste, Schalter, Verknüpfung).
- Beziehungen: Keycap-/Artisan-/PCB-Set → Board, Switch-Installationen mit Menge.
- Fotos hinzufügen, Hauptfoto wählen, entfernen.
- Deutsch zuerst; Englisch über dieselbe Textliste später.
- Ungespeicherte Änderungen: Rückfrage beim Wechsel.

## Später

Statistik, PDF-/XLSX-Berichte, CSV, Sammelbearbeitung, Undo, automatische Backups, Update-Prüfung, Englisch.

## Prüfung

- Rust-Tests: Rundlauf Import → Export → Import bytegleich im Manifest; Ablehnung von `../`-Pfaden, zu großen Einträgen, falschem Schema.
- Echte Probe: ZIP aus macOS 1.7.0 importieren, ändern, exportieren, in einer macOS-Testkopie übernehmen.
- CI baut Windows und Linux; manuell auf mindestens einem echten Windows- oder Linux-System starten.

## Stand 2026-11-29

- Gebaut: Rust-Kern (`desktop/src-tauri/src/store.rs`), Oberfläche (`desktop/src/`), CI `.github/workflows/desktop.yml`.
- Geprüft: 5 Rust-Tests und 4 Frontend-Tests grün. Ein echtes macOS-Backup (12 Boards, 32 Keycap-Sets, 63 Fotos) übersteht Import → Export → Import unverändert, Fotos bytegleich. Auf macOS durchgeklickt: Laden, Tabelle, Galerie, Bearbeiten und Speichern ändern nur das bearbeitete Feld.
- Entscheidungen beim Bauen: Das Altfeld `board.keycaps` bleibt unverändert (die macOS-App spiegelt den Namen nicht). Kaufdatum ist ein Textfeld `TT.MM.JJJJ`, weil ein leeres WebKit-Datumsfeld das heutige Datum grau anzeigt.
- Offen: Lauf der CI auf Windows/Linux, Start auf einem echten Windows-/Linux-System, Rückweg Desktop-Backup → macOS „Daten übernehmen“ in einer Testkopie.
