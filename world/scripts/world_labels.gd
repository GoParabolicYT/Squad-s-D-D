class_name WorldLabels
extends Node3D
## Region and place names over the world, like the painted map's lettering. Region names show from high up,
## place names at middle heights; both fade with the camera's altitude (streaming.json "labels").
## Players see the public places of world/iknoxia.json, plus hidden places once revealed. The DM view (`--dm`)
## pins every place of campaign/iknoxia_secrets.json (WorldSecrets); their names are never printed or logged.

var streamer: WorldStreamer
var region_labels: Array[Label3D] = []
var place_labels: Array[Label3D] = []
var pin_labels: Array[Label3D] = []  ## the hidden-place pins (also in place_labels, for the fade)
var region_fade := Vector2(25000.0, 90000.0)
var place_fade := Vector2(6000.0, 30000.0)
var place_hide := 700000.0
var _font_title: SystemFont
var _font_italic: SystemFont


func setup(s: WorldStreamer) -> void:
	streamer = s
	var data := s.data
	var t: Dictionary = data.tune.get("labels", {})
	var rf: Array = t.get("region_fade_m", [25000.0, 90000.0])
	var pf: Array = t.get("place_fade_m", [6000.0, 30000.0])
	region_fade = Vector2(float(rf[0]), float(rf[1]))
	place_fade = Vector2(float(pf[0]), float(pf[1]))
	place_hide = float(t.get("place_hide_m", 700000.0))
	var names := PackedStringArray(["Book Antiqua", "Palatino Linotype", "Georgia", "Times New Roman"])
	_font_title = SystemFont.new()
	_font_title.font_names = names
	_font_title.font_weight = 700
	_font_italic = SystemFont.new()
	_font_italic.font_names = names
	_font_italic.font_italic = true
	for r in data.regions:
		var at: Array = r.get("label_at", [0, 0])
		var lb := _label(String(r.get("name", "")), 56, Color(1.0, 0.94, 0.78), Color(0.18, 0.1, 0.05), _font_title)
		_put(lb, float(at[0]) * data.m_per_px, float(at[1]) * data.m_per_px, 2500.0)
		region_labels.append(lb)
	for p in data.places:
		var kind := String(p.get("kind", ""))
		var pos: Array = p.get("pos", [0, 0])
		var sea := kind == "sea"
		var size := 30 if kind in ["capital", "city"] else 24
		var lb := _label(String(p.get("name", "")), size, Color(0.85, 0.93, 1.0) if sea else Color(1.0, 0.97, 0.9), Color(0.05, 0.08, 0.16) if sea else Color(0.12, 0.08, 0.05), _font_italic if sea or kind == "area" else _font_title)
		var site := data.site(String(p.get("id", "")))
		var x := float(site.get("x", float(pos[0]) * data.m_per_px))
		var z := float(site.get("z", float(pos[1]) * data.m_per_px))
		_put(lb, x, z, 600.0)
		place_labels.append(lb)
	_secret_pins()


func _label(text: String, size: int, c: Color, outline: Color, font: Font) -> Label3D:
	var lb := Label3D.new()
	lb.text = text
	lb.font = font
	lb.font_size = size
	lb.outline_size = maxi(6, size / 4)
	lb.modulate = c
	lb.outline_modulate = outline
	lb.fixed_size = true
	lb.pixel_size = 0.0012
	lb.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lb.no_depth_test = true
	lb.double_sided = true
	lb.render_priority = 10
	lb.outline_render_priority = 9
	lb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(lb)
	return lb


func _put(lb: Label3D, x: float, z: float, lift: float) -> void:
	lb.set_meta("wx", x)
	lb.set_meta("wz", z)
	var y := maxf(streamer.data.height_at(x, z), 0.0) + lift
	lb.set_meta("wy", y)
	lb.position = Vector3(x - streamer.origin_x, y, z - streamer.origin_z)


## Pins for the hidden places: every one in the DM view (still-hidden ones in red), revealed ones for players.
## Nothing from the file is printed; a missing or malformed file simply adds nothing.
func _secret_pins() -> void:
	var data := streamer.data
	for d in WorldSecrets.places(streamer.secrets, streamer.dm_view):
		var p: Vector2 = d["pos"]
		var hidden := not bool(d["revealed"])
		var lb := _label(String(d["name"]), 22, Color(1.0, 0.55, 0.55) if hidden else Color(1.0, 0.93, 0.72), Color(0.2, 0.02, 0.02) if hidden else Color(0.12, 0.08, 0.05), _font_italic)
		_put(lb, float(p.x) * data.m_per_px, float(p.y) * data.m_per_px, 500.0)
		place_labels.append(lb)
		pin_labels.append(lb)


## Rebuilds the hidden-place pins after streamer.secrets changed (a reveal at the table).
func refresh_pins() -> void:
	for lb in pin_labels:
		place_labels.erase(lb)
		lb.free()
	pin_labels.clear()
	_secret_pins()
	set_origin(streamer.origin_x, streamer.origin_z)


func update_labels(altitude: float) -> void:
	var ra := smoothstep(region_fade.x, region_fade.y, altitude)
	var pa := smoothstep(place_fade.x, place_fade.y, altitude) * (1.0 - smoothstep(place_hide * 0.6, place_hide, altitude))
	for lb in region_labels:
		lb.visible = ra > 0.01
		lb.modulate.a = ra
		lb.outline_modulate.a = ra
	for lb in place_labels:
		lb.visible = pa > 0.01
		lb.modulate.a = pa
		lb.outline_modulate.a = pa


func set_origin(ox: float, oz: float) -> void:
	for c: Node in get_children():
		var lb := c as Label3D
		if lb:
			lb.position = Vector3(float(lb.get_meta("wx")) - ox, float(lb.get_meta("wy")), float(lb.get_meta("wz")) - oz)
