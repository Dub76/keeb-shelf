// Field definitions per inventory kind. Keys match the schema-6 backup manifest.

export type Kind = "boards" | "keycapSets" | "artisanSets" | "switchSets" | "pcbs";

export type Field =
  | { key: string; label: string; type: "text" | "textarea" | "url"; required?: boolean; list?: string }
  | { key: string; label: string; type: "int" | "price" | "date" }
  | { key: string; label: string; type: "select"; options: [value: string, label: string][]; omit?: string }
  | { key: string; label: string; type: "lines" | "bool" | "boardRef" | "keycapRef" | "installations" }
  | { key: string; label: string; type: "checks"; options: string[] };

export interface KindDef {
  label: string;
  singular: string;
  ownerType: string;
  columns: string[];
  fields: Field[];
}

const boardStatus: [string, string][] = [
  ["owned", "Vorhanden"],
  ["ordered", "Bestellt"],
  ["sold", "Verkauft"],
  ["wishlist", "Wunschliste"],
];

const source: Field[] = [
  { key: "sourceShop", label: "Shop", type: "text" },
  { key: "sourceUrl", label: "Quelladresse (HTTPS)", type: "url" },
];

export const KINDS: Record<Kind, KindDef> = {
  boards: {
    label: "Keyboards",
    singular: "Keyboard",
    ownerType: "board",
    columns: ["name", "manufacturer", "format", "color", "status", "purchasePrice"],
    fields: [
      { key: "name", label: "Name", type: "text", required: true },
      { key: "manufacturer", label: "Hersteller", type: "text" },
      { key: "format", label: "Format", type: "text" },
      { key: "layout", label: "Layout", type: "text" },
      { key: "color", label: "Farbe", type: "text" },
      // The macOS export leaves "status" out for owned boards.
      { key: "status", label: "Status", type: "select", options: boardStatus, omit: "owned" },
      { key: "purchasePrice", label: "Preis (EUR)", type: "price" },
      { key: "purchaseDate", label: "Kaufdatum", type: "date" },
      { key: "purchaseShop", label: "Shop", type: "text" },
      { key: "mounting", label: "Mounting", type: "text" },
      { key: "caseMaterial", label: "Case-Material", type: "text" },
      { key: "weightMaterial", label: "Gewicht-Material", type: "text" },
      { key: "weightGrams", label: "Gewicht (g)", type: "int" },
      { key: "typingAngle", label: "Tippwinkel", type: "text" },
      { key: "plate", label: "Plate (verbaut)", type: "text" },
      { key: "sparePlates", label: "Zusätzliche Plates", type: "text" },
      { key: "pcb", label: "PCB", type: "text" },
      { key: "stabs", label: "Stabilisatoren", type: "text" },
      { key: "stabMount", label: "Stab-Montage", type: "text", list: "boardStabMounts" },
      { key: "keycapSetId", label: "Keycap-Set", type: "keycapRef" },
      { key: "remark", label: "Bemerkung", type: "textarea" },
    ],
  },
  keycapSets: {
    label: "Keycap-Sets",
    singular: "Keycap-Set",
    ownerType: "keycapSet",
    columns: ["name", "manufacturer", "profile", "material", "status"],
    fields: [
      { key: "name", label: "Name", type: "text", required: true },
      { key: "manufacturer", label: "Hersteller", type: "text" },
      { key: "profile", label: "Profil", type: "text" },
      { key: "material", label: "Material", type: "text" },
      { key: "status", label: "Status", type: "text", list: "keycapStatuses" },
      { key: "kits", label: "Kits (eine Zeile je Kit)", type: "lines" },
      ...source,
      { key: "notes", label: "Notizen", type: "textarea" },
    ],
  },
  artisanSets: {
    label: "Artisans",
    singular: "Artisan",
    ownerType: "artisanSet",
    columns: ["name", "manufacturer", "profile", "material", "status"],
    fields: [
      { key: "name", label: "Name", type: "text", required: true },
      { key: "manufacturer", label: "Hersteller", type: "text" },
      { key: "profile", label: "Profil", type: "text" },
      { key: "material", label: "Material", type: "text" },
      { key: "status", label: "Status", type: "text", list: "artisanStatuses" },
      { key: "tags", label: "Tags (eine Zeile je Tag)", type: "lines" },
      ...source,
      { key: "mountedBoardId", label: "Montiert auf", type: "boardRef" },
      { key: "notes", label: "Notizen", type: "textarea" },
    ],
  },
  switchSets: {
    label: "Switches",
    singular: "Switch",
    ownerType: "switchSet",
    columns: ["name", "switchType", "operatingForce", "pins", "quantity"],
    fields: [
      { key: "name", label: "Name", type: "text", required: true },
      { key: "switchType", label: "Typ", type: "text" },
      { key: "topHousingMaterial", label: "Top Housing", type: "text" },
      { key: "bottomHousingMaterial", label: "Bottom Housing", type: "text" },
      { key: "stemMaterial", label: "Stem", type: "text" },
      { key: "springLength", label: "Federlänge", type: "text" },
      { key: "springType", label: "Federtyp", type: "text" },
      { key: "preTravel", label: "Pre-Travel", type: "text" },
      { key: "totalTravel", label: "Total Travel", type: "text" },
      { key: "operatingForce", label: "Operating Force", type: "text" },
      { key: "bottomOutForce", label: "Bottom-out Force", type: "text" },
      { key: "pins", label: "Pins", type: "select", options: [["3", "3 PIN"], ["5", "5 PIN"], ["HE", "HE"]] },
      { key: "ledDiffuser", label: "LED-Diffusor", type: "bool" },
      { key: "factoryLubed", label: "Factory Lubed", type: "bool" },
      { key: "quantity", label: "Gesamtbestand", type: "int" },
      { key: "installations", label: "Verbaut in", type: "installations" },
      { key: "notes", label: "Notizen", type: "textarea" },
    ],
  },
  pcbs: {
    label: "PCBs",
    singular: "PCB",
    ownerType: "pcb",
    columns: ["name", "manufacturer", "format", "switchType", "status"],
    fields: [
      { key: "name", label: "Name", type: "text", required: true },
      { key: "manufacturer", label: "Hersteller", type: "text" },
      { key: "format", label: "Format", type: "text" },
      { key: "switchType", label: "Typ", type: "select", options: [["", "–"], ["MX", "MX"], ["EC", "EC"]] },
      { key: "mounting", label: "Montage", type: "select", options: [["", "–"], ["Hotswap", "Hotswap"], ["Löten", "Löten"]] },
      { key: "firmware", label: "Firmware", type: "text" },
      { key: "connection", label: "Verbindung", type: "text" },
      { key: "status", label: "Status", type: "select", options: boardStatus },
      {
        key: "features",
        label: "Ausstattung",
        type: "checks",
        options: [
          "ANSI", "ISO", "Split Left Shift", "Split Right Shift", "Split Backspace", "Regular Backspace",
          "Stepped Capslock", "6,25U Spacebar", "7U Spacebar", "Per-Key RGB", "Underglow",
        ],
      },
      ...source,
      { key: "mountedBoardId", label: "Montiert auf", type: "boardRef" },
      { key: "notes", label: "Notizen", type: "textarea" },
    ],
  },
};

export const KIND_ORDER: Kind[] = ["boards", "keycapSets", "artisanSets", "switchSets", "pcbs"];

// Defaults the macOS reader would otherwise fill in; keeps new items close to its export.
export function newItem(kind: Kind): Record<string, unknown> {
  const now = Date.now();
  const base: Record<string, unknown> = { id: crypto.randomUUID(), name: "", photoIds: [], createdAt: now, updatedAt: now };
  for (const f of KINDS[kind].fields) {
    if (f.key in base) continue;
    if (f.type === "text" || f.type === "textarea" || f.type === "url") base[f.key] = "";
    if (f.type === "lines" || f.type === "checks" || f.type === "installations") base[f.key] = [];
    if (f.type === "bool") base[f.key] = false;
  }
  if (kind === "switchSets") Object.assign(base, { pins: "3", quantity: 0 });
  if (kind === "pcbs") base.status = "owned";
  if (kind === "keycapSets" || kind === "artisanSets") Object.assign(base, { status: "owned", coverUrl: "", externalImageUrls: [], trelloCardId: "", trelloListName: "" });
  if (kind === "boards") Object.assign(base, { keycaps: "", switches: "", switchSetIds: [], switchSetQuantities: {} });
  return base;
}

// Keys a copy must not take over, like InventoryDraft.duplicated() in the macOS app: relations that exist
// only once (keycap set on a board, mounted on, switch installations), legacy names and import metadata.
const NOT_COPIED = [
  "keycapSetId", "mountedBoardId", "keycaps", "switches", "switchSetIds", "switchSetQuantities", "installations",
  "importedBoardText", "importedBoardAllocations", "importSource", "importRow", "importKey", "importWarnings",
  "trelloCardId", "trelloListName",
];

const blank = (v: unknown) => (Array.isArray(v) ? [] : typeof v === "number" ? 0 : typeof v === "object" && v ? {} : typeof v === "boolean" ? false : "");

// A new, unsaved copy with name "<name> (Kopie)". Photos are copied by the caller when the copy is saved.
export function duplicateItem(item: Record<string, any>, copyName: string, now = Date.now()): Record<string, any> {
  const copy = structuredClone(item);
  Object.assign(copy, { id: crypto.randomUUID(), name: copyName, createdAt: now, updatedAt: now, photoIds: [] });
  delete copy.mainPhotoId;
  for (const key of NOT_COPIED) {
    if (key === "keycapSetId" || key === "mountedBoardId") delete copy[key];
    else if (key in copy) copy[key] = blank(copy[key]);
  }
  return copy;
}
