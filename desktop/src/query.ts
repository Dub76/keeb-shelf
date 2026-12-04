// Filters and sort order of the list, like InventoryFilters / InventorySort / InventoryQuery in the macOS app.

import type { Kind } from "./fields.ts";
import { KINDS } from "./fields.ts";

type Item = Record<string, any>;

export interface FilterDef { key: string; label: string; all: string }
export type Sort = "name" | "manufacturer" | "primary" | "updated" | "quantity";
// A click on a column header overrides the sort picker until the kind changes.
export interface ColumnSort { key: string; desc: boolean }
export interface Query { search: string; filters: Record<string, string>; sort: Sort; column: ColumnSort | null }

const manufacturer = { key: "manufacturer", label: "Hersteller", all: "Alle Hersteller" };
const status = { key: "status", label: "Status", all: "Alle Status" };
const format = { key: "format", label: "Format", all: "Alle Formate" };
const profile = { key: "profile", label: "Profil", all: "Alle Profile" };
const switchType = { key: "switchType", label: "Typ", all: "Alle Typen" };

export const FILTERS: Record<Kind, FilterDef[]> = {
  boards: [manufacturer, format, { key: "color", label: "Farbe", all: "Alle Farben" },
    { key: "weightMaterial", label: "Gewicht-Material", all: "Alle Materialien" }, status],
  keycapSets: [manufacturer, profile, status],
  artisanSets: [manufacturer, profile, status],
  switchSets: [switchType, { key: "operatingForce", label: "Operating Force", all: "Alle Kräfte" }, { key: "pins", label: "Pins", all: "Alle Pins" }],
  pcbs: [manufacturer, format, switchType, status],
};

const PRIMARY: Record<Kind, { key: string; label: string }> = {
  boards: { key: "format", label: "Format" },
  keycapSets: { key: "profile", label: "Profil" },
  artisanSets: { key: "profile", label: "Profil" },
  switchSets: { key: "switchType", label: "Typ" },
  pcbs: { key: "format", label: "Format" },
};

export function sorts(kind: Kind): [Sort, string][] {
  const primary: [Sort, string] = ["primary", PRIMARY[kind].label];
  return kind === "switchSets"
    ? [["name", "Name"], primary, ["quantity", "Menge absteigend"], ["updated", "Zuletzt geändert"]]
    : [["name", "Name"], ["manufacturer", "Hersteller"], primary, ["updated", "Zuletzt geändert"]];
}

export function emptyQuery(): Query {
  return { search: "", filters: {}, sort: "name", column: null };
}

// Stored value with the select field's default filled in (a board without status is "owned").
export function value(kind: Kind, key: string, item: Item): string {
  const field = KINDS[kind].fields.find((f) => f.key === key);
  const v = item[key] ?? (field && "omit" in field ? field.omit : undefined);
  return v === undefined || v === null ? "" : String(v);
}

// Case, accent and width insensitive like String.folding in the macOS app.
export function normalized(s: string): string {
  return s.normalize("NFKD").replace(/\p{M}/gu, "").toLowerCase();
}

const collator = new Intl.Collator(undefined, { numeric: true, sensitivity: "base" });

export function filterValues(kind: Kind, key: string, list: Item[]): string[] {
  return [...new Set(list.map((i) => value(kind, key, i)).filter(Boolean))].sort(collator.compare);
}

export function activeFilters(q: Query): boolean {
  return q.search.trim() !== "" || Object.values(q.filters).some(Boolean);
}

function compareText(a: string, b: string): number {
  // Empty values go last so filled-in entries come first.
  if (!a !== !b) return a ? -1 : 1;
  return collator.compare(a, b);
}

function columnValue(kind: Kind, key: string, item: Item): number | string {
  if (key === "purchasePrice" || key === "quantity") return typeof item[key] === "number" ? item[key] : -Infinity;
  return value(kind, key, item);
}

export function query(kind: Kind, list: Item[], q: Query, label: (key: string, v: string) => string = (_, v) => v): Item[] {
  const needle = normalized(q.search.trim());
  const filters = FILTERS[kind].filter((f) => q.filters[f.key]);
  const byName = (a: Item, b: Item) => compareText(String(a.name ?? ""), String(b.name ?? "")) || String(a.id).localeCompare(String(b.id));
  const compare = (a: Item, b: Item): number => {
    if (q.column) {
      const { key, desc } = q.column;
      const [x, y] = [columnValue(kind, key, a), columnValue(kind, key, b)];
      const r = typeof x === "number" && typeof y === "number" ? x - y : compareText(label(key, String(x)), label(key, String(y)));
      return (desc ? -r : r) || byName(a, b);
    }
    switch (q.sort) {
      case "manufacturer": return compareText(value(kind, "manufacturer", a), value(kind, "manufacturer", b)) || byName(a, b);
      case "primary": { const k = PRIMARY[kind].key; return compareText(value(kind, k, a), value(kind, k, b)) || byName(a, b); }
      case "updated": return (Number(b.updatedAt) || 0) - (Number(a.updatedAt) || 0) || byName(a, b);
      case "quantity": return (Number(b.quantity) || 0) - (Number(a.quantity) || 0) || byName(a, b);
      default: return byName(a, b);
    }
  };
  return list
    .filter((i) => !needle || Object.values(i).some((v) => typeof v === "string" && normalized(v).includes(needle)))
    .filter((i) => filters.every((f) => normalized(value(kind, f.key, i)) === normalized(q.filters[f.key])))
    .sort(compare);
}
