# Keyboard Manager Desktop (Windows/Linux)

Tauri-App neben der macOS-App. Speichert im ZIP-Backup-Format Schema 6, Austausch mit der macOS-App über Backups.
Entwurf: [../documentation/Desktop_Tauri_Entwurf.md](../documentation/Desktop_Tauri_Entwurf.md).

## Entwickeln

Voraussetzungen: Node 24+, Rust stable, unter Linux `libwebkit2gtk-4.1-dev libappindicator3-dev librsvg2-dev patchelf`.

```bash
npm ci
npm run tauri dev
```

## Tests

```bash
node --test src/relations.test.ts
cd src-tauri && cargo test
# Rundlauf mit einem echten macOS-Backup:
KM_REAL_BACKUP=/pfad/zum/backup.zip cargo test -- --ignored
```

## Installer

GitHub Actions (`.github/workflows/desktop.yml`) baut `.msi`/`.exe` (Windows) und `.AppImage`/`.deb` (Linux) als Artefakte.
Lokal: `npx tauri build` auf dem jeweiligen System.

Datenordner: Windows `%APPDATA%\de.r3d42.KeyboardManagerDesktop`, Linux `~/.local/share/de.r3d42.KeyboardManagerDesktop`.
Vor jedem Import liegt der alte Bestand unter `Backups/before-import-<Zeit>`.
