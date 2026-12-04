import { invoke, convertFileSrc } from "@tauri-apps/api/core";
import { join } from "@tauri-apps/api/path";
import { getCurrentWindow } from "@tauri-apps/api/window";
import { getVersion } from "@tauri-apps/api/app";
import { ask, message, open, save } from "@tauri-apps/plugin-dialog";
import { KINDS, KIND_ORDER, newItem, type Field, type Kind } from "./fields.ts";
import { statistics, type Bucket } from "./stats.ts";
import { csvFileName, exportCsv, previewCsv } from "./csv.ts";
import { applyBulk, BULK_FIELDS } from "./bulk.ts";
import { buildReport, printHtml, reportFileName, statusLabel, xlsxEntries } from "./report.ts";
import { availableSwitches, normalize, parseDate, parsePrice, type Manifest } from "./relations.ts";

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
  draft: null as Item | null,
  isNew: false,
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
  backup: { latest: null as number | null, dir: "", error: null as string | null },
};

const app = document.getElementById("app")!;
const priceFormat = new Intl.NumberFormat("de-DE", { style: "currency", currency: "EUR" });

function esc(value: unknown): string {
  return String(value ?? "").replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
}

function items(kind: Kind = state.kind): Item[] {
  return (state.manifest?.[kind] as Item[] | undefined) ?? [];
}

function itemName(kind: Kind, id: string | undefined): string {
  return items(kind).find((i) => i.id === id)?.name ?? "";
}

async function photoURL(photo: Item): Promise<string> {
  const ext = photo.file?.split(".").pop();
  return convertFileSrc(await join(state.photosDir, `${photo.id}.${ext}`));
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
    state.manifest = normalize(await invoke<Manifest>("load"));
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
    await message(`Speichern fehlgeschlagen: ${e}`, { title: "Keyboard Manager", kind: "error" });
    return false;
  } finally {
    state.busy = false;
  }
}

async function confirmDiscard(): Promise<boolean> {
  if (!state.dirty) return true;
  return ask("Ungespeicherte Änderungen verwerfen?", { title: "Keyboard Manager", kind: "warning", okLabel: "Verwerfen", cancelLabel: "Abbrechen" });
}

function validate(draft: Item): string | null {
  if (!String(draft.name ?? "").trim()) return "Name ist ein Pflichtfeld.";
  for (const f of KINDS[state.kind].fields) {
    const v = draft[f.key];
    if (f.type === "url" && v && !/^https:\/\/[^\s]+$/i.test(v)) return `${f.label}: nur HTTPS-Adressen.`;
    if (f.type === "int" && v !== undefined && (!Number.isInteger(v) || v < 0)) return `${f.label}: ganze Zahl ab 0.`;
  }
  if (state.kind === "boards" && state.rawPrice.trim() && parsePrice(state.rawPrice) === undefined) return "Preis ist keine gültige Zahl.";
  if (state.kind === "boards" && state.rawDate.trim() && parseDate(state.rawDate) === undefined) return "Kaufdatum bitte als TT.MM.JJJJ.";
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
  next[state.kind] ??= [];
  const list = next[state.kind] as Item[];
  const index = list.findIndex((i) => i.id === draft.id);
  if (index >= 0) list[index] = structuredClone(draft);
  else list.push(structuredClone(draft));
  if (await persist(next)) {
    state.draft = structuredClone((next[state.kind] as Item[]).find((i) => i.id === draft.id)!);
    state.isNew = false;
    state.dirty = false;
  }
  render();
}

async function deleteDraft() {
  const draft = state.draft!;
  if (!(await ask(`„${draft.name || KINDS[state.kind].singular}“ löschen? Rückgängig machen geht bis zur nächsten Änderung.`, { title: "Keyboard Manager", kind: "warning", okLabel: "Löschen", cancelLabel: "Abbrechen" }))) return;
  const next: Manifest = structuredClone(state.manifest!);
  next[state.kind] = (next[state.kind] as Item[]).filter((i) => i.id !== draft.id);
  const removedPhotos = state.manifest!.photos.filter((p) => (draft.photoIds ?? []).includes(p.id));
  if (state.kind === "boards") {
    for (const s of next.switchSets) s.installations = (s.installations ?? []).filter((i: Item) => i.boardId !== draft.id);
  }
  const label = draft.name || KINDS[state.kind].singular;
  if (await persist(next, { done: `„${label}“ wurde gelöscht.`, undone: `„${label}“ wurde wiederhergestellt.`, photos: removedPhotos })) {
    state.draft = null;
    state.dirty = false;
  }
  render();
}

// ---------- photos ----------

async function addPhotos() {
  const draft = state.draft!;
  if (state.isNew) return message("Bitte zuerst speichern, dann Fotos hinzufügen.", { title: "Keyboard Manager" });
  const picked = await open({ multiple: true, filters: [{ name: "Bilder", extensions: ["jpg", "jpeg", "png", "webp", "gif"] }] });
  const paths = picked === null ? [] : Array.isArray(picked) ? picked : [picked];
  if (!paths.length) return;
  const next: Manifest = structuredClone(state.manifest!);
  for (const path of paths) {
    try {
      next.photos.push(await invoke<Item>("add_photo", { path, ownerType: KINDS[state.kind].ownerType, ownerId: draft.id }));
    } catch (e) {
      await message(`${path}: ${e}`, { title: "Foto nicht übernommen", kind: "error" });
    }
  }
  if (await persist(next)) syncDraftPhotos();
  render();
}

async function removePhoto(id: string) {
  if (!(await ask("Foto entfernen?", { title: "Keyboard Manager", kind: "warning", okLabel: "Entfernen", cancelLabel: "Abbrechen" }))) return;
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
  if (state.dirty) return message("Bitte zuerst speichern oder verwerfen.", { title: "Keyboard Manager" });
  const dest = await save({ defaultPath: "keyboard-manager-backup.zip", filters: [{ name: "ZIP-Backup", extensions: ["zip"] }] });
  if (!dest) return;
  try {
    await invoke("export_zip", { dest });
    await message(`Backup gespeichert:\n${dest}`, { title: "Keyboard Manager" });
  } catch (e) {
    await message(`Backup fehlgeschlagen: ${e}`, { title: "Keyboard Manager", kind: "error" });
  }
}

async function importBackup() {
  if (!(await confirmDiscard())) return;
  // Start in the automatic backups, the usual source for a restore.
  const src = await open({ multiple: false, defaultPath: state.backup.dir || undefined, filters: [{ name: "ZIP-Backup", extensions: ["zip"] }] });
  if (!src || Array.isArray(src)) return;
  const ok = await ask(
    "Der aktuelle Bestand wird durch das Backup ersetzt. Eine Kopie des bisherigen Bestands bleibt im Ordner „Backups“ des App-Datenordners.",
    { title: "Backup importieren", kind: "warning", okLabel: "Importieren", cancelLabel: "Abbrechen" },
  );
  if (!ok) return;
  try {
    await invoke("import_zip", { src });
    state.draft = null;
    state.dirty = false;
    await load();
    const m = state.manifest!;
    await message(
      `Importiert: ${m.boards.length} Keyboards, ${m.keycapSets.length} Keycap-Sets, ${m.artisanSets.length} Artisans, ${m.switchSets.length} Switches, ${(m.pcbs ?? []).length} PCBs, ${m.photos.length} Fotos.`,
      { title: "Keyboard Manager" },
    );
  } catch (e) {
    await message(`Import abgebrochen, der Bestand ist unverändert: ${e}`, { title: "Keyboard Manager", kind: "error" });
  }
}

// ---------- CSV ----------

async function exportCsvFile() {
  const dest = await save({ defaultPath: csvFileName(state.kind), filters: [{ name: "CSV", extensions: ["csv"] }] });
  if (!dest) return;
  try {
    await invoke("write_text_file", { path: dest, content: exportCsv(state.manifest!, state.kind) });
  } catch (e) {
    await message(`CSV-Export fehlgeschlagen: ${e}`, { title: "Keyboard Manager", kind: "error" });
  }
}

async function importCsvFile() {
  if (!(await confirmDiscard())) return;
  const src = await open({ multiple: false, filters: [{ name: "CSV", extensions: ["csv", "txt"] }] });
  if (!src || Array.isArray(src)) return;
  const label = KINDS[state.kind].label;
  try {
    const p = previewCsv(await invoke<string>("read_text_file", { path: src }), state.kind, state.manifest!);
    const lines = [
      `${p.items.length} neue ${label} werden übernommen.`,
      p.duplicates.length ? `${p.duplicates.length} übersprungen, Name schon vorhanden: ${p.duplicates.map((d) => d.name).slice(0, 5).join(", ")}${p.duplicates.length > 5 ? " …" : ""}` : "",
      ...p.errors.slice(0, 8).map((e) => `Zeile ${e.row}${e.name ? ` (${e.name})` : ""}: ${e.message}`),
      p.errors.length > 8 ? `… und ${p.errors.length - 8} weitere fehlerhafte Zeilen` : "",
      p.ignored.length ? `Nicht übernommene Spalten: ${p.ignored.join(", ")}` : "",
    ].filter(Boolean).join("\n");
    if (!p.items.length) return message(lines, { title: "CSV-Import", kind: "warning" });
    if (!(await ask(lines, { title: "CSV-Import", okLabel: "Übernehmen", cancelLabel: "Abbrechen" }))) return;
    const next: Manifest = structuredClone(state.manifest!);
    (next[state.kind] ??= []).push(...p.items);
    if (await persist(next, { done: `${p.items.length} Einträge wurden aus CSV importiert.`, undone: "Der CSV-Import wurde rückgängig gemacht." })) {
      state.page = "inventory";
      state.draft = null;
      state.dirty = false;
    }
    render();
  } catch (e) {
    await message(`CSV-Import abgebrochen, nichts geändert: ${e instanceof Error ? e.message : e}`, { title: "Keyboard Manager", kind: "error" });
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

// ---------- reports ----------

async function exportXlsx() {
  const dest = await save({ defaultPath: reportFileName("xlsx"), filters: [{ name: "Excel-Arbeitsmappe", extensions: ["xlsx"] }] });
  if (!dest) return;
  try {
    const report = buildReport(state.manifest!, KIND_ORDER, Date.now(), await getVersion());
    await invoke("write_xlsx", { path: dest, entries: xlsxEntries(report) });
    await message(`Bericht gespeichert:\n${dest}`, { title: "Keyboard Manager" });
  } catch (e) {
    await message(`Bericht fehlgeschlagen: ${e}`, { title: "Keyboard Manager", kind: "error" });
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
    await message(`Drucken fehlgeschlagen: ${e}`, { title: "Keyboard Manager", kind: "error" });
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
  if (key === "purchasePrice") return v === undefined ? "" : priceFormat.format(v);
  if (field?.type === "select") {
    const value = v ?? field.omit ?? "";
    return field.options.find(([o]) => o === value)?.[1] ?? String(value);
  }
  if (key === "status") return statusLabel(v);
  if (key === "quantity") return `${v ?? 0} (frei ${availableSwitches(item)})`;
  return String(v ?? "");
}

function filtered(): Item[] {
  const q = state.search.trim().toLowerCase();
  const list = items().filter((i) => !q || Object.values(i).some((v) => typeof v === "string" && v.toLowerCase().includes(q)));
  return list.sort((a, b) => String(a.name).localeCompare(String(b.name), "de", { sensitivity: "base" }));
}

function render() {
  if (!state.manifest) {
    app.innerHTML = `<div class="fatal"><h1>Bestand konnte nicht geladen werden</h1><p>${esc(state.loadError)}</p>
      <p>Die Daten bleiben unverändert. Es wird nichts gespeichert, bis das Laden klappt.</p>
      <button data-action="reload">Erneut laden</button></div>`;
    return;
  }
  app.innerHTML = `
    <aside class="sidebar">
      <h1>Keyboard Manager</h1>
      <nav>${KIND_ORDER.map((k) => `<button class="nav ${state.page === "inventory" && k === state.kind ? "active" : ""}" data-kind="${k}">${KINDS[k].label}<span>${items(k).length}</span></button>`).join("")}
        <button class="nav ${state.page === "stats" ? "active" : ""}" data-action="stats">Statistik</button></nav>
      <div class="sidebar-foot">
        <button data-action="import">Backup importieren …</button>
        <button data-action="export">Backup exportieren …</button>
        <button data-action="report-xlsx" title="Alle Bereiche als Excel-Arbeitsmappe">Bericht als Excel …</button>
        <button data-action="report-print" title="Alle Bereiche drucken oder als PDF sichern">Bericht drucken / PDF …</button>
        ${state.backup.error
          ? `<small class="error">Auto-Backup fehlgeschlagen: ${esc(state.backup.error)}</small>`
          : `<small>Auto-Backup: ${state.backup.latest ? esc(new Date(state.backup.latest).toLocaleString("de-DE", { dateStyle: "short", timeStyle: "short" })) : "noch keins"}</small>`}
        <small>${state.manifest.photos.length} Fotos · Version 0.1.0</small>
      </div>
    </aside>
    ${state.page === "stats" ? renderStats() : `<main class="list">
      <header>
        <input type="search" id="search" placeholder="Suchen" value="${esc(state.search)}" />
        <div class="segmented">
          <button data-view="table" class="${state.view === "table" ? "active" : ""}">Tabelle</button>
          <button data-view="gallery" class="${state.view === "gallery" ? "active" : ""}">Galerie</button>
        </div>
        <button data-action="csv-export" title="Liste als CSV-Datei speichern">Export</button>
        <button data-action="csv-import" title="Einträge aus einer CSV-Datei übernehmen">Import</button>
        <button class="primary" data-action="new">+ ${KINDS[state.kind].singular}</button>
      </header>
      ${state.undo || state.notice ? `<div class="notice" role="status">${esc(state.notice)}${state.undo ? ` <button data-action="undo" title="Strg+Z / ⌘Z">Rückgängig</button>` : ""}</div>` : ""}
      <div id="items">${state.view === "table" ? renderTable() : renderGallery()}</div>
    </main>
    <section class="editor">${state.selection.length > 1 ? renderBulk() : state.draft ? renderEditor() : `<p class="empty">Eintrag auswählen oder neu anlegen.<br><small>Mehrere mit Strg-/⌘- oder Umschalt-Klick wählen, um sie gemeinsam zu bearbeiten.</small></p>`}</section>`}`;
  hydratePhotos();
}

function renderStats(): string {
  const boards = items("boards");
  if (!boards.length) return `<main class="stats"><p class="empty">Sobald Keyboards erfasst sind, erscheinen hier die Kennzahlen.</p></main>`;
  const s = statistics(boards);
  const tile = (title: string, value: string, detail = "") =>
    `<div class="tile"><small>${esc(title)}</small><strong>${esc(value)}</strong><small>${esc(detail) || "&nbsp;"}</small></div>`;
  const breakdown = (title: string, list: Bucket[]) => {
    const max = Math.max(1, ...list.map((b) => b.count));
    return `<section class="breakdown"><h3>${esc(title)}</h3>${list.length ? list.map((b) => `<div class="bar-row">
      <span>${esc(b.label)}</span><span class="bar"><span style="width:${(b.count / max) * 100}%"></span></span><span>${b.count}</span></div>`).join("") : `<p class="empty">Keine Daten</p>`}</section>`;
  };
  return `<main class="stats">
    <div class="tiles">
      ${tile("Sammlungswert", priceFormat.format(s.collectionValue), s.unpricedBoardCount ? `${s.unpricedBoardCount} ohne Preis` : "")}
      ${tile("Keyboards in der Sammlung", String(s.collectionBoardCount))}
      ${tile("Durchschnittspreis", s.averagePrice === undefined ? "–" : priceFormat.format(s.averagePrice))}
    </div>
    <p class="hint">Wert und Auswertungen zählen vorhandene und bestellte Keyboards. Verkaufte und Wunschliste erscheinen nur beim Status.</p>
    <div class="breakdowns">
      ${breakdown("Status", s.byStatus)}${breakdown("Hersteller", s.byManufacturer)}${breakdown("Format", s.byFormat)}${breakdown("Farbe", s.byColor)}${breakdown("Gewicht-Material", s.byWeightMaterial)}
    </div></main>`;
}

function isSelected(id: string): boolean {
  return state.selection.length ? state.selection.includes(id) : id === state.draft?.id;
}

function renderTable(): string {
  const def = KINDS[state.kind];
  const rows = filtered();
  if (!rows.length) return `<p class="empty">Keine Einträge.</p>`;
  const label = (key: string) => def.fields.find((f) => f.key === key)?.label ?? key;
  return `<table><thead><tr>${def.columns.map((c) => `<th>${esc(label(c))}</th>`).join("")}</tr></thead><tbody>
    ${rows.map((i) => `<tr data-id="${esc(i.id)}" class="${isSelected(i.id) ? "selected" : ""}">${def.columns.map((c) => `<td>${esc(displayValue(state.kind, c, i))}</td>`).join("")}</tr>`).join("")}
  </tbody></table>`;
}

function renderGallery(): string {
  const rows = filtered();
  if (!rows.length) return `<p class="empty">Keine Einträge.</p>`;
  return `<div class="gallery">${rows.map((i) => {
    const main = state.manifest!.photos.find((p) => p.id === (i.mainPhotoId ?? i.photoIds?.[0]));
    const sub = [i.manufacturer, i.format ?? i.profile ?? i.switchType].filter(Boolean).join(" · ");
    return `<div class="card ${isSelected(i.id) ? "selected" : ""}" data-id="${esc(i.id)}">
      ${main ? `<img data-photo="${esc(main.id)}" alt="" />` : `<div class="noimg">Kein Foto</div>`}
      <strong>${esc(i.name)}</strong><small>${esc(sub)}</small></div>`;
  }).join("")}</div>`;
}

function suggestions(field: Field): string[] {
  const values = new Set<string>();
  for (const i of items()) if (typeof i[field.key] === "string" && i[field.key]) values.add(i[field.key]);
  const list = "list" in field && field.list ? state.manifest!.lists?.[field.list] : undefined;
  for (const v of list ?? []) values.add(v);
  return [...values].sort((a, b) => a.localeCompare(b, "de"));
}

function boardOptions(selected: string | undefined): string {
  return `<option value="">–</option>` + [...items("boards")]
    .sort((a, b) => String(a.name).localeCompare(String(b.name), "de"))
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
      input = `<input ${attr} type="text" inputmode="decimal" value="${esc(state.rawPrice)}" placeholder="z. B. 349,99" />`;
      break;
    case "date": {
      // Plain text: an empty WebKit date input shows today's date in grey, which reads as a real value.
      const text = v ? new Date(v).toLocaleDateString("de-DE", { day: "2-digit", month: "2-digit", year: "numeric" }) : "";
      input = `<input ${attr} type="text" value="${text}" placeholder="TT.MM.JJJJ" />`;
      break;
    }
    case "select": {
      const value = v ?? f.omit ?? "";
      input = `<select ${attr}>${f.options.map(([o, l]) => `<option value="${esc(o)}" ${o === value ? "selected" : ""}>${esc(l)}</option>`).join("")}</select>`;
      break;
    }
    case "bool":
      return `<label class="check"><input ${attr} type="checkbox" ${v ? "checked" : ""} /> ${esc(f.label)}</label>`;
    case "checks":
      return `<fieldset><legend>${esc(f.label)}</legend>${f.options.map((o) => `<label class="check"><input type="checkbox" data-key="${f.key}" data-type="checks" value="${esc(o)}" ${(v ?? []).includes(o) ? "checked" : ""} /> ${esc(o)}</label>`).join("")}</fieldset>`;
    case "boardRef":
      input = `<select ${attr}>${boardOptions(v)}</select>`;
      break;
    case "keycapRef": {
      const taken = new Map(items("boards").filter((b) => b.id !== d.id && b.keycapSetId).map((b) => [b.keycapSetId, b.name]));
      input = `<select ${attr}><option value="">–</option>${[...items("keycapSets")].sort((a, b) => String(a.name).localeCompare(String(b.name), "de"))
        .map((k) => `<option value="${esc(k.id)}" ${k.id === v ? "selected" : ""}>${esc(k.name)}${taken.has(k.id) ? ` (auf ${esc(taken.get(k.id))})` : ""}</option>`).join("")}</select>`;
      break;
    }
    case "installations": {
      const rows = (v ?? []).map((inst: Item, n: number) => `<div class="inst">
        <select data-inst="${n}" data-part="boardId">${boardOptions(inst.boardId)}</select>
        <input data-inst="${n}" data-part="quantity" type="number" min="0" step="1" value="${esc(inst.quantity)}" />
        <button data-action="inst-remove" data-index="${n}" title="Entfernen">✕</button></div>`).join("");
      return `<fieldset><legend>${esc(f.label)}</legend>${rows}
        <button data-action="inst-add">+ Board</button><small> frei: ${availableSwitches(d)}</small></fieldset>`;
    }
  }
  return `<label for="${id}">${esc(f.label)}${"required" in f && f.required ? " *" : ""}</label>${input}`;
}

function renderEditor(): string {
  const d = state.draft!;
  const def = KINDS[state.kind];
  const photos = photosOf(d);
  const mounted = state.kind === "keycapSets" && d.mountedBoardId ? `<p class="hint">Montiert auf ${esc(itemName("boards", d.mountedBoardId))} (im Keyboard ändern)</p>` : "";
  const pcbHint = state.kind === "boards" ? items("pcbs").filter((p) => p.mountedBoardId === d.id).map((p) => `<p class="hint">PCB-Eintrag: ${esc(p.name)}</p>`).join("") : "";
  return `
    <header><h2>${esc(d.name || `Neu: ${def.singular}`)}${state.dirty ? " •" : ""}</h2>
      <div class="actions">
        ${state.isNew ? "" : `<button class="danger" data-action="delete">Löschen</button>`}
        <button data-action="discard" ${state.dirty ? "" : "disabled"}>Verwerfen</button>
        <button class="primary" data-action="save" ${state.dirty && !state.busy ? "" : "disabled"}>Speichern</button>
      </div></header>
    ${mounted}${pcbHint}
    <form class="fields" onsubmit="return false">${def.fields.map((f) => `<div class="field ${f.type}">${renderField(f, d)}</div>`).join("")}</form>
    <h3>Fotos</h3>
    <div class="photos">${photos.map((p) => `<figure class="${p.id === d.mainPhotoId ? "main" : ""}">
        <img data-photo="${esc(p.id)}" alt="${esc(p.name)}" />
        <figcaption>
          ${p.id === d.mainPhotoId ? "<span>Hauptfoto</span>" : `<button data-action="main-photo" data-photo-id="${esc(p.id)}">Als Hauptfoto</button>`}
          <button data-action="remove-photo" data-photo-id="${esc(p.id)}">Entfernen</button>
        </figcaption></figure>`).join("")}
    </div>
    <button data-action="add-photo">Fotos hinzufügen …</button>`;
}

function renderBulk(): string {
  const def = KINDS[state.kind];
  const { enabled, values } = state.bulk;
  const names = items().filter((i) => state.selection.includes(i.id)).map((i) => String(i.name)).sort((a, b) => a.localeCompare(b, "de"));
  const rows = BULK_FIELDS[state.kind].map((key) => {
    const f = def.fields.find((x) => x.key === key)!;
    const on = enabled.has(key);
    const attr = `data-bulk="${key}" ${on ? "" : "disabled"} aria-label="${esc(f.label)}"`;
    let input: string;
    if (f.type === "select") {
      const value = values[key] ?? f.options[0][0];
      input = `<select ${attr}>${f.options.map(([o, l]) => `<option value="${esc(o)}" ${o === value ? "selected" : ""}>${esc(l)}</option>`).join("")}</select>`;
    } else {
      const opts = suggestions(f);
      input = `<input type="text" ${attr} value="${esc(values[key] ?? "")}" placeholder="Neuer Wert" ${opts.length ? `list="bl-${key}"` : ""} />`
        + (opts.length ? `<datalist id="bl-${key}">${opts.map((o) => `<option value="${esc(o)}">`).join("")}</datalist>` : "");
    }
    return `<label class="check"><input type="checkbox" data-bulk-toggle="${key}" ${on ? "checked" : ""} /> ${esc(f.label)}</label>${input}`;
  }).join("");
  return `
    <header><h2>${state.selection.length} ${esc(def.label)} gemeinsam bearbeiten</h2>
      <div class="actions">
        <button data-action="bulk-cancel">Abbrechen</button>
        <button class="primary" data-action="bulk-apply" ${enabled.size && !state.busy ? "" : "disabled"}>${state.selection.length} Einträge ändern</button>
      </div></header>
    <p class="hint">Nur angehakte Felder werden geändert. Ein angehaktes leeres Feld wird bei allen Einträgen geleert.</p>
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
    if (await persist(next, { done: `${n} Einträge wurden gemeinsam geändert.`, undone: "Die Sammelbearbeitung wurde rückgängig gemacht." })) state.selection = [];
  } catch (e) {
    await message(`Sammelbearbeitung abgebrochen, nichts geändert: ${e instanceof Error ? e.message : e}`, { title: "Keyboard Manager", kind: "error" });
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
  if (item) state.anchor = item.id;
  state.draft = item ? structuredClone(item) : null;
  state.isNew = isNew;
  state.dirty = isNew;
  state.rawPrice = item?.purchasePrice !== undefined && item ? String(item.purchasePrice).replace(".", ",") : "";
  state.rawDate = item?.purchaseDate ? new Date(item.purchaseDate).toLocaleDateString("de-DE", { day: "2-digit", month: "2-digit", year: "numeric" }) : "";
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
    document.getElementById("items")!.innerHTML = state.view === "table" ? renderTable() : renderGallery();
    hydratePhotos();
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
    return openItem(null);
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
    case "stats":
      if (state.page === "stats" || !(await confirmDiscard())) return;
      state.page = "stats";
      state.draft = null;
      state.selection = [];
      state.dirty = false;
      return render();
    case "new": if (await confirmDiscard()) openItem(newItem(state.kind), true); return;
    case "save": return saveDraft();
    case "undo": return undoLast();
    case "bulk-apply": return applyBulkEdit();
    case "bulk-cancel": state.selection = []; return render();
    case "discard": return openItem(state.isNew ? null : items().find((i) => i.id === state.draft?.id) ?? null);
    case "delete": return deleteDraft();
    case "add-photo": return addPhotos();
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
  }
});

getCurrentWindow().onCloseRequested(async (event) => {
  if (!state.dirty) return;
  event.preventDefault();
  if (await confirmDiscard()) await getCurrentWindow().destroy();
});

load();
