@tool
extends EditorPlugin
## Enabling the plugin adds the Partii autoload (res://addons/partii/partii.gd); disabling removes it.
## Web exports don't use the native GDExtension (no web library; the web build uses partii-sdk.js).
## Godot lists every .gdextension that the preset's filters let through in the export's
## extension_list.cfg, and export plugins can't change that, so the web preset needs
## `addons/partii/partii.gdextension, addons/partii/bin/*` in its exclude filter. This warns when it's missing.

var _export: EditorExportPlugin

func _enter_tree() -> void:
	_export = _WebNativeCheck.new()
	add_export_plugin(_export)

func _exit_tree() -> void:
	remove_export_plugin(_export)
	_export = null

func _enable_plugin() -> void:
	add_autoload_singleton("Partii", "res://addons/partii/partii.gd")

func _disable_plugin() -> void:
	remove_autoload_singleton("Partii")

class _WebNativeCheck extends EditorExportPlugin:
	const EXT := "res://addons/partii/partii.gdextension"
	const START := "res://addons/partii/partii-start.js"
	const FILTER := "addons/partii/partii.gdextension, addons/partii/bin/*"
	var _web := false
	var _html := ""

	func _get_name() -> String:
		return "PartiiWebNativeCheck"

	func _export_begin(features: PackedStringArray, _is_debug: bool, _path: String, _flags: int) -> void:
		_web = "web" in features
		_html = _path if _web and _path.get_extension().to_lower() == "html" else ""
		if not _web or not FileAccess.file_exists(EXT):
			return
		var preset = get_export_preset() if has_method("get_export_preset") else null
		var ex := ""
		if preset and preset.has_method("get_exclude_filter"):
			ex = preset.get_exclude_filter()
		if not ex.contains("partii.gdextension"):
			push_warning("Partii: add \"%s\" to this web preset's \"Filters to exclude files/folders\", or the browser console shows GDExtension load errors at start (the web build doesn't use the native library)." % FILTER)

	func _export_file(path: String, _type: String, _features: PackedStringArray) -> void:
		# The native binaries are no use on the web: keep them out even when the filter is missing.
		if _web and path.begins_with("res://addons/partii/bin/"):
			skip()

	# Partii's small start script (partii-start.js) into the exported page's head, before anything of the game's: it tells
	# the page around the game that the engine drew its first frame, or broke before it. The preset's own Head Include and
	# a custom HTML shell stay as they are.
	func _export_end() -> void:
		var html := _html
		_html = ""
		if html.is_empty():
			return
		if not FileAccess.file_exists(html):
			return
		var page := FileAccess.get_file_as_string(html)
		var js := FileAccess.get_file_as_string(START)
		if page.is_empty() or js.is_empty() or page.contains("__partii_start"):
			return
		var head := RegEx.create_from_string("(?i)<head(\\s[^>]*)?>").search(page)
		if head == null:
			push_warning("Partii: the exported page has no <head>, so its start isn't watched (partii-start.js).")
			return
		var out := FileAccess.open(html, FileAccess.WRITE)
		if out == null:
			push_warning("Partii: couldn't write %s, so its start isn't watched (partii-start.js)." % html)
			return
		out.store_string(page.insert(head.get_end(), "\n<script>\n" + js + "</script>"))
		out.close()
