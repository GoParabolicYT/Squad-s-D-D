class_name TrackMath
extends RefCounted
## Reading Tracks: tiers and labels, the vague bar players may see, presets, rankings for the influence
## dashboard and "what changed since last session". Pure functions over track Dictionaries (TrackModule).

const PRESETS_FILE := "res://core/tracks/data/track_presets.json"
const DISPLAYS: Array[String] = ["exact", "label", "bar", "hidden"]
const VAGUE_STEPS := 4  # a vague bar shows quarters, so players see the trend without the number

static var _presets: Dictionary = {}
static var _display_names: Dictionary = {}


static func presets() -> Dictionary:
	if _presets.is_empty():
		var r := JsonUtil.read_file(PRESETS_FILE)
		if r.ok and r.value is Dictionary:
			var d: Dictionary = r.value
			if d.get("presets") is Dictionary:
				_presets = d["presets"]
			if d.get("displays") is Dictionary:
				_display_names = d["displays"]
		if _presets.is_empty():
			_presets = {"custom": {"name": "Track", "kind": "custom", "min": 0, "max": 10, "value": 0, "display": "hidden"}}
	return _presets


static func preset(kind: String) -> Dictionary:
	var p: Variant = presets().get(kind, presets().get("custom", {}))
	return (p as Dictionary).duplicate(true) if p is Dictionary else {}


static func display_name(display: String) -> String:
	presets()
	return String(_display_names.get(display, display.capitalize()))


## The lowest and highest value: named states run 0..states-1.
static func range_of(track: Dictionary) -> Vector2i:
	var states: Array = track.get("states", [])
	if not states.is_empty():
		return Vector2i(0, states.size() - 1)
	return Vector2i(int(track.get("min", 0)), int(track.get("max", 10)))


static func clamp_value(track: Dictionary, v: int) -> int:
	var r := range_of(track)
	return clampi(v, r.x, r.y)


## The tier index (0 = the top tier) and label for a value; {"index": -1, "label": ""} without tiers.
static func tier(track: Dictionary, v: int) -> Dictionary:
	var tiers: Array = sorted_tiers(track.get("tiers", []))
	for i in tiers.size():
		var t: Dictionary = tiers[i]
		if v >= int(t.get("at", 0)):
			return {"index": i, "label": String(t.get("label", ""))}
	return {"index": -1, "label": ""}


static func sorted_tiers(raw: Variant) -> Array:
	var out: Array = []
	if raw is Array:
		for t: Variant in raw:
			if t is Dictionary:
				out.append({"at": int((t as Dictionary).get("at", 0)), "label": String((t as Dictionary).get("label", "")).left(40)})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["at"]) > int(b["at"]))
	return out


## The words for a value: its named state, else its tier, else the number.
static func label(track: Dictionary, v: Variant = null) -> String:
	var value := int(track.get("value", 0)) if v == null else int(v)
	var states: Array = track.get("states", [])
	if not states.is_empty():
		return String(states[clampi(value, 0, states.size() - 1)])
	var t := tier(track, value)
	return String(t["label"]) if not String(t["label"]).is_empty() else str(value)


## 0..1 across the track's range.
static func fraction(track: Dictionary, v: Variant = null) -> float:
	var value := int(track.get("value", 0)) if v == null else int(v)
	var r := range_of(track)
	if r.y <= r.x:
		return 0.0
	return clampf(float(value - r.x) / float(r.y - r.x), 0.0, 1.0)


static func vague(track: Dictionary) -> float:
	return roundf(fraction(track) * VAGUE_STEPS) / float(VAGUE_STEPS)


static func is_full(track: Dictionary) -> bool:
	return int(track.get("value", 0)) >= range_of(track).y


## Does `alert` hold for value v? (Alerts fire when this goes from false to true.)
static func alert_holds(track: Dictionary, alert: Dictionary, v: int, before: int) -> bool:
	var r := range_of(track)
	match String(alert.get("op", "")):
		"full":
			return v >= r.y
		"empty":
			return v <= r.x
		"at_least":
			return v >= int(alert.get("value", r.y))
		"at_most":
			return v <= int(alert.get("value", r.x))
		"tier":
			return label(track, v) != label(track, before)
	return false


static func alert_message(track: Dictionary, alert: Dictionary, v: int) -> String:
	var msg := String(alert.get("message", "{name} changed to {label}."))
	return msg.replace("{name}", String(track.get("name", "A track"))).replace("{label}", label(track, v)).replace("{value}", str(v))


## Tracks of a kind, best first, grouped: {"<region>": {"<type>": [track, ...]}}. Regions and types missing
## from a track's group are "" (shown as "Elsewhere" / "Other").
static func grouped(tracks: Dictionary, kind: String = "influence") -> Dictionary:
	var out := {}
	for id: Variant in tracks:
		var t: Dictionary = tracks[id]
		if not kind.is_empty() and String(t.get("kind", "")) != kind:
			continue
		var g: Dictionary = t.get("group", {})
		var region: Dictionary = out.get_or_add(String(g.get("region", "")), {})
		var list: Array = region.get_or_add(String(g.get("type", "")), [])
		list.append(t)
	for region: Variant in out:
		for type: Variant in out[region]:
			(out[region][type] as Array).sort_custom(by_value)
	return out


static func ranked(tracks: Dictionary, kind: String = "") -> Array:
	var list: Array = []
	for id: Variant in tracks:
		var t: Dictionary = tracks[id]
		if kind.is_empty() or String(t.get("kind", "")) == kind:
			list.append(t)
	list.sort_custom(by_value)
	return list


static func by_value(a: Dictionary, b: Dictionary) -> bool:
	var fa := fraction(a)
	var fb := fraction(b)
	if not is_equal_approx(fa, fb):
		return fa > fb
	return String(a.get("name", "")).naturalnocasecmp_to(String(b.get("name", ""))) < 0


## What changed after event #`since_seq` (e.g. the end of the last session): one line per track with its
## value then and now, newest change last. [{"id", "name", "from", "to", "by", "changes", "whys"}]
static func changes_since(tracks: Dictionary, since_seq: int) -> Array:
	var out: Array = []
	for id: Variant in tracks:
		var t: Dictionary = tracks[id]
		var first: Dictionary = {}
		var last: Dictionary = {}
		var count := 0
		var whys: Array = []
		for h: Variant in t.get("history", []):
			var entry: Dictionary = h
			if int(entry.get("seq", 0)) <= since_seq:
				continue
			if first.is_empty():
				first = entry
			last = entry
			count += 1
			var why := String(entry.get("why", ""))
			if not why.is_empty() and not whys.has(why):
				whys.append(why)
		if count == 0:
			continue
		var from := int(first.get("from", 0))
		var to := int(last.get("to", 0))
		out.append({"id": id, "name": t.get("name", ""), "kind": t.get("kind", ""), "from": from, "to": to, "by": to - from,
			"changes": count, "whys": whys, "seq": int(last.get("seq", 0)), "from_label": label(t, from), "to_label": label(t, to)})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["seq"]) < int(b["seq"]))
	return out
