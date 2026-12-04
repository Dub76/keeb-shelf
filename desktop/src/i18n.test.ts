import test from "node:test";
import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { EN } from "./en.ts";
import { KINDS, KIND_ORDER } from "./fields.ts";
import { money, setLanguage, shortDate, t } from "./i18n.ts";
import { buildReport } from "./report.ts";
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
