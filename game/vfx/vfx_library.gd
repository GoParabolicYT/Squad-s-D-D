class_name VfxLibrary
extends RefCounted
## The VFX library as data (game/vfx/data/vfx_library.json, Phase 10). Pure: no nodes. VfxPlayer asks it for
## a recipe per (kind x damage type) and builds the effect from that.
##
## A recipe = the kind's own layers (its shape and timing) + the damage type's motifs for the roles that kind
## accepts ("impact", "area", "ground", "linger", "ambient", "travel") + an optional entry override for that
## exact kind x type (e.g. Fireball, Lightning Bolt). A homebrew spell picks a kind and a colour: pass
## params.colour_override and the palette is rebuilt around it.
##
##   var lib := VfxLibrary.new()
##   lib.load_file()
##   var r := lib.resolve("sphere_burst", "fire", {"radius_ft": 20})
##   lib.validate()   # -> PackedStringArray of problems, empty when the file is good

const PATH := "res://game/vfx/data/vfx_library.json"
const AUDIO_MIX := "res://assets/audio/audio_mix.json"
const TIERS: Array[String] = ["low", "medium", "high", "ultra"]
const ROLES: Array[String] = ["impact", "area", "ground", "linger", "ambient", "travel"]
const LAYER_TYPES: Array[String] = ["particles", "ring", "decal", "shell", "distort", "bolt", "tendrils", "shafts",
	"flash", "arc", "beam", "thrust", "weapon", "whiff", "dissolve", "materialize", "blink", "screen_flash", "blast"]
const SHAPES: Dictionary = {"glow": 0, "spark": 1, "flame": 2, "smoke": 3, "star": 4, "ring": 5, "droplet": 6,
	"flake": 7, "hex": 8, "shard": 9, "wisp": 10, "chunk": 11, "crystal": 12, "bubble": 13, "leaf": 14, "blade": 15, "streak": 16}
const BILLBOARDS: Dictionary = {"cam": 0, "vel": 1, "ground": 2, "mesh": 3}
const GEOMETRIES: Array[String] = ["point", "sphere", "cube", "cone", "column", "line", "beam", "target", "teleport"]
const PALETTE_KEYS: Array[String] = ["core", "main", "edge", "dark", "light"]
const EMIT_SHAPES: Dictionary = {"point": 0, "sphere": 1, "shell": 2, "disc": 3, "ring": 4, "cone": 5, "line": 6, "column": 7, "dome": 8, "box": 9}
const VEL_MODES: Dictionary = {"dir": 0, "out": 1, "in": 2, "axis": 3, "up": 4, "swirl": 5}
const RING_PATTERNS: Dictionary = {"plain": 0, "hex": 1, "rune": 2, "halo": 3}
const DECAL_PATTERNS: Dictionary = {"scorch": 0, "splat": 1, "frost": 2, "stain": 3, "crack": 4}
const SHELL_PATTERNS: Dictionary = {"flow": 0, "hex": 1, "plain": 2, "flow_rim": 3}
const DISTORT_MODES: Dictionary = {"shock": 0, "shock_cam": 1, "haze": 2, "prism": 3, "desat": 4}
const PHYSICAL: Array[String] = ["slashing", "piercing", "bludgeoning"]

## Defaults every particle layer starts from (motifs only list what differs).
const PARTICLE_DEFAULTS: Dictionary = {
	"mat": "add.glow.cam", "n": [4, 8, 12, 16], "life": 1.0, "emit": "auto", "er": [0.0, 1.0], "vel": "out",
	"dir": [0.0, 1.0, 0.0], "spd": [0.5, 1.5], "spread": 0.3, "up": 0.0, "grav": 0.0, "drag": 0.0, "turb": 0.0,
	"turb_scale": 1.5, "swirl": 0.0, "attract": 0.0, "sz": [0.05, 0.1], "grow": 0.1, "end": 1.0, "stretch": 0.0,
	"spin": 0.0, "col": ["core", "main", "edge"], "mid": 0.4, "glow": 1.0, "fade": [0.05, 0.4], "lv": 0.3,
	"delay": 0.0, "expl": 0.9, "floor": true, "bounce": 0.25, "soft": 0.15, "alpha": 1.0, "y": 0.0,
	"continuous": false,
}

var data: Dictionary = {}
var load_error := ""
var _moments: Dictionary = {}
var _moments_loaded := false
var _resolved: Dictionary = {}   # cache key -> recipe (recipes are read-only once made)


## Reads the library. Returns false (and sets load_error) when the file is missing or isn't a JSON object.
func load_file(path: String = PATH) -> bool:
	var r := JsonUtil.read_file(path)
	if not r.ok or not (r.value is Dictionary):
		load_error = "The VFX library couldn't be read (%s): %s" % [path, r.message if not r.ok else "not a JSON object"]
		data = {}
		return false
	data = r.value
	_resolved.clear()
	load_error = ""
	return true


func load_dict(d: Dictionary) -> void:
	data = d
	_resolved.clear()
	load_error = ""


func is_loaded() -> bool:
	return not data.is_empty()


# ------------------------------------------------------------------------------------------------ lookups

func kinds() -> PackedStringArray:
	return PackedStringArray((data.get("kinds", {}) as Dictionary).keys())


func damage_types() -> PackedStringArray:
	var out := PackedStringArray()
	for t: Variant in data.get("damage_types", []):
		out.append(String(t))
	return out


func styles() -> Dictionary:
	return data.get("styles", {})


func has_kind(kind: String) -> bool:
	return (data.get("kinds", {}) as Dictionary).has(kind)


func kind_def(kind: String) -> Dictionary:
	return (data.get("kinds", {}) as Dictionary).get(kind, {})


## Explosive items and weapons (alchemist's fire, bombs, powder kegs...): id -> entry.
func items() -> PackedStringArray:
	var out := PackedStringArray()
	for k: String in (data.get("items", {}) as Dictionary):
		if k != "about":
			out.append(k)
	return out


func item(id: String) -> Dictionary:
	if id == "about":
		return {}
	var v: Variant = (data.get("items", {}) as Dictionary).get(id, {})
	return v if v is Dictionary else {}


func motif(name: String) -> Dictionary:
	return (data.get("motifs", {}) as Dictionary).get(name, {})


## The tier's numbers (particles, lights, max_lights, refraction, trails, bolt_branches). Unknown -> high.
func tier_info(tier: String) -> Dictionary:
	var tiers: Dictionary = data.get("tiers", {})
	return tiers.get(tier, tiers.get("high", {}))


func tier_index(tier: String) -> int:
	var i := TIERS.find(tier)
	return i if i >= 0 else 2


func limit(key: String, fallback: float) -> float:
	return float((data.get("limits", {}) as Dictionary).get(key, fallback))


## Which style (palette + motifs) a kind x damage type uses: the damage type when it has one, else the
## kind's default ("arcane" for most). Heal always looks like healing; conditions map to a style.
func style_of(kind: String, damage_type: String) -> String:
	var k := kind_def(kind)
	var all := styles()
	if bool(k.get("force_style", false)):
		return String(k.get("default_style", "arcane"))
	var t := damage_type.to_lower()
	if all.has(t):
		return t
	var conds: Dictionary = data.get("conditions", {})
	if conds.has(t):
		return String(conds[t])
	return String(k.get("default_style", "arcane"))


## Palette name -> Color for a style; a colour override rebuilds it around that colour.
func palette(style: String, colour_override: Variant = null) -> Dictionary:
	var out := {}
	var override := parse_colour_value(colour_override)
	if override.a > 0.0:
		var c := Color(override.r, override.g, override.b, 1.0)
		out["main"] = c
		out["core"] = c.lerp(Color.WHITE, 0.72)
		out["edge"] = c.darkened(0.35)
		out["dark"] = c.darkened(0.82)
		out["light"] = c.lerp(Color.WHITE, 0.35)
	else:
		var pal: Dictionary = (styles().get(style, {}) as Dictionary).get("palette", {})
		for key: String in PALETTE_KEYS:
			out[key] = Color.html(String(pal.get(key, "#ffffff"))) if Color.html_is_valid(String(pal.get(key, ""))) else Color.WHITE
	out["white"] = Color.WHITE
	out["black"] = Color.BLACK
	return out


## A colour reference: a palette name, "#rrggbb", or a Color. Unknown -> magenta (validate() reports it).
static func colour_ref(ref: Variant, pal: Dictionary) -> Color:
	if ref is Color:
		return ref
	var s := String(ref)
	if pal.has(s):
		return pal[s]
	if Color.html_is_valid(s):
		return Color.html(s)
	return Color(1, 0, 1)


## A colour from params: Color, "#hex" or [r, g, b] (0..1). Returns alpha 0 when there's none.
static func parse_colour_value(v: Variant) -> Color:
	if v is Color:
		return v
	if v is String and Color.html_is_valid(String(v)):
		return Color.html(String(v))
	if v is Array and (v as Array).size() >= 3:
		var a: Array = v
		return Color(float(a[0]), float(a[1]), float(a[2]), 1.0)
	return Color(0, 0, 0, 0)


# ------------------------------------------------------------------------------------------------ recipes

## Everything VfxPlayer needs to build one effect. Always returns a usable recipe: an unknown kind falls back
## to "spell_bolt" and says so in "warning".
func resolve(kind: String, damage_type: String, params: Dictionary = {}) -> Dictionary:
	# Only these params change a recipe; the rest (targets, positions...) are read when it plays.
	var key := "%s|%s|%s|%s|%s|%s|%s" % [kind, damage_type, params.get("colour_override", params.get("color_override", "")), params.get("weapon", ""),
		params.get("explosion", ""), params.get("extra_motifs", ""), params.get("shake", "")]
	var hit: Variant = _resolved.get(key)
	if hit != null:
		return hit
	var made := _resolve(kind, damage_type, params)
	if _resolved.size() > 512:
		_resolved.clear()
	_resolved[key] = made
	return made


## A recipe built from the data (resolve() caches these): treat the result as read-only.
func _resolve(kind: String, damage_type: String, params: Dictionary) -> Dictionary:
	var warning := ""
	var k := kind
	if not has_kind(k):
		warning = "Unknown effect kind '%s'; played as a spell bolt." % kind
		k = "spell_bolt" if has_kind("spell_bolt") else (kinds()[0] if not kinds().is_empty() else "")
	var kd: Dictionary = kind_def(k).duplicate(true)
	var style := style_of(k, damage_type)
	var sd: Dictionary = styles().get(style, {})
	var entry: Dictionary = ((data.get("entries", {}) as Dictionary).get(k, {}) as Dictionary).get(style, {})
	var pal := palette(style, params.get("colour_override", params.get("color_override")))
	# The kind's own layers (weapon layers expanded), or the entry's replacement.
	var own: Array = []
	var kind_layers: Array = entry.get("layers", []) if bool(entry.get("replace_layers", false)) else kd.get("layers", [])
	for l: Variant in kind_layers:
		var ld: Dictionary = l
		if String(ld.get("layer", "")) == "weapon":
			for w: Variant in weapon_layers(String(params.get("weapon", "")), style):
				own.append(_layer(w, "kind"))
			continue
		own.append(_layer(ld, "kind"))
	for l: Variant in entry.get("extra", []):
		own.append(_layer(l, "kind"))
	# The style's motifs for the roles this kind takes.
	var motifs: Array = []
	var by_role: Dictionary = sd.get("motifs", {})
	for role: Variant in kd.get("roles", []):
		for m: Variant in by_role.get(role, []):
			var md := motif(String(m))
			if not md.is_empty():
				var layer := _layer(md, String(role))
				layer["motif"] = String(m)
				motifs.append(layer)
	var travel: Array = []
	for role: Variant in kd.get("travel_roles", []):
		for m: Variant in by_role.get(role, []):
			var md := motif(String(m))
			if not md.is_empty():
				var layer := _layer(md, "travel")
				layer["motif"] = String(m)
				travel.append(layer)
	var impacts: Array = []
	for m: Variant in by_role.get("impact", []):
		var md := motif(String(m))
		if not md.is_empty() and String(md.get("layer", "")) == "particles":
			var layer := _layer(md, "impact")
			layer["motif"] = String(m)
			impacts.append(layer)
	# Explosions (spell bursts, bombs, kegs): shockwave, air burst, lingering heat, shake.
	# A kind's blast is scaled by the style (a necrotic or psychic burst is no explosion); an item or a caller's
	# explicit scale (params.explosion) is taken as is.
	var boom := float(params.get("explosion", entry.get("explosion", float(kd.get("explosion", 0.0)) * float(sd.get("blast", 1.0)))))
	var ex: Dictionary = data.get("explosion", {})
	var shake_extra := 0.0
	if boom > 0.0:
		var replaced: Array = ex.get("replaces", [])
		var kept: Array = []
		for l: Variant in motifs:
			if not replaced.has(String((l as Dictionary).get("motif", ""))):
				kept.append(l)
		motifs = kept
		for m: Variant in ex.get("motifs", []):
			var md := motif(String(m))
			if not md.is_empty():
				var layer := _layer(md, "area")
				layer["motif"] = String(m)
				layer["xscale"] = boom
				motifs.append(layer)
		shake_extra = float(ex.get("shake", 0.4)) * minf(boom, 1.5)
	for m: Variant in params.get("extra_motifs", []):
		var md := motif(String(m))
		if not md.is_empty():
			var layer := _layer(md, "area")
			layer["motif"] = String(m)
			motifs.append(layer)
	# Light: the style's, scaled by the kind (and the entry).
	var light: Dictionary = (sd.get("light", {}) as Dictionary).duplicate()
	var kl: Dictionary = (kd.get("light", {}) as Dictionary).duplicate()
	kl.merge(entry.get("light", {}), true)
	var override := parse_colour_value(params.get("colour_override", params.get("color_override")))
	var light_colour := colour_ref(String(light.get("color", "#ffffff")), pal)
	if kl.has("color"):
		light_colour = colour_ref(String(kl["color"]), pal)
	if override.a > 0.0:
		light_colour = Color(override.r, override.g, override.b)
	var energy := float(light.get("energy", 0.0)) * float(kl.get("energy_mul", 1.0))
	var light_out := {
		"color": light_colour, "energy": energy, "range": float(light.get("range", 0.0)) * float(kl.get("range_mul", 1.0)),
		"duration": float(light.get("duration", 0.0)), "flicker": float(light.get("flicker", 0.0)),
		"dark_pulse": float(light.get("dark_pulse", 0.0)), "travel": bool(kl.get("travel", false)),
	}
	if energy <= 0.0 and override.a > 0.0 and float(kl.get("energy_mul", 1.0)) > 0.0:
		light_out["energy"] = 2.5 * float(kl.get("energy_mul", 1.0))
		light_out["range"] = 2.4 * float(kl.get("range_mul", 1.0))
		light_out["duration"] = 0.8
	# Sound moments.
	var sounds: Array = []
	for s: Variant in kd.get("sound", []):
		var sdict: Dictionary = s
		var id := String(sdict.get("id", ""))
		if id == "@damage":
			id = String(sd.get("sound", ""))
		if not id.is_empty():
			sounds.append({"id": id, "at": String(sdict.get("at", "impact"))})
	var shake := float(params.get("shake", entry.get("shake", float(kd.get("shake", 0.0)) * (0.6 + float(sd.get("shake", 0.3)))))) + shake_extra
	var dissolve: Dictionary = sd.get("dissolve", {})
	var out := {
		"kind": k, "requested_kind": kind, "damage_type": damage_type, "style": style, "warning": warning,
		"label": String(kd.get("label", k)), "note": String(entry.get("note", "")),
		"geometry": String(kd.get("geometry", "point")), "kind_def": kd, "palette": pal,
		"glow": float(sd.get("glow", 2.0)), "layers": own, "motifs": motifs, "travel_layers": travel,
		"impact_layers": impacts, "light": light_out, "sounds": sounds, "shake": shake,
		"duration": float(kd.get("duration_s", 2.0)), "impact_s": float(kd.get("impact_s", 0.0)),
		"peak_s": float(kd.get("peak_s", 0.2)), "count": int(params.get("count", entry.get("count", 1))),
		"critical": bool(kd.get("critical", false)) or String(params.get("priority", "")) == "critical",
		"dissolve": {"edge": colour_ref(String(dissolve.get("edge", "main")), pal), "char": colour_ref(String(dissolve.get("char", "dark")), pal)},
		"explosion": boom,
	}
	if override.a > 0.0:
		out["dissolve"] = {"edge": pal["light"], "char": pal["dark"]}
	return out


## The layers a melee weapon swing draws: slashing arc, piercing thrust or bludgeoning ring. Weapon "" picks
## from the damage type (non-physical types swing a blade).
func weapon_layers(weapon: String, style: String) -> Array:
	var all: Dictionary = data.get("weapons", {})
	var w := weapon if all.has(weapon) else (style if all.has(style) else "slashing")
	return all.get(w, [])


## A layer with every default filled in, tagged with its role.
func _layer(src: Variant, role: String) -> Dictionary:
	var d: Dictionary = (src as Dictionary).duplicate(true) if src is Dictionary else {}
	var type := String(d.get("layer", "particles"))
	if type == "particles":
		var full := PARTICLE_DEFAULTS.duplicate(true)
		full.merge(d, true)
		d = full
	d["layer"] = type
	d["role"] = role
	return d


## Particle counts for a tier: the layer's [low, medium, high, ultra] (or one number scaled by the tier).
func count_for(layer: Dictionary, tier: String) -> int:
	var n: Variant = layer.get("n", 8)
	if n is Array and (n as Array).size() == 4:
		return int((n as Array)[tier_index(tier)])
	return roundi(float(n) * float(tier_info(tier).get("particles", 1.0)))


## Material key parts: "add.spark.vel" -> {"blend": "add", "shape": 1, "billboard": 1}.
static func parse_mat(key: String) -> Dictionary:
	var parts := key.split(".")
	if parts.size() != 3 or not (parts[0] in ["add", "mix"]) or not SHAPES.has(parts[1]) or not BILLBOARDS.has(parts[2]):
		return {}
	return {"blend": parts[0], "shape": int(SHAPES[parts[1]]), "shape_name": parts[1], "billboard": int(BILLBOARDS[parts[2]])}


# ------------------------------------------------------------------------------------------------ validation

## Every problem with the library, in plain English. Empty = valid.
func validate() -> PackedStringArray:
	var out := PackedStringArray()
	if data.is_empty():
		out.append(load_error if not load_error.is_empty() else "The VFX library is empty.")
		return out
	var tiers: Dictionary = data.get("tiers", {})
	for t: String in TIERS:
		if not tiers.has(t):
			out.append("tiers: '%s' is missing" % t)
			continue
		var td: Dictionary = tiers[t]
		for key: String in ["particles", "lights", "max_lights", "refraction", "trails", "bolt_branches"]:
			if not td.has(key):
				out.append("tiers.%s: '%s' is missing" % [t, key])
	if bool((tiers.get("low", {}) as Dictionary).get("lights", true)):
		out.append("tiers.low: Low must have no effect lights")
	if bool((tiers.get("low", {}) as Dictionary).get("refraction", true)):
		out.append("tiers.low: Low must have no refraction")
	var all_styles := styles()
	for t: String in damage_types():
		if not all_styles.has(t):
			out.append("damage type '%s' has no style" % t)
	if damage_types().size() != 13:
		out.append("damage_types should list the 13 5e damage types (has %d)" % damage_types().size())
	var motifs: Dictionary = data.get("motifs", {})
	for sname: String in all_styles:
		var sd: Dictionary = all_styles[sname]
		var where := "styles.%s" % sname
		var pal: Dictionary = sd.get("palette", {})
		for key: String in PALETTE_KEYS:
			if not Color.html_is_valid(String(pal.get(key, ""))):
				out.append("%s.palette.%s isn't a colour" % [where, key])
		var light: Dictionary = sd.get("light", {})
		if not Color.html_is_valid(String(light.get("color", ""))):
			out.append("%s.light.color isn't a colour" % where)
		for key: String in ["energy", "range", "duration", "flicker"]:
			if not (light.get(key) is float or light.get(key) is int):
				out.append("%s.light.%s should be a number" % [where, key])
		_check_sound(String(sd.get("sound", "")), where + ".sound", out)
		var roles: Dictionary = sd.get("motifs", {})
		for role: String in roles:
			if not ROLES.has(role):
				out.append("%s.motifs: unknown role '%s'" % [where, role])
			for m: Variant in roles[role]:
				if not motifs.has(String(m)):
					out.append("%s.motifs.%s: unknown motif '%s'" % [where, role, m])
	for mname: String in motifs:
		_check_layer(motifs[mname], "motifs.%s" % mname, out)
	var kinds_d: Dictionary = data.get("kinds", {})
	for kname: String in kinds_d:
		var kd: Dictionary = kinds_d[kname]
		var where := "kinds.%s" % kname
		if not GEOMETRIES.has(String(kd.get("geometry", ""))):
			out.append("%s.geometry '%s' is unknown" % [where, kd.get("geometry", "")])
		for role: Variant in kd.get("roles", []) + kd.get("travel_roles", []):
			if not ROLES.has(String(role)):
				out.append("%s: unknown role '%s'" % [where, role])
		if kd.has("default_style") and not all_styles.has(String(kd["default_style"])):
			out.append("%s.default_style '%s' is unknown" % [where, kd["default_style"]])
		for key: String in ["duration_s", "peak_s"]:
			if float(kd.get(key, -1.0)) < 0.0:
				out.append("%s.%s is missing" % [where, key])
		var i := 0
		for l: Variant in kd.get("layers", []):
			_check_layer(l, "%s.layers[%d]" % [where, i], out)
			i += 1
		for s: Variant in kd.get("sound", []):
			var id := String((s as Dictionary).get("id", ""))
			if id != "@damage":
				_check_sound(id, where + ".sound", out)
	var weapons: Dictionary = data.get("weapons", {})
	for w: String in PHYSICAL:
		if not weapons.has(w):
			out.append("weapons.%s is missing" % w)
	for w: String in weapons:
		var i := 0
		for l: Variant in weapons[w]:
			_check_layer(l, "weapons.%s[%d]" % [w, i], out)
			i += 1
	var entries: Dictionary = data.get("entries", {})
	for kname: String in entries:
		if not kinds_d.has(kname):
			out.append("entries: unknown kind '%s'" % kname)
			continue
		for sname: String in entries[kname]:
			if not all_styles.has(sname):
				out.append("entries.%s: unknown style '%s'" % [kname, sname])
			var e: Dictionary = (entries[kname] as Dictionary)[sname]
			var i := 0
			for l: Variant in e.get("extra", []) + e.get("layers", []):
				_check_layer(l, "entries.%s.%s[%d]" % [kname, sname, i], out)
				i += 1
	var ex: Dictionary = data.get("explosion", {})
	for m: Variant in ex.get("motifs", []):
		if not motifs.has(String(m)):
			out.append("explosion: unknown motif '%s'" % m)
	for id: String in items():
		var it := item(id)
		if not kinds_d.has(String(it.get("kind", ""))):
			out.append("items.%s: unknown kind '%s'" % [id, it.get("kind", "")])
		if not all_styles.has(String(it.get("damage_type", ""))):
			out.append("items.%s: unknown damage type '%s'" % [id, it.get("damage_type", "")])
		for m: Variant in it.get("extra", []):
			if not motifs.has(String(m)):
				out.append("items.%s: unknown motif '%s'" % [id, m])
		if float(it.get("explosion", 0.0)) <= 0.0:
			out.append("items.%s: an explosive item needs an explosion scale above 0" % id)
	for c: String in data.get("conditions", {}):
		if not all_styles.has(String((data["conditions"] as Dictionary)[c])):
			out.append("conditions.%s: unknown style" % c)
	var acts: Dictionary = data.get("actions", {}) if data.get("actions") is Dictionary else {}
	for id: String in acts:
		if id == "about":
			continue
		var a: Variant = acts[id]
		if not (a is Dictionary):
			out.append("actions.%s: must be an object" % id)
			continue
		var ad: Dictionary = a
		if not kinds_d.has(String(ad.get("kind", ""))):
			out.append("actions.%s: unknown kind '%s'" % [id, ad.get("kind", "")])
		var dt := String(ad.get("damage_type", ""))
		if not dt.is_empty() and not all_styles.has(dt):
			out.append("actions.%s: unknown damage type '%s'" % [id, dt])
		if not ["target", "caster", "front"].has(String(ad.get("at", "target"))):
			out.append("actions.%s: 'at' must be target, caster or front" % id)
		if ad.has("condition") and not (data.get("conditions", {}) as Dictionary).has(String(ad["condition"])):
			out.append("actions.%s: unknown condition '%s'" % [id, ad["condition"]])
		if ad.has("colour_override") and parse_colour_value(ad["colour_override"]).a <= 0.0:
			out.append("actions.%s: bad colour" % id)
		for m: Variant in ad.get("extra_motifs", []):
			if not motifs.has(String(m)):
				out.append("actions.%s: unknown motif '%s'" % [id, m])
	return out


func _check_layer(src: Variant, where: String, out: PackedStringArray) -> void:
	if not (src is Dictionary):
		out.append("%s isn't an object" % where)
		return
	var d: Dictionary = src
	var type := String(d.get("layer", "particles"))
	if not LAYER_TYPES.has(type):
		out.append("%s: unknown layer type '%s'" % [where, type])
		return
	if d.has("life") and float(d["life"]) <= 0.0:
		out.append("%s: life must be above 0" % where)
	for c: Variant in d.get("col", []):
		var s := String(c)
		if not (PALETTE_KEYS.has(s) or s == "white" or s == "black" or Color.html_is_valid(s)):
			out.append("%s: colour '%s' is neither a palette name nor #rrggbb" % [where, s])
	if d.has("n"):
		var n: Variant = d["n"]
		if not (n is Array) or (n as Array).size() != 4:
			out.append("%s: n should be [low, medium, high, ultra]" % where)
		else:
			var prev := -1
			for v: Variant in n:
				if not (v is float or v is int) or int(v) < 0 or float(v) != floorf(float(v)):
					out.append("%s: counts must be whole numbers >= 0" % where)
					break
				if int(v) < prev:
					out.append("%s: counts must not drop from a lower tier to a higher one" % where)
					break
				prev = int(v)
	match type:
		"particles":
			if parse_mat(String(d.get("mat", PARTICLE_DEFAULTS["mat"]))).is_empty():
				out.append("%s: material '%s' isn't blend.shape.billboard" % [where, d.get("mat", "")])
			var emit := String(d.get("emit", "auto"))
			if emit != "auto" and not EMIT_SHAPES.has(emit):
				out.append("%s: unknown emit shape '%s'" % [where, emit])
			if not VEL_MODES.has(String(d.get("vel", "out"))):
				out.append("%s: unknown velocity '%s'" % [where, d.get("vel", "")])
		"ring":
			if not RING_PATTERNS.has(String(d.get("pattern", "plain"))):
				out.append("%s: unknown ring pattern '%s'" % [where, d.get("pattern", "")])
		"decal":
			if not DECAL_PATTERNS.has(String(d.get("pattern", "scorch"))):
				out.append("%s: unknown decal pattern '%s'" % [where, d.get("pattern", "")])
		"shell":
			if not SHELL_PATTERNS.has(String(d.get("pattern", "flow"))):
				out.append("%s: unknown shell pattern '%s'" % [where, d.get("pattern", "")])
			if not (String(d.get("geo", "sphere")) in ["sphere", "cylinder", "cone"]):
				out.append("%s: unknown shell geometry '%s'" % [where, d.get("geo", "")])
		"distort":
			if not DISTORT_MODES.has(String(d.get("mode", "shock"))):
				out.append("%s: unknown distortion '%s'" % [where, d.get("mode", "")])
		"bolt":
			if not (String(d.get("mode", "path")) in ["path", "sky", "around"]):
				out.append("%s: unknown bolt mode '%s'" % [where, d.get("mode", "")])


func _check_sound(id: String, where: String, out: PackedStringArray) -> void:
	if id.is_empty():
		out.append("%s: no sound moment" % where)
		return
	if not _moments_loaded:
		_moments_loaded = true
		if FileAccess.file_exists(AUDIO_MIX):
			var r := JsonUtil.read_file(AUDIO_MIX)
			if r.ok and r.value is Dictionary:
				_moments = ((r.value as Dictionary).get("moments", {}) as Dictionary)
	if _moments.is_empty():
		return  # the audio data isn't in this copy of the project; nothing to check against
	if not _moments.has(id):
		out.append("%s: '%s' isn't a moment in assets/audio/audio_mix.json" % [where, id])


## Whether the audio mix was available to check sounds against (tests report it).
func sounds_checked() -> bool:
	return not _moments.is_empty()
