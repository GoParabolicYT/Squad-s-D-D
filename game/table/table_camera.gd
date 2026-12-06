class_name TableCamera
extends Node3D
## The table camera (Phase 7.10): orbit, pan and zoom that ease and settle (never snap), a top-down
## tactical view, follow-my-token, the DM's "Look here" glide, and a photo mode with strong bokeh.
## Depth of field follows the camera's job: a gentle tilt-shift falloff in play, none top-down, strong in
## photo mode, and none while the camera is moving (ART_DIRECTION section 3).

signal moved

const DATA := "res://game/table/data/camera_presets.json"

var cam: Camera3D
var attrs: CameraAttributesPractical
var cfg: Dictionary = {}
var target := Vector3.ZERO      # what the camera looks at (on the board)
var yaw := 0.0                  # degrees
var pitch := -52.0              # degrees (negative = looking down)
var distance := 22.0
var _cur_target := Vector3.ZERO
var _cur_yaw := 0.0
var _cur_pitch := -52.0
var _cur_distance := 22.0
var tactical := false
var photo := false
var follow: Node3D = null
var bounds := Rect2(0, 0, 40, 26)   # world xz the target stays inside
var dof_allowed := true
var _saved: Dictionary = {}
var _still_for := 0.0


func _ready() -> void:
	var r := JsonUtil.read_file(DATA)
	cfg = r.value if r.ok and r.value is Dictionary else {}
	cam = Camera3D.new()
	cam.name = "Camera"
	cam.fov = CinematicView.lens_fov(cam, float(cfg.get("fov", 42.0)))
	cam.near = 0.05
	cam.far = 400.0
	add_child(cam)
	cam.current = true
	attrs = CameraAttributesPractical.new()
	attrs.auto_exposure_enabled = false
	cam.attributes = attrs
	var o: Dictionary = cfg.get("orbit", {})
	pitch = float(o.get("pitch_default", -52.0))
	yaw = float(o.get("yaw_default", 0.0))
	distance = float(o.get("distance_default", 22.0))
	snap_now()


func _orbit(key: String, fallback: float) -> float:
	return float((cfg.get("orbit", {}) as Dictionary).get(key, fallback))


## The furthest the camera may sit: the configured limit, or enough to see the whole of a map bigger than that
## (an 80 x 60 map is 122 x 91 m and needs about 116 m; a fixed 70 m cut it off). Small maps keep the limit.
func _dist_max() -> float:
	return maxf(_orbit("distance_max", 70.0), maxf(bounds.size.x, bounds.size.y) * 0.95 * 1.15)


## Jumps straight to the goal (first frame, renders).
func snap_now() -> void:
	_cur_target = target
	_cur_yaw = yaw
	_cur_pitch = pitch
	_cur_distance = distance
	_apply()


func frame_rect(r: Rect2) -> void:
	bounds = r
	target = Vector3(r.get_center().x, 0, r.get_center().y)
	distance = clampf(maxf(r.size.x, r.size.y) * 0.95, _orbit("distance_min", 3.0), _dist_max())


func orbit_by(dx_px: float, dy_px: float) -> void:
	var k := float((cfg.get("speeds", {}) as Dictionary).get("orbit_deg_per_px", 0.28))
	yaw -= dx_px * k
	if not tactical:
		pitch = clampf(pitch - dy_px * k, _pitch_min(), _pitch_max())


func _pitch_min() -> float:
	return float((cfg.get("photo", {}) as Dictionary).get("pitch_min", -88.0)) if photo else _orbit("pitch_min", -88.0)


func _pitch_max() -> float:
	return float((cfg.get("photo", {}) as Dictionary).get("pitch_max", -3.0)) if photo else _orbit("pitch_max", -12.0)


## Pans so the board point under the cursor stays under it (screen delta in pixels).
func pan_by(dx_px: float, dy_px: float, viewport_h: float) -> void:
	follow = null
	var m_per_px := 2.0 * _cur_distance * tan(deg_to_rad(cam.fov * 0.5)) / maxf(viewport_h, 1.0)
	var right := Vector3(cos(deg_to_rad(yaw)), 0, -sin(deg_to_rad(yaw)))
	var fwd := Vector3(-sin(deg_to_rad(yaw)), 0, -cos(deg_to_rad(yaw)))
	target += (-right * dx_px + fwd * dy_px) * m_per_px
	_clamp_target()


func pan_world(v: Vector3) -> void:
	follow = null
	var right := Vector3(cos(deg_to_rad(yaw)), 0, -sin(deg_to_rad(yaw)))
	var fwd := Vector3(-sin(deg_to_rad(yaw)), 0, -cos(deg_to_rad(yaw)))
	target += right * v.x + fwd * v.z
	_clamp_target()


## Zooms by steps (negative = in), toward `toward` (a board point) so the spot under the cursor stays put.
func zoom_by(steps: float, toward: Vector3 = Vector3.INF) -> void:
	var k := float((cfg.get("speeds", {}) as Dictionary).get("zoom_step", 0.13))
	var lo := float((cfg.get("photo", {}) as Dictionary).get("distance_min", 1.2)) if photo else _orbit("distance_min", 3.0)
	var before := distance
	distance = clampf(distance * pow(1.0 + k, steps), lo, _dist_max())
	if toward != Vector3.INF and follow == null and before > 0.0:
		var f := 1.0 - distance / before
		target += (Vector3(toward.x, 0, toward.z) - target) * f
		_clamp_target()


func _clamp_target() -> void:
	var b := bounds.grow(2.0)
	target.x = clampf(target.x, b.position.x, b.end.x)
	target.z = clampf(target.z, b.position.y, b.end.y)


func set_tactical(on: bool) -> void:
	if on == tactical:
		return
	tactical = on
	var t: Dictionary = cfg.get("tactical", {})
	if on:
		_saved = {"pitch": pitch, "yaw": yaw, "distance": distance}
		pitch = float(t.get("pitch", -89.0))
		yaw = roundf(yaw / 90.0) * 90.0
		distance *= float(t.get("distance_scale", 1.15))
	else:
		pitch = float(_saved.get("pitch", -52.0))
		distance = float(_saved.get("distance", distance))


func set_photo(on: bool) -> void:
	photo = on
	if not on:
		pitch = clampf(pitch, _orbit("pitch_min", -88.0), _orbit("pitch_max", -12.0))
		distance = maxf(distance, _orbit("distance_min", 3.0))


## The DM's "Look here": glide to a board point (world metres), optionally at a distance.
func look_at_point(p: Vector3, dist: float = 0.0) -> void:
	follow = null
	target = Vector3(p.x, 0, p.z)
	if dist > 0.0:
		distance = dist
	_clamp_target()


func set_follow(n: Node3D) -> void:
	follow = n


func _process(delta: float) -> void:
	if follow != null and is_instance_valid(follow):
		target = Vector3(follow.global_position.x, 0, follow.global_position.z)
	var d: Dictionary = cfg.get("damping", {})
	var km := 1.0 - exp(-float(d.get("move", 9.0)) * delta)
	var kr := 1.0 - exp(-float(d.get("rotate", 10.0)) * delta)
	var kz := 1.0 - exp(-float(d.get("zoom", 8.0)) * delta)
	var before := [_cur_target, _cur_yaw, _cur_pitch, _cur_distance]
	_cur_target = _cur_target.lerp(target, km)
	_cur_yaw = lerpf(_cur_yaw, yaw, kr)
	_cur_pitch = lerpf(_cur_pitch, pitch, kr)
	_cur_distance = lerpf(_cur_distance, distance, kz)
	var moving := _cur_target.distance_to(before[0]) > 0.002 or absf(_cur_yaw - float(before[1])) > 0.02 or absf(_cur_pitch - float(before[2])) > 0.02 or absf(_cur_distance - float(before[3])) > 0.003
	_still_for = 0.0 if moving else _still_for + delta
	_apply()
	if moving:
		moved.emit()


func _apply() -> void:
	var t: Dictionary = cfg.get("tactical", {})
	var fov := float(cfg.get("fov", 42.0))
	if tactical:
		fov = float(t.get("fov", 32.0))
	elif photo:
		fov = float((cfg.get("photo", {}) as Dictionary).get("fov", 30.0))
	cam.fov = lerpf(cam.fov, CinematicView.lens_fov(cam, fov), 0.15)
	var b := Basis.from_euler(Vector3(deg_to_rad(_cur_pitch), deg_to_rad(_cur_yaw), 0.0), EULER_ORDER_YXZ)
	var back := b * Vector3(0, 0, 1)
	cam.global_transform = Transform3D(b, _cur_target + back * _cur_distance)
	_update_dof()


func _update_dof() -> void:
	var dof: Dictionary = cfg.get("dof", {})
	if not dof_allowed or tactical or _cur_pitch < -80.0:
		attrs.dof_blur_far_enabled = false
		attrs.dof_blur_near_enabled = false
		return
	var focus := _cur_distance
	if photo:
		attrs.dof_blur_far_enabled = true
		attrs.dof_blur_far_distance = focus * float(dof.get("photo_far_start_scale", 1.02))
		attrs.dof_blur_far_transition = focus * float(dof.get("photo_far_transition_scale", 0.45))
		attrs.dof_blur_near_enabled = true
		attrs.dof_blur_near_distance = focus * float(dof.get("photo_near_scale", 0.6))
		attrs.dof_blur_near_transition = focus * 0.3
		attrs.dof_blur_amount = float(dof.get("photo_amount", 0.2))
	else:
		# tilt-shift feel: the board around the focus stays crisp, the far table softens
		attrs.dof_blur_far_enabled = true
		attrs.dof_blur_far_distance = focus * float(dof.get("play_far_start_scale", 1.25))
		attrs.dof_blur_far_transition = focus * float(dof.get("play_far_transition_scale", 1.6))
		attrs.dof_blur_near_enabled = false
		attrs.dof_blur_amount = float(dof.get("play_amount", 0.06))


## The board point (y = 0) under a screen position, or Vector3.INF.
func board_point(screen: Vector2, plane_y: float = 0.0) -> Vector3:
	var from := cam.project_ray_origin(screen)
	var dir := cam.project_ray_normal(screen)
	if absf(dir.y) < 1e-5:
		return Vector3.INF
	var t := (plane_y - from.y) / dir.y
	return from + dir * t if t > 0.0 else Vector3.INF
