extends Node
## A game written for the plugin before 0.5.0: it calls update_room, set_listing and update_me without
## `await` and never looks at what they answer (they had no answer then). Everything must still arrive.
##   native: PARTII_NO_KEYCHAIN=1 godot --headless --path . res://tests/compat/old_game.tscn
##   web:    export with this as the main scene, then GUESTS=0 node tests/web/rooms.mjs build/web
## Against staging. "PROBE {json}" lines; exit 0 = pass (native). Cap 60 s.

const GAME := "smashii"
const KEY := "pk_smashii_web_j0GFKzE395-H9XhsNeaR8t"
const API := "https://api-staging.partii.games"

var checks := {}
var _over := false

func _ready() -> void:
	get_tree().create_timer(60.0, true).timeout.connect(func(): _done("cap"))
	if OS.has_feature("web"):
		JavaScriptBridge.eval("window.__partii_old = {synced: false}; window.__partiiTestReport = () => window.__partii_old;", true)
	checks["backend"] = Partii.backend()
	await Partii.configure(GAME, KEY, API)
	await Partii.sign_in()
	if not await _host("first"):
		return
	# Two at once: the last one stays (Partii's edge makes a session's changes in order; before that, half the time the first did).
	Partii.set_listing({"name": "old game"})
	checks["listed"] = await _until(func(): return str(_meta().get("listing", {}).get("name", "")) == "old game")
	Partii.update_room({"meta": {"round": 1}})
	Partii.update_room({"meta": {"round": 2}})
	rename("Ada")
	checks["round"] = await _until(func(): return int(_meta().get("round", 0)) == 2)
	checks["renamed"] = await _until(func(): return Partii.room().get("members", [{}])[0].get("name", "") == "Ada")
	# One Partii refuses: the game never hears of it, and goes on.
	Partii.set_listing({"name": ""})
	Partii.update_room({"meta": {"round": 3}})
	checks["after_refusal"] = await _until(func(): return int(_meta().get("round", 0)) == 3)
	# Left with an update still under way, and straight into the next room.
	Partii.update_room({"meta": {"round": 4}})
	Partii.leave_room()
	if not await _host("second"):
		return
	Partii.update_room({"meta": {"round": 9}})
	checks["next_room"] = await _until(func(): return int(_meta().get("round", 0)) == 9)
	# And closed with one under way.
	Partii.update_me("Bo")
	_done("" if checks.values().all(func(v): return v is String or v) else "a check failed")

func rename(to: String) -> void:
	Partii.update_me(to)

func _meta() -> Dictionary:
	var m = Partii.room().get("meta")
	return m if m is Dictionary else {}

func _host(which: String) -> bool:
	var r: Dictionary = await Partii.create_room({"max": 2, "name": "host"})
	checks[which] = r.get("ok", false)
	if not checks[which]:
		_done("%s room: %s %s" % [which, r.get("reason", ""), r.get("message", "")])
	return checks[which]

func _until(good: Callable) -> bool:
	var end := Time.get_ticks_msec() + 10000
	while Time.get_ticks_msec() < end:
		if good.call():
			return true
		await get_tree().process_frame
	return false

func _done(why: String) -> void:
	if _over:
		return
	_over = true
	print("PROBE ", JSON.stringify({"ev": "result", "pass": why == "", "why": why, "checks": checks}))
	if OS.has_feature("web"):
		var rep := {"synced": why == "", "code": Partii.room().get("code", ""), "error": why}
		JavaScriptBridge.eval("window.__partii_old = %s;" % JSON.stringify(rep), true)
		return
	get_tree().quit(0 if why == "" else 1)
