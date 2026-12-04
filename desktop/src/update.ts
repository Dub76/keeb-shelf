// Update check against GitHub releases, like AppUpdateService in the macOS app.
// Desktop releases use tags "desktop-vX.Y.Z" and are never marked "latest", so the macOS
// app (which reads /releases/latest and its own "vX.Y.Z" tags) is not affected.

import { t } from "./i18n.ts";

export const REPOSITORY = "Dub76/keyboard-manager-new";
export const TAG_PREFIX = "desktop-v";
export const CHECK_INTERVAL_MS = 24 * 60 * 60 * 1000;

type Version = [number, number, number];
export interface Update { version: string; url: string }

export function parseVersion(text: string, prefix = ""): Version | null {
  const v = text.trim().toLowerCase();
  if (!v.startsWith(prefix)) return null;
  const m = /^(\d+)\.(\d+)\.(\d+)$/.exec(v.slice(prefix.length));
  return m ? [Number(m[1]), Number(m[2]), Number(m[3])] : null;
}

function newer(a: Version, b: Version): boolean {
  for (let i = 0; i < 3; i++) if (a[i] !== b[i]) return a[i] > b[i];
  return false;
}

// Highest published desktop release above the installed version, or null.
export function newestUpdate(releases: unknown, current: string): Update | null {
  const installed = parseVersion(current);
  if (!installed) throw new Error(t("Die installierte App-Version konnte nicht gelesen werden."));
  if (!Array.isArray(releases)) throw new Error(t("Der Update-Server hat keine gültige Antwort geliefert."));
  let best: { v: Version; update: Update } | null = null;
  for (const r of releases) {
    if (!r || r.draft || r.prerelease || typeof r.tag_name !== "string") continue;
    const v = parseVersion(r.tag_name, TAG_PREFIX);
    const url = typeof r.html_url === "string" && r.html_url.startsWith(`https://github.com/${REPOSITORY}/releases/`) ? r.html_url : null;
    if (!v || !url || !newer(v, installed) || (best && !newer(v, best.v))) continue;
    best = { v, update: { version: v.join("."), url } };
  }
  return best?.update ?? null;
}

export async function checkForUpdate(current: string, fetchJson = defaultFetch): Promise<Update | null> {
  return newestUpdate(await fetchJson(`https://api.github.com/repos/${REPOSITORY}/releases?per_page=30`), current);
}

async function defaultFetch(url: string): Promise<unknown> {
  const response = await fetch(url, { headers: { Accept: "application/vnd.github+json" }, signal: AbortSignal.timeout(15_000) });
  if (response.status === 404) return [];
  if (!response.ok) throw new Error(t("Der Update-Server hat keine gültige Antwort geliefert."));
  return response.json();
}

// Automatic check at most once a day; a failed check is not counted, so the next start tries again.
export function checkDue(lastCheck: number | null, now = Date.now()): boolean {
  return lastCheck === null || now - lastCheck < 0 || now - lastCheck >= CHECK_INTERVAL_MS;
}
