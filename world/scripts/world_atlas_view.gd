class_name WorldAtlasView
extends Control
## The 2D atlas of Iknoxia (world/atlas/iknoxia_atlas.jpg, the painted map the players own), fitted into the
## control with party markers on top. In the DM view it also draws the hidden places as pins and the story
## routes of campaign/iknoxia_secrets.json as dashed lines (still-hidden ones in red); a player view draws only
## revealed routes and places. Nothing from the secrets file is printed or logged.
##
## Usage: var a := WorldAtlasView.new(); add_child(a); a.setup(world_data, streamer.secrets, dm_view)
##        a.set_marker("party", px)   # reference-map pixels, e.g. WorldData.m_to_px of the party's metres

const ATLAS := "res://world/atlas/iknoxia_atlas.jpg"
const HIDDEN_COLOUR := Color(0.92, 0.22, 0.16, 0.95)
const REVEALED_COLOUR := Color(0.98, 0.84, 0.42, 0.95)

var data: WorldData
var dm_view := false
var routes: Array[Dictionary] = []  ## WorldSecrets.routes(): {"id", "px", "revealed"}
var pins: Array[Dictionary] = []  ## WorldSecrets.places()
var markers: Dictionary[String, Vector2] = {}
var marker_colours: Dictionary[String, Color] = {}
var lines: Dictionary[String, PackedVector2Array] = {}  ## e.g. a ruler: reference-map pixels
var map_size := Vector2(1536, 1024)
var _tex: Texture2D


func setup(world: WorldData, secrets: Dictionary, dm: bool) -> void:
	data = world
	dm_view = dm
	map_size = Vector2(world.map_w, world.map_h)
	routes = WorldSecrets.routes(secrets, world, dm)
	pins = WorldSecrets.places(secrets, dm)
	if ResourceLoader.exists(ATLAS):
		_tex = load(ATLAS) as Texture2D
	queue_redraw()


func set_marker(id: String, px: Vector2, colour: Color = Color(0.85, 0.15, 0.12)) -> void:
	markers[id] = px
	marker_colours[id] = colour
	queue_redraw()


func clear_marker(id: String) -> void:
	markers.erase(id)
	marker_colours.erase(id)
	queue_redraw()


## A solid gold line through reference-map pixels (the overland screen's ruler).
func set_line(id: String, px: PackedVector2Array) -> void:
	lines[id] = px
	queue_redraw()


func clear_line(id: String) -> void:
	lines.erase(id)
	queue_redraw()


## Where the map is drawn inside the control (aspect-fitted, centred).
func map_rect() -> Rect2:
	var s := minf(size.x / map_size.x, size.y / map_size.y)
	var d := map_size * s
	return Rect2((size - d) * 0.5, d)


func px_to_view(px: Vector2) -> Vector2:
	var r := map_rect()
	return r.position + px / map_size * r.size


func view_to_px(v: Vector2) -> Vector2:
	var r := map_rect()
	return (v - r.position) / r.size * map_size


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		queue_redraw()


func _draw() -> void:
	var r := map_rect()
	if _tex:
		draw_texture_rect(_tex, r, false)
	else:
		draw_rect(r, Color(0.16, 0.2, 0.3))
	var scale_px := r.size.x / map_size.x
	var width := clampf(2.2 * scale_px, 1.5, 4.0)
	var dash := clampf(9.0 * scale_px, 5.0, 16.0)
	for route in routes:
		var c := REVEALED_COLOUR if bool(route["revealed"]) else HIDDEN_COLOUR
		var px: PackedVector2Array = route["px"]
		for i: int in px.size() - 1:
			var a := px_to_view(px[i])
			var b := px_to_view(px[i + 1])
			draw_dashed_line(a, b, Color(0.05, 0.03, 0.02, 0.6), width + 2.0, dash, false)
			draw_dashed_line(a, b, c, width, dash, false)
	for p in pins:
		var v := px_to_view(p["pos"] as Vector2)
		var c := REVEALED_COLOUR if bool(p["revealed"]) else HIDDEN_COLOUR
		draw_circle(v, maxf(3.0, 3.5 * scale_px), Color(0.05, 0.03, 0.02, 0.7))
		draw_circle(v, maxf(2.0, 2.5 * scale_px), c)
	for id: String in lines:
		var pts := PackedVector2Array()
		for p: Vector2 in lines[id]:
			pts.append(px_to_view(p))
		if pts.size() >= 2:
			draw_polyline(pts, Color(0.05, 0.03, 0.02, 0.7), 5.0, true)
			draw_polyline(pts, Color(0.98, 0.84, 0.42), 2.5, true)
	for id: String in markers:
		var v := px_to_view(markers[id])
		draw_circle(v, 7.0, Color(0.05, 0.03, 0.02, 0.8))
		draw_circle(v, 5.0, marker_colours.get(id, Color(0.85, 0.15, 0.12)))
		draw_circle(v, 2.0, Color(1.0, 0.9, 0.6))
