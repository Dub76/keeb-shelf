import test from "node:test";
import assert from "node:assert/strict";
import { decode, detectDelimiter, encode, exportCsv, previewCsv, nameKey } from "./csv.ts";

const manifest = () => ({
  boards: [{ id: "b1", name: "Neo65", manufacturer: "Qwertykeys", purchasePrice: 349.99, purchaseDate: new Date(2026, 10, 10, 12).getTime(), keycapSetId: "k1", remark: "Notiz; mit \"Zitat\"" }],
  keycapSets: [{ id: "k1", name: "GMK Olivia", kits: ["Base", "Novelties"], mountedBoardId: "b1" }],
  artisanSets: [], switchSets: [{ id: "s1", name: "Oil King", quantity: 90, installations: [{ boardId: "b1", quantity: 70 }] }], pcbs: [], photos: [],
});

test("codec round-trips quotes, delimiters and line breaks", () => {
  const rows = [["a;b", 'say "hi"', "line\nbreak", " pad"], ["x", "", "y", "z"]];
  assert.deepEqual(decode(encode(rows)), rows);
  assert.equal(detectDelimiter("a,b,c\n1;2"), ",");
  assert.equal(detectDelimiter("a\tb\n"), "\t");
  assert.equal(detectDelimiter("name\n"), ";");
});

test("board export uses macOS headers and German formats", () => {
  const csv = exportCsv(manifest(), "boards");
  assert.ok(csv.startsWith("﻿Name;Hersteller;"));
  const [header, row] = decode(csv);
  const get = (h: string) => row[header.indexOf(h)];
  assert.equal(get("Preis (€)"), "349,99");
  assert.equal(get("Kaufdatum"), "2026-11-10");
  assert.equal(get("Status"), "Vorhanden");
  assert.equal(get("Keycap-Set"), "GMK Olivia");
  assert.equal(get("Switches"), "Oil King (70)");
  assert.equal(get("Notizen"), 'Notiz; mit "Zitat"');
});

test("import maps columns, skips duplicates, reports bad rows", () => {
  const csv = "name,Hersteller,Preis (€),Kaufdatum,Status,Unbekannt\n" +
    "Neo65,X,1,,,\n" +           // exists already
    "Tofu60,KBDFans,\"1.234,50\",10.11.26,Bestellt,?\n" +
    "Zoom75,,abc,,,\n" +         // bad price
    ",,,,,\n" +                  // empty row is dropped
    "Mode,,,,sold,\n";
  const p = previewCsv(csv, "boards", manifest());
  assert.deepEqual(p.items.map((i) => i.name), ["Tofu60", "Mode"]);
  assert.equal(p.items[0].purchasePrice, 1234.5);
  assert.equal(new Date(p.items[0].purchaseDate).getFullYear(), 2026);
  assert.equal(p.items[0].status, "ordered");
  assert.equal(p.items[1].status, "sold");
  assert.deepEqual(p.duplicates.map((d) => d.row), [2]);
  assert.deepEqual(p.errors.map((e) => e.row), [4]);
  assert.deepEqual(p.ignored, ["Unbekannt"]);
});

test("export then import into empty collection gives the same fields", () => {
  const m = manifest();
  const csv = exportCsv(m, "keycapSets");
  const p = previewCsv(csv, "keycapSets", { ...m, keycapSets: [] });
  assert.deepEqual(p.items[0].kits, ["Base", "Novelties"]);
  assert.equal(p.items[0].mountedBoardId, undefined, "relations are export-only");
});

test("switch values are validated", () => {
  const p = previewCsv("Name;Pins;Bestand;LED-Diffusor\nA;5 pin;1.000;ja\nB;7;;\nC;;-1;\nD;;;vielleicht", "switchSets", manifest());
  assert.deepEqual(p.items.map((i) => [i.name, i.pins, i.quantity, i.ledDiffuser]), [["A", "5", 1000, true]]);
  assert.equal(p.errors.length, 3);
});

test("name matching ignores case and accents", () => {
  assert.equal(nameKey(" Löten "), nameKey("LOTEN"));
});
