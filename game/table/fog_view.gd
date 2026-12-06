class_name FogView
extends Node3D
## Fog of war on screen (Phase 7.5): a vision mask drawn from VisionQuery's polygons, read by a full-screen
## pass (shaders/fog_post.gdshader) so floors, walls and props are all fogged the same way.
##
## The mask is a small 2D viewport over the map: green = explored before (the state's memory, per player),
## red = visible now (crisp polygons: line of sight cut down to light and darkvision). The DM's own view has
## no fog unless they preview a player.

const POST := preload("res://game/table/shaders/fog_post.gdshader")

var viewport: SubViewport
var canvas: Node2D
var explored_rect: TextureRect
var visible_root: Node2D
var quad: MeshInstance3D
var post: ShaderMaterial
var px_per_cell := 16
var _bounds := Rect2()
var _mpc := 1.524
var redraws := 0   # times the fog was redrawn (perf tests)


func _ready() -> void:
	viewport = SubViewport.new()
	viewport.set_meta(&"gfx_ignore", true)  # a data mask: no AA or upscaling from Graphics
	viewport.name = "Mask"
	viewport.disable_3d = true
	viewport.transparent_bg = false
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	viewport.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
	add_child(viewport)
	var bg := ColorRect.new()
	bg.color = Color.BLACK
	bg.size = Vector2(4096, 4096)
	viewport.add_child(bg)
	explored_rect = TextureRect.new()
	explored_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	explored_rect.stretch_mode = TextureRect.STRETCH_SCALE
	explored_rect.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	explored_rect.modulate = Color(0, 1, 0)
	viewport.add_child(explored_rect)
	visible_root = Node2D.new()
	var add := CanvasItemMaterial.new()
	add.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	visible_root.material = add
	viewport.add_child(visible_root)
	post = ShaderMaterial.new()
	post.shader = POST
	post.render_priority = PRIORITY
	var qm := QuadMesh.new()
	qm.size = Vector2(2, 2)
	qm.flip_faces = true
	quad = MeshInstance3D.new()
	quad.name = "FogPass"
	quad.mesh = qm
	quad.material_override = post
	quad.extra_cull_margin = 16384.0
	quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(quad)
	post.set_shader_parameter("mask", viewport.get_texture())
	set_enabled(false)


## The fog draws after ordinary see-through things (rings, flames) and before nameplates, HP bars and
## the tool overlays, which use higher priorities so they stay readable over the murk.
const PRIORITY := 5


func set_enabled(on: bool) -> void:
	quad.visible = on
	post.set_shader_parameter("enabled", 1.0 if on else 0.0)


## Redraws the mask for `actor` on `map` (from the current state). Cheap enough to run on every change.
## `shroud` hides the whole map (the scene-prep view: nothing explored, nothing visible).
func redraw(state: Dictionary, map: Dictionary, actor: String, quality: Dictionary, shroud: bool = false) -> void:
	redraws += 1
	px_per_cell = int(quality.get("fog_mask_px_per_cell", 16))
	_mpc = TableGrid.meters_per_cell(map.get("grid", {}))
	_bounds = TableGrid.bounds(map)
	var size := Vector2i(mini(ceili(_bounds.size.x * px_per_cell), 4096), mini(ceili(_bounds.size.y * px_per_cell), 4096))
	viewport.size = size
	post.set_shader_parameter("mask_origin", _bounds.position * _mpc)
	post.set_shader_parameter("mask_size", _bounds.size * _mpc)
	# explored memory (green)
	var spc := ExploredMemory.spc()
	var d := ExploredMemory.dims(_bounds, spc)
	var mask := ExploredMemory.decode("" if shroud else String((map.get("explored", {}) as Dictionary).get(actor, "")), d.x * d.y)
	for i in mask.size():
		mask[i] = 255 if mask[i] != 0 else 0
	var img := Image.create_from_data(d.x, d.y, false, Image.FORMAT_L8, mask)
	explored_rect.texture = ImageTexture.create_from_image(img)
	explored_rect.position = Vector2.ZERO
	explored_rect.size = Vector2(d.x, d.y) / float(spc) * px_per_cell
	# visible now (red), crisp polygons
	for c in visible_root.get_children():
		c.queue_free()
	var toks := TableData.items(map, "tokens")
	var eyes: Array[Dictionary] = []
	if not shroud:
		for vid in VisionQuery.viewers(state, map, actor):
			eyes.append(toks[vid])
	for poly in VisionQuery.view_polygons(map, eyes):
		var p2 := Polygon2D.new()
		var pts := PackedVector2Array()
		for v in poly:
			pts.append((v - _bounds.position) * px_per_cell)
		p2.polygon = pts
		p2.color = Color(1, 0, 0)
		p2.antialiased = true
		p2.use_parent_material = true
		visible_root.add_child(p2)
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
