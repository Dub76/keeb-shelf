// UI language like AppLanguage in the macOS app: German source texts, English from en.ts.
// The choice lives in the collection (meta.language), so it travels with backups between both apps.

import { EN } from "./en.ts";

export type Language = "de" | "en";
let current: Language = "de";

export function setLanguage(value: unknown) {
  current = value === "en" ? "en" : "de";
  if (typeof document !== "undefined") document.documentElement.lang = current;
}

export function language(): Language {
  return current;
}

export function locale(): string {
  return current === "en" ? "en-GB" : "de-DE";
}

// t("{0} Einträge", 3): placeholders {0}, {1} … are filled after translating.
export function t(de: string, ...args: (string | number)[]): string {
  const text = current === "en" ? EN[de] ?? de : de;
  return text.replace(/\{(\d+)\}/g, (_, i) => String(args[Number(i)] ?? ""));
}

export function money(value: number): string {
  return new Intl.NumberFormat(locale(), { style: "currency", currency: "EUR" }).format(value);
}

export function shortDate(ms: number): string {
  return new Date(ms).toLocaleDateString(locale(), { day: "2-digit", month: "2-digit", year: "numeric" });
}

export function dateTime(ms: number): string {
  return new Date(ms).toLocaleString(locale(), { day: "2-digit", month: "2-digit", year: "numeric", hour: "2-digit", minute: "2-digit" });
}
