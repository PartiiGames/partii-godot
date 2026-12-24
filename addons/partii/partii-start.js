// Partii: what the page around a Godot web game can't see for itself. plugin.gd puts this script in the head of the
// exported index.html (the rest of Partii loads after the engine has started, too late for this). It says two things to
// the page the game is framed in, each once, and only that:
//   {t: "partii:ready"}                          the engine's first frame is on screen
//   {partii: "jam", op: "start_failed", ...}     the engine broke before it (a WebAssembly error, or Godot's page gave up)
// Partii may then load the game once more by itself, or say it couldn't start, with a Try again. After the first frame it
// has let go of everything and does nothing. Outside a frame it does nothing at all.
(function () {
  if (window.parent === window || window.__partii_start) return;
  var over = false, broken = null, timer = 0, look = null;
  var log = console.error;
  function say(m) { try { window.parent.postMessage(m, "*"); } catch (e) { /* nobody listens */ } }
  function end() {
    over = true;
    clearTimeout(timer);
    clearInterval(look);
    if (console.error === heard) console.error = log;
    removeEventListener("error", onError);
    removeEventListener("unhandledrejection", onError);
  }
  function first() { if (!over) { end(); say({ t: "partii:ready" }); } }
  function trap(e) { return typeof WebAssembly === "object" && e instanceof WebAssembly.RuntimeError; }
  function clean(e) { return String((e && e.message) || e).replace(/\b[a-z]+:\/\/\S+/gi, "").replace(/\s+/g, " ").trim().slice(0, 120); }
  function ios() {
    var u = navigator.userAgent, m = /iPhone|iPad|iPod/.test(u) && (/Version\/(\d+)/.exec(u) || / OS (\d+)_/.exec(u));
    return m ? Number(m[1]) : undefined;
  }
  function failed() {
    if (over) return;
    end();
    say({ partii: "jam", op: "start_failed", threw: true, reason: "engine", message: clean(broken), ios: ios() });
  }
  // Godot's own page (or one made from it) shows its loading screen in #status and takes it away at the first frame; when
  // the start fails it writes why in #status-notice.
  function shown(id) { var n = document.getElementById(id); return !!n && n.getClientRects().length > 0 && getComputedStyle(n).visibility !== "hidden"; }
  var had = false;
  function check() {
    if (over) return;
    if (shown("status")) had = true;
    else if (had && document.querySelector("canvas")) return first();
    if (broken && shown("status-notice")) failed();
  }
  // An engine error alone isn't the end: some starts get over one. It's failed when Godot's page gave up, or 5 s on without a frame.
  function hear(e) {
    if (over || broken) return;
    broken = e;
    setTimeout(check, 50);
    timer = setTimeout(failed, 5000);
  }
  function heard() {
    for (var i = 0; i < arguments.length; i++) if (trap(arguments[i])) hear(arguments[i]);
    return log.apply(console, arguments);
  }
  function onError(e) { var x = e.error || e.reason; if (trap(x)) hear(x); }
  console.error = heard;
  addEventListener("error", onError);
  addEventListener("unhandledrejection", onError);
  look = setInterval(check, 100);
  // The autoload (partii.gd) says the first frame too, for a page of the game's own with no #status.
  window.__partii_start = { first: first };
  say({ partii: "jam", op: "start_watched" });
})();
