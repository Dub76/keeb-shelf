// Inventory reports with the same sections and columns as InventoryReportBuilder in the macOS app.
// XLSX: the XML parts are built here, Rust zips them. PDF: printHtml() feeds the system print dialog.

import { KINDS, KIND_ORDER, type Kind } from "./fields.ts";
import { availableSwitches, type Manifest } from "./relations.ts";
import { dateTime, locale, money, t } from "./i18n.ts";

type Item = Record<string, any>;
export type Value = string | number | { date: number } | { url: string };
export interface Column { title: string; width: number; pdf: boolean }
export interface Row { id: string; values: Value[]; mainPhotoId?: string }
export interface Section { kind: Kind; title: string; columns: Column[]; rows: Row[] }
export interface Report { createdAt: number; appVersion: string; sections: Section[] }

const STATUS: Record<string, string> = { owned: "Vorhanden", ordered: "Bestellt", sold: "Verkauft", wishlist: "Wunschliste" };
const MAX_TEXT = 20_000;

// Known status values get their German label; free text (keycaps, artisans) stays as typed.
export function statusLabel(value: unknown): string {
  const label = STATUS[String(value ?? "")];
  return label ? t(label) : String(value ?? "");
}

// "Name" or ["Name", width, pdf]; pdf columns show in the printed report.
function cols(spec: (string | [string, number, boolean?])[]): Column[] {
  return spec.map((c) => (Array.isArray(c) ? { title: c[0], width: c[1], pdf: c[2] ?? false } : { title: c, width: 14, pdf: false }));
}

const COLUMNS: Record<Kind, Column[]> = {
  boards: cols([
    ["Name", 24, true], ["Hersteller", 18, true], ["Format", 12, true], ["Farbe", 14], ["Gewicht-Material", 18],
    ["Status", 12], ["Preis", 12], ["Kaufdatum", 14], ["Shop", 16], ["Layout", 10], ["Mounting", 14],
    ["Case-Material", 16], ["Tippwinkel", 10], ["Gewicht (g)", 11], ["Plate", 16], ["Zusätzliche Plates", 18], ["PCB", 18],
    ["Switches", 22, true], ["Keycaps", 22, true], ["Stabilisatoren", 18], ["Stab-Montage", 14], ["Fotos", 9],
    ["Notizen", 34], ["Geändert", 19],
  ]),
  keycapSets: component("Kits"),
  artisanSets: component("Tags"),
  switchSets: cols([
    ["Name", 23, true], ["Typ", 14, true], ["Top Housing", 16], ["Bottom Housing", 16], ["Stem", 14],
    ["Federlänge", 12], ["Federtyp", 13], ["Pre-Travel", 12], ["Gesamtweg", 12], ["Betätigung", 13, true],
    ["Bottom-out", 13], ["Pins", 9], ["LED-Diffusor", 11], ["Werkseitig geschmiert", 17], ["Gesamt", 10, true],
    ["Verbaut", 10, true], ["Verfügbar", 10, true], ["Keyboards", 26, true], ["Notizen", 34], ["Fotos", 9], ["Geändert", 19],
  ]),
  pcbs: cols([
    ["Name", 24, true], ["Hersteller", 18, true], ["Format", 10, true], ["Typ", 8, true], ["Hotswap/Löten", 14, true],
    ["Firmware", 12], ["Verbindung", 12], ["Ausstattung", 34, true], ["Status", 12, true], ["Keyboard", 22, true],
    ["Quelle", 18], ["Quell-URL", 34], ["Notizen", 34], ["Fotos", 9], ["Geändert", 19],
  ]),
};

function component(listTitle: string): Column[] {
  return cols([
    ["Name", 24, true], ["Hersteller", 18, true], ["Profil", 12, true], ["Material", 13], ["Status", 12, true],
    [listTitle, 28, true], ["Keyboard", 22, true], ["Quelle", 18], ["Quell-URL", 34], ["Notizen", 34], ["Fotos", 9], ["Geändert", 19],
  ]);
}

const s = (v: unknown) => String(v ?? "");
const date = (v: unknown): Value => (typeof v === "number" ? { date: v } : "");
const num = (v: unknown): Value => (typeof v === "number" ? v : "");
const byName = (a: Item, b: Item) => s(a.name).localeCompare(s(b.name), "de", { sensitivity: "base" });

function values(kind: Kind, i: Item, m: Manifest): Value[] {
  const name = (k: Kind, id: unknown) => (m[k] as Item[] | undefined)?.find((x) => x.id === id)?.name ?? "";
  const photos = (i.photoIds ?? []).length;
  switch (kind) {
    case "boards": {
      const switches = (m.switchSets as Item[])
        .filter((sw) => (sw.installations ?? []).some((x: Item) => x.boardId === i.id))
        .map((sw) => s(sw.name)).sort().join(", ");
      return [
        s(i.name), s(i.manufacturer), s(i.format), s(i.color), s(i.weightMaterial), statusLabel(i.status ?? "owned"),
        typeof i.purchasePrice === "number" ? money(i.purchasePrice) : "", date(i.purchaseDate), s(i.purchaseShop),
        s(i.layout), s(i.mounting), s(i.caseMaterial), s(i.typingAngle), num(i.weightGrams), s(i.plate), s(i.sparePlates), s(i.pcb),
        switches || s(i.switches), name("keycapSets", i.keycapSetId) || s(i.keycaps), s(i.stabs), s(i.stabMount),
        photos, s(i.remark), date(i.updatedAt),
      ];
    }
    case "keycapSets":
    case "artisanSets":
      return [
        s(i.name), s(i.manufacturer), s(i.profile), s(i.material), statusLabel(i.status),
        (kind === "keycapSets" ? i.kits : i.tags ?? []).join(", "), name("boards", i.mountedBoardId),
        s(i.sourceShop), { url: s(i.sourceUrl) }, s(i.notes), photos, date(i.updatedAt),
      ];
    case "switchSets": {
      const inst: Item[] = i.installations ?? [];
      const installed = inst.reduce((sum, x) => sum + (Number(x.quantity) || 0), 0);
      return [
        s(i.name), s(i.switchType), s(i.topHousingMaterial), s(i.bottomHousingMaterial), s(i.stemMaterial),
        s(i.springLength), s(i.springType), s(i.preTravel), s(i.totalTravel), s(i.operatingForce), s(i.bottomOutForce),
        i.pins === "HE" ? "HE" : i.pins ? `${i.pins} PIN` : "", t(i.ledDiffuser ? "Ja" : "Nein"), t(i.factoryLubed ? "Ja" : "Nein"),
        Number(i.quantity) || 0, installed, availableSwitches(i),
        inst.map((x) => name("boards", x.boardId)).filter(Boolean).sort().join(", "), s(i.notes), photos, date(i.updatedAt),
      ];
    }
    case "pcbs":
      return [
        s(i.name), s(i.manufacturer), s(i.format), s(i.switchType), s(i.mounting), s(i.firmware), s(i.connection),
        (i.features ?? []).join(", "), statusLabel(i.status), name("boards", i.mountedBoardId),
        s(i.sourceShop), { url: s(i.sourceUrl) }, s(i.notes), photos, date(i.updatedAt),
      ];
  }
}

export function buildReport(m: Manifest, kinds: Kind[] = KIND_ORDER, createdAt = Date.now(), appVersion = ""): Report {
  const sections = kinds.map((kind) => ({
    kind,
    title: t(KINDS[kind].label),
    columns: COLUMNS[kind].map((c) => ({ ...c, title: t(c.title) })),
    rows: [...((m[kind] as Item[] | undefined) ?? [])].sort(byName).map((i) => ({
      id: s(i.id),
      values: values(kind, i, m).map((v) => (typeof v === "string" && v.length > MAX_TEXT ? v.slice(0, MAX_TEXT) : v)),
      mainPhotoId: i.mainPhotoId,
    })),
  }));
  return { createdAt, appVersion, sections };
}

export function reportFileName(ext: "xlsx" | "pdf", d = new Date()): string {
  const p = (n: number) => String(n).padStart(2, "0");
  return `keyboard-manager-bestand-${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}.${ext}`;
}

export function display(v: Value): string {
  if (typeof v === "number") return String(v);
  if (typeof v === "string") return v;
  if ("url" in v) return v.url;
  return new Date(v.date).toLocaleString(locale(), { dateStyle: "medium", timeStyle: "short" });
}

// ---------- XLSX ----------

export function xmlEscape(v: string): string {
  // Control characters are not allowed in XML 1.0; Excel refuses files that contain them.
  return v.replace(/[\x00-\x08\x0B\x0C\x0E-\x1F]/g, "")
    .replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&apos;" })[c]!);
}

export function columnName(n: number): string {
  let out = "";
  for (; n > 0; n = Math.floor((n - 1) / 26)) out = String.fromCharCode(65 + ((n - 1) % 26)) + out;
  return out;
}

// Excel day number in local time, like the macOS export.
export function excelSerial(ms: number): number {
  return (ms - new Date(ms).getTimezoneOffset() * 60_000) / 86_400_000 + 25_569;
}

const HEAD = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>';
const NS = 'xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"';
const REL = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";
const rels = (items: string[]) => `${HEAD}<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">${items.join("")}</Relationships>`;
const str = (ref: string, v: string, style: number) =>
  `<c r="${ref}" s="${style}" t="inlineStr"><is><t xml:space="preserve">${xmlEscape(v.slice(0, MAX_TEXT))}</t></is></c>`;
const numCell = (ref: string, v: number, style: number) => `<c r="${ref}" s="${style}"><v>${Number(v.toPrecision(15))}</v></c>`;
const row = (n: number, cells: string[]) => `<row r="${n}">${cells.join("")}</row>`;

function sheet(widths: number[], rows: string[], merges: string[], extra = "", freeze = 0, links: [string, string][] = []): string {
  const pane = freeze ? `<pane ySplit="${freeze}" topLeftCell="A${freeze + 1}" activePane="bottomLeft" state="frozen"/>` : "";
  return `${HEAD}<worksheet ${NS}><sheetViews><sheetView showGridLines="0" workbookViewId="0">${pane}</sheetView></sheetViews>`
    + `<cols>${widths.map((w, i) => `<col min="${i + 1}" max="${i + 1}" width="${w}" customWidth="1"/>`).join("")}</cols>`
    + `<sheetData>${rows.join("")}</sheetData>`
    + `<mergeCells count="${merges.length}">${merges.map((r) => `<mergeCell ref="${r}"/>`).join("")}</mergeCells>${extra}`
    + (links.length ? `<hyperlinks>${links.map(([ref, id]) => `<hyperlink ref="${ref}" r:id="${id}"/>`).join("")}</hyperlinks>` : "")
    + '<pageMargins left="0.25" right="0.25" top="0.5" bottom="0.5" header="0.2" footer="0.2"/>'
    + '<pageSetup orientation="landscape" fitToWidth="1" fitToHeight="0"/>'
    + "<headerFooter><oddFooter>&amp;LKeyboard Manager&amp;R" + xmlEscape(t("Seite")) + " &amp;P / &amp;N</oddFooter></headerFooter></worksheet>";
}

function summarySheet(r: Report): string {
  const total = r.sections.reduce((n, sec) => n + sec.rows.length, 0);
  const rows = [
    row(1, [str("A1", t("Keyboard Manager Bestand"), 1)]),
    row(2, [str("A2", t("Übersicht des exportierten Bestands"), 2)]),
    row(4, [str("A4", t("Erstellt"), 3), str("B4", dateTime(r.createdAt), 4)]),
    row(5, [str("A5", "App-Version", 3), str("B5", r.appVersion, 5)]),
    row(6, [str("A6", t("Umfang"), 3), str("B6", r.sections.length === 1 ? r.sections[0].title : t("Alle Bereiche"), 4)]),
    row(8, [str("A8", t("Bereich"), 3), str("B8", t("Einträge"), 3)]),
    ...r.sections.map((sec, i) => row(9 + i, [str(`A${9 + i}`, sec.title, i % 2 ? 5 : 4), numCell(`B${9 + i}`, sec.rows.length, 8)])),
    row(10 + r.sections.length, [str(`A${10 + r.sections.length}`, t("Gesamt"), 3), numCell(`B${10 + r.sections.length}`, total, 3)]),
  ];
  return sheet([24, 18, 40], rows, ["A1:C1", "A2:C2"]);
}

function sectionSheet(sec: Section): { xml: string; links: string[] } {
  const last = columnName(sec.columns.length);
  const rows = [
    row(1, [str("A1", sec.title, 1)]),
    row(2, [str("A2", t("{0} Einträge", sec.rows.length), 2)]),
    row(4, sec.columns.map((c, i) => str(`${columnName(i + 1)}4`, c.title, 3))),
  ];
  const links: [string, string][] = [];
  const targets: string[] = [];
  sec.rows.forEach((r, ri) => {
    const n = ri + 5;
    const base = ri % 2 ? 5 : 4;
    rows.push(row(n, r.values.map((v, ci) => {
      const ref = `${columnName(ci + 1)}${n}`;
      if (typeof v === "number") return numCell(ref, v, base);
      if (typeof v === "string") return str(ref, v, base);
      if ("date" in v) return numCell(ref, excelSerial(v.date), 6);
      if (!/^https:\/\/[^\s/]+/i.test(v.url)) return str(ref, v.url, base);
      const id = `rId${links.length + 1}`;
      links.push([ref, id]);
      targets.push(`<Relationship Id="${id}" Type="${REL}/hyperlink" Target="${xmlEscape(v.url)}" TargetMode="External"/>`);
      return str(ref, v.url, 7);
    })));
  });
  const filter = `<autoFilter ref="A4:${last}${Math.max(4, sec.rows.length + 4)}"/>`;
  return { xml: sheet(sec.columns.map((c) => c.width), rows, [`A1:${last}1`, `A2:${last}2`], filter, 4, links), links: targets };
}

const STYLES = `${HEAD}<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">`
  + '<fonts count="5"><font><sz val="11"/><name val="Calibri"/></font>'
  + '<font><b/><color rgb="FFFFFFFF"/><sz val="16"/><name val="Calibri"/></font>'
  + '<font><i/><color rgb="FF536170"/><sz val="10"/><name val="Calibri"/></font>'
  + '<font><b/><color rgb="FFFFFFFF"/><sz val="11"/><name val="Calibri"/></font>'
  + '<font><u/><color rgb="FF0563C1"/><sz val="11"/><name val="Calibri"/></font></fonts>'
  + '<fills count="5"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill>'
  + '<fill><patternFill patternType="solid"><fgColor rgb="FF102B46"/><bgColor indexed="64"/></patternFill></fill>'
  + '<fill><patternFill patternType="solid"><fgColor rgb="FF147FEA"/><bgColor indexed="64"/></patternFill></fill>'
  + '<fill><patternFill patternType="solid"><fgColor rgb="FFEAF2F8"/><bgColor indexed="64"/></patternFill></fill></fills>'
  + '<borders count="2"><border/><border><left/><right/><top/><bottom style="thin"><color rgb="FFD4DFE8"/></bottom><diagonal/></border></borders>'
  + '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="9">'
  + '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
  + '<xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1" applyAlignment="1"><alignment vertical="center"/></xf>'
  + '<xf numFmtId="0" fontId="2" fillId="0" borderId="0" xfId="0" applyFont="1"/>'
  + '<xf numFmtId="0" fontId="3" fillId="3" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment wrapText="1"/></xf>'
  + '<xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" applyBorder="1" applyAlignment="1"><alignment vertical="top" wrapText="1"/></xf>'
  + '<xf numFmtId="0" fontId="0" fillId="4" borderId="1" xfId="0" applyFill="1" applyBorder="1" applyAlignment="1"><alignment vertical="top" wrapText="1"/></xf>'
  + '<xf numFmtId="22" fontId="0" fillId="0" borderId="1" xfId="0" applyNumberFormat="1" applyBorder="1"/>'
  + '<xf numFmtId="0" fontId="4" fillId="0" borderId="1" xfId="0" applyBorder="1" applyFont="1"><alignment wrapText="1"/></xf>'
  + '<xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="top"/></xf>'
  + '</cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>';

// [path, xml] pairs of the XLSX package.
export function xlsxEntries(r: Report): [string, string][] {
  const n = r.sections.length + 1;
  const range = Array.from({ length: n }, (_, i) => i + 1);
  const entries: [string, string][] = [
    ["[Content_Types].xml", `${HEAD}<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">`
      + '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      + '<Default Extension="xml" ContentType="application/xml"/>'
      + '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
      + '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
      + '<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>'
      + '<Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>'
      + range.map((i) => `<Override PartName="/xl/worksheets/sheet${i}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>`).join("")
      + "</Types>"],
    ["_rels/.rels", rels([
      `<Relationship Id="rId1" Type="${REL}/officeDocument" Target="xl/workbook.xml"/>`,
      '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>',
      `<Relationship Id="rId3" Type="${REL}/extended-properties" Target="docProps/app.xml"/>`,
    ])],
    ["docProps/app.xml", `${HEAD}<Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties" xmlns:vt="http://schemas.openxmlformats.org/officeDocument/2006/docPropsVTypes"><Application>Keyboard Manager</Application><Sheets>${n}</Sheets></Properties>`],
    ["docProps/core.xml", `${HEAD}<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><dc:title>Keyboard Manager Bestand</dc:title><dc:creator>Keyboard Manager</dc:creator><dcterms:created xsi:type="dcterms:W3CDTF">${new Date(r.createdAt).toISOString().replace(/\.\d+Z$/, "Z")}</dcterms:created></cp:coreProperties>`],
    ["xl/workbook.xml", `${HEAD}<workbook ${NS}><bookViews><workbookView/></bookViews><sheets>`
      + [t("Übersicht"), ...r.sections.map((sec) => sec.title)].map((name, i) => `<sheet name="${xmlEscape(name)}" sheetId="${i + 1}" r:id="rId${i + 1}"/>`).join("")
      + '</sheets><calcPr calcId="191029" fullCalcOnLoad="1"/></workbook>'],
    ["xl/_rels/workbook.xml.rels", rels([
      ...range.map((i) => `<Relationship Id="rId${i}" Type="${REL}/worksheet" Target="worksheets/sheet${i}.xml"/>`),
      `<Relationship Id="rId${n + 1}" Type="${REL}/styles" Target="styles.xml"/>`,
    ])],
    ["xl/styles.xml", STYLES],
    ["xl/worksheets/sheet1.xml", summarySheet(r)],
  ];
  r.sections.forEach((sec, i) => {
    const { xml, links } = sectionSheet(sec);
    entries.push([`xl/worksheets/sheet${i + 2}.xml`, xml]);
    if (links.length) entries.push([`xl/worksheets/_rels/sheet${i + 2}.xml.rels`, rels(links)]);
  });
  return entries;
}

// ---------- PDF (print) ----------

const MAX_IMAGES = 200;

// HTML for the print dialog; photoSrc gives the URL of a photo id, or undefined.
export function printHtml(r: Report, photoSrc: (photoId: string) => string | undefined): string {
  const total = r.sections.reduce((n, sec) => n + sec.rows.length, 0);
  let images = 0;
  const cover = `<section class="cover"><header><h1>Keyboard Manager</h1><p>${t("Bestandsbericht")}</p></header>
    <dl><dt>${t("Erstellt")}</dt><dd>${xmlEscape(dateTime(r.createdAt))}</dd><dt>App-Version</dt><dd>${xmlEscape(r.appVersion)}</dd>
    <dt>${t("Umfang")}</dt><dd>${r.sections.length === 1 ? xmlEscape(r.sections[0].title) : t("Alle Bereiche")}</dd></dl>
    <p class="total">${t("{0} Einträge", total)}</p>
    <ul>${r.sections.map((sec) => `<li>${xmlEscape(sec.title)}: ${sec.rows.length}</li>`).join("")}</ul></section>`;
  const sections = r.sections.map((sec) => {
    const shown = sec.columns.map((c, i) => ({ ...c, i })).filter((c) => c.pdf);
    const sum = shown.reduce((n, c) => n + c.width, 0);
    const head = `<tr><th class="photo">${t("Foto")}</th>${shown.map((c) => `<th style="width:${((c.width / sum) * 100).toFixed(1)}%">${xmlEscape(c.title)}</th>`).join("")}</tr>`;
    const body = sec.rows.map((row) => {
      const src = row.mainPhotoId && images < MAX_IMAGES ? photoSrc(row.mainPhotoId) : undefined;
      if (src) images++;
      return `<tr><td class="photo">${src ? `<img src="${xmlEscape(src)}" alt="">` : ""}</td>${shown.map((c) => `<td>${xmlEscape(display(row.values[c.i]))}</td>`).join("")}</tr>`;
    }).join("");
    return `<section class="report-section"><h2>${xmlEscape(sec.title)}</h2><p class="meta">${t("{0} Einträge", sec.rows.length)}</p>
      ${sec.rows.length ? `<table><thead>${head}</thead><tbody>${body}</tbody></table>` : `<p class="meta">${t("Keine Einträge in diesem Bereich.")}</p>`}</section>`;
  }).join("");
  return cover + sections;
}
