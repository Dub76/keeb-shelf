import test from "node:test";
import assert from "node:assert/strict";
import { buildReport, columnName, excelSerial, printHtml, reportFileName, statusLabel, xlsxEntries, xmlEscape } from "./report.ts";

const manifest = () => ({
  boards: [
    { id: "b2", name: "Zeta", status: "sold", purchasePrice: 100, keycaps: "Legacy-Caps", updatedAt: Date.UTC(2026, 0, 1) },
    { id: "b1", name: "neo65", manufacturer: "Qwertykeys", purchasePrice: 349.99, keycapSetId: "k1", mainPhotoId: "p1", photoIds: ["p1"], remark: "a < b & \u0001c" },
  ],
  keycapSets: [{ id: "k1", name: "GMK Olivia", status: "owned", kits: ["Base", "Novelties"], mountedBoardId: "b1", sourceUrl: "https://example.com/olivia" }],
  artisanSets: [],
  switchSets: [{ id: "s1", name: "Oil King", pins: "5", quantity: 90, installations: [{ boardId: "b1", quantity: 70 }] }],
  pcbs: [],
  photos: [{ id: "p1", file: "photos/p1.jpg" }],
});

test("sections mirror the macOS columns and resolve relations", () => {
  const r = buildReport(manifest(), undefined, 0, "0.1.0");
  assert.deepEqual(r.sections.map((s) => s.title), ["Keyboards", "Keycap-Sets", "Artisans", "Switches", "PCBs"]);
  for (const s of r.sections) for (const row of s.rows) assert.equal(row.values.length, s.columns.length);
  const boards = r.sections[0];
  assert.equal(boards.columns.length, 24);
  assert.deepEqual(boards.rows.map((x) => x.id), ["b1", "b2"], "sorted by name, case-insensitive");
  const b1 = boards.rows[0].values;
  assert.equal(b1[5], "Vorhanden");
  assert.equal(b1[6], "349,99 €");
  assert.equal(b1[17], "Oil King");
  assert.equal(b1[18], "GMK Olivia");
  assert.equal(boards.rows[1].values[18], "Legacy-Caps");
  const keycap = r.sections[1].rows[0].values;
  assert.deepEqual([keycap[4], keycap[5], keycap[6]], ["Vorhanden", "Base, Novelties", "neo65"]);
  const sw = r.sections[3].rows[0].values;
  assert.deepEqual([sw[11], sw[14], sw[15], sw[16], sw[17]], ["5 PIN", 90, 70, 20, "neo65"]);
});

test("helpers", () => {
  assert.equal(statusLabel("wishlist"), "Wunschliste");
  assert.equal(statusLabel("Im Group Buy"), "Im Group Buy");
  assert.deepEqual([1, 26, 27, 52, 703].map(columnName), ["A", "Z", "AA", "AZ", "AAA"]);
  assert.equal(xmlEscape("a<b>&\"'\u0001"), "a&lt;b&gt;&amp;&quot;&apos;");
  assert.equal(Math.round(excelSerial(new Date(2026, 0, 1, 12).getTime()) * 2) / 2, 46023.5);
  assert.equal(reportFileName("xlsx", new Date(2026, 11, 4)), "keyboard-manager-bestand-2026-12-04.xlsx");
});

test("xlsx package has every part, escapes text and links https sources", () => {
  const entries = new Map(xlsxEntries(buildReport(manifest(), undefined, 0, "0.1.0")));
  for (let i = 1; i <= 6; i++) assert.ok(entries.has(`xl/worksheets/sheet${i}.xml`));
  assert.ok(entries.get("xl/workbook.xml")!.includes('name="Übersicht"'));
  assert.ok(entries.get("[Content_Types].xml")!.includes("/xl/worksheets/sheet6.xml"));
  const boards = entries.get("xl/worksheets/sheet2.xml")!;
  assert.ok(boards.includes("a &lt; b &amp; c"));
  assert.ok(!boards.includes("\u0001"));
  assert.ok(entries.get("xl/worksheets/_rels/sheet3.xml.rels")!.includes('Target="https://example.com/olivia"'));
  assert.ok(entries.get("xl/worksheets/sheet3.xml")!.includes('<hyperlink ref="I5" r:id="rId1"/>'));
  for (const [path, xml] of entries) assert.ok(xml.startsWith("<?xml"), path);
});

test("print html shows pdf columns and photos", () => {
  const html = printHtml(buildReport(manifest(), ["boards"], 0, "0.1.0"), (id) => (id === "p1" ? "asset://p1.jpg" : undefined));
  assert.ok(html.includes("2 Einträge"));
  assert.ok(html.includes('<img src="asset://p1.jpg"'));
  assert.equal((html.match(/<th/g) ?? []).length, 1 + 6, "photo + six pdf columns");
});
