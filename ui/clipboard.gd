class_name Clipboard
extends RefCounted
## The system clipboard, where there is one. Headless runs (tests) and unusual platforms have none: reading
## gives "" and copying reports false instead of logging an engine error.


static func available() -> bool:
	return DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD)


static func read() -> String:
	return DisplayServer.clipboard_get() if available() else ""


## Copies `text`. False when there's no clipboard (the caller can say so).
static func copy(text: String) -> bool:
	if not available():
		return false
	DisplayServer.clipboard_set(text)
	return true
