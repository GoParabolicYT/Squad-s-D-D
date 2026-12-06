class_name TokenRig
extends Node3D
## Turns Mixamo clips into animations for Lantern's character models (Phase 7.7), baked once per model.
##
## Our Tripo models (bones "mixamorig_*", a Z-up skeleton inside rotated nodes) and the Mixamo FBX clips
## (bones "mixamorig1_*", Y-up) disagree on names and axes, so bones are matched by name without the prefix
## and each bone's world rotation away from the T-pose is carried across (the method of
## showcase/pose_retarget.gd, copied here and extended):
##     target_world = (source_pose_world * source_rest_world^-1) * align * target_rest_world
## `align` swings each target bone onto the clip's rest direction first, since the rest poses differ.
## Every frame is baked into an ordinary Animation (rotation tracks + the hips' height), so playing it costs
## no more than any imported clip. The hips also carry the feet back onto the ground each frame.
##
## This node also holds the loaded clip scenes, hidden far below the table, which is why it's a Node3D.

const DATA := "res://game/table/data/token_animations.json"
## The animation library's catalogue (which pack and file every clip comes from), used to find stand-in
## walk and run clips when a set's own aren't on this PC.
const LIBRARY := "res://assets/animations/animation_library.json"
const MOVE_SLOTS := {"walk": ["move.walk.f", "move.walk.f.v2"], "run": ["move.run.f", "move.run.f.v2"]}
## Words that make a walk/run-looking file name the wrong kind of move for a token crossing the board.
const NOT_FORWARD := ["back", "backward", "left", "right", "strafe", "crouch", "crouched", "stop", "jump", "land", "aim", "turn", "sneaking", "injured", "start"]
## A library missing its walk or run looks again this often (ms), so clips added while Lantern runs are used.
const LOOK_AGAIN_MS := 15000
## Clips beyond idle/walk/run, baked the first time a token needs them (a pose, a blow in a fight): the slot ->
## the animation library's slots that can play it, best first.
const EXTRA_SLOTS := {
	"attack": ["attack.slash", "attack.horizontal", "attack.basic", "attack.overhead", "attack.combo", "attack.punch", "attack.claw", "attack.slam"],
	"shoot": ["ranged.release", "magic.bolt_1h", "attack.basic"],
	"cast": ["magic.cast_1h", "magic.bolt_1h", "magic.cast_2h", "magic.bolt_2h", "magic.cast_armed", "magic.cast_quick", "magic.area"],
	"hit": ["hit.react", "hit.small.front", "hit.large.front", "hit.large.gut"],
	"death": ["death.f", "death.b", "death.collapse", "death.armed", "death.heavy", "death.alt"],
	"roar": ["taunt.roar", "taunt.battlecry", "taunt.scream"],
	"crouch": ["crouch.idle"],
	"kneel": ["interact.kneel"],
	"sit_idle": [],
	"sleep": [],
}
## Played once (death then holds its last frame); every other extra slot loops.
const ONE_SHOT := ["attack", "shoot", "cast", "hit", "death", "roar", "kneel"]
## Clip-folder file-name words for poses the library has no clip for.
const POSE_WORDS := {"sleep": ["sleeping", "sleep", "lying", "laying"], "sit_idle": ["sitting", "sit", "seated"],
	"crouch": ["crouch", "crouching", "crouched"], "kneel": ["kneel", "kneeling"]}
## A token "pose" with no clip on this PC tries the next one, then plain idle.
const POSE_FALLBACK := {"throne": "sit_throne", "sit_throne": "sit_idle", "sit": "sit_idle", "sitting": "sit_idle", "sit_idle": "crouch",
	"asleep": "sleep", "sleeping": "sleep", "lying": "sleep", "kneel": "crouch", "crouch_idle": "crouch", "crouching": "crouch",
	"feed": "crouch_idle", "pounce": "crouch_idle", "shoot_bow": "draw_bow"}
## The poses the DM's picker offers (a model's own clips add theirs): "" stands idle.
const POSES := ["", "sleep", "sit_idle", "sit_throne", "crouch_idle", "kneel", "feed", "draw_bow", "shoot_bow", "strike_gong", "pounce", "wake"]
const AIM_CHILD := {"Hips": "", "Spine2": "Neck", "Head": "HeadTop_End", "LeftHand": "LeftHandMiddle1", "RightHand": "RightHandMiddle1"}
const FEET := ["LeftToeBase", "RightToeBase", "LeftFoot", "RightFoot"]
const FPS := 30.0

var data: Dictionary = {}
var _clips: Dictionary = {}     # clip path -> {"node", "skel", "anim"} or {} when missing
var _libs: Dictionary = {}      # model key + set -> AnimationLibrary
var _looked: Dictionary = {}    # model key + set -> Time.get_ticks_msec() of the last look for missing slots
static var _library: Dictionary = {}
static var _told: Dictionary = {}   # "set|slot" -> what the log last said, so each choice is logged once


func _ready() -> void:
	visible = false
	position = Vector3(0, -200, 0)
	if data.is_empty():
		load_data()


func load_data() -> void:
	var r := JsonUtil.read_file(DATA)
	data = r.value if r.ok and r.value is Dictionary else {}


static func short_name(bone: String) -> String:
	if bone.begins_with("mixamorig"):
		var cut := bone.find("_")
		if cut < 0:
			cut = bone.find(":")
		return bone.substr(cut + 1) if cut >= 0 else bone
	return bone


static func find_class(n: Node, cls: String) -> Node:
	if n.is_class(cls):
		return n
	for c in n.get_children():
		var r := find_class(c, cls)
		if r != null:
			return r
	return null


static func find_bone(skel: Skeleton3D, short: String) -> int:
	for i in skel.get_bone_count():
		if short_name(skel.get_bone_name(i)) == short:
			return i
	return -1


## The path of a clip by name, searching the clip folders; "" when it isn't on this PC.
func clip_path(clip: String) -> String:
	for dir: Variant in clip_dirs():
		var p := String(dir) + clip + ".fbx"
		if ResourceLoader.exists(p) or FileAccess.file_exists(p):
			return p
	return ""


func clip_dirs() -> Array:
	return data.get("clip_dirs", ["res://showcase/mixamo_local/"])


## Which clip plays `slot` ("idle", "walk" or "run") for a set on this PC: {"path", "clip", "via"} or {}.
## In order: the set's own clips (token_animations.json, then the fallback set's); for walk and run, the
## animation library's forward walk/run clips (this set first, then base locomotion, then any set) under
## their local file names; then any walk/run-like file in the clip folders.
func resolve(set_id: String, slot: String) -> Dictionary:
	for clip: Variant in clips_for(set_id, slot):
		var p := clip_path(String(clip))
		if not p.is_empty():
			return {"path": p, "clip": String(clip), "via": "set"}
	if not MOVE_SLOTS.has(slot) and not EXTRA_SLOTS.has(slot):
		return {}
	for clip: String in library_clips(set_id, slot):
		var p := clip_path(clip)
		if not p.is_empty():
			return {"path": p, "clip": clip, "via": "library"}
	if not MOVE_SLOTS.has(slot) and not POSE_WORDS.has(slot):
		return {}
	for clip: String in folder_clips(slot):
		var p := clip_path(clip)
		if not p.is_empty():
			return {"path": p, "clip": clip, "via": "folder"}
	return {}


## The local file names (no extension) of the library's forward walk or run clips, best first.
func library_clips(set_id: String, slot: String) -> Array[String]:
	if _library.is_empty():
		var r := JsonUtil.read_file(LIBRARY)
		_library = r.value if r.ok and r.value is Dictionary else {"animations": []}
	var order: Array[String] = [set_id, String(data.get("fallback", "base_m")), "base_m", "base_f", "adventure", "unarmed"]
	var ranked: Array[Array] = []
	for a: Variant in _library.get("animations", []):
		if not (a is Dictionary):
			continue
		var anim: Dictionary = a
		var want: Array = MOVE_SLOTS.get(slot, EXTRA_SLOTS.get(slot, []))
		var src: Dictionary = anim.get("source", {}) if anim.get("source") is Dictionary else {}
		if not (String(anim.get("slot", "")) in want) or src.is_empty():
			continue
		var rank := order.find(String(anim.get("set", "")))
		ranked.append([rank if rank >= 0 else order.size(), want.find(String(anim["slot"])), local_name(String(src.get("pack", "")), String(src.get("file", "")))])
	ranked.sort_custom(func(x: Array, y: Array) -> bool: return x[0] < y[0] or (x[0] == y[0] and (x[1] < y[1] or (x[1] == y[1] and String(x[2]) < String(y[2])))))
	var out: Array[String] = []
	for r: Array in ranked:
		if not out.has(String(r[2])):
			out.append(String(r[2]))
	return out


## A library clip's file name in the clip folders: pack and file in lower case joined by "_"
## ("Locomotion Pack" + "walking.fbx" -> "locomotion_pack_walking").
static func local_name(pack: String, file: String) -> String:
	var raw := (pack + " " + file.get_basename()).to_lower()
	var out := ""
	for ch: String in raw:
		out += ch if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9") else "_"
	while out.contains("__"):
		out = out.replace("__", "_")
	return out.trim_prefix("_").trim_suffix("_")


## Clip files in the clip folders whose names say they walk (or run) forward, shortest names first.
func folder_clips(slot: String) -> Array[String]:
	var word := "walk" if slot == "walk" else "run"
	var pose_words: Array = POSE_WORDS.get(slot, [])
	var found: Array[String] = []
	for dir: Variant in clip_dirs():
		if not DirAccess.dir_exists_absolute(String(dir)):
			continue
		for f: String in DirAccess.get_files_at(String(dir)):
			var fname := f.trim_suffix(".import").trim_suffix(".remap")
			if not fname.to_lower().ends_with(".fbx"):
				continue
			var base := fname.get_basename()
			var words := base.to_lower().replace(" ", "_").split("_")
			if not pose_words.is_empty():
				for w: Variant in pose_words:
					if words.has(String(w)) and not found.has(base):
						found.append(base)
				continue
			if not (words.has(word) or words.has(word + "ing") or words.has(word + "ning")):
				continue
			var bad := false
			for w: String in NOT_FORWARD:
				if words.has(w):
					bad = true
					break
			if not bad and not found.has(base):
				found.append(base)
	found.sort_custom(func(a: String, b: String) -> bool: return a.length() < b.length() or (a.length() == b.length() and a < b))
	return found


## Says once in the log which clip a set uses for a slot (or that minis step procedurally without one).
func _tell(set_id: String, slot: String, found: Dictionary, borrowed: String = "") -> void:
	var line := ""
	if not found.is_empty():
		var via := {"set": "", "library": ", found through the animation library", "folder": ", the closest match in the clip folder"}
		line = "[table] %s for '%s' minis: %s%s%s." % [slot.capitalize(), set_id, String(found["path"]).get_file(), String(via.get(String(found["via"]), "")),
			(" (the %s clip standing in)" % borrowed) if not borrowed.is_empty() else ""]
	elif slot != "idle":
		line = "[table] %s for '%s' minis: no clip on this PC, so they step procedurally. Put the Mixamo Locomotion Pack's %s.fbx in showcase/mixamo_local/ as locomotion_pack_%s.fbx and it is used automatically." % [
			slot.capitalize(), set_id, "walking" if slot == "walk" else "running", "walking" if slot == "walk" else "running"]
	var key := set_id + "|" + slot
	if line.is_empty() or String(_told.get(key, "")) == line:
		return
	_told[key] = line
	print(line)


## The clip names for a slot of a set, following the set's fallback.
func clips_for(set_id: String, slot: String) -> Array:
	var sets: Dictionary = data.get("sets", {})
	var s: Dictionary = sets.get(set_id, {})
	var out: Array = (s.get(slot, []) as Array).duplicate()
	var fb := String(data.get("fallback", "base_m"))
	if set_id != fb:
		out.append_array((sets.get(fb, {}) as Dictionary).get(slot, []))
	return out


func _load_clip(path: String) -> Dictionary:
	if _clips.has(path):
		return _clips[path]
	var node := _open_clip(path)
	if node == null:
		_clips[path] = {}
		return {}
	add_child(node)
	var skel: Skeleton3D = find_class(node, "Skeleton3D")
	var ap: AnimationPlayer = find_class(node, "AnimationPlayer")
	if skel == null or ap == null or ap.get_animation_list().is_empty():
		node.queue_free()
		_clips[path] = {}
		return {}
	var names := ap.get_animation_list()
	var pick: String = names[0]
	for n: String in names:
		if n != "RESET":
			pick = n
			break
	var clip := {"node": node, "skel": skel, "anim": ap.get_animation(pick)}
	_clips[path] = clip
	return clip


## A clip file as a scene: through the importer when Godot has imported it, else read directly (an FBX
## dropped into the clip folder after the last import, or one in user://mixamo/).
static func _open_clip(path: String) -> Node3D:
	if path.is_empty():
		return null
	if ResourceLoader.exists(path):
		var ps := load(path) as PackedScene
		if ps != null:
			return ps.instantiate() as Node3D
	if not FileAccess.file_exists(path):
		return null
	var doc := FBXDocument.new()
	var st := FBXState.new()
	if doc.append_from_file(ProjectSettings.globalize_path(path), st) != OK:
		return null
	return doc.generate_scene(st) as Node3D


## Transform of `node` relative to `root` (works whether or not they're in the tree).
static func chain(root: Node, node: Node) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var n := node
	while n != null and n != root:
		if n is Node3D:
			xf = (n as Node3D).transform * xf
		n = n.get_parent()
	return xf


static func _sample(clip: Dictionary, t: float) -> void:
	var skel: Skeleton3D = clip["skel"]
	var anim: Animation = clip["anim"]
	skel.reset_bone_poses()
	t = clampf(t, 0.0, anim.length)
	for tr in anim.get_track_count():
		var bi := skel.find_bone(String(anim.track_get_path(tr).get_concatenated_subnames()))
		if bi < 0:
			continue
		match anim.track_get_type(tr):
			Animation.TYPE_POSITION_3D:
				skel.set_bone_pose_position(bi, anim.position_track_interpolate(tr, t))
			Animation.TYPE_ROTATION_3D:
				skel.set_bone_pose_rotation(bi, anim.rotation_track_interpolate(tr, t))
	skel.force_update_all_bone_transforms()


## An AnimationLibrary with "idle", "walk" and "run" (whichever clips exist) for a model, baked once per
## model and set. `model_root` is the instanced model, `face` the yaw that turns it to face +Z.
## Empty when no clip is available (the token then stands as a static miniature).
## A walk or run that is only on this PC as the other one is borrowed: the library's meta "borrowed" maps
## the slot to the clip it plays ({"run": "walk"}), so the token can pace it at that clip's speed. Without
## either, the token steps procedurally (TokenView). A library missing a slot looks again now and then,
## so clips dropped into showcase/mixamo_local/ while Lantern runs are picked up.
func library_for(key: String, set_id: String, model_root: Node3D, skel: Skeleton3D, face: Basis) -> AnimationLibrary:
	var lib_key := key + "|" + set_id
	var lib: AnimationLibrary = _libs.get(lib_key, null)
	if lib != null and (_complete(lib) or Time.get_ticks_msec() - int(_looked.get(lib_key, 0)) < LOOK_AGAIN_MS):
		return lib
	if lib == null:
		lib = AnimationLibrary.new()
		lib.set_meta(&"borrowed", {})
		_libs[lib_key] = lib
	_looked[lib_key] = Time.get_ticks_msec()
	var borrowed: Dictionary = lib.get_meta(&"borrowed", {})
	for slot: String in ["idle", "walk", "run"]:
		if lib.has_animation(StringName(slot)) and not borrowed.has(slot):
			continue
		var found := resolve(set_id, slot)
		if found.is_empty():
			continue
		var anim := bake(model_root, skel, face, String(found["path"]), true)
		if anim == null:
			continue
		if lib.has_animation(StringName(slot)):
			lib.remove_animation(StringName(slot))
		lib.add_animation(StringName(slot), anim)
		borrowed.erase(slot)
		_tell(set_id, slot, found)
	# a walk with no run (or a run with no walk) stands in for the other, paced at its own speed
	for pair: Array in [["run", "walk"], ["walk", "run"]]:
		var slot := String(pair[0])
		var other := String(pair[1])
		if not lib.has_animation(StringName(slot)) and lib.has_animation(StringName(other)) and not borrowed.has(other):
			lib.add_animation(StringName(slot), lib.get_animation(StringName(other)))
			borrowed[slot] = other
			_tell(set_id, slot, resolve(set_id, other), other)
	for slot: String in ["walk", "run"]:
		if not lib.has_animation(StringName(slot)):
			_tell(set_id, slot, {})
	lib.set_meta(&"borrowed", borrowed)
	return lib


## Bakes an extra slot (a pose or a combat moment, EXTRA_SLOTS) into a token library the first time it's
## needed. False when this PC has no clip for it (looked for again after LOOK_AGAIN_MS).
func extra_clip(lib: AnimationLibrary, set_id: String, slot: String, model_root: Node3D, skel: Skeleton3D, face: Basis) -> bool:
	if lib.has_animation(StringName(slot)):
		return true
	var missing: Dictionary = lib.get_meta(&"missing", {})
	if missing.has(slot) and Time.get_ticks_msec() - int(missing[slot]) < LOOK_AGAIN_MS:
		return false
	var found := resolve(set_id, slot)
	var anim: Animation = null
	if not found.is_empty():
		anim = bake(model_root, skel, face, String(found["path"]), true)
	if anim == null:
		missing[slot] = Time.get_ticks_msec()
		lib.set_meta(&"missing", missing)
		return false
	if slot in ONE_SHOT:
		anim.loop_mode = Animation.LOOP_NONE
	lib.add_animation(StringName(slot), anim)
	missing.erase(slot)
	lib.set_meta(&"missing", missing)
	_tell(set_id, slot, found)
	return true


static func _complete(lib: AnimationLibrary) -> bool:
	var borrowed: Dictionary = lib.get_meta(&"borrowed", {})
	return lib.has_animation(&"idle") and lib.has_animation(&"walk") and lib.has_animation(&"run") and borrowed.is_empty()


## One frame of a clip as a static pose (the miniature fallback). False when the clip isn't available.
func pose_static(model_root: Node3D, skel: Skeleton3D, face: Basis) -> bool:
	var sp: Dictionary = data.get("static_pose", {})
	var path := clip_path(String(sp.get("clip", "")))
	if path.is_empty():
		_lower_arms(skel)
		return false
	var anim := bake(model_root, skel, face, path, false, float(sp.get("t", 0.0)))
	if anim == null:
		_lower_arms(skel)
		return false
	_apply_frame(skel, model_root, anim)
	return true


func _apply_frame(skel: Skeleton3D, _model_root: Node3D, anim: Animation) -> void:
	for tr in anim.get_track_count():
		var path := anim.track_get_path(tr)
		var bi := skel.find_bone(String(path.get_concatenated_subnames()))
		if bi < 0:
			continue
		if anim.track_get_type(tr) == Animation.TYPE_ROTATION_3D:
			skel.set_bone_pose_rotation(bi, anim.rotation_track_interpolate(tr, 0.0))
		elif anim.track_get_type(tr) == Animation.TYPE_POSITION_3D:
			skel.set_bone_pose_position(bi, anim.position_track_interpolate(tr, 0.0))


## No clips at all: drop the T-pose arms to the sides so the figure reads as a standing miniature.
static func _lower_arms(skel: Skeleton3D) -> void:
	for side: String in ["Left", "Right"]:
		var b := find_bone(skel, side + "Arm")
		if b < 0:
			continue
		var rest := skel.get_bone_rest(b).basis.get_rotation_quaternion()
		var axis := Vector3(0, 0, 1) if side == "Left" else Vector3(0, 0, -1)
		skel.set_bone_pose_rotation(b, rest * Quaternion(axis, deg_to_rad(65.0)))


## Bakes `clip_path` onto `skel` (inside `model_root`, which faces +Z after `face`). With `whole` false only
## one frame at `at_t` is baked. Returns null when the clip can't be read.
func bake(model_root: Node3D, skel: Skeleton3D, face: Basis, path: String, whole: bool, at_t: float = 0.0) -> Animation:
	var clip := _load_clip(path)
	if clip.is_empty():
		return null
	var src: Skeleton3D = clip["skel"]
	var src_anim: Animation = clip["anim"]
	var src_xf := chain(clip["node"] as Node, src)
	var src_basis := src_xf.basis.orthonormalized()
	var tgt_xf := Transform3D(face, Vector3.ZERO) * chain(model_root, skel)
	var tgt_basis := tgt_xf.basis.orthonormalized()
	var n := skel.get_bone_count()
	var src_index: Dictionary = {}
	for i in src.get_bone_count():
		src_index[short_name(src.get_bone_name(i))] = i
	var order: Array = range(n)
	order.sort_custom(func(a: int, b: int) -> bool: return _depth(skel, a) < _depth(skel, b))
	var src_order: Array = range(src.get_bone_count())
	src_order.sort_custom(func(a: int, b: int) -> bool: return _depth(src, a) < _depth(src, b))
	src.reset_bone_poses()
	src.force_update_all_bone_transforms()
	# constants: rest rotations, alignment swings, inverse clip rests
	var rest_w: Array[Basis] = []
	rest_w.resize(n)
	for b in n:
		rest_w[b] = (tgt_basis * skel.get_bone_global_rest(b).basis).orthonormalized()
	var match_i := PackedInt32Array()
	match_i.resize(n)
	var pre: Array[Basis] = []   # align * rest_w, for matched bones
	pre.resize(n)
	var s_rest_inv: Array[Basis] = []
	s_rest_inv.resize(n)
	for b in n:
		var i: int = src_index.get(short_name(skel.get_bone_name(b)), -1)
		match_i[b] = i
		if i >= 0:
			s_rest_inv[b] = (src_basis * src.get_bone_global_rest(i).basis).orthonormalized().inverse()
			pre[b] = _align(skel, tgt_xf, b, src, src_xf, i, src_index) * rest_w[b]
	# hips height and the feet's rest height (target frame)
	var src_hips := find_bone(src, "Hips")
	var tgt_hips := find_bone(skel, "Hips")
	var s_rest_hy := (src_xf * src.get_bone_global_rest(src_hips).origin).y if src_hips >= 0 else 0.0
	var s_height := maxf(s_rest_hy - src_xf.origin.y, 0.01)
	var t_rest_hy := (tgt_xf * skel.get_bone_global_rest(tgt_hips).origin).y if tgt_hips >= 0 else 0.0
	var low := INF
	for b in n:
		low = minf(low, (tgt_xf * skel.get_bone_global_rest(b).origin).y)
	var t_height := maxf(t_rest_hy - low, 0.01)
	var feet: Array[int] = []
	for f: String in FEET:
		var fb := find_bone(skel, f)
		if fb >= 0:
			feet.append(fb)
	var feet_rest := INF
	for fb in feet:
		feet_rest = minf(feet_rest, (tgt_xf * skel.get_bone_global_rest(fb).origin).y)
	var to_local := tgt_xf.basis.inverse()
	# the animation
	var anim := Animation.new()
	var length := src_anim.length if whole else 0.0
	anim.length = maxf(length, 1.0 / FPS)
	anim.loop_mode = Animation.LOOP_LINEAR if whole else Animation.LOOP_NONE
	var base := String(model_root.get_path_to(skel))
	var rot_tracks := PackedInt32Array()
	rot_tracks.resize(n)
	for b in n:
		var tr := anim.add_track(Animation.TYPE_ROTATION_3D)
		anim.track_set_path(tr, NodePath("%s:%s" % [base, skel.get_bone_name(b)]))
		rot_tracks[b] = tr
	var hip_track := -1
	if tgt_hips >= 0:
		hip_track = anim.add_track(Animation.TYPE_POSITION_3D)
		anim.track_set_path(hip_track, NodePath("%s:%s" % [base, skel.get_bone_name(tgt_hips)]))
	var frames := maxi(int(round(length * FPS)), 0) + 1 if whole else 1
	var pose_w: Array[Basis] = []
	pose_w.resize(n)
	var saved_rot: Array[Quaternion] = []
	var saved_pos: Array[Vector3] = []
	for b in n:
		saved_rot.append(skel.get_bone_pose_rotation(b))
		saved_pos.append(skel.get_bone_pose_position(b))
	# many idles stand a little turned (a fighting stance, a glance aside); turn the whole clip so the body
	# faces where the token faces on average, which is what "facing" means on the table
	var turn := Basis.IDENTITY
	if src_hips >= 0:
		var s_hips_rest_inv := (src_basis * src.get_bone_global_rest(src_hips).basis).orthonormalized().inverse()
		var sum := Vector3.ZERO
		for f in frames:
			_sample(clip, minf((float(f) / FPS) if whole else at_t, src_anim.length))
			var delta := (src_basis * global_poses(src, src_order)[src_hips].basis).orthonormalized() * s_hips_rest_inv
			var d := delta * Vector3.BACK
			d.y = 0.0
			if d.length() > 1e-3:
				sum += d.normalized()
		if sum.length() > 1e-3:
			turn = Basis(Vector3.UP, -atan2(sum.x, sum.z))
	for f in frames:
		var t := (float(f) / FPS) if whole else at_t
		t = minf(t, src_anim.length)
		_sample(clip, t)
		var sg := global_poses(src, src_order)
		for b: int in order:
			var parent := skel.get_bone_parent(b)
			var i := match_i[b]
			var w: Basis
			if i >= 0:
				var s_pose := (src_basis * sg[i].basis).orthonormalized()
				w = turn * (s_pose * s_rest_inv[b]) * pre[b]
			elif parent >= 0:
				w = pose_w[parent] * (rest_w[parent].inverse() * rest_w[b])
			else:
				w = rest_w[b]
			pose_w[b] = w
			var local: Basis = (pose_w[parent].inverse() * w) if parent >= 0 else (tgt_basis.inverse() * w)
			var q := local.get_rotation_quaternion()
			skel.set_bone_pose_rotation(b, q)
			anim.rotation_track_insert_key(rot_tracks[b], t if whole else 0.0, q)
		if hip_track >= 0:
			var s_pose_hy := (src_xf * sg[src_hips].origin).y if src_hips >= 0 else s_rest_hy
			var dy := (s_pose_hy - s_rest_hy) * (t_height / s_height)
			var hip := skel.get_bone_rest(tgt_hips).origin + to_local * Vector3(0, dy, 0)
			skel.set_bone_pose_position(tgt_hips, hip)
			var tg := global_poses(skel, order)
			var feet_y := INF
			for fb in feet:
				feet_y = minf(feet_y, (tgt_xf * tg[fb].origin).y)
			if is_finite(feet_y) and is_finite(feet_rest):
				hip += to_local * Vector3(0, feet_rest - feet_y, 0)
			anim.position_track_insert_key(hip_track, t if whole else 0.0, hip)
	for b in n:
		skel.set_bone_pose_rotation(b, saved_rot[b])
		skel.set_bone_pose_position(b, saved_pos[b])
	return anim


## Every bone's current pose in skeleton space, worked out from the local poses. (Skeleton3D's own global
## poses don't refresh between set_bone_pose_* calls within a frame, even after
## force_update_all_bone_transforms(), which froze every baked clip on its first frame.) `order` lists the
## bones parents first.
static func global_poses(skel: Skeleton3D, order: Array) -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	out.resize(skel.get_bone_count())
	for b: int in order:
		var local := Transform3D(Basis(skel.get_bone_pose_rotation(b)) * Basis.from_scale(skel.get_bone_pose_scale(b)), skel.get_bone_pose_position(b))
		var parent := skel.get_bone_parent(b)
		out[b] = out[parent] * local if parent >= 0 else local
	return out


static func _depth(skel: Skeleton3D, b: int) -> int:
	var d := 0
	var p := skel.get_bone_parent(b)
	while p >= 0:
		d += 1
		p = skel.get_bone_parent(p)
	return d


## Swing (in the target's frame) that turns target bone b's rest direction onto clip bone i's.
static func _align(target: Skeleton3D, txf: Transform3D, b: int, src: Skeleton3D, sxf: Transform3D, i: int, src_index: Dictionary) -> Basis:
	var tc := _aim_child(target, b, src_index)
	if tc < 0:
		return Basis.IDENTITY
	var sc: int = src_index.get(short_name(target.get_bone_name(tc)), -1)
	if sc < 0:
		return Basis.IDENTITY
	var rt := (txf * target.get_bone_global_rest(tc).origin) - (txf * target.get_bone_global_rest(b).origin)
	var rs := (sxf * src.get_bone_global_rest(sc).origin) - (sxf * src.get_bone_global_rest(i).origin)
	if rt.length() < 1e-5 or rs.length() < 1e-5:
		return Basis.IDENTITY
	rt = rt.normalized()
	rs = rs.normalized()
	if rt.dot(rs) > 0.99999 or rt.dot(rs) < -0.999:
		return Basis.IDENTITY
	return Basis(Quaternion(rt, rs))


static func _aim_child(skel: Skeleton3D, b: int, src_index: Dictionary) -> int:
	var short := short_name(skel.get_bone_name(b))
	if AIM_CHILD.has(short):
		var want := String(AIM_CHILD[short])
		return -1 if want.is_empty() else find_bone(skel, want)
	var found := -1
	for k in skel.get_bone_children(b):
		if src_index.has(short_name(skel.get_bone_name(k))):
			if found >= 0:
				return -1
			found = k
	return found
