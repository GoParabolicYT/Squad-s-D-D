class_name TokenView
extends Node3D
## One token on the board (Phase 7.6): the painted miniature on a round base with a glowing player-colour
## ring and a contact shadow, a nameplate, condition tags, an HP bar shown by permission, a clear flight
## stand with a height tag for flyers, the light it carries, and an outline only while selected.
## It walks its path with real walk/run animations (TokenRig) and stands on the board, never floating.

signal arrived(id: String)
## The real model replaced the stand-in pawn (stream_model).
signal model_ready(id: String)

const RING := preload("res://game/table/shaders/ring.gdshader")
const OUTLINE := preload("res://game/table/shaders/outline.gdshader")
const HP_BAR := preload("res://game/table/shaders/hp_bar.gdshader")
const XRAY := preload("res://game/table/shaders/xray.gdshader")
const FLAME := preload("res://game/table/shaders/flame.gdshader")
const ROSTER := "res://assets/characters/party_roster.json"
const TOKEN_LAYER := 2
const BASE_H := 0.09

static var _roster: Dictionary = {}
static var _swap_frame := -1           # the frame a streamed model last swapped in (one per frame)
static var _shimmer: ShaderMaterial    # the "still loading" sweep, ModelShare's look
## Shared campaign models (asset://<sha256>) opened off the main thread (CampaignAssets.scene_from_glb_async),
## kept in memory only until the table closes (clear_shared): every token with that model instances it.
static var _shared_scenes: Dictionary = {}   # sealed sha256 -> PackedScene
static var _shared_opening: Dictionary = {}  # sha256 -> true while a worker opens it
static var _shared_failed: Dictionary = {}   # sha256 -> true: it couldn't be opened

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
## The idle the token stands in: "" (idle), or a pose such as "sleep", "sit_idle", "crouch", "throne".
var pose := ""
## In a fight that's on: the token stands ready (idle) whatever its pose was (QO-001: a sleeping goblin
## wakes when the fight starts; the DM's table also clears the pose itself).
var in_fight := false
## Defeated: it lies where it fell (the death clip's last frame, or laid flat when there's no clip).
var down := false
var _acting := ""               # the one-off clip playing ("attack", "hit"...), "" when none
var _clip_names: Dictionary = {}  # slot -> the model's own clip name (monsters ship their own clips)
var _model_xf := Transform3D.IDENTITY
var _lie_w := 0.0               # 0 standing .. 1 lying on its back (procedural, when there's no clip)
var _lie_target := 0.0
var _flinch := 0.0              # seconds left of a procedural flinch (a hit with no clip)
var _variant_sig := ""          # the variant last put on (TokenVariant)
var _variant_undo: Dictionary = {}
var _skel_scale_m := 1.0        # metres per skeleton unit (hand props are built in metres)
var _lunge := 0.0               # seconds left of a procedural lunge (an attack with no clip)
## Load the model on background threads (TableView sets it before setup): a shimmering pawn stands in
## until the model and its clips have loaded, then the model swaps in, one token per frame.
var stream_model := false
var _pending := ""              # the model path still loading ("" = none)
var _pending_rig: TokenRig
var _pending_files: PackedStringArray = []
var _pending_sha := ""           # a shared campaign model (ModelShare) still on its way ("" = none)
var _shared_arrived := false      # its file is (or may be) on this PC: open it (on a worker) and swap it in
var _pending_campaign := false    # _pending is a DM-pack campaign model read by CampaignAssets on a worker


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
	var shared: Node3D = _shared_now() if ModelShare.is_shared(tok) else null
	if shared != null:
		# a campaign model the DM's PC sent sealed (ModelShare): every PC, the installed game too
		_build_model_node(shared, "asset:" + AssetRef.hash_of(model), rig)
	elif ModelShare.is_shared(tok):
		# on its way over the network, or opening on a worker thread: a shimmering pawn until it's ready
		_build_pawn(Color.from_string(String(tok.get("color", "c94f3c")), Color(0.8, 0.3, 0.25)))
		if stream_model or ModelShare.pending(tok, _assets()):
			_wait_for_shared(rig)
	elif not path.is_empty() and ResourceLoader.exists(path) and stream_model:
		_pending = path
		_pending_rig = rig
		_pending_files = _files_for(path, rig)
		for f: String in _pending_files:
			ModelStream.request(f)
		_build_pawn(Color.from_string(String(tok.get("color", "c94f3c")), Color(0.8, 0.3, 0.25)))
	elif not path.is_empty() and ResourceLoader.exists(path):
		_build_model(path, rig)
	elif not path.is_empty() and stream_model and CampaignAssets.is_campaign(path) and CampaignAssets.exists(path):
		# the DM's campaign models in an exported build, read from the DM pack on a worker thread (PERF-013)
		CampaignAssets.request(path)
		_pending = path
		_pending_rig = rig
		_pending_campaign = true
		_pending_files = []
		_build_pawn(Color.from_string(String(tok.get("color", "c94f3c")), Color(0.8, 0.3, 0.25)))
	elif not path.is_empty() and CampaignAssets.exists(path):
		# the DM's campaign models in an exported build: read from the DM pack (CampaignAssets)
		var inst := CampaignAssets.instantiate(path)
		if inst != null:
			_build_model_node(inst, path, rig)
		else:
			_build_pawn(Color.from_string(String(tok.get("color", "c94f3c")), Color(0.8, 0.3, 0.25)))
	else:
		_build_pawn(Color.from_string(String(tok.get("color", "c94f3c")), Color(0.8, 0.3, 0.25)))
	if model_root != null:
		_model_xf = model_root.transform
	_apply_variant()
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


## The files a model needs before it can stand on the board: the model and its idle, walk and run clips.
func _files_for(path: String, rig: TokenRig) -> PackedStringArray:
	var out: PackedStringArray = [path]
	if rig != null:
		for slot: String in ["idle", "walk", "run"]:
			var found := rig.resolve(String(tok.get("anim_set", "base_m")), slot)
			if not found.is_empty() and not out.has(String(found["path"])):
				out.append(String(found["path"]))
	return out


## Still standing in as a pawn while the model loads?
func model_pending() -> bool:
	return not _pending.is_empty()


## Waiting for a shared campaign model to arrive over the network (shimmering meanwhile)?
func shared_pending() -> bool:
	return not _pending_sha.is_empty()


static func _assets() -> AssetClient:
	return Net.assets if Net != null else null


func _wait_for_shared(rig: TokenRig) -> void:
	_pending_sha = AssetRef.hash_of(String(tok.get("model", "")))
	_pending_rig = rig
	# streamed (the table): look at once, the file may be on this PC already (then it opens on a worker)
	_shared_arrived = stream_model
	var client := _assets()
	if client != null and not client.ready.is_connected(_on_asset_ready):
		client.ready.connect(_on_asset_ready)


## The token's shared model right now, without waiting: opened already (by another token), or, when models
## aren't streamed (tests, a still render), opened here on the main thread. Null otherwise.
func _shared_now() -> Node3D:
	var sha := AssetRef.hash_of(String(tok.get("model", "")))
	if _shared_scenes.has(sha):
		return CampaignAssets.node_of(_shared_scenes[sha] as PackedScene)
	if not stream_model:
		return ModelShare.instantiate(tok, _assets())
	return null


## Forgets the shared models opened so far (the table closed). Opens still running finish into nothing.
static func clear_shared() -> void:
	for sha: String in _shared_opening.keys():
		CampaignAssets.scene_async_take(sha)
	_shared_scenes.clear()
	_shared_opening.clear()
	_shared_failed.clear()


func _on_asset_ready(sha: String) -> void:
	if sha == _pending_sha:
		_shared_arrived = true


## The shared model arrived: swap it in (one token per frame, like the streamed ones).
func _try_swap_shared() -> void:
	var frame := Engine.get_process_frames()
	if frame == _swap_frame:
		return
	var inst: Node3D = null
	if stream_model:
		inst = _open_shared_async()
		if inst == null:
			return
	else:
		_shared_arrived = false
		inst = ModelShare.instantiate(tok, _assets())
		if inst == null:
			if not ModelShare.pending(tok, _assets()):
				_give_up_shared()
			return
	_swap_frame = frame
	var key := "asset:" + _pending_sha
	_pending_sha = ""
	_shared_arrived = false
	_replace_model(func() -> void: _build_model_node(inst, key, _pending_rig))


## One step of opening the shared model off the main thread: the instance once it's open, else null (still
## on its way over the network, still opening on a worker, or it can't be opened: then the pawn stays).
## The sealed file is read and unsealed here (AES in native code, milliseconds); the glTF with its images is
## read on a worker (CampaignAssets.scene_from_glb_async, mipmaps made there too).
func _open_shared_async() -> Node3D:
	var sha := _pending_sha
	if _shared_scenes.has(sha):
		return CampaignAssets.node_of(_shared_scenes[sha] as PackedScene)
	if _shared_failed.has(sha):
		_give_up_shared()
		return null
	if _shared_opening.has(sha):
		if CampaignAssets.scene_async_ready(sha):
			_shared_opening.erase(sha)
			var scene := CampaignAssets.scene_async_take(sha)
			if scene != null:
				_shared_scenes[sha] = scene
			elif not _shared_scenes.has(sha):
				_shared_failed[sha] = true
		return null
	var client := _assets()
	var file := client.resolve(String(tok.get("model", ""))) if client != null else ""
	if file.is_empty() or not FileAccess.file_exists(file):
		_shared_arrived = false   # not here yet: Net.assets.ready wakes this token again
		if not ModelShare.pending(tok, client):
			_give_up_shared()
		return null
	var glb := ModelSeal.open(FileAccess.get_file_as_bytes(file), String(tok.get(ModelShare.KEY_FIELD, "")))
	if glb.is_empty():
		_shared_failed[sha] = true
		_give_up_shared()
		return null
	CampaignAssets.scene_from_glb_async(sha, glb)
	_shared_opening[sha] = true
	return null


## The shared model can't be had: the pawn stays, without the shimmer.
func _give_up_shared() -> void:
	_pending_sha = ""
	_shared_arrived = false
	_pending_rig = null
	_apply_overlays()


## Swaps the streamed model in once its files have loaded (at most one token per frame, so a full table
## arrives over a few frames instead of in one long freeze).
func _try_swap() -> void:
	var frame := Engine.get_process_frames()
	if frame == _swap_frame:
		return
	if _pending_campaign:
		if not CampaignAssets.is_ready(_pending):
			return
	for f: String in _pending_files:
		if not ModelStream.ready(f):
			return
	_swap_frame = frame
	var path := _pending
	_pending = ""
	_pending_files = []
	if _pending_campaign:
		_pending_campaign = false
		_replace_model(func() -> void: _build_campaign(path, _pending_rig))
		return
	_replace_model(func() -> void: _build_model(path, _pending_rig))


## A DM-pack campaign model, read already by a worker (CampaignAssets.request): instanced from its cache.
func _build_campaign(path: String, rig: TokenRig) -> void:
	var inst := CampaignAssets.instantiate(path)
	if inst == null:
		_build_pawn(Color.from_string(String(tok.get("color", "c94f3c")), Color(0.8, 0.3, 0.25)))
		return
	_build_model_node(inst, path, rig)


## Takes the stand-in pawn away and builds the real model with `build`, then puts back what depends on
## the model (variant, overlays, the carried flame, lying down).
func _replace_model(build: Callable) -> void:
	TokenVariant.clear(_variant_undo)
	_variant_undo = {}
	_variant_sig = ""
	if model_root != null:
		model_root.get_parent().remove_child(model_root)
		model_root.queue_free()
	model_root = null
	meshes.clear()
	skel = null
	player = null
	animated = false
	_clip_names.clear()
	_lib = null
	_lib_args = []
	build.call()
	_pending_rig = null
	if model_root != null:
		_model_xf = model_root.transform
	_apply_variant()
	if selected:
		set_selected(true)
	else:
		_apply_overlays()
	if _flame != null:
		_hand = TokenRig.find_bone(skel, "LeftHand") if skel != null else -1
		_place_flame()
	if down:
		down = false
		_lie_w = 0.0
		_lie_target = 0.0
		set_down(true, false)
	model_ready.emit(id)


func _build_model(path: String, rig: TokenRig) -> void:
	var ps := ModelStream.fetch(path) as PackedScene
	if ps == null:
		_build_pawn(Color.from_string(String(tok.get("color", "c94f3c")), Color(0.8, 0.3, 0.25)))
		return
	_build_model_node(ps.instantiate() as Node3D, path, rig)


## Stands an instanced model on the base: scaled to the token's height, facing +Z, on its feet, with its
## clips (its own, or the library's baked onto it). `path` keys the rig's library and finds a meta.json
## beside the file ("asset:<sha>" for shared models, which have none).
func _build_model_node(inst: Node3D, path: String, rig: TokenRig) -> void:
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
	holder.basis = face.scaled(Vector3.ONE * k)
	holder.position.y = -floor_y * k
	_model_xf = holder.transform
	_skel_scale_m = k * to_skel.basis.get_scale().x
	var own := TokenRig.find_class(inst, "AnimationPlayer") as AnimationPlayer
	if own != null and _use_own_clips(own, path):
		# the model ships its own clips (the campaign's monsters): they fit it better than any retarget
		player = own
	else:
		var lib := rig.library_for(path, String(tok.get("anim_set", "base_m")), inst, skel, face) if rig != null else AnimationLibrary.new()
		_lib = lib
		_lib_args = [rig, path, String(tok.get("anim_set", "base_m")), inst, skel, face] if rig != null else []
		if lib.get_animation_list().is_empty():
			if rig != null:
				rig.pose_static(inst, skel, face)
			return
		player = AnimationPlayer.new()
		player.name = "Anim"
		inst.add_child(player)
		player.add_animation_library(&"", lib)
	player.animation_finished.connect(_on_clip_done)
	animated = true
	var sp: Dictionary = rig.data.get("speeds", {}) if rig != null else {}
	var scale_h := height_m / float(sp.get("reference_height_m", 1.8))
	_anim_speeds = {"walk": float(sp.get("walk_mps", 1.35)) * scale_h, "run": float(sp.get("run_mps", 3.9)) * scale_h}
	_borrow_speeds()
	pose = String(tok.get("pose", ""))
	_play_rest(0.0)
	if player.current_animation_length > 0.0 and player.is_playing():
		player.seek(randf() * maxf(player.current_animation_length - 0.1, 0.0), true)


## Uses the model's own AnimationPlayer when it has an idle: its clips by name ("idle_loop" counts as
## "idle"), mapped by the clip_map in a meta.json beside the model when there is one.
func _use_own_clips(own: AnimationPlayer, path: String) -> bool:
	var names: Dictionary = {}
	for n: String in own.get_animation_list():
		names[n.get_file().trim_suffix("_loop")] = StringName(n)
	var meta := "" if path.begins_with("asset:") else path.get_base_dir().path_join("meta.json")
	if CampaignAssets.is_campaign(path) and not CampaignAssets.source_file(path).is_empty():
		meta = CampaignAssets.source_file(path).get_base_dir().path_join("meta.json")   # the DM pack's copy
	if FileAccess.file_exists(meta):
		var r := JsonUtil.read_file(meta)
		var cm: Variant = (r.value as Dictionary).get("clip_map", {}) if r.ok and r.value is Dictionary else {}
		if cm is Dictionary:
			for slot: Variant in cm:
				var want := String((cm as Dictionary)[slot]).trim_suffix("_loop")
				if names.has(want):
					_clip_names[String(slot)] = names[want]
	for key: Variant in names:
		if not _clip_names.has(String(key)):
			_clip_names[String(key)] = names[key]
	if not _clip_names.has("idle"):
		_clip_names.clear()
		return false
	for slot: String in ["walk", "run"]:
		if not _clip_names.has(slot) and _clip_names.has("walk" if slot == "run" else "run"):
			_clip_names[slot] = _clip_names["walk" if slot == "run" else "run"]
	return true


## The animation that plays `slot` on this token ("" when none): the model's own clip, the library's,
## or an extra slot (a pose, a fight move) baked now from the clips on this PC.
func clip_for(slot: String) -> StringName:
	if not animated or player == null:
		return &""
	if _clip_names.has(slot):
		return StringName(_clip_names[slot])
	if not _clip_names.is_empty():
		return &""
	if player.has_animation(StringName(slot)):
		return StringName(slot)
	if _lib != null and _lib_args.size() == 6 and is_instance_valid(_lib_args[0]) and is_instance_valid(_lib_args[3]) and is_instance_valid(_lib_args[4]):
		var r: TokenRig = _lib_args[0]
		if r.extra_clip(_lib, String(_lib_args[2]), slot, _lib_args[3] as Node3D, _lib_args[4] as Skeleton3D, _lib_args[5] as Basis):
			return StringName(slot)
	return &""


## The clip the token stands in: its pose (following TokenRig.POSE_FALLBACK when this PC has no clip for
## it), else idle. Value: [clip, lie flat] — "sleep" with no clip lays the figure on its back instead.
func _rest() -> Array:
	var p := "" if in_fight else pose
	var tried: Dictionary = {}
	while not p.is_empty() and not tried.has(p):
		tried[p] = true
		var c := clip_for(p)
		if c != &"":
			return [c, false]
		p = String(TokenRig.POSE_FALLBACK.get(p, ""))
	var lie := not in_fight and pose in ["sleep", "asleep", "sleeping", "lying", "prone"]
	return [clip_for("idle") if animated else &"", lie]


func _play_rest(blend: float) -> void:
	if down:
		return
	var r := _rest()
	_lie_target = 1.0 if bool(r[1]) else 0.0
	if not animated:
		return
	var clip: StringName = r[0]
	if clip == &"":
		return
	player.speed_scale = 1.0
	player.play(clip, blend)
	if bool(r[1]):
		player.seek(0.0, true)
		player.pause()


## Puts the token in or out of an active fight (TableView: a combatant while combat is on).
func set_in_fight(on: bool) -> void:
	if on == in_fight:
		return
	in_fight = on
	if _acting.is_empty():
		_play_rest(0.3)


## The poses this token's model can stand in: the standard list plus its own clips (monsters ship theirs).
func pose_choices() -> Array[String]:
	var out: Array[String] = []
	for p: Variant in TokenRig.POSES:
		out.append(String(p))
	for slot: Variant in _clip_names:
		var s := String(slot)
		if not out.has(s) and not (s in ["idle", "walk", "run", "death", "hit", "attack"]):
			out.append(s)
	return out


## The token's variant (TokenVariant: outfit and hair tint, something in the hand) on its model, redone
## when it changes. Pawns and models without a skeleton just skip what they can't show.
func _apply_variant() -> void:
	var sig := JsonUtil.stringify(tok.get("variant", ""))
	if sig == _variant_sig:
		return
	_variant_sig = sig
	TokenVariant.clear(_variant_undo)
	_variant_undo = {}
	var sp := TokenVariant.spec(tok.get("variant", ""))
	if sp.is_empty() or meshes.is_empty():
		return
	_variant_undo = TokenVariant.apply(sp, meshes, skel, _skel_scale_m)


## A moment in a fight: "attack", "shoot", "cast", "hit", "death" or "roar", turned to face `toward` (a
## board point) when given. The clip plays once and the token goes back to its idle or pose; death holds
## its last frame. With no clip it still reads: a lunge, a flinch, or a fall onto its back. Presentation only.
func act(slot: String, toward: Vector3 = Vector3.INF) -> bool:
	if down:
		return false
	if toward != Vector3.INF:
		var d := toward - global_position if is_inside_tree() else toward - position
		d.y = 0.0
		if d.length() > 0.05:
			_facing_yaw = atan2(d.x, d.z)
	if slot == "death":
		down = true
	var clip := clip_for(slot)
	if clip == &"" and slot == "shoot":
		clip = clip_for("attack")
	if clip == &"" and slot == "cast":
		clip = clip_for("roar")
	if clip != &"" and not is_moving():
		_acting = slot
		player.speed_scale = _act_speed(slot, clip)
		player.play(clip, 0.12)
		return true
	match slot:
		"death":
			_lie_target = 1.0
		"hit":
			_flinch = 0.4
		_:
			_lunge = 0.5
	return false


## Blows at the table finish in about ATTACK_SECONDS whatever the clip's length (rounds of 12 to 18 enemies):
## a longer attack or shoot clip plays faster, never slower, and never past 3x. Every other moment plays at 1x.
const ATTACK_SECONDS := 1.1
const ATTACK_SLOTS := ["attack", "shoot"]


func _act_speed(slot: String, clip: StringName) -> float:
	if not (slot in ATTACK_SLOTS) or player == null or not player.has_animation(clip):
		return 1.0
	var length := player.get_animation(clip).length
	return clampf(length / ATTACK_SECONDS, 1.0, 3.0)


## Defeated or back up. `animate` plays the fall (death clip); otherwise it's simply lying there (a token
## built already dead). Revived tokens stand back up into their idle.
func set_down(on: bool, animate: bool) -> void:
	if on == down:
		return
	if on and animate:
		# a beat later, so the blow that felled it lands first
		if is_inside_tree():
			get_tree().create_timer(0.35).timeout.connect(func() -> void:
				if not down:
					act("death"))
		else:
			act("death")
		return
	down = on
	if on:
		var c := clip_for("death")
		if c != &"":
			player.play(c)
			player.seek(player.current_animation_length, true)
		else:
			_lie_target = 1.0
			_lie_w = 1.0
		return
	_acting = ""
	_lie_target = 0.0
	_play_rest(0.3)


## Whether a token record reads as defeated on its own: the dead or unconscious condition, or no hit points left.
static func looks_down(token: Dictionary) -> bool:
	for c: Variant in token.get("conditions", []):
		if String(c) in ["dead", "unconscious"]:
			return true
	var hp: Dictionary = token.get("hp", {}) if token.get("hp") is Dictionary else {}
	return int(hp.get("max", 0)) > 0 and int(hp.get("cur", 1)) <= 0


func _on_clip_done(_anim: StringName) -> void:
	if _acting.is_empty() or down:
		return
	_acting = ""
	if not is_moving():
		_play_rest(0.25)


## The procedural body moves: lying flat, a flinch back, a lunge forward (tilting the model on its feet).
func _update_body(delta: float) -> void:
	if model_root == null:
		return
	_lie_w = move_toward(_lie_w, _lie_target, delta * 2.2)
	var tilt := 0.0
	if _flinch > 0.0:
		_flinch = maxf(_flinch - delta, 0.0)
		tilt -= sin((1.0 - _flinch / 0.4) * PI) * 0.28
	if _lunge > 0.0:
		_lunge = maxf(_lunge - delta, 0.0)
		tilt += sin((1.0 - _lunge / 0.5) * PI) * 0.22
	if _lie_w <= 0.0 and tilt == 0.0:
		if model_root.transform != _model_xf:
			model_root.transform = _model_xf
		return
	var lie := ease(_lie_w, -1.8)
	var lift := 0.07 * height_m * lie   # the back's depth, so the body lies on the floor rather than in it
	model_root.transform = Transform3D(Basis(Vector3.RIGHT, -PI * 0.5 * lie + tilt), Vector3(0.0, lift, 0.0)) * _model_xf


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
	if _path.is_empty() and _acting.is_empty():
		_facing_yaw = _yaw_for(float(tok.get("facing", 90.0)))
	_apply_variant()
	var want_pose := String(tok.get("pose", ""))
	if want_pose != pose:
		pose = want_pose
		if _path.is_empty() and _acting.is_empty():
			_play_rest(0.3)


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
	if not _pending.is_empty() or not _pending_sha.is_empty():
		if _shimmer == null:
			var sh := Shader.new()
			sh.code = ModelShare.SHIMMER_SHADER
			_shimmer = ShaderMaterial.new()
			_shimmer.shader = sh
		over = _shimmer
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
	_acting = ""
	if steps_procedurally() or down:
		return
	player.play(clip_for(_move_slot), 0.2)
	# feet keep pace with the board; a borrowed walk hurrying through a run is capped so it doesn't flail
	player.speed_scale = clampf(_speed / maxf(float(_anim_speeds.get(_move_slot, _speed)), 0.1), 0.3, 2.4)


## True while this token moves with no walk/run clip: it then bobs and sways in step instead of gliding.
func steps_procedurally() -> bool:
	return not down and not (animated and clip_for(_move_slot) != &"")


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
	if figure == null:
		return
	if not _pending.is_empty():
		_try_swap()
	elif _shared_arrived:
		_try_swap_shared()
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
	_update_body(delta)
	if _xray != null:
		_xray.set_shader_parameter("self_center", global_position)
		_xray.set_shader_parameter("self_radius", maxf(base_r * 1.15, height_m * 0.45))
		_xray.set_shader_parameter("self_top", BASE_H + float(tok.get("elevation", 0.0)) * TableGrid.FEET_TO_M + height_m * 1.2)
	if carried != null and carried.visible:
		carried.light_energy = _carried_base * (1.0 + (sin(_t * 11.0) * 0.5 + sin(_t * 27.0) * 0.3 + sin(_t * 3.1) * 0.2) * 0.07)
		_place_flame()


func _settle() -> void:
	_facing_yaw = _yaw_for(float(tok.get("facing", 90.0)))
	_play_rest(0.35)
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
