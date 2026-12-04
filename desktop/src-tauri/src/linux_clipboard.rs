//! Reads the clipboard through GTK. WebKitGTK hands the paste event neither image data nor the
//! file list of a file manager's copy, so Ctrl+V asks Rust instead, as on Windows.

use std::sync::mpsc;
use tauri::AppHandle;

/// GTK's clipboard only works on the main thread; the calling command must not run there.
fn on_gtk<T: Send + 'static>(app: &AppHandle, f: impl FnOnce(&gtk::Clipboard) -> T + Send + 'static) -> Option<T> {
    let (tx, rx) = mpsc::channel();
    app.run_on_main_thread(move || {
        let _ = tx.send(f(&gtk::Clipboard::get(&gtk::gdk::SELECTION_CLIPBOARD)));
    })
    .ok()?;
    rx.recv().ok()
}

/// Local paths of copied files (text/uri-list).
pub fn files(app: &AppHandle) -> Vec<String> {
    on_gtk(app, |c| {
        c.wait_for_uris()
            .iter()
            .filter_map(|uri| gtk::glib::filename_from_uri(uri).ok())
            .map(|(path, _)| path.to_string_lossy().into_owned())
            .collect()
    })
    .unwrap_or_default()
}

/// A copied image (screenshot, browser "Copy image") as PNG.
pub fn image_png(app: &AppHandle) -> Option<Vec<u8>> {
    on_gtk(app, |c| c.wait_for_image().and_then(|p| p.save_to_bufferv("png", &[]).ok())).flatten()
}
