import test from "node:test";
import assert from "node:assert/strict";
import { emptyQuery, filterValues, query, sorts } from "./query.ts";

const boards = [
  { id: "1", name: "Zeta", manufacturer: "Keychron", format: "75%", status: "sold", purchasePrice: 99, updatedAt: 3 },
  { id: "2", name: "alpha", manufacturer: "Mode", format: "65%", purchasePrice: 450, updatedAt: 1 },
  { id: "3", name: "Bêta", manufacturer: "keychron", format: "TKL", status: "wishlist", updatedAt: 2 },
  { id: "4", name: "Gamma", manufacturer: "", format: "65%", status: "ordered", purchasePrice: 10, updatedAt: 2 },
];
const names = (l: { name: string }[]) => l.map((i) => i.name);

test("filters like the macOS app: exact match ignoring case and accents, default status counts", () => {
  assert.deepEqual(names(query("boards", boards, { ...emptyQuery(), filters: { manufacturer: "KEYCHRON" } })), ["Bêta", "Zeta"]);
  assert.deepEqual(names(query("boards", boards, { ...emptyQuery(), filters: { status: "owned" } })), ["alpha"]);
  assert.deepEqual(names(query("boards", boards, { ...emptyQuery(), search: "beta" })), ["Bêta"]);
  assert.deepEqual(names(query("boards", boards, { ...emptyQuery(), filters: { format: "65%", status: "" } })), ["alpha", "Gamma"]);
  assert.deepEqual(filterValues("boards", "status", boards), ["ordered", "owned", "sold", "wishlist"]);
  assert.deepEqual(filterValues("boards", "manufacturer", boards), ["Keychron", "keychron", "Mode"]);
});

test("sort picker orders with name as tie-breaker", () => {
  const q = emptyQuery();
  assert.deepEqual(names(query("boards", boards, q)), ["alpha", "Bêta", "Gamma", "Zeta"]);
  assert.deepEqual(names(query("boards", boards, { ...q, sort: "manufacturer" })), ["Bêta", "Zeta", "alpha", "Gamma"]);
  assert.deepEqual(names(query("boards", boards, { ...q, sort: "updated" })), ["Zeta", "Bêta", "Gamma", "alpha"]);
  assert.deepEqual(names(query("boards", boards, { ...q, sort: "primary" })), ["alpha", "Gamma", "Zeta", "Bêta"]);
  const sw = [{ id: "a", name: "A", quantity: 10 }, { id: "b", name: "B", quantity: 90 }, { id: "c", name: "C" }];
  assert.deepEqual(names(query("switchSets", sw, { ...q, sort: "quantity" })), ["B", "A", "C"]);
  assert.deepEqual(sorts("switchSets").map(([s]) => s), ["name", "primary", "quantity", "updated"]);
});

test("column header sort: numbers numerically, labels as shown, both directions", () => {
  const price = (desc: boolean) => names(query("boards", boards, { ...emptyQuery(), column: { key: "purchasePrice", desc } }));
  assert.deepEqual(price(false), ["Bêta", "Gamma", "Zeta", "alpha"]);
  assert.deepEqual(price(true), ["alpha", "Zeta", "Gamma", "Bêta"]);
  const label = (_: string, v: string) => ({ owned: "Vorhanden", ordered: "Bestellt", sold: "Verkauft", wishlist: "Wunschliste" })[v] ?? v;
  assert.deepEqual(names(query("boards", boards, { ...emptyQuery(), column: { key: "status", desc: false } }, label)), ["Gamma", "Zeta", "alpha", "Bêta"]);
});
