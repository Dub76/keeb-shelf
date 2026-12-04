import { invoke, convertFileSrc } from "@tauri-apps/api/core";
import { join } from "@tauri-apps/api/path";
import { getCurrentWindow } from "@tauri-apps/api/window";
import { getVersion } from "@tauri-apps/api/app";
import { ask, message, open, save } from "@tauri-apps/plugin-dialog";
import { openUrl } from "@tauri-apps/plugin-opener";
import { duplicateItem, KINDS, KIND_ORDER, newItem, type Field, type Kind } from "./fields.ts";
import { statistics, type Bucket } from "./stats.ts";
import { csvFileName, exportCsv, previewCsv } from "./csv.ts";
import { applyBulk, BULK_FIELDS } from "./bulk.ts";
import { buildReport, printHtml, reportFileName, statusLabel, xlsxEntries } from "./report.ts";
import { availableSwitches, normalize, parseDate, parsePrice, type Manifest } from "./relations.ts";
import { emptyQuery, FILTERS, filterValues, activeFilters, query, sorts, type Query, type Sort } from "./query.ts";
import { dateTime, language, money, setLanguage, shortDate, t, translateError } from "./i18n.ts";

function errText(e: unknown): string {
  return translateError(e instanceof Error ? e.message : String(e));
}
import { checkDue, checkForUpdate, type Update } from "./update.ts";

type Item = Record<string, any>;
// One step of undo like the macOS app: deletion, bulk edit or CSV import. Any later save drops it.
// Photo files of a deleted entry stay on disk until then (startup prunes leftovers).
interface Undo { done: string; undone: string; previous: Manifest; photos: Item[] }

const state = {
  manifest: null as Manifest | null,
  loadError: "",
  kind: "boards" as Kind,
  page: "inventory" as "inventory" | "stats",
  view: "table" as "table" | "gallery",
  search: "",
  // Filters and sort order per kind, kept while the app runs (like the macOS overview).
  queries: {} as Partial<Record<Kind, Query>>,
  draft: null as Item | null,
  isNew: false,
  // Source of an unsaved duplicate; its photos are copied when the copy is saved.
  copyOf: null as Item | null,
  dirty: false,
  rawPrice: "",
  rawDate: "",
  busy: false,
  undo: null as Undo | null,
  notice: "",
  // Multi-selection for bulk edit (two or more ids); anchor is the last clicked row for Shift ranges.
  selection: [] as string[],
  anchor: "",
  bulk: { enabled: new Set<string>(), values: {} as Record<string, string> },
  photosDir: "",
  backup: { latest: null as number | null, dir: "", error: null as string | null, mirror: null as string | null, mirrorError: null as string | null },
  version: "",
  update: null as Update | null,
  checking: false,
};
const LAST_CHECK_KEY = "keyboardManager.updates.lastCheck";

const app = document.getElementById("app")!;

function esc(value: unknown): string {
  return String(value ?? "").replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
}

function items(kind: Kind = state.kind): Item[] {
  return (state.manifest?.[kind] as Item[] | undefined) ?? [];
}

function itemName(kind: Kind, id: string | undefined): string {
  return items(kind).find((i) => i.id === id)?.name ?? "";
}

function photoPath(photo: Item): Promise<string> {
  return join(state.photosDir, `${photo.id}.${photo.file?.split(".").pop()}`);
}

async function photoURL(photo: Item): Promise<string> {
  return convertFileSrc(await photoPath(photo));
}

function photosOf(item: Item): Item[] {
  const byId = new Map(state.manifest!.photos.map((p) => [p.id, p]));
  return (item.photoIds ?? []).map((id: string) => byId.get(id)).filter(Boolean);
}

// ---------- loading and saving ----------

async function load() {
  try {
    state.photosDir = await invoke<string>("photos_dir");
    state.backup = await invoke("backup_status");
    state.version ||= await getVersion();
    state.manifest = normalize(await invoke<Manifest>("load"));
    setLanguage(state.manifest.meta?.language);
    // A reload (backup import) replaces everything; held photo files went with the old data.
    state.undo = null;
    state.notice = "";
    state.loadError = "";
  } catch (e) {
    // Never fall back to an empty collection: saving it would overwrite the real data.
    state.manifest = null;
    state.loadError = String(e);
  }
  render();
}

async function persist(next: Manifest, undo?: Omit<Undo, "previous" | "photos"> & { photos?: Item[] }): Promise<boolean> {
  state.busy = true;
  try {
    normalize(next);
    await invoke("save", { manifest: next });
    const old = state.undo;
    state.undo = undo ? { ...undo, photos: undo.photos ?? [], previous: state.manifest! } : null;
    state.notice = undo?.done ?? "";
    state.manifest = next;
    // Files go only after the manifest no longer points at them.
    for (const p of old?.photos ?? []) await invoke("remove_photo_file", { record: p }).catch(() => {});
    return true;
  } catch (e) {
    await message(t("Speichern fehlgeschlagen: {0}", errText(e)), { title: "Keyboard Manager", kind: "error" });
    return false;
  } finally {
    state.busy = false;
  }
}

async function confirmDiscard(): Promise<boolean> {
  if (!state.dirty) return true;
  return ask(t("Ungespeicherte Änderungen verwerfen?"), { title: "Keyboard Manager", kind: "warning", okLabel: t("Verwerfen"), cancelLabel: t("Abbrechen") });
}

function validate(draft: Item): string | null {
  if (!String(draft.name ?? "").trim()) return t("Name ist ein Pflichtfeld.");
  for (const f of KINDS[state.kind].fields) {
    const v = draft[f.key];
    if (f.type === "url" && v && !/^https:\/\/[^\s]+$/i.test(v)) return t("{0}: nur HTTPS-Adressen.", t(f.label));
    if (f.type === "int" && v !== undefined && (!Number.isInteger(v) || v < 0)) return t("{0}: ganze Zahl ab 0.", t(f.label));
  }
  if (state.kind === "boards" && state.rawPrice.trim() && parsePrice(state.rawPrice) === undefined) return t("Preis ist keine gültige Zahl.");
  if (state.kind === "boards" && state.rawDate.trim() && parseDate(state.rawDate) === undefined) return t("Kaufdatum bitte als TT.MM.JJJJ.");
  return null;
}

async function saveDraft() {
  const draft = state.draft!;
  if (state.kind === "boards") {
    setOrDelete(draft, "purchasePrice", state.rawPrice.trim() ? parsePrice(state.rawPrice) : undefined);
    setOrDelete(draft, "purchaseDate", state.rawDate.trim() ? parseDate(state.rawDate) : undefined);
  }
  const problem = validate(draft);
  if (problem) return message(problem, { title: "Keyboard Manager", kind: "warning" });
  draft.name = draft.name.trim();
  draft.updatedAt = Date.now();
  const next: Manifest = structuredClone(state.manifest!);
  if (state.isNew && state.copyOf) await copyPhotos(state.copyOf, draft, next);
  next[state.kind] ??= [];
  const list = next[state.kind] as Item[];
  const index = list.findIndex((i) => i.id === draft.id);
  if (index >= 0) list[index] = structuredClone(draft);
  else list.push(structuredClone(draft));
  if (await persist(next)) {
    state.draft = structuredClone((next[state.kind] as Item[]).find((i) => i.id === draft.id)!);
    state.isNew = false;
    state.dirty = false;
    state.copyOf = null;
  }
  render();
}

// Copies the photo files of the source onto the duplicate. A file that fails is reported and skipped;
// files of a save that then fails are removed by prune_orphan_photos at the next start.
async function copyPhotos(source: Item, draft: Item, next: Manifest) {
  draft.photoIds = [];
  delete draft.mainPhotoId;
  for (const p of photosOf(source)) {
    try {
      const rec = await invoke<Item>("add_photo", { path: await photoPath(p), ownerType: KINDS[state.kind].ownerType, ownerId: draft.id });
      for (const k of ["name", "width", "height"]) if (p[k] !== undefined) rec[k] = p[k];
      next.photos.push(rec);
      draft.photoIds.push(rec.id);
      if (p.id === source.mainPhotoId) draft.mainPhotoId = rec.id;
    } catch (e) {
      await message(`${p.name ?? p.id}: ${errText(e)}`, { title: t("Foto nicht übernommen"), kind: "error" });
    }
  }
  if (!draft.mainPhotoId && draft.photoIds.length) draft.mainPhotoId = draft.photoIds[0];
}

async function duplicateDraft() {
  const source = state.draft;
  if (!source || state.isNew || state.selection.length > 1 || !(await confirmDiscard())) return;
  const saved = items().find((i) => i.id === source.id) ?? source;
  openItem(duplicateItem(saved, t("{0} (Kopie)", String(saved.name ?? "").trim())), true);
  state.copyOf = saved;
  render();
}

async function deleteDraft() {
  const draft = state.draft!;
  const label = draft.name || t(KINDS[state.kind].singular);
  if (!(await ask(t("„{0}“ löschen? Rückgängig machen geht bis zur nächsten Änderung.", label), { title: "Keyboard Manager", kind: "warning", okLabel: t("Löschen"), cancelLabel: t("Abbrechen") }))) return;
  const next: Manifest = structuredClone(state.manifest!);
  next[state.kind] = (next[state.kind] as Item[]).filter((i) => i.id !== draft.id);
  const removedPhotos = state.manifest!.photos.filter((p) => (draft.photoIds ?? []).includes(p.id));
  if (state.kind === "boards") {
    for (const s of next.switchSets) s.installations = (s.installations ?? []).filter((i: Item) => i.boardId !== draft.id);
  }
  if (await persist(next, { done: t("„{0}“ wurde gelöscht.", label), undone: t("„{0}“ wurde wiederhergestellt.", label), photos: removedPhotos })) {
    state.draft = null;
    state.dirty = false;
  }
  render();
}

// ---------- photos ----------

// One image to add: a file (dialog, drag & drop) or bytes from the clipboard.
interface PhotoSource { label: string; add: (ownerType: string, ownerId: string) => Promise<Item> }

const fromPath = (path: string): PhotoSource => ({ label: path, add: (ownerType, ownerId) => invoke<Item>("add_photo", { path, ownerType, ownerId }) });

const fromFile = (file: File): PhotoSource => ({
  label: file.name || t("Zwischenablage"),
  add: async (ownerType, ownerId) => invoke<Item>("add_photo_data", new Uint8Array(await file.arrayBuffer()), {
    // Header values must be ASCII; the name is only a label.
    headers: { "x-name": (file.name || "clipboard.png").replace(/[^\x20-\x7E]/g, "_"), "x-owner-type": ownerType, "x-owner-id": ownerId },
  }),
});

// Adds photos to a saved entry of the current kind (the open one or one dropped onto in the list).
async function addPhotosTo(ownerId: string, sources: PhotoSource[]) {
  if (!sources.length || state.busy) return;
  if (state.isNew && state.draft?.id === ownerId) return message(t("Bitte zuerst speichern, dann Fotos hinzufügen."), { title: "Keyboard Manager" });
  if (!items().some((i) => i.id === ownerId)) return;
  const next: Manifest = structuredClone(state.manifest!);
  let added = 0;
  for (const source of sources) {
    try {
      next.photos.push(await source.add(KINDS[state.kind].ownerType, ownerId));
      added++;
    } catch (e) {
      await message(`${source.label}: ${errText(e)}`, { title: t("Foto nicht übernommen"), kind: "error" });
    }
  }
  if (added && (await persist(next))) {
    syncDraftPhotos();
    state.notice = t("{0} Foto(s) zu „{1}“ hinzugefügt.", added, itemName(state.kind, ownerId));
  }
  render();
}

async function addPhotos() {
  if (state.isNew) return message(t("Bitte zuerst speichern, dann Fotos hinzufügen."), { title: "Keyboard Manager" });
  const picked = await open({ multiple: true, filters: [{ name: t("Bilder"), extensions: ["jpg", "jpeg", "png", "webp", "gif"] }] });
  const paths = picked === null ? [] : Array.isArray(picked) ? picked : [picked];
  return addPhotosTo(state.draft!.id, paths.map(fromPath));
}

// Drop target under a point: a row or card of the list, or the editor of the open entry.
function dropTarget(el: Element | null): { el: HTMLElement; id: string } | null {
  if (!el || state.page !== "inventory") return null;
  const row = el.closest<HTMLElement>("#items [data-id]");
  if (row) return { el: row, id: row.dataset.id! };
  const editor = el.closest<HTMLElement>(".editor");
  if (editor && state.draft && state.selection.length < 2) return { el: editor, id: state.draft.id };
  return null;
}

function markDrop(el: HTMLElement | null) {
  for (const old of app.querySelectorAll(".drop-target")) if (old !== el) old.classList.remove("drop-target");
  el?.classList.add("drop-target");
}

async function setBackupMirror(choose: boolean) {
  const path = choose ? await open({ directory: true, title: t("Zweiter Speicherort für Backups") }) : null;
  if (choose && !path) return;
  try {
    state.backup = await invoke("set_backup_mirror", { path });
  } catch (e) {
    await message(errText(e), { title: "Keyboard Manager", kind: "error" });
  }
  render();
}

async function removePhoto(id: string) {
  if (!(await ask(t("Foto entfernen?"), { title: "Keyboard Manager", kind: "warning", okLabel: t("Entfernen"), cancelLabel: t("Abbrechen") }))) return;
  const record = state.manifest!.photos.find((p) => p.id === id);
  const next: Manifest = structuredClone(state.manifest!);
  next.photos = next.photos.filter((p) => p.id !== id);
  if (await persist(next)) {
    if (record) await invoke("remove_photo_file", { record }).catch(() => {});
    syncDraftPhotos();
  }
  render();
}

async function setMainPhoto(id: string) {
  const next: Manifest = structuredClone(state.manifest!);
  const owner = (next[state.kind] as Item[]).find((i) => i.id === state.draft!.id);
  if (!owner) return;
  owner.mainPhotoId = id;
  if (await persist(next)) syncDraftPhotos();
  render();
}

// Photo changes save at once; carry the saved photo fields into the open draft.
function syncDraftPhotos() {
  const saved = items().find((i) => i.id === state.draft?.id);
  if (saved && state.draft) {
    state.draft.photoIds = saved.photoIds;
    setOrDelete(state.draft, "mainPhotoId", saved.mainPhotoId);
  }
}

// ---------- backup ----------

async function exportBackup() {
  if (state.dirty) return message(t("Bitte zuerst speichern oder verwerfen."), { title: "Keyboard Manager" });
  const dest = await save({ defaultPath: "keyboard-manager-backup.zip", filters: [{ name: "ZIP-Backup", extensions: ["zip"] }] });
  if (!dest) return;
  try {
    await invoke("export_zip", { dest });
    await message(t("Backup gespeichert:\n{0}", dest), { title: "Keyboard Manager" });
  } catch (e) {
    await message(t("Backup fehlgeschlagen: {0}", errText(e)), { title: "Keyboard Manager", kind: "error" });
  }
}

async function importBackup() {
  if (!(await confirmDiscard())) return;
  // Start in the automatic backups, the usual source for a restore.
  const src = await open({ multiple: false, defaultPath: state.backup.dir || undefined, filters: [{ name: "ZIP-Backup", extensions: ["zip"] }] });
  if (!src || Array.isArray(src)) return;
  const ok = await ask(
    t("Der aktuelle Bestand wird durch das Backup ersetzt. Eine Kopie des bisherigen Bestands bleibt im Ordner „Backups“ des App-Datenordners."),
    { title: t("Backup importieren"), kind: "warning", okLabel: t("Importieren"), cancelLabel: t("Abbrechen") },
  );
  if (!ok) return;
  try {
    await invoke("import_zip", { src });
    state.draft = null;
    state.dirty = false;
    await load();
    const m = state.manifest!;
    await message(
      t("Importiert: {0} Keyboards, {1} Keycap-Sets, {2} Artisans, {3} Switches, {4} PCBs, {5} Fotos.", m.boards.length, m.keycapSets.length, m.artisanSets.length, m.switchSets.length, (m.pcbs ?? []).length, m.photos.length),
      { title: "Keyboard Manager" },
    );
  } catch (e) {
    await message(t("Import abgebrochen, der Bestand ist unverändert: {0}", errText(e)), { title: "Keyboard Manager", kind: "error" });
  }
}

// ---------- CSV ----------

async function exportCsvFile() {
  const dest = await save({ defaultPath: csvFileName(state.kind), filters: [{ name: "CSV", extensions: ["csv"] }] });
  if (!dest) return;
  try {
    await invoke("write_text_file", { path: dest, content: exportCsv(state.manifest!, state.kind) });
  } catch (e) {
    await message(t("CSV-Export fehlgeschlagen: {0}", errText(e)), { title: "Keyboard Manager", kind: "error" });
  }
}

async function importCsvFile() {
  if (!(await confirmDiscard())) return;
  const src = await open({ multiple: false, filters: [{ name: "CSV", extensions: ["csv", "txt"] }] });
  if (!src || Array.isArray(src)) return;
  const label = t(KINDS[state.kind].label);
  try {
    const p = previewCsv(await invoke<string>("read_text_file", { path: src }), state.kind, state.manifest!);
    const lines = [
      t("{0} neue {1} werden übernommen.", p.items.length, label),
      p.duplicates.length ? t("{0} übersprungen, Name schon vorhanden: {1}", p.duplicates.length, p.duplicates.map((d) => d.name).slice(0, 5).join(", ") + (p.duplicates.length > 5 ? " …" : "")) : "",
      ...p.errors.slice(0, 8).map((e) => t("Zeile {0}: {1}", e.row + (e.name ? ` (${e.name})` : ""), e.message)),
      p.errors.length > 8 ? t("… und {0} weitere fehlerhafte Zeilen", p.errors.length - 8) : "",
      p.ignored.length ? t("Nicht übernommene Spalten: {0}", p.ignored.join(", ")) : "",
    ].filter(Boolean).join("\n");
    if (!p.items.length) return message(lines, { title: t("CSV-Import"), kind: "warning" });
    if (!(await ask(lines, { title: t("CSV-Import"), okLabel: t("Übernehmen"), cancelLabel: t("Abbrechen") }))) return;
    const next: Manifest = structuredClone(state.manifest!);
    (next[state.kind] ??= []).push(...p.items);
    if (await persist(next, { done: t("{0} Einträge wurden aus CSV importiert.", p.items.length), undone: t("Der CSV-Import wurde rückgängig gemacht.") })) {
      state.page = "inventory";
      state.draft = null;
      state.dirty = false;
    }
    render();
  } catch (e) {
    await message(t("CSV-Import abgebrochen, nichts geändert: {0}", errText(e)), { title: "Keyboard Manager", kind: "error" });
  }
}

// ---------- undo ----------

async function undoLast() {
  const u = state.undo;
  if (!u || state.busy || !(await confirmDiscard())) return;
  state.undo = null; // keeps persist from deleting the photo files being restored
  if (await persist(u.previous)) {
    state.notice = u.undone;
    state.selection = [];
    state.draft = null;
    state.dirty = false;
  } else {
    state.undo = u;
  }
  render();
}

// ---------- language ----------

// Saved in the collection like the macOS app; kept out of undo so an undo does not switch back.
async function changeLanguage(value: string) {
  const next: Manifest = structuredClone(state.manifest!);
  next.meta = { ...(next.meta ?? {}), language: value === "en" ? "en" : "de" };
  try {
    await invoke("save", { manifest: next });
    state.manifest = next;
    if (state.undo) state.undo.previous.meta = { ...(state.undo.previous.meta ?? {}), language: next.meta.language };
    setLanguage(next.meta.language);
    if (state.draft) state.rawDate = state.draft.purchaseDate ? shortDate(state.draft.purchaseDate) : state.rawDate;
  } catch (e) {
    await message(t("Speichern fehlgeschlagen: {0}", errText(e)), { title: "Keyboard Manager", kind: "error" });
  }
  render();
}

// ---------- updates ----------

// manual: the button; shows the result. Otherwise the daily check at start, which stays silent.
async function checkUpdates(manual: boolean) {
  if (state.checking || !state.version) return;
  state.checking = true;
  if (manual) render();
  try {
    state.update = await checkForUpdate(state.version);
    localStorage.setItem(LAST_CHECK_KEY, String(Date.now()));
    if (manual && !state.update) await message(t("Keyboard Manager {0} ist aktuell.", state.version), { title: "Keyboard Manager" });
  } catch (e) {
    if (manual) await message(t("Updateprüfung fehlgeschlagen: {0}", errText(e)), { title: "Keyboard Manager", kind: "error" });
  } finally {
    state.checking = false;
  }
  if (state.manifest) render();
}

// ---------- reports ----------

async function exportXlsx() {
  const dest = await save({ defaultPath: reportFileName("xlsx"), filters: [{ name: t("Excel-Arbeitsmappe"), extensions: ["xlsx"] }] });
  if (!dest) return;
  try {
    const report = buildReport(state.manifest!, KIND_ORDER, Date.now(), await getVersion());
    await invoke("write_xlsx", { path: dest, entries: xlsxEntries(report) });
    await message(t("Bericht gespeichert:\n{0}", dest), { title: "Keyboard Manager" });
  } catch (e) {
    await message(t("Bericht fehlgeschlagen: {0}", errText(e)), { title: "Keyboard Manager", kind: "error" });
  }
}

// The print dialog also saves PDFs ("Microsoft Print to PDF", "In Datei drucken").
async function printReport() {
  const el = document.getElementById("print")!;
  try {
    const urls = new Map<string, string>();
    for (const p of state.manifest!.photos) urls.set(p.id, await photoURL(p));
    el.innerHTML = printHtml(buildReport(state.manifest!, KIND_ORDER, Date.now(), await getVersion()), (id) => urls.get(id));
    // Wait for the photos, otherwise the print preview can show empty boxes.
    await Promise.all([...el.querySelectorAll("img")].map((img) => img.decode().catch(() => img.remove())));
    await invoke("print_report");
  } catch (e) {
    await message(t("Drucken fehlgeschlagen: {0}", errText(e)), { title: "Keyboard Manager", kind: "error" });
  }
}

// ---------- rendering ----------

function setOrDelete(obj: Item, key: string, value: unknown) {
  if (value === undefined || value === null || value === "") delete obj[key];
  else obj[key] = value;
}

function displayValue(kind: Kind, key: string, item: Item): string {
  const field = KINDS[kind].fields.find((f) => f.key === key);
  const v = item[key];
  if (key === "purchasePrice") return v === undefined ? "" : money(v);
  if (field?.type === "select") {
    const value = v ?? field.omit ?? "";
    const label = field.options.find(([o]) => o === value)?.[1];
    return label === undefined ? String(value) : t(label);
  }
  if (key === "status") return statusLabel(v);
  if (key === "quantity") return t("{0} (frei {1})", v ?? 0, availableSwitches(item));
  return String(v ?? "");
}

function currentQuery(): Query {
  return { ...(state.queries[state.kind] ??= emptyQuery()), search: state.search };
}

// Text shown for a stored value, so filters and column sorting follow what the user sees.
function labelFor(key: string, v: string): string {
  const field = KINDS[state.kind].fields.find((f) => f.key === key);
  if (field?.type === "select") {
    const label = field.options.find(([o]) => o === v)?.[1];
    return label === undefined ? v : t(label);
  }
  return key === "status" ? statusLabel(v) : v;
}

function filtered(): Item[] {
  return query(state.kind, items(), currentQuery(), labelFor);
}

function renderFilters(): string {
  const q = currentQuery();
  const all = items();
  const selects = FILTERS[state.kind].map((f) => {
    const values = filterValues(state.kind, f.key, all);
    const chosen = q.filters[f.key] ?? "";
    if (chosen && !values.includes(chosen)) values.unshift(chosen);
    return `<select data-filter="${f.key}" title="${esc(t(f.label))}" class="${chosen ? "active" : ""}"><option value="">${esc(t(f.all))}</option>${values
      .map((v) => `<option value="${esc(v)}" ${v === chosen ? "selected" : ""}>${esc(labelFor(f.key, v))}</option>`).join("")}</select>`;
  }).join("");
  const sortSelect = `<label>${t("Sortierung")} <select id="sort" ${q.column ? `title="${esc(t("Sortiert nach Spalte"))}"` : ""}>${q.column ? `<option value="" selected>${esc(t("Spalte"))}</option>` : ""}${sorts(state.kind)
    .map(([v, l]) => `<option value="${v}" ${!q.column && q.sort === v ? "selected" : ""}>${esc(t(l))}</option>`).join("")}</select></label>`;
  return `<div class="filters">${selects}${sortSelect}${activeFilters(q) ? `<button data-action="reset-filters">${t("Filter zurücksetzen")}</button>` : ""}<small id="count">${esc(t("{0} von {1}", filtered().length, all.length))}</small></div>`;
}

function refreshList() {
  document.getElementById("items")!.innerHTML = state.view === "table" ? renderTable() : renderGallery();
  const count = document.getElementById("count");
  if (count) count.textContent = t("{0} von {1}", filtered().length, items().length);
  hydratePhotos();
}

function render() {
  if (!state.manifest) {
    app.innerHTML = `<div class="fatal"><h1>${t("Bestand konnte nicht geladen werden")}</h1><p>${esc(translateError(state.loadError))}</p>
      <p>${t("Die Daten bleiben unverändert. Es wird nichts gespeichert, bis das Laden klappt.")}</p>
      <button data-action="reload">${t("Erneut laden")}</button></div>`;
    return;
  }
  app.innerHTML = `
    <aside class="sidebar">
      <h1>Keyboard Manager</h1>
      <nav>${KIND_ORDER.map((k) => `<button class="nav ${state.page === "inventory" && k === state.kind ? "active" : ""}" data-kind="${k}">${esc(t(KINDS[k].label))}<span>${items(k).length}</span></button>`).join("")}
        <button class="nav ${state.page === "stats" ? "active" : ""}" data-action="stats">${t("Statistik")}</button></nav>
      <div class="sidebar-foot">
        <button data-action="import">${t("Backup importieren …")}</button>
        <button data-action="export">${t("Backup exportieren …")}</button>
        <button data-action="report-xlsx" title="${t("Alle Bereiche als Excel-Arbeitsmappe")}">${t("Bericht als Excel …")}</button>
        <button data-action="report-print" title="${t("Alle Bereiche drucken oder als PDF sichern")}">${t("Bericht drucken / PDF …")}</button>
        <label class="lang">${t("Sprache")} <select id="language">
          <option value="de" ${language() === "de" ? "selected" : ""}>Deutsch</option>
          <option value="en" ${language() === "en" ? "selected" : ""}>English</option></select></label>
        ${state.backup.error
          ? `<small class="error">${esc(t("Auto-Backup fehlgeschlagen: {0}", translateError(state.backup.error)))}</small>`
          : `<small>${esc(t("Auto-Backup: {0}", state.backup.latest ? dateTime(state.backup.latest) : t("noch keins")))}</small>`}
        <small title="${esc(state.backup.mirror ?? "")}">${esc(t("Zweiter Speicherort: {0}", state.backup.mirror ? state.backup.mirror.split(/[\\/]/).filter(Boolean).pop() ?? state.backup.mirror : t("Keiner")))}
          <button class="link" data-action="mirror" title="${t("Kopiert jedes automatische Backup zusätzlich dorthin, zum Beispiel in einen Cloud-Ordner oder auf eine externe Festplatte.")}">${t("Ordner wählen …")}</button>${state.backup.mirror ? ` <button class="link" data-action="mirror-off">${t("Entfernen")}</button>` : ""}</small>
        ${state.backup.mirrorError ? `<small class="error">${esc(translateError(state.backup.mirrorError))}</small>` : ""}
        <small>${t("{0} Fotos · Version {1}", state.manifest.photos.length, esc(state.version))}</small>
        ${state.update
          ? `<button class="primary" data-action="open-release" title="${t("Öffnet die Release-Seite im Browser")}">${esc(t("Version {0} ist verfügbar …", state.update.version))}</button>`
          : `<button data-action="check-updates" ${state.checking ? "disabled" : ""}>${state.checking ? t("Suche nach Updates …") : t("Nach Updates suchen")}</button>`}
      </div>
    </aside>
    ${state.page === "stats" ? renderStats() : `<main class="list">
      <header>
        <input type="search" id="search" placeholder="${t("Suchen")}" value="${esc(state.search)}" />
        <div class="segmented">
          <button data-view="table" class="${state.view === "table" ? "active" : ""}">${t("Tabelle")}</button>
          <button data-view="gallery" class="${state.view === "gallery" ? "active" : ""}">${t("Galerie")}</button>
        </div>
        <button data-action="csv-export" title="${t("Liste als CSV-Datei speichern")}">${t("Export")}</button>
        <button data-action="csv-import" title="${t("Einträge aus einer CSV-Datei übernehmen")}">${t("Import")}</button>
        <button class="primary" data-action="new">+ ${esc(t(KINDS[state.kind].singular))}</button>
      </header>
      ${renderFilters()}
      ${state.undo || state.notice ? `<div class="notice" role="status">${esc(state.notice)}${state.undo ? ` <button data-action="undo" title="${t("Strg+Z / ⌘Z")}">${t("Rückgängig")}</button>` : ""}</div>` : ""}
      <div id="items">${state.view === "table" ? renderTable() : renderGallery()}</div>
    </main>
    <section class="editor">${state.selection.length > 1 ? renderBulk() : state.draft ? renderEditor() : `<p class="empty">${t("Eintrag auswählen oder neu anlegen.")}<br><small>${t("Mehrere mit Strg-/⌘- oder Umschalt-Klick wählen, um sie gemeinsam zu bearbeiten.")}</small></p>`}</section>`}`;
  hydratePhotos();
}

function renderStats(): string {
  const boards = items("boards");
  if (!boards.length) return `<main class="stats"><p class="empty">${t("Sobald Keyboards erfasst sind, erscheinen hier die Kennzahlen.")}</p></main>`;
  const s = statistics(boards);
  const tile = (title: string, value: string, detail = "") =>
    `<div class="tile"><small>${esc(title)}</small><strong>${esc(value)}</strong><small>${esc(detail) || "&nbsp;"}</small></div>`;
  const breakdown = (title: string, list: Bucket[]) => {
    const max = Math.max(1, ...list.map((b) => b.count));
    return `<section class="breakdown"><h3>${esc(title)}</h3>${list.length ? list.map((b) => `<div class="bar-row">
      <span>${esc(b.label)}</span><span class="bar"><span style="width:${(b.count / max) * 100}%"></span></span><span>${b.count}</span></div>`).join("") : `<p class="empty">${t("Keine Daten")}</p>`}</section>`;
  };
  return `<main class="stats">
    <div class="tiles">
      ${tile(t("Sammlungswert"), money(s.collectionValue), s.unpricedBoardCount ? t("{0} ohne Preis", s.unpricedBoardCount) : "")}
      ${tile(t("Keyboards in der Sammlung"), String(s.collectionBoardCount))}
      ${tile(t("Durchschnittspreis"), s.averagePrice === undefined ? "–" : money(s.averagePrice))}
    </div>
    <p class="hint">${t("Wert und Auswertungen zählen vorhandene und bestellte Keyboards. Verkaufte und Wunschliste erscheinen nur beim Status.")}</p>
    <div class="breakdowns">
      ${breakdown(t("Status"), s.byStatus)}${breakdown(t("Hersteller"), s.byManufacturer)}${breakdown(t("Format"), s.byFormat)}${breakdown(t("Farbe"), s.byColor)}${breakdown(t("Gewicht-Material"), s.byWeightMaterial)}
    </div></main>`;
}

function isSelected(id: string): boolean {
  return state.selection.length ? state.selection.includes(id) : id === state.draft?.id;
}

function renderTable(): string {
  const def = KINDS[state.kind];
  const rows = filtered();
  if (!rows.length) return `<p class="empty">${t("Keine Einträge.")}</p>`;
  const label = (key: string) => t(def.fields.find((f) => f.key === key)?.label ?? key);
  const col = currentQuery().column;
  const head = (c: string) => {
    const mark = col?.key === c ? (col.desc ? " ▼" : " ▲") : "";
    return `<th data-sort="${c}" title="${t("Nach dieser Spalte sortieren")}" ${mark ? `aria-sort="${col!.desc ? "descending" : "ascending"}"` : ""}>${esc(label(c))}${mark}</th>`;
  };
  return `<table><thead><tr>${def.columns.map(head).join("")}</tr></thead><tbody>
    ${rows.map((i) => `<tr data-id="${esc(i.id)}" class="${isSelected(i.id) ? "selected" : ""}">${def.columns.map((c) => `<td>${esc(displayValue(state.kind, c, i))}</td>`).join("")}</tr>`).join("")}
  </tbody></table>`;
}

function renderGallery(): string {
  const rows = filtered();
  if (!rows.length) return `<p class="empty">${t("Keine Einträge.")}</p>`;
  return `<div class="gallery">${rows.map((i) => {
    const main = state.manifest!.photos.find((p) => p.id === (i.mainPhotoId ?? i.photoIds?.[0]));
    const sub = [i.manufacturer, i.format ?? i.profile ?? i.switchType].filter(Boolean).join(" · ");
    return `<div class="card ${isSelected(i.id) ? "selected" : ""}" data-id="${esc(i.id)}">
      ${main ? `<img data-photo="${esc(main.id)}" alt="" />` : `<div class="noimg">${t("Kein Foto")}</div>`}
      <strong>${esc(i.name)}</strong><small>${esc(sub)}</small></div>`;
  }).join("")}</div>`;
}

function suggestions(field: Field): string[] {
  const values = new Set<string>();
  for (const i of items()) if (typeof i[field.key] === "string" && i[field.key]) values.add(i[field.key]);
  const list = "list" in field && field.list ? state.manifest!.lists?.[field.list] : undefined;
  for (const v of list ?? []) values.add(v);
  return [...values].sort((a, b) => a.localeCompare(b, language()));
}

function boardOptions(selected: string | undefined): string {
  return `<option value="">–</option>` + [...items("boards")]
    .sort((a, b) => String(a.name).localeCompare(String(b.name), language()))
    .map((b) => `<option value="${esc(b.id)}" ${b.id === selected ? "selected" : ""}>${esc(b.name)}</option>`).join("");
}

function renderField(f: Field, d: Item): string {
  const id = `f-${f.key}`;
  const v = d[f.key];
  const attr = `id="${id}" data-key="${f.key}" data-type="${f.type}"`;
  let input: string;
  switch (f.type) {
    case "text":
    case "url": {
      const opts = f.type === "text" ? suggestions(f) : [];
      input = `<input ${attr} type="text" value="${esc(v)}" ${opts.length ? `list="dl-${f.key}"` : ""} />` +
        (opts.length ? `<datalist id="dl-${f.key}">${opts.map((o) => `<option value="${esc(o)}">`).join("")}</datalist>` : "");
      break;
    }
    case "textarea":
      input = `<textarea ${attr} rows="4">${esc(v)}</textarea>`;
      break;
    case "lines":
      input = `<textarea ${attr} rows="3">${esc((v ?? []).join("\n"))}</textarea>`;
      break;
    case "int":
      input = `<input ${attr} type="number" min="0" step="1" value="${esc(v)}" />`;
      break;
    case "price":
      input = `<input ${attr} type="text" inputmode="decimal" value="${esc(state.rawPrice)}" placeholder="${t("z. B. 349,99")}" />`;
      break;
    case "date": {
      // Plain text: an empty WebKit date input shows today's date in grey, which reads as a real value.
      input = `<input ${attr} type="text" value="${esc(state.rawDate)}" placeholder="${t("TT.MM.JJJJ")}" />`;
      break;
    }
    case "select": {
      const value = v ?? f.omit ?? "";
      input = `<select ${attr}>${f.options.map(([o, l]) => `<option value="${esc(o)}" ${o === value ? "selected" : ""}>${esc(t(l))}</option>`).join("")}</select>`;
      break;
    }
    case "bool":
      return `<label class="check"><input ${attr} type="checkbox" ${v ? "checked" : ""} /> ${esc(t(f.label))}</label>`;
    case "checks":
      return `<fieldset><legend>${esc(t(f.label))}</legend>${f.options.map((o) => `<label class="check"><input type="checkbox" data-key="${f.key}" data-type="checks" value="${esc(o)}" ${(v ?? []).includes(o) ? "checked" : ""} /> ${esc(o)}</label>`).join("")}</fieldset>`;
    case "boardRef":
      input = `<select ${attr}>${boardOptions(v)}</select>`;
      break;
    case "keycapRef": {
      const taken = new Map(items("boards").filter((b) => b.id !== d.id && b.keycapSetId).map((b) => [b.keycapSetId, b.name]));
      input = `<select ${attr}><option value="">–</option>${[...items("keycapSets")].sort((a, b) => String(a.name).localeCompare(String(b.name), language()))
        .map((k) => `<option value="${esc(k.id)}" ${k.id === v ? "selected" : ""}>${esc(k.name)}${taken.has(k.id) ? ` ${esc(t("(auf {0})", taken.get(k.id)))}` : ""}</option>`).join("")}</select>`;
      break;
    }
    case "installations": {
      const rows = (v ?? []).map((inst: Item, n: number) => `<div class="inst">
        <select data-inst="${n}" data-part="boardId">${boardOptions(inst.boardId)}</select>
        <input data-inst="${n}" data-part="quantity" type="number" min="0" step="1" value="${esc(inst.quantity)}" />
        <button data-action="inst-remove" data-index="${n}" title="${t("Entfernen")}">✕</button></div>`).join("");
      return `<fieldset><legend>${esc(t(f.label))}</legend>${rows}
        <button data-action="inst-add">+ Board</button><small> ${t("frei: {0}", availableSwitches(d))}</small></fieldset>`;
    }
  }
  return `<label for="${id}">${esc(t(f.label))}${"required" in f && f.required ? " *" : ""}</label>${input}`;
}

function renderEditor(): string {
  const d = state.draft!;
  const def = KINDS[state.kind];
  const photos = photosOf(d);
  const mounted = state.kind === "keycapSets" && d.mountedBoardId ? `<p class="hint">${esc(t("Montiert auf {0} (im Keyboard ändern)", itemName("boards", d.mountedBoardId)))}</p>` : "";
  const pcbHint = state.kind === "boards" ? items("pcbs").filter((p) => p.mountedBoardId === d.id).map((p) => `<p class="hint">${esc(t("PCB-Eintrag: {0}", p.name))}</p>`).join("") : "";
  return `
    <header><h2>${esc(d.name || t("Neu: {0}", t(def.singular)))}${state.dirty ? " •" : ""}</h2>
      <div class="actions">
        ${state.isNew ? "" : `<button class="danger" data-action="delete">${t("Löschen")}</button>
          <button data-action="duplicate" title="${t("Strg+D / ⌘D")}">${t("Duplizieren")}</button>`}
        <button data-action="discard" ${state.dirty ? "" : "disabled"}>${t("Verwerfen")}</button>
        <button class="primary" data-action="save" ${state.dirty && !state.busy ? "" : "disabled"}>${t("Speichern")}</button>
      </div></header>
    ${mounted}${pcbHint}
    <form class="fields" onsubmit="return false">${def.fields.map((f) => `<div class="field ${f.type}">${renderField(f, d)}</div>`).join("")}</form>
    <h3>${t("Fotos")}</h3>
    <div class="photos">${photos.map((p) => `<figure class="${p.id === d.mainPhotoId ? "main" : ""}">
        <img data-photo="${esc(p.id)}" alt="${esc(p.name)}" />
        <figcaption>
          ${p.id === d.mainPhotoId ? `<span>${t("Hauptfoto")}</span>` : `<button data-action="main-photo" data-photo-id="${esc(p.id)}">${t("Als Hauptfoto")}</button>`}
          <button data-action="remove-photo" data-photo-id="${esc(p.id)}">${t("Entfernen")}</button>
        </figcaption></figure>`).join("")}
    </div>
    <button data-action="add-photo">${t("Fotos hinzufügen …")}</button>
    <p class="hint">${t("Bilder auch hierher oder auf einen Eintrag der Liste ziehen, oder mit Strg+V / ⌘V einfügen.")}</p>`;
}

function renderBulk(): string {
  const def = KINDS[state.kind];
  const { enabled, values } = state.bulk;
  const names = items().filter((i) => state.selection.includes(i.id)).map((i) => String(i.name)).sort((a, b) => a.localeCompare(b, language()));
  const rows = BULK_FIELDS[state.kind].map((key) => {
    const f = def.fields.find((x) => x.key === key)!;
    const on = enabled.has(key);
    const attr = `data-bulk="${key}" ${on ? "" : "disabled"} aria-label="${esc(t(f.label))}"`;
    let input: string;
    if (f.type === "select") {
      const value = values[key] ?? f.options[0][0];
      input = `<select ${attr}>${f.options.map(([o, l]) => `<option value="${esc(o)}" ${o === value ? "selected" : ""}>${esc(t(l))}</option>`).join("")}</select>`;
    } else {
      const opts = suggestions(f);
      input = `<input type="text" ${attr} value="${esc(values[key] ?? "")}" placeholder="${t("Neuer Wert")}" ${opts.length ? `list="bl-${key}"` : ""} />`
        + (opts.length ? `<datalist id="bl-${key}">${opts.map((o) => `<option value="${esc(o)}">`).join("")}</datalist>` : "");
    }
    return `<label class="check"><input type="checkbox" data-bulk-toggle="${key}" ${on ? "checked" : ""} /> ${esc(t(f.label))}</label>${input}`;
  }).join("");
  return `
    <header><h2>${esc(t("{0} {1} gemeinsam bearbeiten", state.selection.length, t(def.label)))}</h2>
      <div class="actions">
        <button data-action="bulk-cancel">${t("Abbrechen")}</button>
        <button class="primary" data-action="bulk-apply" ${enabled.size && !state.busy ? "" : "disabled"}>${t("{0} Einträge ändern", state.selection.length)}</button>
      </div></header>
    <p class="hint">${t("Nur angehakte Felder werden geändert. Ein angehaktes leeres Feld wird bei allen Einträgen geleert.")}</p>
    <form class="bulk" onsubmit="return false">${rows}</form>
    <p class="hint">${esc(names.join(", "))}</p>`;
}

async function applyBulkEdit() {
  const { enabled, values } = state.bulk;
  const changes: Record<string, string> = {};
  for (const key of enabled) {
    const f = KINDS[state.kind].fields.find((x) => x.key === key)!;
    changes[key] = values[key] ?? (f.type === "select" ? f.options[0][0] : "");
  }
  try {
    const next = applyBulk(state.manifest!, state.kind, state.selection, changes);
    const n = state.selection.length;
    if (await persist(next, { done: t("{0} Einträge wurden gemeinsam geändert.", n), undone: t("Die Sammelbearbeitung wurde rückgängig gemacht.") })) state.selection = [];
  } catch (e) {
    await message(t("Sammelbearbeitung abgebrochen, nichts geändert: {0}", errText(e)), { title: "Keyboard Manager", kind: "error" });
  }
  render();
}

// Ctrl/Cmd toggles a row, Shift selects the range from the last clicked row.
async function extendSelection(id: string, range: boolean) {
  if (state.selection.length < 2 && !(await confirmDiscard())) return;
  let sel = state.selection.length ? [...state.selection] : state.draft && !state.isNew ? [state.draft.id] : [];
  if (range && state.anchor) {
    const order = filtered().map((i) => i.id);
    const [a, b] = [order.indexOf(state.anchor), order.indexOf(id)].sort((x, y) => x - y);
    if (a >= 0) sel = [...new Set([...sel, ...order.slice(a, b + 1)])];
  } else {
    sel = sel.includes(id) ? sel.filter((x) => x !== id) : [...sel, id];
  }
  state.anchor = id;
  if (sel.length === 1) return openItem(items().find((i) => i.id === sel[0]) ?? null);
  state.selection = sel;
  state.bulk = { enabled: new Set(), values: {} };
  state.draft = null;
  state.dirty = false;
  render();
}

async function hydratePhotos() {
  for (const img of app.querySelectorAll<HTMLImageElement>("img[data-photo]")) {
    const photo = state.manifest!.photos.find((p) => p.id === img.dataset.photo);
    if (photo) img.src = await photoURL(photo);
  }
}

// ---------- events ----------

function openItem(item: Item | null, isNew = false) {
  state.selection = [];
  state.copyOf = null;
  if (item) state.anchor = item.id;
  state.draft = item ? structuredClone(item) : null;
  state.isNew = isNew;
  state.dirty = isNew;
  const price = item?.purchasePrice !== undefined && item ? String(item.purchasePrice) : "";
  state.rawPrice = language() === "de" ? price.replace(".", ",") : price;
  state.rawDate = item?.purchaseDate ? shortDate(item.purchaseDate) : "";
  render();
  if (isNew) document.getElementById("f-name")?.focus();
}

function readInput(el: HTMLInputElement | HTMLSelectElement | HTMLTextAreaElement) {
  const d = state.draft!;
  if (el.dataset.inst !== undefined) {
    const inst = d.installations[Number(el.dataset.inst)];
    inst[el.dataset.part!] = el.dataset.part === "quantity" ? Math.max(0, Math.trunc(Number(el.value) || 0)) : el.value;
  } else {
    const key = el.dataset.key!;
    const field = KINDS[state.kind].fields.find((f) => f.key === key)!;
    switch (el.dataset.type) {
      case "int": setOrDelete(d, key, el.value === "" ? undefined : Number(el.value)); break;
      case "price": state.rawPrice = el.value; break;
      case "date": {
        state.rawDate = el.value;
        break;
      }
      case "bool": d[key] = (el as HTMLInputElement).checked; break;
      case "lines": d[key] = [...new Set(el.value.split("\n").map((s) => s.trim()).filter(Boolean))]; break;
      case "checks": {
        const checked = [...app.querySelectorAll<HTMLInputElement>(`input[data-key="${key}"]:checked`)].map((c) => c.value);
        d[key] = field.type === "checks" ? field.options.filter((o) => checked.includes(o)) : checked;
        break;
      }
      case "select":
        if (field.type === "select" && field.omit === el.value) delete d[key];
        else d[key] = el.value;
        break;
      case "boardRef":
      case "keycapRef": setOrDelete(d, key, el.value); break;
      default: d[key] = el.value;
    }
  }
  if (!state.dirty) {
    state.dirty = true;
    // Update header buttons without re-rendering the form (keeps focus and cursor).
    for (const b of app.querySelectorAll<HTMLButtonElement>('[data-action="save"], [data-action="discard"]')) b.disabled = false;
    const h = app.querySelector(".editor h2");
    if (h) h.textContent += " •";
  }
}

app.addEventListener("input", (e) => {
  const el = e.target as HTMLInputElement;
  if (el.id === "search") {
    state.search = el.value;
    refreshList();
  } else if (el.dataset.bulk) {
    state.bulk.values[el.dataset.bulk] = el.value;
  } else if (state.draft && (el.dataset.key || el.dataset.inst !== undefined) && el.type !== "checkbox" && el.tagName !== "SELECT") {
    readInput(el);
  }
});

app.addEventListener("change", (e) => {
  const el = e.target as HTMLInputElement;
  if (el.dataset.bulkToggle) {
    const key = el.dataset.bulkToggle;
    if (el.checked) state.bulk.enabled.add(key);
    else state.bulk.enabled.delete(key);
    render();
    if (el.checked) app.querySelector<HTMLElement>(`[data-bulk="${key}"]`)?.focus();
    return;
  }
  if (el.id === "language") return void changeLanguage(el.value);
  if (el.dataset.filter || el.id === "sort") {
    const q = (state.queries[state.kind] ??= emptyQuery());
    if (el.dataset.filter) q.filters[el.dataset.filter] = el.value;
    else if (el.value) { q.sort = el.value as Sort; q.column = null; }
    return render();
  }
  if (el.dataset.bulk) state.bulk.values[el.dataset.bulk] = el.value;
  if (state.draft && (el.dataset.key || el.dataset.inst !== undefined) && (el.type === "checkbox" || el.tagName === "SELECT")) {
    readInput(el);
    if (el.dataset.inst !== undefined) render();
  }
});

app.addEventListener("click", async (e) => {
  const target = e.target as HTMLElement;
  const button = target.closest("button");
  const row = target.closest<HTMLElement>("[data-id]");
  if (state.busy) return;

  if (button?.dataset.kind) {
    if ((state.page === "inventory" && button.dataset.kind === state.kind) || !(await confirmDiscard())) return;
    state.page = "inventory";
    state.kind = button.dataset.kind as Kind;
    state.search = "";
    // Like the macOS app: filters stay per kind, a column sort ends when the kind changes.
    const q = state.queries[state.kind];
    if (q) q.column = null;
    return openItem(null);
  }
  const th = target.closest<HTMLElement>("th[data-sort]");
  if (th) {
    const q = (state.queries[state.kind] ??= emptyQuery());
    const key = th.dataset.sort!;
    q.column = { key, desc: q.column?.key === key ? !q.column.desc : false };
    return render();
  }
  if (button?.dataset.view) {
    state.view = button.dataset.view as "table" | "gallery";
    return render();
  }
  if (row && !button && ((e as MouseEvent).ctrlKey || (e as MouseEvent).metaKey || (e as MouseEvent).shiftKey)) {
    return extendSelection(row.dataset.id!, (e as MouseEvent).shiftKey);
  }
  if (row && !button) {
    if (state.selection.length) return openItem(items().find((i) => i.id === row.dataset.id) ?? null);
    if (row.dataset.id === state.draft?.id || !(await confirmDiscard())) return;
    return openItem(items().find((i) => i.id === row.dataset.id) ?? null);
  }
  switch (button?.dataset.action) {
    case "reload": return load();
    case "reset-filters": {
      const q = (state.queries[state.kind] ??= emptyQuery());
      q.filters = {};
      state.search = "";
      return render();
    }
    case "stats":
      if (state.page === "stats" || !(await confirmDiscard())) return;
      state.page = "stats";
      state.draft = null;
      state.selection = [];
      state.dirty = false;
      return render();
    case "new": if (await confirmDiscard()) openItem(newItem(state.kind), true); return;
    case "save": return saveDraft();
    case "check-updates": return checkUpdates(true);
    case "open-release":
      return openUrl(state.update!.url).catch((e) => message(errText(e), { title: "Keyboard Manager", kind: "error" }));
    case "undo": return undoLast();
    case "bulk-apply": return applyBulkEdit();
    case "bulk-cancel": state.selection = []; return render();
    case "discard": return openItem(state.isNew ? null : items().find((i) => i.id === state.draft?.id) ?? null);
    case "delete": return deleteDraft();
    case "duplicate": return duplicateDraft();
    case "add-photo": return addPhotos();
    case "mirror": return setBackupMirror(true);
    case "mirror-off": return setBackupMirror(false);
    case "remove-photo": return removePhoto(button.dataset.photoId!);
    case "main-photo": return setMainPhoto(button.dataset.photoId!);
    case "export": return exportBackup();
    case "csv-export": return exportCsvFile();
    case "report-xlsx": return exportXlsx();
    case "report-print": return printReport();
    case "csv-import": return importCsvFile();
    case "import": return importBackup();
    case "inst-add":
      (state.draft!.installations ??= []).push({ boardId: "", quantity: 0 });
      state.dirty = true;
      return render();
    case "inst-remove":
      state.draft!.installations.splice(Number(button.dataset.index), 1);
      state.dirty = true;
      return render();
  }
});

// Ctrl/Cmd+Z undoes the last deletion, bulk edit or CSV import; text fields keep their own undo.
document.addEventListener("keydown", (e) => {
  const target = e.target as HTMLElement;
  if ((e.ctrlKey || e.metaKey) && !e.shiftKey && !e.altKey && e.key.toLowerCase() === "z" && state.undo
    && !target.closest("input, textarea, select")) {
    e.preventDefault();
    undoLast();
  } else if ((e.ctrlKey || e.metaKey) && !e.shiftKey && !e.altKey && e.key.toLowerCase() === "d" && state.page === "inventory" && !state.busy) {
    e.preventDefault();
    duplicateDraft();
  }
});

// Pasting an image (Ctrl/Cmd+V) adds it to the open entry. In a text field only when the clipboard
// holds no text, so pasting text keeps working.
document.addEventListener("paste", (e) => {
  if (state.page !== "inventory" || !state.draft || state.selection.length > 1 || !e.clipboardData) return;
  const files = [...e.clipboardData.items]
    .filter((i) => i.kind === "file" && i.type.startsWith("image/"))
    .map((i) => i.getAsFile())
    .filter((f): f is File => f !== null);
  if (!files.length) return;
  if ((e.target as HTMLElement).closest?.("input, textarea") && e.clipboardData.types.includes("text/plain")) return;
  e.preventDefault();
  lastImagePaste = Date.now();
  addPhotosTo(state.draft.id, files.map(fromFile));
});

// Image files copied in the Windows Explorer or a Linux file manager reach the paste event without
// image data, and on Linux a copied image does not either. So after Ctrl+V outside text fields the
// app asks Rust for the copied file paths, then (Linux) for the copied image.
let lastImagePaste = 0;
document.addEventListener("keydown", (e) => {
  if (!(e.ctrlKey || e.metaKey) || e.shiftKey || e.altKey || e.key.toLowerCase() !== "v") return;
  if ((e.target as HTMLElement).closest("input, textarea, select") || state.page !== "inventory" || !state.draft || state.selection.length > 1) return;
  const pressed = Date.now();
  setTimeout(async () => {
    if (lastImagePaste >= pressed) return;
    const paths = (await invoke<string[]>("clipboard_files").catch(() => [] as string[]))
      .filter((p) => /\.(jpe?g|png|webp|gif|heic)$/i.test(p));
    if (!state.draft) return;
    if (paths.length) return addPhotosTo(state.draft.id, paths.map(fromPath));
    const png = await invoke<ArrayBuffer>("clipboard_image").catch(() => null);
    if (png?.byteLength) addPhotosTo(state.draft.id, [fromFile(new File([png], "clipboard.png", { type: "image/png" }))]);
  }, 150);
});

// Files dragged from Explorer/Finder/file manager onto a list entry or the open entry. Plain HTML
// drag & drop (Tauri's own handler is off: dragDropEnabled in tauri.conf.json), so the target is the
// element under the pointer on every platform, without converting window coordinates.
const draggingFiles = (e: DragEvent) => !!e.dataTransfer?.types.includes("Files");

window.addEventListener("dragover", (e) => {
  if (!draggingFiles(e)) return;
  e.preventDefault(); // otherwise the webview would open the file
  const target = dropTarget(e.target as Element);
  e.dataTransfer!.dropEffect = target ? "copy" : "none";
  markDrop(target?.el ?? null);
});

window.addEventListener("dragleave", (e) => {
  if (!e.relatedTarget) markDrop(null);
});

window.addEventListener("drop", (e) => {
  if (!draggingFiles(e)) return;
  e.preventDefault();
  const target = dropTarget(e.target as Element);
  markDrop(null);
  if (target) addPhotosTo(target.id, [...e.dataTransfer!.files].map(fromFile));
});

getCurrentWindow().onCloseRequested(async (event) => {
  if (!state.dirty) return;
  event.preventDefault();
  if (await confirmDiscard()) await getCurrentWindow().destroy();
});

load().then(() => {
  const last = Number(localStorage.getItem(LAST_CHECK_KEY)) || null;
  if (checkDue(last)) checkUpdates(false);
});
