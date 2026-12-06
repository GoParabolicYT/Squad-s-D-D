class_name KeyCombo
extends RefCounted
## Keyboard shortcuts as readable text ("Ctrl+Z", "Shift+F3") so the settings file stays hand-editable.

const MODIFIERS := ["ctrl", "shift", "alt", "meta"]


## Result.value = an InputEventKey for "Ctrl+Shift+Z", "F11", "Space"...
static func parse(text: String) -> Result:
	var parts := text.strip_edges().split("+", false)
	if parts.is_empty():
		return Result.fail(&"bad_key", "Pick a key for this shortcut.")
	var ev := InputEventKey.new()
	for i in parts.size() - 1:
		match parts[i].strip_edges().to_lower():
			"ctrl", "control":
				ev.ctrl_pressed = true
			"shift":
				ev.shift_pressed = true
			"alt":
				ev.alt_pressed = true
			"meta", "cmd", "win", "command":
				ev.meta_pressed = true
			_:
				return Result.fail(&"bad_key", "\"%s\" isn't a key Lantern knows." % parts[i].strip_edges())
	var key_name := parts[parts.size() - 1].strip_edges()
	var code := OS.find_keycode_from_string(key_name)
	if code == KEY_NONE or key_name.to_lower() in MODIFIERS:
		return Result.fail(&"bad_key", "\"%s\" isn't a key Lantern knows." % key_name)
	ev.keycode = code
	return Result.success(ev)


## "Ctrl+Z": the same spelling everywhere (settings file, Settings screen, tooltips).
static func describe(ev: InputEventKey) -> String:
	return ev.as_text_keycode()
