#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod gps;
#[cfg(target_os = "linux")]
mod linux_clipboard;
mod store;

use serde_json::Value;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use tauri::{Manager, State};

/// One lock for every command that touches the data directory.
struct Data(Mutex<PathBuf>);

/// Outcome of the automatic backup at startup: an error message or None.
struct BackupError(Option<String>);

/// Outcome of the last copy to the second backup location.
struct MirrorError(Mutex<Option<String>>);

fn with_root<T>(data: &State<Data>, f: impl FnOnce(&Path) -> Result<T, String>) -> Result<T, String> {
    let root = data.0.lock().map_err(|_| "Interner Sperrfehler.".to_string())?;
    f(&root)
}

#[tauri::command]
fn load(data: State<Data>) -> Result<Value, String> {
    with_root(&data, store::load)
}

#[tauri::command]
fn save(data: State<Data>, manifest: Value) -> Result<(), String> {
    with_root(&data, |r| store::save(r, manifest))
}

#[tauri::command]
fn add_photo(data: State<Data>, path: String, owner_type: String, owner_id: String) -> Result<Value, String> {
    with_root(&data, |r| store::add_photo(r, Path::new(&path), &owner_type, &owner_id))
}

/// Image bytes pasted from the clipboard, sent as raw body; owner and name come as headers.
#[tauri::command]
fn add_photo_data(data: State<Data>, request: tauri::ipc::Request) -> Result<Value, String> {
    let tauri::ipc::InvokeBody::Raw(bytes) = request.body() else {
        return Err("Ungültiger Eintrag für das Foto.".into());
    };
    let header = |k: &str| request.headers().get(k).and_then(|v| v.to_str().ok()).unwrap_or("").to_string();
    with_root(&data, |r| store::add_photo_data(r, bytes, &header("x-name"), &header("x-owner-type"), &header("x-owner-id")))
}

/// Paths of files copied in the Windows Explorer (CF_HDROP) or a Linux file manager: the webview
/// passes no image for them on paste. macOS: empty; WebKit hands copied images to the paste event.
/// Async, so it does not run on the main thread, which the Linux clipboard needs.
#[tauri::command]
async fn clipboard_files(app: tauri::AppHandle) -> Vec<String> {
    let _ = &app;
    #[cfg(windows)]
    return clipboard_win::get_clipboard(clipboard_win::formats::FileList).unwrap_or_default();
    #[cfg(target_os = "linux")]
    return linux_clipboard::files(&app);
    #[cfg(not(any(windows, target_os = "linux")))]
    Vec::new()
}

/// A copied image as PNG bytes (empty if none). Only Linux needs it: WebKitGTK's paste event
/// carries no image data, while WebView2 and WebKit on macOS hand the image to the page.
#[tauri::command]
async fn clipboard_image(app: tauri::AppHandle) -> tauri::ipc::Response {
    let _ = &app;
    #[cfg(target_os = "linux")]
    return tauri::ipc::Response::new(linux_clipboard::image_png(&app).unwrap_or_default());
    #[cfg(not(target_os = "linux"))]
    tauri::ipc::Response::new(Vec::new())
}

#[tauri::command]
fn remove_photo_file(data: State<Data>, record: Value) -> Result<(), String> {
    with_root(&data, |r| store::remove_photo_file(r, &record))
}

#[tauri::command]
fn photos_dir(data: State<Data>) -> Result<String, String> {
    with_root(&data, |r| Ok(store::photos_dir(r).to_string_lossy().into_owned()))
}

#[tauri::command]
fn backup_status(data: State<Data>, error: State<BackupError>, mirror: State<MirrorError>) -> Result<Value, String> {
    let mirror_error = mirror.0.lock().map_err(|_| "Interner Sperrfehler.".to_string())?.clone();
    with_root(&data, |r| {
        Ok(serde_json::json!({
            "latest": store::auto_backups(r).first().map(|(ms, _)| *ms),
            "dir": store::auto_backups_dir(r),
            "error": error.0,
            "mirror": store::backup_mirror(r),
            "mirrorError": mirror_error,
        }))
    })
}

/// Sets or clears the second backup location and copies the automatic backups there right away.
#[tauri::command]
fn set_backup_mirror(data: State<Data>, error: State<BackupError>, mirror: State<MirrorError>, path: Option<String>) -> Result<Value, String> {
    let result = with_root(&data, |r| {
        store::set_backup_mirror(r, path.as_deref().map(Path::new))?;
        store::sync_backup_mirror(r)
    });
    *mirror.0.lock().map_err(|_| "Interner Sperrfehler.".to_string())? = result.err();
    backup_status(data, error, mirror)
}

/// CSV files chosen in a file dialog. 10 MiB is far above any real collection.
#[tauri::command]
fn read_text_file(path: String) -> Result<String, String> {
    let size = std::fs::metadata(&path).map_err(|e| e.to_string())?.len();
    if size > 10 * 1024 * 1024 {
        return Err("Die Datei ist größer als 10 MiB.".into());
    }
    let bytes = std::fs::read(&path).map_err(|e| e.to_string())?;
    String::from_utf8(bytes).map_err(|_| "Die Datei ist kein UTF-8-Text. In Excel bitte als „CSV UTF-8“ speichern.".into())
}

#[tauri::command]
fn write_text_file(path: String, content: String) -> Result<(), String> {
    store::write_atomic(Path::new(&path), content.as_bytes())
}

#[tauri::command]
fn write_xlsx(path: String, entries: Vec<(String, String)>) -> Result<(), String> {
    store::write_text_zip(Path::new(&path), &entries)
}

/// Opens the system print dialog; the page's print stylesheet shows only the report.
#[tauri::command]
fn print_report(window: tauri::WebviewWindow) -> Result<(), String> {
    window.print().map_err(|e| e.to_string())
}

#[tauri::command]
fn export_zip(data: State<Data>, dest: String) -> Result<(), String> {
    with_root(&data, |r| store::export_zip(r, Path::new(&dest)))
}

#[tauri::command]
fn import_zip(data: State<Data>, src: String) -> Result<Value, String> {
    with_root(&data, |r| store::import_zip(r, Path::new(&src)))
}

fn main() {
    tauri::Builder::default()
        // First plugin, as its docs ask: a second start only brings the running window to the front,
        // so two instances never write the same data (like the macOS app).
        .plugin(tauri_plugin_single_instance::init(|app, _, _| {
            if let Some(w) = app.get_webview_window("main") {
                let _ = w.unminimize();
                let _ = w.show();
                let _ = w.set_focus();
            }
        }))
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_opener::init())
        .setup(|app| {
            let root = app.path().app_data_dir()?;
            std::fs::create_dir_all(&root)?;
            // A failed backup must not keep the app from starting; the sidebar shows the error.
            let error = store::auto_backup(&root, store::now_ms()).err();
            // After the backup, so a backup still has every file; failures only leave extra files.
            let _ = store::prune_orphan_photos(&root);
            let mirror_error = store::sync_backup_mirror(&root).err();
            app.manage(BackupError(error));
            app.manage(MirrorError(Mutex::new(mirror_error)));
            app.manage(Data(Mutex::new(root)));
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![load, save, add_photo, add_photo_data, clipboard_files, clipboard_image, remove_photo_file, photos_dir, backup_status, set_backup_mirror, read_text_file, write_text_file, write_xlsx, print_report, export_zip, import_zip])
        .run(tauri::generate_context!())
        .expect("error while running Keyboard Manager");
}
