import test from "node:test";
import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { EN } from "./en.ts";
import { KINDS, KIND_ORDER } from "./fields.ts";
import { money, setLanguage, shortDate, t, translateError } from "./i18n.ts";
import { buildReport } from "./report.ts";
import { FILTERS, sorts } from "./query.ts";
import { statistics } from "./stats.ts";
import { parseDate } from "./relations.ts";

test("every UI text has an English entry with the same placeholders", () => {
  const dir = new URL(".", import.meta.url);
  const keys = new Set<string>();
  for (const f of readdirSync(dir)) {
    if (!f.endsWith(".ts") || f.endsWith(".test.ts")) continue;
    for (const m of readFileSync(new URL(f, dir), "utf8").matchAll(/\bt\("((?:[^"\\]|\\.)*)"/g)) keys.add(JSON.parse(`"${m[1]}"`));
  }
  for (const k of KIND_ORDER) {
    const d = KINDS[k];
    keys.add(d.label).add(d.singular);
    for (const f of d.fields) {
      keys.add(f.label);
      if (f.type === "select") for (const [, l] of f.options) keys.add(l);
    }
  }
  for (const k of KIND_ORDER) {
    for (const f of FILTERS[k]) keys.add(f.label).add(f.all);
    for (const [, l] of sorts(k)) keys.add(l);
  }
  const empty = { boards: [], keycapSets: [], artisanSets: [], switchSets: [], pcbs: [], photos: [] };
  for (const s of buildReport(empty).sections) for (const c of s.columns) keys.add(c.title);
  const missing = [...keys].filter((k) => !(k in EN));
  assert.deepEqual(missing, []);
  const holes = (s: string) => [...s.matchAll(/\{\d+\}/g)].map((m) => m[0]).sort().join();
  for (const [de, en] of Object.entries(EN)) assert.equal(holes(en), holes(de), de);
});

test("switching language changes texts, numbers and dates", () => {
  try {
    setLanguage("en");
    assert.equal(t("{0} Einträge ändern", 3), "Change 3 entries");
    assert.equal(money(349.99), "€349.99");
    assert.equal(shortDate(new Date(2026, 11, 4, 12).getTime()), "04/12/2026");
    assert.equal(statistics([{ status: "sold" }]).byStatus[0].label, "Sold");
    assert.equal(buildReport({ boards: [], keycapSets: [], artisanSets: [], switchSets: [], pcbs: [], photos: [] }).sections[1].title, "Keycap sets");
    setLanguage("fr");
    assert.equal(t("Speichern"), "Speichern", "unknown language falls back to German");
  } finally {
    setLanguage("de");
  }
  assert.equal(money(349.99), "349,99 €");
  assert.equal(parseDate("04/12/2026"), parseDate("04.12.2026"));
});

test("German messages from the Rust side have English entries and are translated", () => {
  // JSON values written into the manifest ("key": "…") stay German like in the Mac app.
  const messages = new Set<string>();
  for (const f of ["store.rs", "main.rs"]) {
    const code = readFileSync(new URL(`../src-tauri/src/${f}`, import.meta.url), "utf8").split("#[cfg(test)]")[0];
    for (const m of code.matchAll(/(?<!": )"((?:[A-ZÄÖÜ„]|manifest\.json )[^"\n]*[.}])"/g)) {
      let i = 0;
      messages.add(m[1].replace(/\{\w+\}/g, () => `{${i++}}`));
    }
  }
  assert.ok(messages.size >= 30, `only ${messages.size} messages found`);
  assert.deepEqual([...messages].filter((k) => !(k in EN)), []);
  try {
    setLanguage("en");
    assert.equal(translateError("Ungültige ID „x1“ in „boards“."), "Invalid ID “x1” in “boards”.");
    assert.equal(translateError("manifest.json ist ungültig: expected value at line 1"), "manifest.json is invalid: expected value at line 1");
    assert.equal(translateError("Bestand ist beschädigt: Unbekanntes Backup-Format."), "The collection is damaged: Unknown backup format.");
    assert.equal(translateError("Zugriff verweigert (os error 13)"), "Zugriff verweigert (os error 13)");
    setLanguage("de");
    assert.equal(translateError("Zu viele Fotos."), "Zu viele Fotos.");
  } finally {
    setLanguage("de");
  }
});
