// CSV import/export with the same columns and rules as InventoryCSV in the macOS app,
// so files move freely between both apps. Export: semicolons, UTF-8 BOM, CRLF (German Excel).
// Import: detects ; , or tab; matches headers ignoring case and accents; skips names that exist.

import { newItem, type Kind } from "./fields.ts";
import { parseDate, parsePrice } from "./relations.ts";
import { t } from "./i18n.ts";

type Item = Record<string, any>;
type Manifest = Record<string, any>;

// ---------- codec ----------

export function encode(rows: string[][], delimiter = ";"): string {
  const escape = (v: string) =>
    v.includes(delimiter) || /["\r\n]/.test(v) || v.startsWith(" ") || v.endsWith(" ") ? `"${v.replace(/"/g, '""')}"` : v;
  return rows.map((r) => r.map(escape).join(delimiter)).join("\r\n") + "\r\n";
}

export function detectDelimiter(text: string): string {
  const counts: Record<string, number> = { ";": 0, ",": 0, "\t": 0 };
  let inQuotes = false;
  for (const c of text) {
    if (c === '"') inQuotes = !inQuotes;
    if (!inQuotes && (c === "\n" || c === "\r")) break;
    if (!inQuotes && c in counts) counts[c]++;
  }
  // Ties go to the semicolon, like the macOS app.
  const best = Object.entries(counts).reduce((a, b) => (b[1] > a[1] ? b : a), [";", counts[";"]]);
  return best[1] > 0 ? best[0] : ";";
}

export function decode(text: string): string[][] {
  if (text.startsWith("﻿")) text = text.slice(1);
  const delimiter = detectDelimiter(text);
  const rows: string[][] = [];
  let row: string[] = [];
  let field = "";
  let inQuotes = false;
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if (inQuotes) {
      if (c === '"') {
        if (text[i + 1] === '"') { field += '"'; i++; } else inQuotes = false;
      } else field += c;
    } else if (c === '"' && field === "") inQuotes = true;
    else if (c === delimiter) { row.push(field); field = ""; }
    else if (c === "\n" || c === "\r") {
      if (c === "\r" && text[i + 1] === "\n") i++;
      row.push(field); rows.push(row); row = []; field = "";
    } else field += c;
  }
  if (field || row.length) { row.push(field); rows.push(row); }
  return rows.filter((r) => !r.every((f) => !f.trim()));
}

// ---------- columns ----------

export function nameKey(value: string): string {
  return value.trim().normalize("NFD").replace(/\p{M}/gu, "").toLocaleLowerCase("de-DE");
}

class InvalidValue extends Error {
  constructor(column: string, value: string) { super(t("„{0}“ ist kein gültiger Wert für „{1}“.", value, column)); }
}

interface Column { header: string; read: (item: Item, m: Manifest) => string; write?: (item: Item, value: string) => void }

const text = (header: string, key: string): Column => ({
  header, read: (i) => String(i[key] ?? ""), write: (i, v) => { i[key] = v; },
});

const list = (header: string, key: string): Column => ({
  header,
  read: (i) => (i[key] ?? []).join(", "),
  write: (i, v) => { i[key] = [...new Set(v.split(",").map((s) => s.trim()).filter(Boolean))]; },
});

const flag = (header: string, key: string): Column => ({
  header,
  read: (i) => (i[key] ? "ja" : "nein"),
  write: (i, v) => {
    const s = v.toLowerCase();
    if (s === "") return;
    if (["ja", "yes", "true", "1", "x", "wahr"].includes(s)) i[key] = true;
    else if (["nein", "no", "false", "0", "falsch"].includes(s)) i[key] = false;
    else throw new InvalidValue(header, v);
  },
});

const url = (header: string, key: string): Column => ({
  ...text(header, key),
  write: (i, v) => { if (v && !/^https:\/\/\S+$/i.test(v)) throw new InvalidValue(header, v); i[key] = v; },
});

const STATUS: [string, string, string][] = [
  ["owned", "Vorhanden", "Owned"], ["ordered", "Bestellt", "Ordered"], ["sold", "Verkauft", "Sold"], ["wishlist", "Wunschliste", "Wishlist"],
];

// Boards leave "status" out when owned (like the macOS export); PCBs always store it.
const status = (omitOwned: boolean): Column => ({
  header: "Status",
  read: (i) => STATUS.find(([s]) => s === (i.status ?? "owned"))?.[1] ?? STATUS[0][1],
  write: (i, v) => {
    if (!v) return;
    const match = STATUS.find((names) => names.map(nameKey).includes(nameKey(v)));
    if (!match) throw new InvalidValue("Status", v);
    if (omitOwned && match[0] === "owned") delete i.status;
    else i.status = match[0];
  },
});

const boardName = (m: Manifest, id: string | undefined) => m.boards.find((b: Item) => b.id === id)?.name ?? "";

function isoDate(ms: number): string {
  const d = new Date(ms);
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
}

// Accepts 2026-11-10, 10.11.2026 and 10.11.26.
export function parseCsvDate(v: string): number | undefined {
  const iso = /^(\d{4})-(\d{2})-(\d{2})$/.exec(v);
  if (iso) return parseDate(`${iso[3]}.${iso[2]}.${iso[1]}`);
  const short = /^(\d{1,2})\.(\d{1,2})\.(\d{2})$/.exec(v);
  return parseDate(short ? `${short[1]}.${short[2]}.20${short[3]}` : v);
}

export function columns(kind: Kind): Column[] {
  switch (kind) {
    case "boards":
      return [
        text("Name", "name"), text("Hersteller", "manufacturer"), text("Format", "format"), text("Farbe", "color"),
        text("Gewicht-Material", "weightMaterial"),
        {
          header: "Gewicht (g)",
          read: (i) => (i.weightGrams === undefined ? "" : String(i.weightGrams)),
          write: (i, v) => {
            if (!v) return void delete i.weightGrams;
            const n = Number(v.replace(/[\s.g]/g, ""));
            if (!Number.isInteger(n) || n <= 0) throw new InvalidValue("Gewicht (g)", v);
            i.weightGrams = n;
          },
        },
        text("Layout", "layout"), text("Mounting", "mounting"), text("Case-Material", "caseMaterial"),
        text("Tippwinkel", "typingAngle"), text("Plate", "plate"), text("Zusätzliche Plates", "sparePlates"), text("PCB", "pcb"), text("Stabilisatoren", "stabs"),
        text("Stab-Montage", "stabMount"), status(true),
        {
          header: "Preis (€)",
          read: (i) => (i.purchasePrice === undefined ? "" : String(i.purchasePrice).replace(".", ",")),
          write: (i, v) => {
            if (!v) return void delete i.purchasePrice;
            const p = parsePrice(v);
            if (p === undefined) throw new InvalidValue("Preis (€)", v);
            i.purchasePrice = p;
          },
        },
        {
          header: "Kaufdatum",
          read: (i) => (i.purchaseDate ? isoDate(i.purchaseDate) : ""),
          write: (i, v) => {
            if (!v) return void delete i.purchaseDate;
            const d = parseCsvDate(v);
            if (d === undefined) throw new InvalidValue("Kaufdatum", v);
            i.purchaseDate = d;
          },
        },
        text("Shop", "purchaseShop"),
        { header: "Keycap-Set", read: (i, m) => m.keycapSets.find((k: Item) => k.id === i.keycapSetId)?.name ?? i.keycaps ?? "" },
        {
          header: "Switches",
          read: (i, m) => {
            const names = m.switchSets.flatMap((s: Item) =>
              (s.installations ?? []).filter((x: Item) => x.boardId === i.id).map((x: Item) => `${s.name} (${x.quantity})`));
            return names.length ? names.sort().join(", ") : i.switches ?? "";
          },
        },
        text("Notizen", "remark"),
      ];
    case "keycapSets":
    case "artisanSets":
      return [
        text("Name", "name"), text("Hersteller", "manufacturer"), text("Profil", "profile"), text("Material", "material"),
        text("Status", "status"), kind === "keycapSets" ? list("Kits", "kits") : list("Tags", "tags"),
        text("Shop", "sourceShop"), url("Quelle", "sourceUrl"),
        { header: "Board", read: (i, m) => boardName(m, i.mountedBoardId) },
        text("Notizen", "notes"),
      ];
    case "pcbs":
      return [
        text("Name", "name"), text("Hersteller", "manufacturer"), text("Format", "format"), text("Typ", "switchType"),
        text("Hotswap/Löten", "mounting"), text("Firmware", "firmware"), text("Verbindung", "connection"),
        list("Ausstattung", "features"), status(false), text("Shop", "sourceShop"), url("Quelle", "sourceUrl"),
        { header: "Board", read: (i, m) => boardName(m, i.mountedBoardId) },
        text("Notizen", "notes"),
      ];
    case "switchSets":
      return [
        text("Name", "name"), text("Typ", "switchType"),
        {
          header: "Pins",
          read: (i) => i.pins ?? "3",
          write: (i, v) => {
            if (!v) return;
            const p = v.toUpperCase().replace("PIN", "").trim();
            if (!["3", "5", "HE"].includes(p)) throw new InvalidValue("Pins", v);
            i.pins = p;
          },
        },
        {
          header: "Bestand",
          read: (i) => String(i.quantity ?? 0),
          write: (i, v) => {
            if (!v) return;
            const n = Number(v.replace(/[\s.]/g, ""));
            if (!Number.isInteger(n) || n < 0) throw new InvalidValue("Bestand", v);
            i.quantity = n;
          },
        },
        flag("LED-Diffusor", "ledDiffuser"), flag("Werkseitig geschmiert", "factoryLubed"),
        text("Top Housing", "topHousingMaterial"), text("Bottom Housing", "bottomHousingMaterial"), text("Stem", "stemMaterial"),
        text("Federlänge", "springLength"), text("Federtyp", "springType"), text("Pre-Travel", "preTravel"),
        text("Total Travel", "totalTravel"), text("Operating Force", "operatingForce"), text("Bottom-out Force", "bottomOutForce"),
        {
          header: "Boards",
          read: (i, m) => (i.installations ?? []).filter((x: Item) => boardName(m, x.boardId))
            .map((x: Item) => `${boardName(m, x.boardId)} (${x.quantity})`).sort().join(", "),
        },
        text("Notizen", "notes"),
      ];
  }
}

// ---------- export / import ----------

export function exportCsv(m: Manifest, kind: Kind): string {
  const cols = columns(kind);
  const sorted = [...(m[kind] ?? [])].sort((a: Item, b: Item) => String(a.name).localeCompare(String(b.name), "de", { sensitivity: "base" }));
  return "﻿" + encode([cols.map((c) => c.header), ...sorted.map((i) => cols.map((c) => c.read(i, m)))]);
}

export function csvFileName(kind: Kind, date = new Date()): string {
  const names: Record<Kind, string> = { boards: "Keyboards", keycapSets: "Keycap-Sets", artisanSets: "Artisans", switchSets: "Switches", pcbs: "PCBs" };
  return `Keyboard Manager ${names[kind]} ${isoDate(date.getTime())}.csv`;
}

export interface RowIssue { row: number; name: string; message: string }
export interface Preview { items: Item[]; duplicates: RowIssue[]; errors: RowIssue[]; ignored: string[] }

// Checks every row without changing anything. Rows whose name already exists are skipped,
/// so importing the same file twice creates no duplicates.
export function previewCsv(textContent: string, kind: Kind, m: Manifest): Preview {
  const rows = decode(textContent);
  if (!rows.length) throw new Error(t("Die CSV-Datei enthält keine Zeilen."));
  const cols = columns(kind);
  const mapping = rows[0].flatMap((title, index) => {
    const col = cols.find((c) => c.write && nameKey(c.header) === nameKey(title));
    return col ? [{ index, col }] : [];
  });
  if (!mapping.some(({ col }) => col.header === "Name")) throw new Error(t("In der ersten Zeile fehlt die Spalte „Name“."));
  const writable = new Set(cols.filter((c) => c.write).map((c) => nameKey(c.header)));
  const ignored = rows[0].filter((t) => t.trim() && !writable.has(nameKey(t)));

  const known = new Set<string>((m[kind] ?? []).map((i: Item) => nameKey(String(i.name))));
  const result: Preview = { items: [], duplicates: [], errors: [], ignored };
  rows.slice(1).forEach((row, offset) => {
    const rowNumber = offset + 2;
    const item = newItem(kind);
    try {
      for (const { index, col } of mapping) if (index < row.length) col.write!(item, row[index].trim());
    } catch (e) {
      result.errors.push({ row: rowNumber, name: String(item.name ?? "").trim(), message: (e as Error).message });
      return;
    }
    const name = String(item.name).trim();
    item.name = name;
    if (!name) return void result.errors.push({ row: rowNumber, name: "", message: t("Name ist ein Pflichtfeld.") });
    if (known.has(nameKey(name))) {
      return void result.duplicates.push({ row: rowNumber, name, message: t("Ein Eintrag mit diesem Namen ist schon vorhanden.") });
    }
    known.add(nameKey(name));
    result.items.push(item);
  });
  return result;
}
