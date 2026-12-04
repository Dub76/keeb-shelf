import test from "node:test";
import assert from "node:assert/strict";
import { checkDue, checkForUpdate, CHECK_INTERVAL_MS, newestUpdate, parseVersion } from "./update.ts";

const rel = (tag: string, extra: object = {}) => ({ tag_name: tag, html_url: `https://github.com/Dub76/keyboard-manager-new/releases/tag/${tag}`, draft: false, prerelease: false, ...extra });

test("parses versions with and without prefix", () => {
  assert.deepEqual(parseVersion("0.1.0"), [0, 1, 0]);
  assert.deepEqual(parseVersion("desktop-v1.10.2", "desktop-v"), [1, 10, 2]);
  assert.equal(parseVersion("v1.7.0", "desktop-v"), null);
  assert.equal(parseVersion("desktop-v1.2", "desktop-v"), null);
});

test("picks the highest newer desktop release and ignores macOS, drafts and prereleases", () => {
  const releases = [
    rel("v1.7.0"),
    rel("desktop-v0.3.0", { prerelease: true }),
    rel("desktop-v0.4.0", { draft: true }),
    rel("desktop-v0.2.0"),
    rel("desktop-v0.10.0"),
    { ...rel("desktop-v9.0.0"), html_url: "https://evil.example/releases/x" },
  ];
  assert.deepEqual(newestUpdate(releases, "0.1.0"), { version: "0.10.0", url: releases[4].html_url });
  assert.equal(newestUpdate(releases, "0.10.0"), null);
  assert.equal(newestUpdate([], "0.1.0"), null);
  assert.throws(() => newestUpdate({ message: "rate limited" }, "0.1.0"), /keine gültige Antwort/);
  assert.throws(() => newestUpdate([], "dev"), /App-Version/);
});

test("checkForUpdate asks the releases list", async () => {
  let asked = "";
  const update = await checkForUpdate("0.1.0", async (url) => { asked = url; return [rel("desktop-v0.2.0")]; });
  assert.match(asked, /api\.github\.com\/repos\/Dub76\/keyboard-manager-new\/releases/);
  assert.equal(update?.version, "0.2.0");
});

test("automatic check at most once a day", () => {
  const now = 1_000_000_000_000;
  assert.ok(checkDue(null, now));
  assert.ok(!checkDue(now - 1000, now));
  assert.ok(checkDue(now - CHECK_INTERVAL_MS, now));
  assert.ok(checkDue(now + 60_000, now), "clock moved back");
});
