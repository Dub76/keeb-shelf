//! Storage in the schema-6 backup format shared with the macOS app.
//!
//! Layout below the app data directory:
//!   Current/manifest.json, Current/photos/<id>.<ext>
//!   Backups/before-import-<millis>/   (previous Current, kept on import)

use serde_json::{json, Value};
use std::fs::{self, File};
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

// Same limits as the macOS V1BackupReader / BackupExportService.
const MAX_ARCHIVE_BYTES: u64 = 500 * 1024 * 1024;
const MAX_MANIFEST_BYTES: u64 = 10 * 1024 * 1024;
const MAX_PHOTO_BYTES: u64 = 30 * 1024 * 1024;
const MAX_PHOTO_TOTAL_BYTES: u64 = 500 * 1024 * 1024;
const MAX_PHOTOS: usize = 50_000;
const MAX_ITEMS_PER_KIND: usize = 10_000;
pub const KINDS: [&str; 5] = ["boards", "keycapSets", "artisanSets", "switchSets", "pcbs"];

pub fn now_ms() -> i64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_millis() as i64).unwrap_or(0)
}

pub fn current_dir(root: &Path) -> PathBuf {
    root.join("Current")
}

fn manifest_path(root: &Path) -> PathBuf {
    current_dir(root).join("manifest.json")
}

pub fn photos_dir(root: &Path) -> PathBuf {
    current_dir(root).join("photos")
}

pub fn empty_manifest() -> Value {
    let now = now_ms();
    json!({
        "schemaVersion": 6,
        "format": "keyboard-manager-zip",
        "meta": { "version": env!("CARGO_PKG_VERSION"), "createdAt": now, "updatedAt": now, "language": "de",
                  "note": "ZIP-Backup mit Manifest und Bilddateien." },
        "lists": {},
        "gallery": { "showFields": { "manufacturer": true, "format": true, "switches": true, "keycaps": false } },
        "boards": [], "keycapSets": [], "artisanSets": [], "switchSets": [], "photos": []
    })
}

fn is_valid_id(s: &str) -> bool {
    !s.is_empty() && s.len() <= 128 && s.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
}

/// Detects the image type from its bytes. Returns (mime, extension).
pub fn sniff_image(data: &[u8]) -> Option<(&'static str, &'static str)> {
    if data.starts_with(&[0xFF, 0xD8, 0xFF]) {
        Some(("image/jpeg", "jpg"))
    } else if data.starts_with(&[0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A]) {
        Some(("image/png", "png"))
    } else if data.starts_with(b"GIF87a") || data.starts_with(b"GIF89a") {
        Some(("image/gif", "gif"))
    } else if data.len() >= 12 && &data[0..4] == b"RIFF" && &data[8..12] == b"WEBP" {
        Some(("image/webp", "webp"))
    } else if data.len() >= 12 && &data[4..8] == b"ftyp" && matches!(&data[8..12], b"heic" | b"heix" | b"mif1" | b"msf1") {
        Some(("image/heic", "heic"))
    } else {
        None
    }
}

fn ext_for_mime(mime: &str) -> Option<&'static str> {
    match mime {
        "image/jpeg" => Some("jpg"),
        "image/png" => Some("png"),
        "image/gif" => Some("gif"),
        "image/webp" => Some("webp"),
        "image/heic" => Some("heic"),
        _ => None,
    }
}

/// Checks the structure both apps rely on. Unknown fields are left alone.
pub fn validate_manifest(m: &Value) -> Result<(), String> {
    let obj = m.as_object().ok_or("Manifest ist kein JSON-Objekt.")?;
    if obj.get("schemaVersion").and_then(Value::as_i64) != Some(6) {
        return Err("Nur Backups mit Schema 6 werden unterstützt.".into());
    }
    if let Some(f) = obj.get("format") {
        if f.as_str() != Some("keyboard-manager-zip") {
            return Err("Unbekanntes Backup-Format.".into());
        }
    }
    for kind in KINDS {
        match obj.get(kind) {
            None => {}
            Some(Value::Array(items)) => {
                if items.len() > MAX_ITEMS_PER_KIND {
                    return Err(format!("Zu viele Einträge in „{kind}“."));
                }
                for item in items {
                    let id = item.get("id").and_then(Value::as_str).unwrap_or("");
                    if !is_valid_id(id) {
                        return Err(format!("Ungültige ID „{id}“ in „{kind}“."));
                    }
                }
            }
            Some(_) => return Err(format!("„{kind}“ ist keine Liste.")),
        }
    }
    let photos = obj.get("photos").and_then(Value::as_array).map(Vec::as_slice).unwrap_or(&[]);
    if photos.len() > MAX_PHOTOS {
        return Err("Zu viele Fotos.".into());
    }
    for p in photos {
        photo_file_name(p)?;
    }
    Ok(())
}

/// The managed file name of a photo record, `<id>.<ext>`; rejects anything else.
fn photo_file_name(p: &Value) -> Result<String, String> {
    let id = p.get("id").and_then(Value::as_str).unwrap_or("");
    let mime = p.get("type").and_then(Value::as_str).unwrap_or("");
    let ext = ext_for_mime(mime).ok_or_else(|| format!("Foto „{id}“ hat den unbekannten Typ „{mime}“."))?;
    if !is_valid_id(id) {
        return Err(format!("Ungültige Foto-ID „{id}“."));
    }
    let name = format!("{id}.{ext}");
    if p.get("file").and_then(Value::as_str) != Some(&format!("photos/{name}")) {
        return Err(format!("Foto „{id}“ hat keine passende Datei (eingebettete V1-Fotos werden nicht unterstützt)."));
    }
    Ok(name)
}

pub fn write_atomic(path: &Path, data: &[u8]) -> Result<(), String> {
    let tmp = path.with_extension("tmp");
    {
        let mut f = File::create(&tmp).map_err(|e| e.to_string())?;
        f.write_all(data).map_err(|e| e.to_string())?;
        f.sync_all().map_err(|e| e.to_string())?;
    }
    fs::rename(&tmp, path).map_err(|e| e.to_string())
}

/// Writes a ZIP package of text entries (used for XLSX reports), deflated, atomically.
pub fn write_text_zip(dest: &Path, entries: &[(String, String)]) -> Result<(), String> {
    let mut zip = zip::ZipWriter::new(std::io::Cursor::new(Vec::new()));
    let opts = zip::write::SimpleFileOptions::default().compression_method(zip::CompressionMethod::Deflated);
    for (name, text) in entries {
        if name.starts_with('/') || name.split('/').any(|part| part == ".." || part.is_empty()) {
            return Err(format!("Ungültiger Pfad im Paket: {name}"));
        }
        zip.start_file(name.as_str(), opts).map_err(|e| e.to_string())?;
        zip.write_all(text.as_bytes()).map_err(|e| e.to_string())?;
    }
    let bytes = zip.finish().map_err(|e| e.to_string())?.into_inner();
    write_atomic(dest, &bytes)
}

pub fn load(root: &Path) -> Result<Value, String> {
    let path = manifest_path(root);
    if !path.exists() {
        return Ok(empty_manifest());
    }
    let data = fs::read(&path).map_err(|e| format!("Bestand konnte nicht gelesen werden: {e}"))?;
    let m: Value = serde_json::from_slice(&data).map_err(|e| format!("Bestand ist beschädigt: {e}"))?;
    validate_manifest(&m)?;
    Ok(m)
}

pub fn save(root: &Path, mut m: Value) -> Result<(), String> {
    validate_manifest(&m)?;
    if let Some(meta) = m.get_mut("meta").and_then(Value::as_object_mut) {
        meta.insert("updatedAt".into(), json!(now_ms()));
    }
    fs::create_dir_all(photos_dir(root)).map_err(|e| e.to_string())?;
    let data = serde_json::to_vec_pretty(&m).map_err(|e| e.to_string())?;
    write_atomic(&manifest_path(root), &data)
}

/// Copies an image into the photo store and returns its photo record.
/// The caller adds the record to the manifest and saves.
pub fn add_photo(root: &Path, src: &Path, owner_type: &str, owner_id: &str) -> Result<Value, String> {
    let size = fs::metadata(src).map_err(|e| e.to_string())?.len();
    if size > MAX_PHOTO_BYTES {
        return Err("Das Foto überschreitet 30 MiB.".into());
    }
    let data = fs::read(src).map_err(|e| e.to_string())?;
    let name = src.file_name().and_then(|n| n.to_str()).unwrap_or("Foto");
    add_photo_data(root, &data, name, owner_type, owner_id)
}

/// Like add_photo for image bytes (pasted from the clipboard). GPS data is removed, as in the macOS app.
pub fn add_photo_data(root: &Path, data: &[u8], name: &str, owner_type: &str, owner_id: &str) -> Result<Value, String> {
    if !matches!(owner_type, "board" | "keycapSet" | "artisanSet" | "switchSet" | "pcb") || !is_valid_id(owner_id) {
        return Err("Ungültiger Eintrag für das Foto.".into());
    }
    if data.len() as u64 > MAX_PHOTO_BYTES {
        return Err("Das Foto überschreitet 30 MiB.".into());
    }
    let (mime, ext) = sniff_image(&data).ok_or("Kein unterstütztes Bild (JPEG, PNG, WebP, GIF).")?;
    if mime == "image/heic" {
        // Windows/Linux webviews cannot display HEIC.
        return Err("HEIC-Fotos bitte vorher in JPEG umwandeln.".into());
    }
    let id = uuid::Uuid::new_v4().to_string();
    fs::create_dir_all(photos_dir(root)).map_err(|e| e.to_string())?;
    write_atomic(&photos_dir(root).join(format!("{id}.{ext}")), &crate::gps::strip_gps(data))?;
    let mut rec = json!({
        "id": id, "ownerType": owner_type, "ownerId": owner_id, "name": name,
        "type": mime, "addedAt": now_ms(), "file": format!("photos/{id}.{ext}")
    });
    if owner_type == "board" {
        rec["boardId"] = json!(owner_id);
    }
    Ok(rec)
}

/// Deletes photo files the saved manifest no longer lists: photos of a deletion that was
/// not undone before the app closed, or files left by a crash between copy and save.
/// Does nothing unless the manifest exists and every photo record is valid.
pub fn prune_orphan_photos(root: &Path) -> Result<usize, String> {
    if !manifest_path(root).exists() {
        return Ok(0);
    }
    let m = load(root)?;
    let mut keep = std::collections::HashSet::new();
    for p in m.get("photos").and_then(Value::as_array).into_iter().flatten() {
        keep.insert(photo_file_name(p)?);
    }
    let Ok(entries) = fs::read_dir(photos_dir(root)) else { return Ok(0) };
    let mut removed = 0;
    for entry in entries.flatten() {
        let name = entry.file_name().to_string_lossy().into_owned();
        if entry.path().is_file() && !keep.contains(&name) && fs::remove_file(entry.path()).is_ok() {
            removed += 1;
        }
    }
    Ok(removed)
}

pub fn remove_photo_file(root: &Path, record: &Value) -> Result<(), String> {
    let name = photo_file_name(record)?;
    match fs::remove_file(photos_dir(root).join(name)) {
        Err(e) if e.kind() != std::io::ErrorKind::NotFound => Err(e.to_string()),
        _ => Ok(()),
    }
}

pub fn export_zip(root: &Path, dest: &Path) -> Result<(), String> {
    let m = load(root)?;
    let mut manifest = m.clone();
    if let Some(meta) = manifest.get_mut("meta").and_then(Value::as_object_mut) {
        meta.insert("exportedAt".into(), json!(now_ms()));
    }
    let tmp = dest.with_extension("zip.partial");
    let result = (|| {
        let file = File::create(&tmp).map_err(|e| e.to_string())?;
        let mut zip = zip::ZipWriter::new(file);
        let opts = zip::write::SimpleFileOptions::default().compression_method(zip::CompressionMethod::Deflated);
        zip.start_file("manifest.json", opts).map_err(|e| e.to_string())?;
        zip.write_all(&serde_json::to_vec_pretty(&manifest).map_err(|e| e.to_string())?).map_err(|e| e.to_string())?;
        let stored = zip::write::SimpleFileOptions::default().compression_method(zip::CompressionMethod::Stored);
        for p in m.get("photos").and_then(Value::as_array).into_iter().flatten() {
            let name = photo_file_name(p)?;
            let data = fs::read(photos_dir(root).join(&name)).map_err(|_| format!("Fotodatei „{name}“ fehlt."))?;
            zip.start_file(format!("photos/{name}"), stored).map_err(|e| e.to_string())?;
            zip.write_all(&data).map_err(|e| e.to_string())?;
        }
        zip.finish().map_err(|e| e.to_string())?.sync_all().map_err(|e| e.to_string())
    })();
    if let Err(e) = result {
        let _ = fs::remove_file(&tmp);
        return Err(e);
    }
    fs::rename(&tmp, dest).map_err(|e| e.to_string())
}

fn read_limited(entry: &mut impl Read, limit: u64) -> Result<Vec<u8>, String> {
    let mut data = Vec::new();
    // Reading to the end makes the zip crate verify the CRC.
    entry.take(limit + 1).read_to_end(&mut data).map_err(|e| format!("ZIP-Eintrag beschädigt: {e}"))?;
    if data.len() as u64 > limit {
        return Err("ZIP-Eintrag ist zu groß.".into());
    }
    Ok(data)
}

/// Validates a backup completely, then replaces Current with it.
/// The previous Current is moved to Backups/before-import-<millis>.
pub fn import_zip(root: &Path, src: &Path) -> Result<Value, String> {
    let size = fs::metadata(src).map_err(|e| e.to_string())?.len();
    if size == 0 || size > MAX_ARCHIVE_BYTES {
        return Err("Die Datei ist leer oder größer als 500 MiB.".into());
    }
    let mut archive = zip::ZipArchive::new(File::open(src).map_err(|e| e.to_string())?)
        .map_err(|e| format!("Keine gültige ZIP-Datei: {e}"))?;
    if archive.len() > MAX_PHOTOS + 1 {
        return Err("Das Backup enthält zu viele Dateien.".into());
    }

    let manifest_data = {
        let mut entry = archive.by_name("manifest.json").map_err(|_| "manifest.json fehlt im Backup.")?;
        if entry.size() > MAX_MANIFEST_BYTES {
            return Err("manifest.json ist größer als 10 MiB.".into());
        }
        read_limited(&mut entry, MAX_MANIFEST_BYTES)?
    };
    let manifest: Value = serde_json::from_slice(&manifest_data).map_err(|e| format!("manifest.json ist ungültig: {e}"))?;
    validate_manifest(&manifest)?;

    let staging = root.join(format!("import-staging-{}", now_ms()));
    let result = (|| {
        fs::create_dir_all(staging.join("photos")).map_err(|e| e.to_string())?;
        let mut total = 0u64;
        for p in manifest.get("photos").and_then(Value::as_array).into_iter().flatten() {
            let name = photo_file_name(p)?;
            let mut entry = archive.by_name(&format!("photos/{name}")).map_err(|_| format!("Fotodatei „{name}“ fehlt im Backup."))?;
            let data = read_limited(&mut entry, MAX_PHOTO_BYTES)?;
            total += data.len() as u64;
            if total > MAX_PHOTO_TOTAL_BYTES {
                return Err("Die Fotos überschreiten zusammen 500 MiB.".into());
            }
            let declared = p.get("type").and_then(Value::as_str).unwrap_or("");
            if sniff_image(&data).map(|(mime, _)| mime) != Some(declared) {
                return Err(format!("„{name}“ ist kein Bild vom angegebenen Typ."));
            }
            fs::write(staging.join("photos").join(&name), &data).map_err(|e| e.to_string())?;
        }
        write_atomic(&staging.join("manifest.json"), &manifest_data)?;

        let current = current_dir(root);
        if current.exists() {
            let backups = root.join("Backups");
            fs::create_dir_all(&backups).map_err(|e| e.to_string())?;
            fs::rename(&current, backups.join(format!("before-import-{}", now_ms()))).map_err(|e| e.to_string())?;
        }
        fs::rename(&staging, &current).map_err(|e| e.to_string())
    })();
    if let Err(e) = result {
        let _ = fs::remove_dir_all(&staging);
        return Err(e);
    }
    Ok(manifest)
}

// ---------- automatic backups (like the macOS app: at most daily, keep 7) ----------

pub const AUTO_BACKUPS_KEPT: usize = 7;
const DAY_MS: i64 = 24 * 60 * 60 * 1000;

pub fn auto_backups_dir(root: &Path) -> PathBuf {
    root.join("Backups").join("Automatic")
}

/// Automatic backups as (created millis, path), newest first.
pub fn auto_backups(root: &Path) -> Vec<(i64, PathBuf)> {
    backups_in(&auto_backups_dir(root))
}

fn backups_in(dir: &Path) -> Vec<(i64, PathBuf)> {
    let mut list: Vec<(i64, PathBuf)> = fs::read_dir(dir)
        .into_iter()
        .flatten()
        .flatten()
        .filter_map(|e| {
            let name = e.file_name().into_string().ok()?;
            let ms = name.strip_prefix("auto-")?.strip_suffix(".zip")?.parse().ok()?;
            Some((ms, e.path()))
        })
        .collect();
    list.sort_by(|a, b| b.0.cmp(&a.0));
    list
}

fn manifest_in_zip(path: &Path) -> Result<Value, String> {
    let mut zip = zip::ZipArchive::new(File::open(path).map_err(|e| e.to_string())?).map_err(|e| e.to_string())?;
    let mut entry = zip.by_name("manifest.json").map_err(|e| e.to_string())?;
    let mut m: Value = serde_json::from_slice(&read_limited(&mut entry, MAX_MANIFEST_BYTES)?).map_err(|e| e.to_string())?;
    if let Some(meta) = m.get_mut("meta").and_then(Value::as_object_mut) {
        meta.remove("exportedAt");
    }
    Ok(m)
}

/// Writes a backup when the newest one is a day old and the data changed since.
/// Returns whether a backup was written.
pub fn auto_backup(root: &Path, now: i64) -> Result<bool, String> {
    if !manifest_path(root).exists() {
        return Ok(false);
    }
    let existing = auto_backups(root);
    if let Some((newest, path)) = existing.first() {
        if now - newest < DAY_MS || manifest_in_zip(path).ok() == Some(load(root)?) {
            return Ok(false);
        }
    }
    fs::create_dir_all(auto_backups_dir(root)).map_err(|e| e.to_string())?;
    export_zip(root, &auto_backups_dir(root).join(format!("auto-{now}.zip")))?;
    for (_, old) in auto_backups(root).into_iter().skip(AUTO_BACKUPS_KEPT) {
        let _ = fs::remove_file(old);
    }
    Ok(true)
}

// ---------- second backup location (like the macOS app's "Zweiter Speicherort") ----------
// The folder is a setting of this computer, so it lives next to the data, not in the manifest.

fn settings_path(root: &Path) -> PathBuf {
    root.join("settings.json")
}

pub fn backup_mirror(root: &Path) -> Option<PathBuf> {
    let data = fs::read(settings_path(root)).ok()?;
    let v: Value = serde_json::from_slice(&data).ok()?;
    v.get("backupMirror").and_then(Value::as_str).filter(|s| !s.is_empty()).map(PathBuf::from)
}

pub fn set_backup_mirror(root: &Path, dir: Option<&Path>) -> Result<(), String> {
    let mut v: Value = fs::read(settings_path(root)).ok().and_then(|d| serde_json::from_slice(&d).ok()).unwrap_or_else(|| json!({}));
    if !v.is_object() {
        v = json!({});
    }
    v["backupMirror"] = dir.map_or(Value::Null, |d| json!(d.to_string_lossy()));
    write_atomic(&settings_path(root), &serde_json::to_vec_pretty(&v).map_err(|e| e.to_string())?)
}

/// Copies automatic backups missing in the mirror folder there and keeps the newest 7 in it.
/// Returns how many were copied. Other files in the folder are left alone.
pub fn sync_backup_mirror(root: &Path) -> Result<usize, String> {
    let Some(mirror) = backup_mirror(root) else { return Ok(0) };
    if !mirror.is_dir() {
        let path = mirror.display();
        return Err(format!("Der zweite Speicherort ist nicht erreichbar: {path}"));
    }
    if fs::canonicalize(&mirror).ok() == fs::canonicalize(auto_backups_dir(root)).ok() {
        return Ok(0);
    }
    let mut copied = 0;
    for (_, src) in auto_backups(root).into_iter().take(AUTO_BACKUPS_KEPT) {
        let target = mirror.join(src.file_name().unwrap_or_default());
        if target.exists() {
            continue;
        }
        let partial = mirror.join(format!(".{}.partial", target.file_name().unwrap_or_default().to_string_lossy()));
        let result = fs::copy(&src, &partial).and_then(|_| fs::rename(&partial, &target));
        if let Err(e) = result {
            let _ = fs::remove_file(&partial);
            return Err(e.to_string());
        }
        copied += 1;
    }
    for (_, old) in backups_in(&mirror).into_iter().skip(AUTO_BACKUPS_KEPT) {
        let _ = fs::remove_file(old);
    }
    Ok(copied)
}

#[cfg(test)]
mod tests {
    use super::*;

    const PNG: &[u8] = &[0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0];

    fn sample(root: &Path) -> Value {
        let mut m = empty_manifest();
        m["boards"] = json!([{ "id": "b1", "name": "Board", "unknownFutureField": { "keep": true } }]);
        save(root, m).unwrap();
        let src = root.join("in.png");
        fs::write(&src, PNG).unwrap();
        let rec = add_photo(root, &src, "board", "b1").unwrap();
        let mut m = load(root).unwrap();
        m["photos"].as_array_mut().unwrap().push(rec);
        save(root, m).unwrap();
        load(root).unwrap()
    }

    #[test]
    fn roundtrip_keeps_unknown_fields_and_photos() {
        let a = tempfile::tempdir().unwrap();
        let b = tempfile::tempdir().unwrap();
        let original = sample(a.path());
        let zip = a.path().join("backup.zip");
        export_zip(a.path(), &zip).unwrap();
        let imported = import_zip(b.path(), &zip).unwrap();
        assert_eq!(imported["boards"], original["boards"]);
        assert_eq!(imported["photos"], original["photos"]);
        let name = photo_file_name(&imported["photos"][0]).unwrap();
        assert_eq!(fs::read(photos_dir(b.path()).join(name)).unwrap(), PNG);
    }

    #[test]
    fn import_moves_previous_data_to_backups() {
        let a = tempfile::tempdir().unwrap();
        sample(a.path());
        let zip = a.path().join("backup.zip");
        export_zip(a.path(), &zip).unwrap();
        import_zip(a.path(), &zip).unwrap();
        let backups: Vec<_> = fs::read_dir(a.path().join("Backups")).unwrap().collect();
        assert_eq!(backups.len(), 1);
    }

    fn zip_with(entries: &[(&str, &[u8])]) -> tempfile::NamedTempFile {
        let f = tempfile::NamedTempFile::new().unwrap();
        let mut zip = zip::ZipWriter::new(f.reopen().unwrap());
        for (name, data) in entries {
            zip.start_file(*name, zip::write::SimpleFileOptions::default()).unwrap();
            zip.write_all(data).unwrap();
        }
        zip.finish().unwrap();
        f
    }

    #[test]
    fn rejects_wrong_schema_and_traversal() {
        let root = tempfile::tempdir().unwrap();
        let bad_schema = zip_with(&[("manifest.json", br#"{"schemaVersion":5}"#)]);
        assert!(import_zip(root.path(), bad_schema.path()).is_err());

        let traversal = br#"{"schemaVersion":6,"photos":[{"id":"../x","type":"image/png","file":"photos/../x.png"}]}"#;
        let z = zip_with(&[("manifest.json", traversal), ("photos/../x.png", PNG)]);
        assert!(import_zip(root.path(), z.path()).is_err());

        let fake = br#"{"schemaVersion":6,"photos":[{"id":"p1","type":"image/png","file":"photos/p1.png"}]}"#;
        let z = zip_with(&[("manifest.json", fake), ("photos/p1.png", b"not an image")]);
        assert!(import_zip(root.path(), z.path()).is_err());

        assert!(!current_dir(root.path()).exists(), "failed imports must not touch Current");
    }

    #[test]
    fn rejects_non_image_photo() {
        let root = tempfile::tempdir().unwrap();
        let src = root.path().join("x.txt");
        fs::write(&src, b"hello").unwrap();
        assert!(add_photo(root.path(), &src, "board", "b1").is_err());
    }

    /// Run with KM_REAL_BACKUP=<zip from the macOS app> cargo test -- --ignored
    #[test]
    #[ignore]
    fn real_macos_backup_roundtrips() {
        let src = std::path::PathBuf::from(std::env::var("KM_REAL_BACKUP").unwrap());
        let a = tempfile::tempdir().unwrap();
        let original: Value = {
            let mut z = zip::ZipArchive::new(File::open(&src).unwrap()).unwrap();
            let mut e = z.by_name("manifest.json").unwrap();
            serde_json::from_slice(&read_limited(&mut e, MAX_MANIFEST_BYTES).unwrap()).unwrap()
        };
        import_zip(a.path(), &src).unwrap();
        let out = a.path().join("out.zip");
        export_zip(a.path(), &out).unwrap();
        let b = tempfile::tempdir().unwrap();
        let mut again = import_zip(b.path(), &out).unwrap();
        again["meta"].as_object_mut().unwrap().remove("exportedAt");
        let mut expected = original.clone();
        expected["meta"].as_object_mut().unwrap().remove("exportedAt");
        assert_eq!(again, expected);
        let mut z1 = zip::ZipArchive::new(File::open(&src).unwrap()).unwrap();
        let mut z2 = zip::ZipArchive::new(File::open(&out).unwrap()).unwrap();
        for p in original["photos"].as_array().unwrap() {
            let name = format!("photos/{}", photo_file_name(p).unwrap());
            let d1 = read_limited(&mut z1.by_name(&name).unwrap(), MAX_PHOTO_BYTES).unwrap();
            let d2 = read_limited(&mut z2.by_name(&name).unwrap(), MAX_PHOTO_BYTES).unwrap();
            assert_eq!(d1, d2, "{name}");
        }
    }

    /// Writes a backup from an existing data folder, for checking it in the macOS app:
    /// KM_EXPORT_ROOT=<dir containing Current/> KM_EXPORT_OUT=<zip> cargo test export_from_env -- --ignored
    #[test]
    #[ignore]
    fn export_from_env() {
        let root = std::path::PathBuf::from(std::env::var("KM_EXPORT_ROOT").unwrap());
        export_zip(&root, Path::new(&std::env::var("KM_EXPORT_OUT").unwrap())).unwrap();
    }

    #[test]
    fn text_zip_roundtrips_and_rejects_traversal() {
        let dir = tempfile::tempdir().unwrap();
        let dest = dir.path().join("r.xlsx");
        let entries = vec![("[Content_Types].xml".to_string(), "<a>ä</a>".to_string()), ("xl/workbook.xml".into(), "<b/>".into())];
        write_text_zip(&dest, &entries).unwrap();
        let mut zip = zip::ZipArchive::new(File::open(&dest).unwrap()).unwrap();
        let mut text = String::new();
        zip.by_name("[Content_Types].xml").unwrap().read_to_string(&mut text).unwrap();
        assert_eq!(text, "<a>ä</a>");
        assert!(write_text_zip(&dest, &[("../x".into(), String::new())]).is_err());
    }

    #[test]
    fn prunes_only_unlisted_photo_files() {
        let dir = tempfile::tempdir().unwrap();
        let fresh = dir.path().join("fresh");
        fs::create_dir_all(photos_dir(&fresh)).unwrap();
        fs::write(photos_dir(&fresh).join("x.png"), PNG).unwrap();
        assert_eq!(prune_orphan_photos(&fresh).unwrap(), 0, "no manifest: keep everything");
        let m = sample(dir.path());
        fs::write(photos_dir(dir.path()).join("held.png"), PNG).unwrap();
        assert_eq!(prune_orphan_photos(dir.path()).unwrap(), 1);
        let kept = photo_file_name(&m["photos"][0]).unwrap();
        assert!(photos_dir(dir.path()).join(kept).exists());
        assert!(!photos_dir(dir.path()).join("held.png").exists());
    }

    #[test]
    fn backup_mirror_copies_missing_and_keeps_seven() {
        let root = tempfile::tempdir().unwrap();
        let mirror = tempfile::tempdir().unwrap();
        let r = root.path();
        sample(r);
        assert_eq!(sync_backup_mirror(r).unwrap(), 0, "no mirror set");
        set_backup_mirror(r, Some(mirror.path())).unwrap();
        assert_eq!(backup_mirror(r).as_deref(), Some(mirror.path()));
        fs::write(mirror.path().join("notes.txt"), "mine").unwrap();
        for ms in [1, 2] {
            fs::create_dir_all(auto_backups_dir(r)).unwrap();
            fs::write(auto_backups_dir(r).join(format!("auto-{ms}.zip")), "zip").unwrap();
        }
        assert_eq!(sync_backup_mirror(r).unwrap(), 2);
        assert_eq!(sync_backup_mirror(r).unwrap(), 0, "already there");
        for ms in 10..20 {
            fs::write(mirror.path().join(format!("auto-{ms}.zip")), "old").unwrap();
        }
        sync_backup_mirror(r).unwrap();
        let left: Vec<i64> = backups_in(mirror.path()).into_iter().map(|(ms, _)| ms).collect();
        assert_eq!(left, vec![19, 18, 17, 16, 15, 14, 13]);
        assert!(mirror.path().join("notes.txt").exists());
        set_backup_mirror(r, Some(&mirror.path().join("gone"))).unwrap();
        assert!(sync_backup_mirror(r).unwrap_err().contains("nicht erreichbar"));
        set_backup_mirror(r, None).unwrap();
        assert_eq!(backup_mirror(r), None);
    }

    #[test]
    fn photos_lose_gps_when_added() {
        let root = tempfile::tempdir().unwrap();
        let r = root.path();
        let tiff = b"II*\0\x08\0\0\0\x01\0\x25\x88\x04\0\x01\0\0\0\x1a\0\0\0\0\0\0\0\x01\0\x02\0\x05\0\x01\0\0\0\x2c\0\0\0\0\0\0\0\xa1\xb2\xc3\xd4\xa1\xb2\xc3\xd4";
        let mut jpg = vec![0xFF, 0xD8, 0xFF, 0xE1];
        jpg.extend(((tiff.len() + 8) as u16).to_be_bytes());
        jpg.extend(b"Exif\0\0");
        jpg.extend(tiff);
        jpg.extend([0xFF, 0xDA, 0, 2, 0xFF, 0xD9]);
        let rec = add_photo_data(r, &jpg, "paste.jpg", "board", "b1").unwrap();
        let stored = fs::read(r.join("Current").join(rec["file"].as_str().unwrap())).unwrap();
        assert_eq!(stored.len(), jpg.len());
        assert!(!stored.windows(4).any(|w| w == [0xa1, 0xb2, 0xc3, 0xd4]));
        assert_eq!(rec["name"], "paste.jpg");
    }

    #[test]
    fn auto_backup_daily_only_when_changed_and_keeps_seven() {
        let root = tempfile::tempdir().unwrap();
        let r = root.path();
        assert!(!auto_backup(r, 0).unwrap(), "no data, no backup");
        sample(r);
        assert!(auto_backup(r, DAY_MS).unwrap());
        assert!(!auto_backup(r, DAY_MS + 1000).unwrap(), "less than a day");
        assert!(!auto_backup(r, 3 * DAY_MS).unwrap(), "unchanged data");
        for day in 4..14 {
            let mut m = load(r).unwrap();
            m["boards"][0]["name"] = json!(format!("Board {day}"));
            save(r, m).unwrap();
            assert!(auto_backup(r, day * DAY_MS).unwrap());
        }
        let list = auto_backups(r);
        assert_eq!(list.len(), AUTO_BACKUPS_KEPT);
        assert_eq!(list[0].0, 13 * DAY_MS);
        // A kept backup restores like any other.
        let other = tempfile::tempdir().unwrap();
        assert_eq!(import_zip(other.path(), &list[0].1).unwrap()["boards"][0]["name"], "Board 13");
    }
}
