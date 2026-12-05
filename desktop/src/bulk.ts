// Bulk edit: set chosen text fields on several entries at once, same fields as BulkEditField in the macOS app.
// Only ticked fields change; a ticked empty field clears the value on every entry.

import { KINDS, type Kind } from "./fields.ts";
import type { Manifest } from "./relations.ts";
import { t } from "./i18n.ts";

type Item = Record<string, any>;

export const BULK_FIELDS: Record<Kind, string[]> = {
  boards: ["manufacturer", "status", "format", "color", "weightMaterial", "layout", "mounting", "caseMaterial",
    "typingAngle", "plate", "sparePlates", "pcb", "stabs", "stabMount", "purchaseShop"],
  keycapSets: ["manufacturer", "profile", "material", "status", "sourceShop"],
  artisanSets: ["manufacturer", "profile", "material", "status", "sourceShop"],
  switchSets: ["switchType", "topHousingMaterial", "bottomHousingMaterial", "stemMaterial", "springType"],
  pcbs: ["manufacturer", "status", "format", "sourceShop"],
};

export function applyBulk(m: Manifest, kind: Kind, ids: string[], changes: Record<string, string>, now = Date.now()): Manifest {
  const next: Manifest = structuredClone(m);
  const wanted = new Set(ids);
  const list = ((next[kind] as Item[] | undefined) ?? []).filter((i) => wanted.has(i.id));
  if (list.length !== wanted.size) throw new Error(t("Ein ausgewählter Eintrag existiert nicht mehr."));
  for (const [key, raw] of Object.entries(changes)) {
    if (!BULK_FIELDS[kind].includes(key)) throw new Error(t("Feld „{0}“ kann nicht gemeinsam bearbeitet werden.", key));
    const field = KINDS[kind].fields.find((f) => f.key === key)!;
    const value = raw.trim();
    if (field.type === "select" && !field.options.some(([o]) => o === value)) throw new Error(t("Ungültiger Wert für {0}: {1}", t(field.label), value));
    for (const item of list) {
      // Owned boards leave "status" out, like the macOS export.
      if (field.type === "select" && field.omit === value) delete item[key];
      else item[key] = value;
    }
  }
  for (const item of list) item.updatedAt = now;
  return next;
}
