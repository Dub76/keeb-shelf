import test from "node:test";
import assert from "node:assert/strict";
import { normalize, parseDate, parsePrice, availableSwitches, type Manifest } from "./relations.ts";

function manifest(): Manifest {
  return {
    schemaVersion: 6,
    boards: [{ id: "b1", name: "B1", keycapSetId: "k1", photoIds: [] }, { id: "b2", name: "B2", photoIds: [] }],
    keycapSets: [{ id: "k1", name: "GMK Olivia", photoIds: [] }],
    artisanSets: [{ id: "a1", mountedBoardId: "gone", photoIds: [] }],
    switchSets: [{ id: "s1", quantity: 90, installations: [{ boardId: "b2", quantity: 70 }, { boardId: "b1", quantity: 10 }, { boardId: "gone", quantity: 5 }], photoIds: [] }],
    pcbs: [],
    photos: [{ id: "p1", ownerType: "board", ownerId: "b1" }, { id: "p2", ownerType: "board", ownerId: "deleted" }],
  };
}

test("mirrors keycap and switch relations", () => {
  const m = normalize(manifest());
  assert.equal(m.keycapSets[0].mountedBoardId, "b1");
  assert.deepEqual(m.switchSets[0].installations, [{ boardId: "b1", quantity: 10 }, { boardId: "b2", quantity: 70 }]);
  assert.equal(m.switchSets[0].mountedBoardId, "b1");
  assert.deepEqual(m.boards[1].switchSetQuantities, { s1: 70 });
  assert.equal(m.boards[1].switchSetId, "s1");
  assert.equal(availableSwitches(m.switchSets[0]), 10);
});

test("drops dangling references and orphan photos", () => {
  const m = normalize(manifest());
  assert.equal(m.artisanSets[0].mountedBoardId, undefined);
  assert.deepEqual(m.photos.map((p) => p.id), ["p1"]);
  assert.deepEqual(m.boards[0].photoIds, ["p1"]);
  assert.equal(m.boards[0].mainPhotoId, "p1");
  assert.equal("pcbs" in m, false);
});

test("parses prices like the macOS app", () => {
  assert.equal(parsePrice("349,99"), 349.99);
  assert.equal(parsePrice("1.234,50"), 1234.5);
  assert.equal(parsePrice("1,234.50"), 1234.5);
  assert.equal(parsePrice("1.234"), 1234);
  assert.equal(parsePrice("349 €"), 349);
  assert.equal(parsePrice("abc"), undefined);
  assert.equal(parsePrice("-5"), undefined);
});

test("parses German dates", () => {
  assert.equal(new Date(parseDate("29.11.2026")!).getDate(), 29);
  assert.equal(parseDate("31.02.2026"), undefined);
  assert.equal(parseDate("2026-11-29"), undefined);
});
