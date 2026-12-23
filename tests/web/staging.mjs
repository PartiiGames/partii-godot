// The Partii calls against a real Partii API (use a STAGING game, never production), headless: the
// demo's ?auto=1 signs in as this browser's guest, saves a counter three times, loads it and saves again,
// submits a score of 42, reads the board and sends an analytics event. Every result must be ok, the board
// must list the score, and every analytics POST must be accepted. Then another device (the same player,
// from this script) writes the slot just before the game does: the game must get a conflict with that
// device's data, Partii must keep it, and the merged save must land. Needs your own game:
//   PARTII_GAME=<game id> PARTII_KEY=<its publishable key, pk_...> PARTII_API=https://api-staging.partii.games \
//     node tests/web/staging.mjs build/web
// Without them it says so and exits 0 (skipped). Hard cap 90 s; a watchdog when no PROBE line comes for 30 s.
import { chromium, devices, serve, run, watch } from "./lib.mjs";

const { PARTII_GAME: game, PARTII_KEY: key, PARTII_API: api } = process.env;
if (!game || !key || !api) { console.log("STAGING SKIPPED: set PARTII_GAME, PARTII_KEY and PARTII_API (a staging game)"); process.exit(0); }
if (!/staging/.test(api)) { console.log("STAGING REFUSED: PARTII_API should be a staging API"); process.exit(1); }
const r = run("STAGING", 90_000);
const web = await serve(process.argv[2] ?? "build/web");
const browser = await chromium.launch({ headless: true });
const ctx = await browser.newContext({ ...devices["Pixel 7"] });
const page = await ctx.newPage();
const w = watch(page, r);
const posts = [];
const refused = [];
let conflicts = 0;

// The other device: the same player's token (asking for this browser's guest again gives one) and plain calls.
const SLOT = `/v1/saves/${game}/main`;
const THEIRS = { count: 100, from: "the other device" };
async function otherDevice(method, path, body) {
  const device = await page.evaluate((g) => localStorage.getItem(`partii_godot:${g}:device`), game);
  const headers = { "content-type": "application/json", "x-partii-key": key };
  const guest = await (await fetch(`${api}/v1/players/guest`, { method: "POST", headers, body: JSON.stringify({ device_id: device }) })).json();
  return (await fetch(api + path, { method, headers: { ...headers, authorization: `Bearer ${guest.player_token}` }, body: body && JSON.stringify(body) })).json();
}
let puts = 0;
let kept = null;
await page.route((u) => u.pathname === SLOT, async (route) => {
  if (route.request().method() !== "PUT") return route.continue();
  puts++;
  if (puts === 5) await otherDevice("PUT", SLOT, { data: THEIRS, base_rev: 4 });
  // The game's merged save comes next: what the conflict left on Partii until then.
  if (puts === 6) kept = (await otherDevice("GET", SLOT)).save;
  await route.continue();
});
page.on("response", (res) => {
  const u = new URL(res.url());
  const m = res.request().method();
  if (m === "POST" && /\/(events|errors)$/.test(u.pathname)) posts.push(`${u.pathname.split("/").pop()} ${res.status()}`);
  // A new player has no save yet: Partii answers GET /v1/saves/<game>/<slot> with 404 (load_slot gives data null).
  // The browser logs that as "Failed to load resource"; any other refused request fails the test.
  // The one planned conflict is a 409.
  if (res.status() === 409 && m === "PUT" && u.pathname === SLOT) return void conflicts++;
  if (res.status() >= 400 && !(m === "GET" && res.status() === 404 && /\/v1\/saves\/[^/]+\/[^/]+$/.test(u.pathname))) refused.push(`${m} ${u.pathname} ${res.status()}`);
});
const q = new URLSearchParams({ probe: "1", auto: "1", game, key, api });
await page.goto(`${web.url}index.html?${q}`, { timeout: 60_000 });
const p = await w.until("every call ran", (p) => p.auto && p.auto.done, 45_000);
const a = p.auto;
r.log("player:", JSON.stringify(p.player));
r.log("results:", JSON.stringify({ saves: a.saves, load: a.load.data, save: a.save, conflict: a.conflict, kept, merged: a.merged, last: a.last, score: a.score.best?.all, board: (a.board.entries ?? []).map((e) => e.score) }));
if (!p.player?.id) r.fail("no player (sign-in failed)");
for (const k of ["save", "load", "score", "board"]) if (!a[k]?.ok) r.fail(`${k}: ${JSON.stringify(a[k])}`);
a.saves.forEach((s, i) => { if (!s.ok || s.rev !== i + 1) r.fail(`save ${i + 1}: ${JSON.stringify(s)}`); });
if (a.load.data?.count !== 3 || a.load.rev !== 3) r.fail(`load after 3 saves: ${JSON.stringify(a.load)}`);
if (a.save.rev !== 4) r.fail(`save after a load: ${JSON.stringify(a.save)}`);
// Neither side is lost: the game is told and gets the other device's data, Partii still holds it, then both are merged.
const same = (x) => x?.count === THEIRS.count && x?.from === THEIRS.from;
if (a.conflict.reason !== "conflict" || !same(a.conflict.theirs?.data) || a.conflict.theirs.rev !== 5) r.fail(`conflict: ${JSON.stringify(a.conflict)}`);
if (!same(kept?.data) || kept.rev !== 5) r.fail(`the other device's save didn't survive: ${JSON.stringify(kept)}`);
if (!a.merged?.ok || a.merged.rev !== 6 || a.last.data?.count !== 100) r.fail(`merged: ${JSON.stringify([a.merged, a.last])}`);
if (conflicts !== 1) r.fail(`${conflicts} conflicts, expected 1`);
if (!(a.board.entries ?? []).some((e) => e.score === 42) && a.board.me?.score !== 42) r.fail("the board doesn't list the score 42");
// Analytics go out every 15 s or when the page is hidden: hide it.
await page.evaluate(() => { Object.defineProperty(document, "visibilityState", { value: "hidden", configurable: true }); document.dispatchEvent(new Event("visibilitychange", { bubbles: true })); });
await new Promise((ok) => setTimeout(ok, 3000));
r.log("analytics posts:", posts.join(", "));
if (!posts.some((x) => x === "events 200")) r.fail("no analytics batch was accepted");
if (posts.some((x) => !x.endsWith(" 200"))) r.fail("a POST was refused: " + posts.join(", "));
if (refused.length) r.fail("refused requests: " + refused.join(", "));
const errors = w.errors.filter((e) => !/^Failed to load resource: the server responded with a status of (404|409)/.test(e));
if (errors.length) r.fail("console errors: " + errors.slice(0, 5).join(" | "));
await browser.close();
web.close();
r.pass();
