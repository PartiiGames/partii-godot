// The start script the plugin puts in the exported page (addons/partii/partii-start.js, plugin.gd): in the head, once, with
// the preset's own Head Include kept; and what it tells the page around the game: watched, then ready at the first frame;
// or that the engine broke before it, once; never both, nothing after the first frame, nothing outside a frame.
//   godot --headless --path . --export-release Web build/web/index.html
//   node tests/web/start.mjs build/web        (PLAYWRIGHT_DIR, and WEBKIT=1 for WebKit as well)
import { readFile } from "node:fs/promises";
import { createRequire } from "node:module";
import { join, resolve } from "node:path";
import { chromium, serve } from "./lib.mjs";

const dir = process.argv[2] ?? "build/web";
let failed = 0;
const ok = (c, what) => (c ? console.log(`ok   ${what}`) : (failed++, console.log(`FAIL ${what}`)));
setTimeout(() => (console.log("FAIL the run took over 240 s"), process.exit(1)), 240_000).unref();
const html = await readFile(join(dir, "index.html"), "utf8");
const js = await readFile(new URL("../../addons/partii/partii-start.js", import.meta.url), "utf8");
const at = html.indexOf("window.__partii_start");
ok(html.split(js).length === 2, "the exported page has the script once, as it is in the addon");
ok(at > html.search(/<head/i) && at < html.search(/<\/head>/i) && at < html.search(/<script[^>]*src=/i), "in its head, before the engine's");
if (process.env.HEAD_INCLUDE) ok(html.includes(process.env.HEAD_INCLUDE), "the preset's own Head Include is still there");

const { webkit } = createRequire(process.env.PLAYWRIGHT_DIR ? join(process.env.PLAYWRIGHT_DIR, "x.js") : import.meta.url)("playwright");
const s = await serve(resolve(dir));
const PAGE = `<!doctype html><body><script>window.heard=[];addEventListener("message",(e)=>heard.push(e.data))</script>`;
const own = (d) => d && (d.op === "start_watched" || d.op === "start_failed" || d.t === "partii:ready");
// Godot's page without Godot: its #status, its notice, and the error it logs when the start fails.
const fake = (body) => `<!doctype html><head><script>${js}</script></head><body><canvas id=canvas></canvas><div id=status>loading<div id=status-notice style="display:none"></div></div><script>
const trap = () => { try { new WebAssembly.Instance(new WebAssembly.Module(new Uint8Array([0,97,115,109,1,0,0,0,1,4,1,96,0,0,3,2,1,0,7,5,1,1,102,0,0,10,5,1,3,0,0,11]))).exports.f(); } catch (e) { return e; } };
const notice = (t) => { const n = document.getElementById("status-notice"); n.textContent = t; n.style.display = "block"; };
${body}</script>`;
const CASES = {
  "the engine breaks and Godot's page gives up": { body: `setTimeout(() => { const e = trap(); console.error(e); notice(e.message); }, 300);`, want: ["start_watched", "start_failed"] },
  "the engine breaks and nothing more comes": { body: `setTimeout(() => console.error(trap()), 300);`, want: ["start_watched", "start_failed"] },
  "an engine error it gets over": { body: `setTimeout(() => console.error(trap()), 300); setTimeout(() => document.getElementById("status").remove(), 1500);`, want: ["start_watched", "partii:ready"] },
  "an engine error after the first frame": { body: `setTimeout(() => document.getElementById("status").remove(), 500); setTimeout(() => { const e = trap(); console.error(e); }, 1500);`, want: ["start_watched", "partii:ready"] },
  "ordinary errors on the console": { body: `setTimeout(() => { console.error(new Error("an ad didn't load")); console.error("SCRIPT ERROR"); }, 300); setTimeout(() => document.getElementById("status").remove(), 7000);`, want: ["start_watched", "partii:ready"] },
  "a missing feature: Godot's page says so itself": { body: `setTimeout(() => notice("WebGL2 is missing"), 300);`, want: ["start_watched"] },
};
for (const [name, type] of [["chromium", chromium], ...(process.env.WEBKIT ? [["webkit", webkit]] : [])]) {
  const b = await type.launch(name === "chromium" ? { args: ["--use-gl=swiftshader", "--enable-unsafe-swiftshader"] } : {});
  const framed = async (src, ms, stop) => {
    const p = await b.newPage();
    await p.route("**/around.html", (r) => r.fulfill({ contentType: "text/html", body: PAGE }));
    await p.route("**/fake.html", (r) => r.fulfill({ contentType: "text/html", body: src.fake ?? "" }));
    await p.goto(`${s.url}around.html`);
    await p.evaluate((u) => { const f = document.createElement("iframe"); f.width = 800; f.height = 500; f.src = u; document.body.append(f); }, src.fake ? "/fake.html" : "/index.html");
    if (stop) await p.waitForFunction(stop, null, { timeout: ms }).catch(() => {});
    else await p.waitForTimeout(ms);
    if (stop) await p.waitForTimeout(3000);
    const heard = (await p.evaluate(() => window.heard)).filter(own);
    await p.close();
    return heard;
  };
  const names = (h) => h.map((d) => d.op ?? d.t);
  const real = names(await framed({}, 60_000, () => window.heard.some((d) => d?.t === "partii:ready")));
  ok(real.join() === "start_watched,partii:ready", `${name}: the exported game: watched, then its first frame (${real})`);
  await Promise.all(Object.entries(CASES).map(async ([what, c]) => {
    const h = await framed({ fake: fake(c.body) }, 9000);
    ok(names(h).join() === c.want.join(), `${name}: ${what} (${names(h)})`);
    const f = h.find((d) => d.op === "start_failed");
    if (f) ok(f.threw === true && f.reason === "engine" && f.message && f.message.length <= 120, `${name}: ${what}: ${JSON.stringify(f)}`);
  }));
  const alone = await b.newPage();
  await alone.goto(`${s.url}index.html`);
  ok(await alone.evaluate(() => !window.__partii_start), `${name}: nothing outside a frame`);
  await b.close();
}
console.log(failed ? `\nstart: ${failed} failed` : "\nstart: all ok");
process.exit(failed ? 1 : 0);
