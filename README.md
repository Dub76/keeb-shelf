<p align="center">
  <img src=".github/assets/icon.png" width="128" height="128" alt="Keeb Shelf App-Icon">
</p>

<h1 align="center">Keeb Shelf</h1>

<p align="center">
  Inventar-App für deine Sammlung mechanischer Tastaturen, mit Fotos und Backups.
</p>

<p align="center">
  <a href="https://github.com/Dub76/keeb-shelf/releases/latest"><img src="https://img.shields.io/github/v/release/Dub76/keeb-shelf?label=macOS&logo=apple" alt="Neueste macOS-Version"></a>
  <a href="https://github.com/Dub76/keeb-shelf/actions/workflows/ci.yml"><img src="https://github.com/Dub76/keeb-shelf/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B%20·%20Apple%20Silicon-lightgrey" alt="macOS 14 oder neuer, Apple Silicon">
  <a href="LICENSE"><img src="https://img.shields.io/badge/Lizenz-GPL--3.0--or--later-blue" alt="Lizenz GPL-3.0-or-later"></a>
</p>

---

## Funktionen

- Eigene Bereiche für Boards, Keycap-Sets, Artisans, Switches und PCBs. Die Teile lassen sich einem Board zuordnen.
- Die App speichert Fotos im Datenordner und entfernt GPS-Daten beim Import.
- Übersicht und Galerie mit Suche, Filtern und Statistik
- Berichte als PDF und XLSX, Import und Export als CSV
- ZIP-Backups, automatisch oder von Hand, mit geprüfter Wiederherstellung
- Sammlung und Backups auf Wunsch in einem eigenen Ordner, auch in iCloud Drive
- Die App meldet neue Versionen und prüft den Download per SHA-256.
- Für Windows und Linux gibt es eine eigene Desktop-App, Austausch über Backups ([Dub76/keeb-shelf-desktop](https://github.com/Dub76/keeb-shelf-desktop)).

## Installieren

1. Das neueste DMG `Keeb-Shelf-X.Y.Z-arm64.dmg` von den [Releases](https://github.com/Dub76/keeb-shelf/releases/latest) laden.
2. „Keeb Shelf.app“ in den Programme-Ordner ziehen.
3. Beim ersten Start blockiert macOS die App, weil sie nur ad hoc signiert und nicht notarisiert ist. Öffnen über **Systemeinstellungen → Datenschutz & Sicherheit → „Trotzdem öffnen“**.

> [!NOTE]
> Bis 1.9.0 hieß die App „Keyboard Manager V2.app“. Keeb Shelf nutzt dieselben Daten. Nach dem Umstieg die alte App löschen und beide nie gleichzeitig öffnen.

## Lokal bauen

```bash
xcodebuild -project KeyboardManager.xcodeproj -scheme KeyboardManager -configuration Debug test
./script/build_and_run.sh          # bauen und starten
./script/build_and_run.sh --build  # nur bauen
```

Der Debug-Build liegt danach unter `dist/Keeb Shelf.app`. Releases: [RELEASE.md](RELEASE.md).

## Datenschutz

Sammlung und Fotos liegen standardmäßig nur auf dem Mac. Liegt der Datenordner oder der zweite Speicherort für Backups in iCloud Drive, synchronisiert iCloud die Daten dort. Beim Fotoimport und in Backups entfernt die App GPS-Standortdaten aus den Bildern. Eine externe Bildadresse wird nur nach sichtbarer Bestätigung und ausschließlich per HTTPS einmalig geladen. Die Update-Prüfung fragt höchstens einmal täglich GitHub nach dem neuesten Release. Die SHA-256-Datei erkennt beschädigte Downloads, belegt aber nicht die Herkunft, weil sie aus demselben Release stammt. Details: [PRIVACY.md](PRIVACY.md).

## Herkunft und Lizenz

Keeb Shelf ist ein geänderter Fork von [Keyboard Manager](https://github.com/r3d42-git/keyboard-manager-new) (r3d42). Geändert wurden unter anderem Name, App-Icon und Funktionsumfang. Die Bundle-ID `de.r3d42.KeyboardManagerV2` und der Datenordner bleiben gleich, damit bestehende Sammlungen weiter geladen werden.

Ab Version 1.1.1 steht das Projekt unter der [GNU GPL Version 3 oder später](LICENSE) (`GPL-3.0-or-later`). Frühere Releases behalten ihre MIT-Lizenz. Details zu zuvor MIT-lizenzierten Anteilen: [LICENSING.md](LICENSING.md). Hinweise zu ZIPFoundation: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Der vollständige Quellcode jedes Releases ist über das gleichnamige Git-Tag verfügbar.
