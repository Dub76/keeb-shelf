import test from "node:test";
import assert from "node:assert/strict";
import { duplicateItem } from "./fields.ts";

test("a copy keeps the data but not ids, photos, relations or import metadata (like macOS)", () => {
  const board = {
    id: "b1", name: "Neo65", manufacturer: "Qwertykeys", color: "Black", status: "ordered", purchasePrice: 199.5,
    createdAt: 1, updatedAt: 2, photoIds: ["p1"], mainPhotoId: "p1", keycapSetId: "k1", keycaps: "GMK Olivia",
    switches: "Oil King", switchSetIds: ["s1"], switchSetQuantities: { s1: 70 }, layout: ["ISO"],
  };
  const copy = duplicateItem(board, "Neo65 (Kopie)", 99);
  assert.notEqual(copy.id, "b1");
  assert.deepEqual({ ...copy, id: "x" }, {
    id: "x", name: "Neo65 (Kopie)", manufacturer: "Qwertykeys", color: "Black", status: "ordered", purchasePrice: 199.5,
    createdAt: 99, updatedAt: 99, photoIds: [], keycaps: "", switches: "", switchSetIds: [], switchSetQuantities: {}, layout: ["ISO"],
  });
  copy.layout.push("ANSI");
  assert.deepEqual(board.layout, ["ISO"], "deep copy");

  const sw = duplicateItem({ id: "s1", name: "Oil King", quantity: 90, installations: [{ boardId: "b1", quantity: 70 }], importSource: "v1", importRow: 4 }, "c");
  assert.deepEqual([sw.quantity, sw.installations, sw.importSource, sw.importRow], [90, [], "", 0]);
  const kc = duplicateItem({ id: "k1", name: "GMK", mountedBoardId: "b1", trelloCardId: "t", kits: ["Base"] }, "c");
  assert.deepEqual([kc.mountedBoardId, kc.trelloCardId, kc.kits], [undefined, "", ["Base"]]);
});
