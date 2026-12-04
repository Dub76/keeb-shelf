import test from "node:test";
import assert from "node:assert/strict";
import { buckets, statistics } from "./stats.ts";

test("counts only owned and ordered boards, status shows all", () => {
  const s = statistics([
    { manufacturer: "Qwertykeys", purchasePrice: 0.1 },
    { manufacturer: "Qwertykeys", status: "ordered", purchasePrice: 0.2 },
    { manufacturer: "KBDFans", status: "sold", purchasePrice: 500 },
    { manufacturer: "", status: "wishlist" },
    { manufacturer: "" },
  ]);
  assert.equal(s.collectionBoardCount, 3);
  assert.equal(s.collectionValue, 0.3);
  assert.equal(s.unpricedBoardCount, 1);
  assert.equal(s.averagePrice, 0.15);
  assert.deepEqual(s.byStatus, [{ label: "Vorhanden", count: 2 }, { label: "Bestellt", count: 1 }, { label: "Verkauft", count: 1 }, { label: "Wunschliste", count: 1 }]);
  assert.deepEqual(s.byManufacturer, [{ label: "Qwertykeys", count: 2 }, { label: "Ohne Angabe", count: 1 }]);
});

test("folds everything past seven groups into Weitere", () => {
  const b = buckets(["a", "a", "b", "c", "d", "e", "f", "g", "h", "i"]);
  assert.equal(b.length, 8);
  assert.deepEqual(b[0], { label: "a", count: 2 });
  assert.deepEqual(b[7], { label: "Weitere", count: 2 });
});

test("no prices, no average", () => {
  assert.equal(statistics([{}]).averagePrice, undefined);
});
