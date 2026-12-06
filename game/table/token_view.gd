class_name TokenView
extends Node3D
## One token on the board (Phase 7.6): the painted miniature on a round base with a glowing player-colour
## ring and a contact shadow, a nameplate, condition tags, an HP bar shown by permission, a clear flight
## stand with a height tag for flyers, the light it carries, and an outline only while selected.
## It walks its path with real walk/run animations (TokenRig) and stands on the board, never floating.

signal arrived(id: String)

const RING := preload("res://game/table/shaders/ring.gdshader")
const OUTLINE := preload("res://game/table/shaders/outline.gdshader")
const HP_BAR := preload("res://game/table/shaders/hp_bar.gdshader")
const XRAY := preload("res://game/table/shaders/xray.gdshader")
const FLAME := preload("res://game/table/shaders/flame.gdshader")
const ROSTER := "res://assets/characters/party_roster.json"
const TOKEN_LAYER := 2
const BASE_H := 0.09

static var _roster: Dictionary = {}

var id: String = ""
var tok: Dictionary = {}
var mpc := 1.524
var height_m := 1.8
var base_r := 0.64
var figure: Node3D          # stands on the base (raised for flyers); turns to face
var gait: Node3D            # under the figure: the procedural step bob and sway when there's no walk/run clip
var model_root: Node3D      # the instanced model (scaled), or the pawn
var skel: Skeleton3D
var meshes: Array[GeometryInstance3D] = []
var player: AnimationPlayer
var ring_mat: ShaderMaterial
var name_label: Label3D
var cond_label: Label3D
var hp_bar: MeshInstance3D
var stand: MeshInstance3D
var height_label: Label3D
var carried: OmniLight3D
var selected := false
var hovered := false
var targeted := false
var animated := false
var _path: Array[Vector3] = []
var _speed := 5.0
var _facing_yaw := 0.0
var _anim_speeds: Dictionary = {}
var _move_slot := "run"
var _t := 0.0
var _outline: ShaderMaterial
var _xray: ShaderMaterial
var _flame: MeshInstance3D     # the carried light's flame, following the hand
var _hand := -1
var _carried_base := 0.0
var _lib: AnimationLibrary
var _lib_args: Array = []      # what library_for needs to look again for missing walk/run clips
var _gait_w := 0.0
var _step := 0.0


static func roster() -> Dictionary:
	if _roster.is_empty():
		var r := JsonUtil.read_file(ROSTER)
		if r.ok and r.value is Dictionary:
			for c: Variant in (r.value as Dictionary).get("characters", []):
				if c is Dictionary and (c as Dictionary).get("model_file") is String:
					_roster[String((c as Dictionary)["id"])] = c
	return _roster


## Builds the token. `rig` bakes animations; `quality` may skip them on Low (static miniatures).
func setup(token: Dictionary, grid: Dictionary, rig: TokenRig) -> void:
	id = String(token.get("id", ""))
	name = id
	tok = token.duplicate(true)
	mpc = TableGrid.meters_per_cell(grid)
	var size := String(tok.get("size", "medium"))
	var info := TableData.size_info(size)
	base_r = float(info.get("base_cells", 0.84)) * mpc * 0.5
	height_m = float(info.get("height_m", 1.8))
	_build_base(Color.from_string(String(tok.get("color", "e3ac5c")), Color(0.9, 0.7, 0.4)))
	figure = Node3D.new()
	figure.name = "Figure"
	figure.position.y = BASE_H
	add_child(figure)
	gait = Node3D.new()
	gait.name = "Gait"
	figure.add_child(gait)
	var model := String(tok.get("model", ""))
	var entry: Dictionary = roster().get(model, {})
	var path := ""
	if not entry.is_empty():
		path = "res://" + String(entry.get("model_file", ""))
		height_m = float(entry.get("suggested_height_m", height_m))
	elif model.begins_with("res://"):
		path = model
	if not path.is_empty() and ResourceLoader.exists(path):
		_build_model(path, rig)
	else:
		_build_pawn(Color.from_string(String(tok.get("color", "c94f3c")), Color(0.8, 0.3, 0.25)))
	_build_labels()
	_xray = ShaderMaterial.new()
	_xray.shader = XRAY
	_xray.set_shader_parameter("color", Color.from_string(String(tok.get("color", "e3ac5c")), Color(0.9, 0.7, 0.4)))
	_apply_overlays()
	_facing_yaw = _yaw_for(float(tok.get("facing", 90.0)))
	figure.rotation.y = _facing_yaw
	position = _world(TableData.token_pos(tok))
	refresh(tok, "", true)
	_t = randf() * 10.0


func _world(p: Vector2) -> Vector3:
	return Vector3(p.x * mpc, 0.0, p.y * mpc)


## Facing degrees (0 = +x on the map, 90 = down the map) -> the figure's yaw (models face +Z).
static func _yaw_for(facing_deg: float) -> float:
	return PI * 0.5 - deg_to_rad(facing_deg)


func _layer(gi: GeometryInstance3D) -> void:
	gi.layers = 1 << (TOKEN_LAYER - 1)


# ------------------------------------------------------------------------------------------------ building

func _build_base(color: Color) -> void:
	var base := CylinderMesh.new()
	base.top_radius = base_r * 0.97
	base.bottom_radius = base_r
	base.height = BASE_H
	base.radial_segments = 48
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.09, 0.085, 0.08)
	mat.roughness = 0.55
	mat.metallic = 0.1
	var mi := MeshInstance3D.new()
	mi.name = "Base"
	mi.mesh = base
	mi.material_override = mat
	mi.position.y = BASE_H * 0.5
	_layer(mi)
	add_child(mi)
	# painted ground texture on the base top: a slightly lighter disc
	var top := CylinderMesh.new()
	top.top_radius = base_r * 0.9
	top.bottom_radius = base_r * 0.9
	top.height = 0.004
	top.radial_segments = 48
	var tmat := StandardMaterial3D.new()
	tmat.albedo_color = Color(0.2, 0.18, 0.15)
	tmat.roughness = 0.85
	var tmi := MeshInstance3D.new()
	tmi.mesh = top
	tmi.material_override = tmat
	tmi.position.y = BASE_H + 0.002
	_layer(tmi)
	add_child(tmi)
	# the player-colour ring
	ring_mat = ShaderMaterial.new()
	ring_mat.shader = RING
	ring_mat.set_shader_parameter("color", color)
	ring_mat.set_shader_parameter("inner", 0.86)
	ring_mat.set_shader_parameter("outer", 0.985)
	var plane := PlaneMesh.new()
	plane.size = Vector2(base_r * 2.15, base_r * 2.15)
	var ring := MeshInstance3D.new()
	ring.name = "Ring"
	ring.mesh = plane
	ring.material_override = ring_mat
	ring.position.y = BASE_H + 0.006
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_layer(ring)
	add_child(ring)
	# contact shadow: a soft decal that grounds the base on the board (layer 1 only, so it skips tokens)
	var dec := Decal.new()
	dec.name = "ContactShadow"
	dec.size = Vector3(base_r * 3.0, 0.6, base_r * 3.0)
	var gt := GradientTexture2D.new()
	gt.fill = GradientTexture2D.FILL_RADIAL
	gt.fill_from = Vector2(0.5, 0.5)
	gt.fill_to = Vector2(1.0, 0.5)
	gt.width = 128
	gt.height = 128
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.55, 1.0])
	g.colors = PackedColorArray([Color(0, 0, 0, 0.75), Color(0, 0, 0, 0.35), Color(0, 0, 0, 0)])
	gt.gradient = g
	dec.texture_albedo = gt
	dec.cull_mask = 1
	dec.position.y = 0.1
	add_child(dec)


func _build_model(path: String, rig: TokenRig) -> void:
	var ps: PackedScene = load(path)
	var inst: Node3D = ps.instantiate()
	var holder := Node3D.new()
	holder.name = "Model"
	gait.add_child(holder)
	holder.add_child(inst)
	model_root = holder
	skel = TokenRig.find_class(inst, "Skeleton3D") as Skeleton3D
	_collect_meshes(inst)
	for gi in meshes:
		_layer(gi)
		if gi is MeshInstance3D:
			_fix_materials(gi as MeshInstance3D)
	if skel == null:
		_fit_static(inst)
		return
	# measure in the model's own frame: head top for height, the mesh's lowest point for the floor
	var to_skel := TokenRig.chain(holder, skel)
	var head := TokenRig.find_bone(skel, "HeadTop_End")
	var toe_l := TokenRig.find_bone(skel, "LeftToeBase")
	var toe_r := TokenRig.find_bone(skel, "RightToeBase")
	var foot_l := TokenRig.find_bone(skel, "LeftFoot")
	var foot_r := TokenRig.find_bone(skel, "RightFoot")
	var fwd := Vector3.BACK
	if toe_l >= 0 and toe_r >= 0 and foot_l >= 0 and foot_r >= 0:
		var toe := to_skel * skel.get_bone_global_rest(toe_l).origin + to_skel * skel.get_bone_global_rest(toe_r).origin
		var heel := to_skel * skel.get_bone_global_rest(foot_l).origin + to_skel * skel.get_bone_global_rest(foot_r).origin
		fwd = toe - heel
		fwd.y = 0.0
		fwd = fwd.normalized() if fwd.length() > 1e-4 else Vector3.BACK
	var ang0 := atan2(fwd.cross(Vector3.BACK).y, fwd.dot(Vector3.BACK))
	var face := Basis(Vector3.UP, ang0)
	# the floor is the lowest bone at rest (the toe tips): a skinned mesh's own bounds aren't in this frame
	var face_xf := Transform3D(face, Vector3.ZERO) * to_skel
	var floor_y := INF
	for b in skel.get_bone_count():
		floor_y = minf(floor_y, (face_xf * skel.get_bone_global_rest(b).origin).y)
	var top_y := (face_xf * skel.get_bone_global_rest(head).origin).y if head >= 0 else floor_y + 1.0
	var k := height_m / maxf(top_y - floor_y, 0.01)
	var lib := rig.library_for(path, String(tok.get("anim_set", "base_m")), inst, skel, face) if rig != null else AnimationLibrary.new()
	_lib = lib
	_lib_args = [rig, path, String(tok.get("anim_set", "base_m")), inst, skel, face] if rig != null else []
	holder.basis = face.scaled(Vector3.ONE * k)
	holder.position.y = -floor_y * k
	if lib.get_animation_list().is_empty():
		if rig != null:
			rig.pose_static(inst, skel, face)
		return
	player = AnimationPlayer.new()
	player.name = "Anim"
	inst.add_child(player)
	player.add_animation_library(&"", lib)
	animated = true
	var sp: Dictionary = rig.data.get("speeds", {})
	var scale_h := height_m / float(sp.get("reference_height_m", 1.8))
	_anim_speeds = {"walk": float(sp.get("walk_mps", 1.35)) * scale_h, "run": float(sp.get("run_mps", 3.9)) * scale_h}
	_borrow_speeds()
	player.play(&"idle")
	player.seek(randf() * maxf(player.current_animation_length - 0.1, 0.0), true)


func _fit_static(inst: Node3D) -> void:
	var aabb := _aabb_in(model_root, inst)
	var k := height_m / maxf(aabb.size.y, 0.01)
	model_root.scale = Vector3.ONE * k
	model_root.position.y = -aabb.position.y * k


func _collect_meshes(n: Node) -> void:
	if n is GeometryInstance3D and not (n is Label3D):
		meshes.append(n as GeometryInstance3D)
	for c in n.get_children():
		_collect_meshes(c)


func _aabb_in(root: Node3D, n: Node) -> AABB:
	var out := AABB()
	var first := true
	for gi in meshes:
		if gi is MeshInstance3D and (gi as MeshInstance3D).mesh != null:
			var box := TokenRig.chain(root, gi) * (gi as MeshInstance3D).mesh.get_aabb()
			out = box if first else out.merge(box)
			first = false
	return out


## The shared token look: a cool rim on every painted surface (ART_DIRECTION section 8); unlit parts stay unlit.
static func _fix_materials(mi: MeshInstance3D) -> void:
	if mi.mesh == null:
		return
	for s in mi.mesh.get_surface_count():
		var m := mi.get_active_material(s)
		if m is BaseMaterial3D:
			var bm := m as BaseMaterial3D
			if bm.shading_mode != BaseMaterial3D.SHADING_MODE_UNSHADED:
				bm.rim_enabled = true
				bm.rim = 0.35
				bm.rim_tint = 0.55
			if bm.resource_name.contains("back_patch") and not bm.vertex_color_use_as_albedo:
				bm = bm.duplicate()
				bm.vertex_color_use_as_albedo = true
				mi.set_surface_override_material(s, bm)


## A static painted-metal pawn for tokens without a model (monsters until they have one).
func _build_pawn(color: Color) -> void:
	model_root = Node3D.new()
	model_root.name = "Pawn"
	gait.add_child(model_root)
	var paint := StandardMaterial3D.new()
	paint.albedo_color = color.lerp(Color(0.35, 0.33, 0.32), 0.35)
	paint.roughness = 0.42
	paint.metallic = 0.35
	paint.rim_enabled = true
	paint.rim = 0.4
	var dark := StandardMaterial3D.new()
	dark.albedo_color = color.darkened(0.6)
	dark.roughness = 0.5
	var h := height_m
	var w := base_r / 0.64
	var body := CylinderMesh.new()
	body.top_radius = 0.16 * w
	body.bottom_radius = 0.42 * w
	body.height = h * 0.62
	_pawn_part(body, paint, Vector3(0, h * 0.31, 0))
	var collar := TorusMesh.new()
	collar.inner_radius = 0.12 * w
	collar.outer_radius = 0.28 * w
	_pawn_part(collar, dark, Vector3(0, h * 0.64, 0))
	var head := SphereMesh.new()
	head.radius = 0.2 * w
	head.height = 0.42 * w
	_pawn_part(head, paint, Vector3(0, h * 0.64 + 0.2 * w, 0))
	var eyes := BoxMesh.new()
	eyes.size = Vector3(0.22 * w, 0.05 * w, 0.06 * w)
	var glow := StandardMaterial3D.new()
	glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glow.albedo_color = Color(1.0, 0.45, 0.2) * 3.0
	_pawn_part(eyes, glow, Vector3(0, h * 0.64 + 0.22 * w, 0.17 * w))


func _pawn_part(mesh: Mesh, mat: Material, pos: Vector3) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	_layer(mi)
	model_root.add_child(mi)
	meshes.append(mi)


func _build_labels() -> void:
	name_label = Label3D.new()
	name_label.name = "Name"
	name_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	name_label.fixed_size = true
	name_label.pixel_size = 0.00075
	name_label.font_size = 30
	name_label.outline_size = 10
	name_label.outline_modulate = Color(0.04, 0.03, 0.06, 0.9)
	name_label.modulate = Color(0.97, 0.92, 0.82)
	name_label.no_depth_test = true
	name_label.render_priority = 10
	name_label.outline_render_priority = 9
	name_label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	add_child(name_label)
	cond_label = Label3D.new()
	cond_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	cond_label.fixed_size = true
	cond_label.pixel_size = 0.00075
	cond_label.font_size = 22
	cond_label.outline_size = 8
	cond_label.outline_modulate = Color(0.04, 0.03, 0.06, 0.9)
	cond_label.modulate = Color(1.0, 0.72, 0.35)
	cond_label.no_depth_test = true
	cond_label.render_priority = 10
	cond_label.outline_render_priority = 9
	cond_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	add_child(cond_label)
	var quad := QuadMesh.new()
	quad.size = Vector2(0.03, 0.0036)   # per metre from the camera (the shader keeps it a fixed size)
	var hm := ShaderMaterial.new()
	hm.shader = HP_BAR
	hm.render_priority = 10
	hp_bar = MeshInstance3D.new()
	hp_bar.extra_cull_margin = 4.0
	hp_bar.mesh = quad
	hp_bar.material_override = hm
	hp_bar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_layer(hp_bar)
	add_child(hp_bar)


# ------------------------------------------------------------------------------------------------ state

## Shows the token as `viewer` may see it (HP by permission). Positions glide unless a path is playing.
func refresh(token: Dictionary, viewer: String, is_dm: bool) -> void:
	var moved := TableData.token_pos(token).distance_to(TableData.token_pos(tok)) > 1e-4
	tok = token.duplicate(true)
	if moved and _path.is_empty():
		_path = [_world(TableData.token_pos(tok))]
		_speed = 6.0
	var elev_m := float(tok.get("elevation", 0.0)) * TableGrid.FEET_TO_M
	var tw := create_tween()
	tw.tween_property(figure, "position:y", BASE_H + elev_m, 0.4).set_trans(Tween.TRANS_SINE)
	_update_stand(elev_m)
	var top := BASE_H + elev_m + height_m
	name_label.text = String(tok.get("name", ""))
	name_label.position.y = top + 0.42
	var conds: Array = tok.get("conditions", [])
	var names := PackedStringArray()
	for c: Variant in conds:
		names.append(String(c).capitalize())
	cond_label.text = " · ".join(names)
	cond_label.position.y = top + 0.32
	var hp: Dictionary = tok.get("hp", {}) if tok.get("hp") is Dictionary else {}
	var show_hp := not hp.is_empty() and int(hp.get("max", 0)) > 0 and _may_see_hp(viewer, is_dm)
	hp_bar.visible = show_hp
	if show_hp:
		var mx := float(hp.get("max", 1))
		var mat: ShaderMaterial = hp_bar.material_override
		mat.set_shader_parameter("fill", clampf(float(hp.get("cur", 0)) / mx, 0.0, 1.0))
		mat.set_shader_parameter("temp", clampf(float(hp.get("temp", 0)) / mx, 0.0, 1.0))
		hp_bar.position.y = top + 0.22
	_update_light()
	if _path.is_empty():
		_facing_yaw = _yaw_for(float(tok.get("facing", 90.0)))


func _may_see_hp(viewer: String, is_dm: bool) -> bool:
	if is_dm:
		return true
	match String(tok.get("hp_visible", "owner")):
		"all":
			return true
		"party":
			return not viewer.is_empty()
		"owner":
			return String(tok.get("owner", "")) == viewer
	return false


func _update_stand(elev_m: float) -> void:
	if elev_m <= 0.01:
		if stand != null:
			stand.visible = false
			height_label.visible = false
		return
	if stand == null:
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.025
		cyl.bottom_radius = 0.035
		cyl.height = 1.0
		var acrylic := StandardMaterial3D.new()
		acrylic.albedo_color = Color(0.75, 0.85, 1.0, 0.35)
		acrylic.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		acrylic.roughness = 0.05
		acrylic.rim_enabled = true
		stand = MeshInstance3D.new()
		stand.mesh = cyl
		stand.material_override = acrylic
		stand.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_layer(stand)
		add_child(stand)
		height_label = Label3D.new()
		height_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		height_label.fixed_size = true
		height_label.pixel_size = 0.00075
		height_label.font_size = 22
		height_label.outline_size = 8
		height_label.modulate = Color(0.7, 0.85, 1.0)
		height_label.no_depth_test = true
		add_child(height_label)
	stand.visible = true
	height_label.visible = true
	stand.scale.y = elev_m
	stand.position.y = BASE_H + elev_m * 0.5
	height_label.text = "%d ft" % roundi(elev_m / TableGrid.FEET_TO_M)
	height_label.position = Vector3(base_r * 0.9, BASE_H + elev_m * 0.5, 0)


func _update_light() -> void:
	var l: Variant = tok.get("light", {})
	var on := l is Dictionary and float((l as Dictionary).get("dim", 0)) > 0.0 and bool((l as Dictionary).get("enabled", true))
	if not on:
		if carried != null:
			carried.visible = false
			_flame.visible = false
		return
	var d: Dictionary = l
	if carried == null:
		carried = OmniLight3D.new()
		carried.name = "Carried"
		carried.shadow_enabled = true
		carried.light_size = 0.1
		carried.light_volumetric_fog_energy = 1.0
		figure.add_child(carried)
		var card := QuadMesh.new()
		card.size = Vector2(0.15, 0.28)
		var fm := ShaderMaterial.new()
		fm.shader = FLAME
		fm.set_shader_parameter("energy", 1.35)
		fm.set_shader_parameter("seed", float(hash(id) % 97))
		_flame = MeshInstance3D.new()
		_flame.name = "Flame"
		_flame.mesh = card
		_flame.material_override = fm
		_flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_layer(_flame)
		figure.add_child(_flame)
		if skel != null:
			_hand = TokenRig.find_bone(skel, "LeftHand")
	carried.visible = true
	_flame.visible = true
	var col := Color.from_string(String(d.get("color", "ffa552")), Color(1.0, 0.65, 0.32))
	carried.light_color = col
	(_flame.material_override as ShaderMaterial).set_shader_parameter("color", col.lerp(Color(1.0, 0.6, 0.25), 0.3))
	carried.omni_range = float(d.get("dim", 40)) * TableGrid.FEET_TO_M * 1.15
	carried.omni_attenuation = 0.9
	_carried_base = 0.9 + float(d.get("bright", 20)) * TableGrid.FEET_TO_M * 0.12
	carried.light_energy = _carried_base
	_place_flame()


## Keeps the carried flame in the figure's hand (or beside it for pawns), the light just above it.
func _place_flame() -> void:
	if _flame == null:
		return
	var at := Vector3(-0.32, height_m * 0.72, 0.28)
	if skel != null and _hand >= 0:
		at = figure.to_local((skel.global_transform * skel.get_bone_global_pose(_hand)).origin)
	_flame.position = at + Vector3(0, 0.12, 0)
	# the light sits a little out from the body so it lights the figure without burning out its shoulder
	var out := Vector3(at.x, 0.0, at.z)
	out = out.normalized() if out.length() > 0.05 else Vector3(0, 0, 1)
	carried.position = at + out * 0.35 + Vector3(0, 0.25, 0)


# ------------------------------------------------------------------------------------------------ interaction

func set_selected(on: bool) -> void:
	selected = on
	if _outline == null:
		_outline = ShaderMaterial.new()
		_outline.shader = OUTLINE
	var k := model_root.scale.x if model_root != null else 1.0
	if model_root != null and model_root.basis.get_scale().x > 0.0:
		k = model_root.basis.get_scale().x
	_outline.set_shader_parameter("model_scale", maxf(k, 0.001))
	_outline.set_shader_parameter("color", Color.from_string(String(tok.get("color", "ffd27a")), Color(1.0, 0.82, 0.45)).lerp(Color.WHITE, 0.45))
	_apply_overlays()
	_update_ring()


## The see-through-walls silhouette always; the outline chained in front of it while selected.
func _apply_overlays() -> void:
	var over: Material = _xray
	if selected and _outline != null:
		_outline.next_pass = _xray
		over = _outline
	for gi in meshes:
		gi.material_overlay = over


func set_hovered(on: bool) -> void:
	hovered = on
	_update_ring()


## Lit up red while an area template covers it (the automatic target list, shown on the board).
func set_targeted(on: bool) -> void:
	targeted = on
	_update_ring()


func _update_ring() -> void:
	var own := Color.from_string(String(tok.get("color", "e3ac5c")), Color(0.9, 0.7, 0.4))
	ring_mat.set_shader_parameter("color", Color(1.0, 0.25, 0.18) if targeted else own)
	ring_mat.set_shader_parameter("pulse", 1.0 if selected or targeted else (0.5 if hovered else 0.0))
	ring_mat.set_shader_parameter("energy", 3.0 if targeted else (2.6 if selected else (2.0 if hovered else 1.4)))


## Plays a move along world-space points (from the move event), then settles facing `final_facing`.
func walk_path(points: Array[Vector3], cells: int) -> void:
	_path = points.duplicate()
	var run := cells >= 3
	_move_slot = "run" if run else "walk"
	_speed = 5.2 if run else 2.4
	_speed *= clampf(sqrt(height_m / 1.8), 0.7, 1.2)
	_look_for_clips()
	if steps_procedurally():
		return
	player.play(StringName(_move_slot), 0.2)
	# feet keep pace with the board; a borrowed walk hurrying through a run is capped so it doesn't flail
	player.speed_scale = clampf(_speed / maxf(float(_anim_speeds.get(_move_slot, _speed)), 0.1), 0.3, 2.4)


## True while this token moves with no walk/run clip: it then bobs and sways in step instead of gliding.
func steps_procedurally() -> bool:
	return not (animated and player.has_animation(StringName(_move_slot)))


## Walk/run clips added since this token was built (TokenRig looks again now and then) start being used.
func _look_for_clips() -> void:
	if _lib_args.is_empty() or player == null:
		return
	for i: int in [0, 3, 4]:
		if not is_instance_valid(_lib_args[i]):
			return
	var r: TokenRig = _lib_args[0]
	var root: Node3D = _lib_args[3]
	var sk: Skeleton3D = _lib_args[4]
	var face: Basis = _lib_args[5]
	r.library_for(String(_lib_args[1]), String(_lib_args[2]), root, sk, face)
	_borrow_speeds()


## A borrowed clip (a walk standing in for a run) is paced at the speed it was made for.
func _borrow_speeds() -> void:
	if _lib == null:
		return
	var sp: Dictionary = {}
	if not _lib_args.is_empty() and is_instance_valid(_lib_args[0]):
		sp = (_lib_args[0] as TokenRig).data.get("speeds", {})
	var scale_h := height_m / float(sp.get("reference_height_m", 1.8))
	_anim_speeds = {"walk": float(sp.get("walk_mps", 1.35)) * scale_h, "run": float(sp.get("run_mps", 3.9)) * scale_h}
	var borrowed: Dictionary = _lib.get_meta(&"borrowed", {})
	for slot: Variant in borrowed:
		_anim_speeds[String(slot)] = _anim_speeds.get(String(borrowed[slot]), _anim_speeds[String(slot)])


## The step bob and sway for a token moving without a walk/run clip: a little lift each step, a side-to-side
## roll and a slight lean into the move, faded in and out so starting and stopping stay smooth.
func _update_gait(delta: float) -> void:
	var want := 1.0 if is_moving() and steps_procedurally() else 0.0
	_gait_w = move_toward(_gait_w, want, delta * 6.0)
	if _gait_w <= 0.0:
		if gait.transform != Transform3D.IDENTITY:
			gait.transform = Transform3D.IDENTITY
		return
	var size_k := clampf(height_m / 1.8, 0.4, 3.0)
	var stride := (1.05 if _move_slot == "run" else 0.72) * size_k
	_step += delta * _speed / maxf(stride, 0.05)
	var phase := _step * PI
	var lift := absf(sin(phase)) * (0.06 if _move_slot == "run" else 0.035) * size_k
	var roll := sin(phase) * (0.05 if _move_slot == "run" else 0.07)
	var lean := 0.1 if _move_slot == "run" else 0.045
	gait.position = Vector3(0.0, lift * _gait_w, 0.0)
	gait.rotation = Vector3(lean * _gait_w, 0.0, roll * _gait_w)


func is_moving() -> bool:
	return not _path.is_empty()


func _process(delta: float) -> void:
	_t += delta
	if not _path.is_empty():
		var target: Vector3 = _path[0]
		var to := target - position
		to.y = 0.0
		var step := _speed * delta
		if to.length() <= step:
			position = Vector3(target.x, 0.0, target.z)
			_path.pop_front()
			if _path.is_empty():
				_settle()
		else:
			var dir := to.normalized()
			position += dir * step
			_facing_yaw = atan2(dir.x, dir.z)
	figure.rotation.y = lerp_angle(figure.rotation.y, _facing_yaw, clampf(delta * (14.0 if is_moving() else 6.0), 0.0, 1.0))
	_update_gait(delta)
	if _xray != null:
		_xray.set_shader_parameter("self_center", global_position)
		_xray.set_shader_parameter("self_radius", maxf(base_r * 1.15, height_m * 0.45))
		_xray.set_shader_parameter("self_top", BASE_H + float(tok.get("elevation", 0.0)) * TableGrid.FEET_TO_M + height_m * 1.2)
	if carried != null and carried.visible:
		carried.light_energy = _carried_base * (1.0 + (sin(_t * 11.0) * 0.5 + sin(_t * 27.0) * 0.3 + sin(_t * 3.1) * 0.2) * 0.07)
		_place_flame()


func _settle() -> void:
	_facing_yaw = _yaw_for(float(tok.get("facing", 90.0)))
	if animated:
		player.speed_scale = 1.0
		player.play(&"idle", 0.35)
	arrived.emit(id)


## Picking without physics: the distance from a ray to this token's upright cylinder.
func hit_distance(from: Vector3, dir: Vector3) -> float:
	var top := BASE_H + float(tok.get("elevation", 0.0)) * TableGrid.FEET_TO_M + height_m
	var best := INF
	var steps := 12
	for i in steps + 1:
		var y := top * float(i) / float(steps)
		if absf(dir.y) < 1e-5:
			continue
		var t := (y - from.y) / dir.y
		if t < 0.0:
			continue
		var p := from + dir * t
		var d := Vector2(p.x - position.x, p.z - position.z).length()
		if d <= maxf(base_r, 0.45):
			best = minf(best, t)
	return best
