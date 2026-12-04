// Keeps both sides of every relation consistent before saving, the way the
// macOS reader expects them. Canonical sides:
//   board.keycapSetId          -> keycapSet.mountedBoardId (legacy text board.keycaps stays as is)
//   switchSet.installations    -> switchSet.mountedBoardId/mountedQuantity,
//                                 board.switchSetIds/switchSetId/switchSetQuantities

type Item = Record<string, any>;
export type Manifest = Record<string, any> & {
  boards: Item[];
  keycapSets: Item[];
  artisanSets: Item[];
  switchSets: Item[];
  pcbs?: Item[];
  photos: Item[];
};

function setOrDelete(obj: Item, key: string, value: unknown) {
  if (value === undefined || value === null) delete obj[key];
  else obj[key] = value;
}

export function normalize(m: Manifest): Manifest {
  const boardIds = new Set(m.boards.map((b) => b.id));
  const keycaps = new Map(m.keycapSets.map((k) => [k.id, k]));

  for (const b of m.boards) {
    if (b.keycapSetId && !keycaps.has(b.keycapSetId)) delete b.keycapSetId;
  }
  for (const k of m.keycapSets) {
    const board = m.boards.find((b) => b.keycapSetId === k.id);
    setOrDelete(k, "mountedBoardId", board?.id);
  }

  for (const list of [m.artisanSets, m.pcbs ?? []]) {
    for (const item of list) if (item.mountedBoardId && !boardIds.has(item.mountedBoardId)) delete item.mountedBoardId;
  }

  const perBoard = new Map<string, [string, number][]>();
  for (const s of m.switchSets) {
    const merged = new Map<string, number>();
    for (const inst of s.installations ?? []) {
      if (!boardIds.has(inst.boardId)) continue;
      merged.set(inst.boardId, (merged.get(inst.boardId) ?? 0) + Math.max(0, Math.trunc(Number(inst.quantity) || 0)));
    }
    s.installations = [...merged].sort(([a], [b]) => a.localeCompare(b)).map(([boardId, quantity]) => ({ boardId, quantity }));
    setOrDelete(s, "mountedBoardId", s.installations[0]?.boardId);
    setOrDelete(s, "mountedQuantity", s.installations[0]?.quantity);
    for (const inst of s.installations) {
      if (!perBoard.has(inst.boardId)) perBoard.set(inst.boardId, []);
      perBoard.get(inst.boardId)!.push([s.id, inst.quantity]);
    }
  }
  for (const b of m.boards) {
    const list = (perBoard.get(b.id) ?? []).sort(([a], [c]) => a.localeCompare(c));
    b.switchSetIds = list.map(([id]) => id);
    b.switchSetQuantities = Object.fromEntries(list);
    setOrDelete(b, "switchSetId", b.switchSetIds[0]);
  }

  // Photos: drop records whose owner is gone, and rebuild each owner's photo list.
  const owners = new Map<string, Item>();
  const typeOf: Record<string, Item[]> = {
    board: m.boards, keycapSet: m.keycapSets, artisanSet: m.artisanSets, switchSet: m.switchSets, pcb: m.pcbs ?? [],
  };
  for (const [type, items] of Object.entries(typeOf)) for (const it of items) owners.set(`${type}:${it.id}`, it);
  m.photos = m.photos.filter((p) => owners.has(`${p.ownerType ?? "board"}:${p.ownerId ?? p.boardId}`));
  const photoIdsByOwner = new Map<string, string[]>();
  for (const p of m.photos) {
    const key = `${p.ownerType ?? "board"}:${p.ownerId ?? p.boardId}`;
    if (!photoIdsByOwner.has(key)) photoIdsByOwner.set(key, []);
    photoIdsByOwner.get(key)!.push(p.id);
  }
  for (const [key, owner] of owners) {
    const ids = photoIdsByOwner.get(key) ?? [];
    // Keep the owner's existing order, append new ones.
    const ordered = (owner.photoIds ?? []).filter((id: string) => ids.includes(id));
    owner.photoIds = [...ordered, ...ids.filter((id) => !ordered.includes(id))];
    if (!owner.photoIds.includes(owner.mainPhotoId)) setOrDelete(owner, "mainPhotoId", owner.photoIds[0]);
  }
  if (m.pcbs && m.pcbs.length === 0) delete m.pcbs; // macOS writes no key without PCBs
  return m;
}

export function availableSwitches(s: Item): number {
  const mounted = (s.installations ?? []).reduce((sum: number, i: Item) => sum + (i.quantity ?? 0), 0);
  return Math.max(0, (s.quantity ?? 0) - mounted);
}

// Accepts "349,99", "349.99", "1.234,50", "1,234.50", "349 €". Same rules as the macOS app.
export function parsePrice(text: string): number | undefined {
  let digits = text.replace(/[\s€]/g, "");
  if (!digits) return undefined;
  const seps = digits.replace(/[^.,]/g, "");
  let decimal: string | undefined;
  if (seps) {
    const last = seps[seps.length - 1];
    if (new Set(seps).size > 1) decimal = last;
    else if (seps.length === 1 && digits.split(last).pop()!.length !== 3) decimal = last;
  }
  if (decimal) {
    const parts = digits.split(decimal);
    digits = parts.slice(0, -1).join("").replace(/[.,]/g, "") + "." + parts[parts.length - 1];
  } else {
    digits = digits.replace(/[.,]/g, "");
  }
  if (!/^\d*\.?\d*$/.test(digits) || !/\d/.test(digits)) return undefined;
  return Number(digits);
}

// "29.11.2026" -> local noon of that day in ms (noon keeps the day stable across time zones).
export function parseDate(text: string): number | undefined {
  const m = /^(\d{1,2})[./](\d{1,2})[./](\d{4})$/.exec(text.trim());
  if (!m) return undefined;
  const [day, month, year] = [Number(m[1]), Number(m[2]), Number(m[3])];
  const date = new Date(year, month - 1, day, 12);
  if (date.getFullYear() !== year || date.getMonth() !== month - 1 || date.getDate() !== day) return undefined;
  return date.getTime();
}
