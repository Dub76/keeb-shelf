#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod store;

use serde_json::Value;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use tauri::{Manager, State};

/// One lock for every command that touches the data directory.
struct Data(Mutex<PathBuf>);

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

#[tauri::command]
fn remove_photo_file(data: State<Data>, record: Value) -> Result<(), String> {
    with_root(&data, |r| store::remove_photo_file(r, &record))
}

#[tauri::command]
fn photos_dir(data: State<Data>) -> Result<String, String> {
    with_root(&data, |r| Ok(store::photos_dir(r).to_string_lossy().into_owned()))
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
        .plugin(tauri_plugin_dialog::init())
        .setup(|app| {
            let root = app.path().app_data_dir()?;
            std::fs::create_dir_all(&root)?;
            app.manage(Data(Mutex::new(root)));
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![load, save, add_photo, remove_photo_file, photos_dir, export_zip, import_zip])
        .run(tauri::generate_context!())
        .expect("error while running Keyboard Manager");
}
