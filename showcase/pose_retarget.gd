extends RefCounted
## Poses a Lantern character with one frame of a Mixamo clip, without import-time retargeting.
##
## Our Tripo models (bones "mixamorig_*", Z-up skeleton inside rotated parent nodes) and the Mixamo FBX
## clips (bones "mixamorig1_*", Y-up, metres) disagree on naming and orientation. So bones are matched by
## name without the prefix, and each bone's world-space rotation away from the T-pose is carried across:
##     target_world = (source_pose_world * source_rest_world^-1) * target_rest_world
## That works whatever axes each rig uses. The two rest poses never match exactly (Greythorn rests with his
## arms 15 degrees low and elbows bent 18 degrees), so each bone is first swung so it points the way the
## clip's bone points at rest ("aim alignment"), then the clip's rotation is applied:
##     target_world = (source_pose_world * source_rest_world^-1) * align * target_rest_world
## Pose the character while it faces +Z like the clip, then turn it: world-space deltas don't commute with yaw.
## The hips also carry their vertical movement (crouches), scaled by hip height. Feet are re-planted by the caller.

## Which child a bone "points at". Bones with one matched child use that child; these are the exceptions.
const AIM_CHILD := {"Hips": "", "Spine2": "Neck", "Head": "HeadTop_End", "LeftHand": "LeftHandMiddle1", "RightHand": "RightHandMiddle1"}

var _clips := {}  # clip path -> {"node": Node3D, "skel": Skeleton3D, "anim": Animation}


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
		if r:
			return r
	return null


## Loads a clip once and keeps its skeleton (hidden) under `parent` so world transforms are valid.
func load_clip(path: String, parent: Node3D) -> Dictionary:
	if _clips.has(path):
		return _clips[path]
	var ps: PackedScene = load(path)
	assert(ps != null, "Missing clip " + path)
	var node: Node3D = ps.instantiate()
	node.visible = false
	parent.add_child(node)
	var skel: Skeleton3D = find_class(node, "Skeleton3D")
	var ap: AnimationPlayer = find_class(node, "AnimationPlayer")
	var anim: Animation = ap.get_animation(ap.get_animation_list()[0])
	var clip := {"node": node, "skel": skel, "anim": anim}
	_clips[path] = clip
	return clip


static func _sample(clip: Dictionary, t: float) -> void:
	var skel: Skeleton3D = clip.skel
	var anim: Animation = clip.anim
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
			Animation.TYPE_SCALE_3D:
				skel.set_bone_pose_scale(bi, anim.scale_track_interpolate(tr, t))
	skel.force_update_all_bone_transforms()


static func _depth(skel: Skeleton3D, b: int) -> int:
	var d := 0
	var p := skel.get_bone_parent(b)
	while p >= 0:
		d += 1
		p = skel.get_bone_parent(p)
	return d


## Poses `target` (a Skeleton3D in the tree) with frame `t` (seconds) of the clip at `clip_path`.
func apply(target: Skeleton3D, clip_path: String, t: float, clip_parent: Node3D) -> void:
	var clip := load_clip(clip_path, clip_parent)
	_sample(clip, t)
	var src: Skeleton3D = clip.skel
	var src_xf := src.global_transform
	var src_basis := src_xf.basis.orthonormalized()
	var tgt_xf := target.global_transform
	var tgt_basis := tgt_xf.basis.orthonormalized()

	var src_index := {}
	for i in src.get_bone_count():
		src_index[short_name(src.get_bone_name(i))] = i

	var order: Array = range(target.get_bone_count())
	order.sort_custom(func(a: int, b: int) -> bool: return _depth(target, a) < _depth(target, b))

	target.reset_bone_poses()
	target.force_update_all_bone_transforms()
	var rest_w := {}   # bone -> world-space rest rotation (Basis)
	var pose_w := {}   # bone -> world-space posed rotation (Basis)
	for b: int in order:
		rest_w[b] = (tgt_basis * target.get_bone_global_rest(b).basis).orthonormalized()

	for b: int in order:
		var parent := target.get_bone_parent(b)
		var name := short_name(target.get_bone_name(b))
		var w: Basis
		if src_index.has(name):
			var i: int = src_index[name]
			var s_rest := (src_basis * src.get_bone_global_rest(i).basis).orthonormalized()
			var s_pose := (src_basis * src.get_bone_global_pose(i).basis).orthonormalized()
			w = (s_pose * s_rest.inverse()) * _align(target, b, src, i, src_index) * rest_w[b]
		elif parent >= 0:
			w = pose_w[parent] * (rest_w[parent].inverse() * rest_w[b])
		else:
			w = rest_w[b]
		pose_w[b] = w
		var local: Basis
		if parent >= 0:
			local = (pose_w[parent] as Basis).inverse() * w
		else:
			local = tgt_basis.inverse() * w
		target.set_bone_pose_rotation(b, local.get_rotation_quaternion())

	# hips: carry the vertical drop/rise only, scaled by hip height, so characters stay on their squares
	var src_hips := src.find_bone(_find_name(src, "Hips"))
	var tgt_hips := target.find_bone(_find_name(target, "Hips"))
	if src_hips >= 0 and tgt_hips >= 0:
		var s_rest_o := src_xf * src.get_bone_global_rest(src_hips).origin
		var s_pose_o := src_xf * src.get_bone_global_pose(src_hips).origin
		var s_height := maxf(s_rest_o.y - src_xf.origin.y, 0.01)
		var t_rest_o := tgt_xf * target.get_bone_global_rest(tgt_hips).origin
		var t_height := maxf(t_rest_o.y - _lowest_rest_y(target), 0.01)
		var dy := (s_pose_o.y - s_rest_o.y) * (t_height / s_height)
		var local_delta := tgt_xf.basis.inverse() * Vector3(0, dy, 0)
		target.set_bone_pose_position(tgt_hips, target.get_bone_rest(tgt_hips).origin + local_delta)
	target.force_update_all_bone_transforms()


## World-space swing that turns target bone b's rest direction onto source bone i's rest direction.
static func _align(target: Skeleton3D, b: int, src: Skeleton3D, i: int, src_index: Dictionary) -> Basis:
	var tc := _aim_child(target, b, src_index)
	if tc < 0:
		return Basis.IDENTITY
	var sc: int = src_index.get(short_name(target.get_bone_name(tc)), -1)
	if sc < 0:
		return Basis.IDENTITY
	var txf := target.global_transform
	var sxf := src.global_transform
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
		var want: String = AIM_CHILD[short]
		return -1 if want == "" else skel.find_bone(_find_name(skel, want))
	var found := -1
	for k in skel.get_bone_children(b):
		if src_index.has(short_name(skel.get_bone_name(k))):
			if found >= 0:
				return -1
			found = k
	return found


static func _find_name(skel: Skeleton3D, short: String) -> String:
	for i in skel.get_bone_count():
		if short_name(skel.get_bone_name(i)) == short:
			return skel.get_bone_name(i)
	return ""


static func _lowest_rest_y(skel: Skeleton3D) -> float:
	var low := INF
	for i in skel.get_bone_count():
		low = minf(low, (skel.global_transform * skel.get_bone_global_rest(i).origin).y)
	return low


static func bone_world(skel: Skeleton3D, short: String) -> Vector3:
	var b := skel.find_bone(_find_name(skel, short))
	if b < 0:
		return skel.global_position
	return skel.global_transform * skel.get_bone_global_pose(b).origin


static func bone_world_rest(skel: Skeleton3D, short: String) -> Vector3:
	var b := skel.find_bone(_find_name(skel, short))
	if b < 0:
		return skel.global_position
	return skel.global_transform * skel.get_bone_global_rest(b).origin
