class_name Breakdown
extends RefCounted
## A number that explains itself (golden UX rule): "AC 17 = 10 base + 3 Dex + 2 shield + 2 Defense style".
##
## Rules code (Phase 4) returns these instead of bare ints, and the UI shows them in hover tooltips.

var label: String
var parts: Array[Dictionary] = []  # {"label": String, "value": int}


func _init(what: String = "") -> void:
	label = what


## Adds a part and returns self, so parts can be chained: Breakdown.new("AC").add("base", 10).add("Dex", 3).
func add(part_label: String, amount: int) -> Breakdown:
	parts.append({"label": part_label, "value": amount})
	return self


func total() -> int:
	var t := 0
	for p: Dictionary in parts:
		t += int(p["value"])
	return t


## "AC 17 = 10 base + 3 Dex - 1 armour"
func explain() -> String:
	var text := ("%s %d" % [label, total()]).strip_edges()
	if parts.is_empty():
		return text
	var bits: Array[String] = []
	for i in range(parts.size()):
		var v := int(parts[i]["value"])
		var name: String = parts[i]["label"]
		if i == 0:
			bits.append("%d %s" % [v, name])
		else:
			bits.append(("+ %d %s" if v >= 0 else "- %d %s") % [absi(v), name])
	return "%s = %s" % [text, " ".join(bits)]


func to_dict() -> Dictionary:
	return {"label": label, "parts": parts.duplicate(true)}


static func from_dict(d: Dictionary) -> Breakdown:
	var b := Breakdown.new(String(d.get("label", "")))
	for p: Variant in d.get("parts", []):
		if p is Dictionary:
			var pd: Dictionary = p
			b.add(String(pd.get("label", "")), int(pd.get("value", 0)))
	return b
