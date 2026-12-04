import test from "node:test";
import assert from "node:assert/strict";
import { applyBulk, BULK_FIELDS } from "./bulk.ts";
import { KINDS, KIND_ORDER } from "./fields.ts";

const manifest = () => ({
  boards: [
    { id: "a", name: "A", manufacturer: "Old", status: "sold", color: "Red", updatedAt: 1, extra: { keep: true } },
    { id: "b", name: "B", manufacturer: "Old", color: "Blue", updatedAt: 1 },
    { id: "c", name: "C", manufacturer: "Old", updatedAt: 1 },
  ],
  keycapSets: [], artisanSets: [], switchSets: [], pcbs: [{ id: "p", name: "P", status: "owned", updatedAt: 1 }], photos: [],
});

test("every bulk field exists in the form definitions", () => {
  for (const kind of KIND_ORDER) for (const key of BULK_FIELDS[kind]) assert.ok(KINDS[kind].fields.some((f) => f.key === key), `${kind}.${key}`);
});

test("changes only ticked fields on selected entries", () => {
  const m = manifest();
  const next = applyBulk(m, "boards", ["a", "b"], { manufacturer: "  Qwertykeys ", color: "" }, 99);
  assert.deepEqual(next.boards.map((b: any) => [b.manufacturer, b.color, b.updatedAt]), [["Qwertykeys", "", 99], ["Qwertykeys", "", 99], ["Old", undefined, 1]]);
  assert.deepEqual(next.boards[0].extra, { keep: true });
  assert.equal(next.boards[0].status, "sold");
  assert.equal(m.boards[0].manufacturer, "Old", "input untouched");
});

test("board status owned is omitted, pcb status stored", () => {
  const next = applyBulk(manifest(), "boards", ["a", "b"], { status: "owned" });
  assert.ok(!("status" in next.boards[0]));
  assert.equal(applyBulk(manifest(), "pcbs", ["p"], { status: "owned" }).pcbs[0].status, "owned");
  assert.equal(applyBulk(manifest(), "boards", ["b"], { status: "wishlist" }).boards[1].status, "wishlist");
});

test("rejects missing entries, foreign fields and bad status", () => {
  assert.throws(() => applyBulk(manifest(), "boards", ["a", "x"], { color: "x" }), /existiert nicht/);
  assert.throws(() => applyBulk(manifest(), "boards", ["a"], { name: "x" }), /nicht gemeinsam/);
  assert.throws(() => applyBulk(manifest(), "boards", ["a"], { status: "lost" }), /Ungültiger Wert/);
});
