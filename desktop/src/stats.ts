// Key figures of the keyboard collection, same rules as InventoryStatistics in the macOS app:
// value and breakdowns cover owned and ordered boards; sold and wishlist show only in the status breakdown.

import { t } from "./i18n.ts";

type Item = Record<string, any>;
export interface Bucket { label: string; count: number }

const STATUS: [string, string][] = [["owned", "Vorhanden"], ["ordered", "Bestellt"], ["sold", "Verkauft"], ["wishlist", "Wunschliste"]];
const MAX_BUCKETS = 8;

export function buckets(values: string[]): Bucket[] {
  const counts = new Map<string, number>();
  for (const v of values) {
    const label = v ? v : t("Ohne Angabe");
    counts.set(label, (counts.get(label) ?? 0) + 1);
  }
  const sorted = [...counts].map(([label, count]) => ({ label, count }))
    .sort((a, b) => b.count - a.count || (a.label < b.label ? -1 : a.label > b.label ? 1 : 0));
  if (sorted.length <= MAX_BUCKETS) return sorted;
  const rest = sorted.slice(MAX_BUCKETS - 1).reduce((sum, b) => sum + b.count, 0);
  return [...sorted.slice(0, MAX_BUCKETS - 1), { label: t("Weitere"), count: rest }];
}

export function statistics(boards: Item[]) {
  const status = (b: Item) => b.status ?? "owned";
  const byStatus = STATUS.map(([s, label]) => ({ label: t(label), count: boards.filter((b) => status(b) === s).length })).filter((b) => b.count > 0);
  const collection = boards.filter((b) => ["owned", "ordered"].includes(status(b)));
  const prices = collection.map((b) => b.purchasePrice).filter((p): p is number => typeof p === "number");
  // Sum in cents so 0.1 + 0.2 style float errors cannot show up.
  const value = prices.reduce((sum, p) => sum + Math.round(p * 100), 0) / 100;
  return {
    collectionBoardCount: collection.length,
    collectionValue: value,
    unpricedBoardCount: collection.length - prices.length,
    averagePrice: prices.length ? value / prices.length : undefined,
    byStatus,
    byManufacturer: buckets(collection.map((b) => b.manufacturer)),
    byFormat: buckets(collection.map((b) => b.format)),
    byColor: buckets(collection.map((b) => b.color)),
    byWeightMaterial: buckets(collection.map((b) => b.weightMaterial)),
  };
}
