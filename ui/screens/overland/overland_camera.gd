class_name OverlandCamera
extends Camera3D
## The overland screen's camera: orbits a focus point on the ground, zooms from a few metres to the whole
## map, and eases toward every change (damped, never snapping). It keeps out of the ground and out of trees,
## rocks and buildings: it rises above the terrain under it, above the tallest prop near it, and far enough
## that no hill hides the focus. Far out it tips down into a map view, like the painted map.
##
## Positions are world metres (x east, z south) as 64-bit floats; the camera node itself sits at
## (world - streamer origin), like everything the WorldStreamer streams.

const MIN_DIST := 6.0
const MAX_DIST := 1400000.0
const MIN_PITCH := -1.45
const MAX_PITCH := -0.08
const GROUND_CLEARANCE := 1.8   ## metres above the ground (or the sea) at the camera, at the closest zoom
const PROP_CLEARANCE := 1.5     ## metres above the top of a tree or roof the camera is over
const DAMP_ORBIT := 9.0         ## how fast the view eases toward where it was asked to be (per second)
const DAMP_ZOOM := 7.0
const DAMP_PAN := 6.0

var streamer: WorldStreamer
var focus_x := 0.0
var focus_z := 0.0
var yaw := 0.4
var pitch := -0.38
var dist := 240.0
var want_x := 0.0
var want_z := 0.0
var want_yaw := 0.4
var want_pitch := -0.38
var want_dist := 240.0
var lift := 0.0  ## extra height the collision rules currently add (eased, so it never pops)
var _ready_once := false


func setup(s: WorldStreamer) -> void:
	streamer = s
	current = true
	var attrs := CameraAttributesPractical.new()
	attrs.auto_exposure_enabled = false
	attributes = attrs
	streamer.set_camera(self)


## Looks at world (x, z). With `snap` the view jumps there at once (opening the screen, a far teleport).
func look_at_world(x: float, z: float, snap: bool = false) -> void:
	want_x = x
	want_z = z
	if snap or not _ready_once:
		focus_x = x
		focus_z = z
		streamer.recentre(x, z)
		_ready_once = true


func orbit(dx_px: float, dy_px: float) -> void:
	want_yaw -= dx_px * 0.005
	want_pitch = clampf(want_pitch - dy_px * 0.004, MIN_PITCH, MAX_PITCH)


func zoom(steps: float) -> void:
	want_dist = clampf(want_dist * pow(1.18, steps), MIN_DIST, MAX_DIST)


func set_distance(d: float, snap: bool = false) -> void:
	want_dist = clampf(d, MIN_DIST, MAX_DIST)
	if snap:
		dist = want_dist


## Pans the focus by screen-relative metres (right, forward), scaled by the zoom.
func pan(right: float, forward: float) -> void:
	var v := Vector2(right, -forward).rotated(-yaw)
	want_x = clampf(want_x + v.x, 0.0, streamer.data.width_m)
	want_z = clampf(want_z + v.y, 0.0, streamer.data.depth_m)


## How high above the ground under it the camera is, in metres.
func altitude() -> float:
	var w := streamer.to_world(global_position)
	return w[1] - maxf(streamer.data.height_at(w[0], w[2]), 0.0)


func update_rig(delta: float) -> void:
	if streamer == null or streamer.data == null:
		return
	var data := streamer.data
	var k_orbit := 1.0 - exp(-DAMP_ORBIT * delta)
	var k_zoom := 1.0 - exp(-DAMP_ZOOM * delta)
	var k_pan := 1.0 - exp(-DAMP_PAN * delta)
	yaw = lerpf(yaw, want_yaw, k_orbit)
	pitch = lerpf(pitch, want_pitch, k_orbit)
	dist = exp(lerpf(log(dist), log(want_dist), k_zoom))
	focus_x = lerpf(focus_x, want_x, k_pan)
	focus_z = lerpf(focus_z, want_z, k_pan)
	var ty := maxf(data.height_at(focus_x, focus_z), 0.0) + 1.2
	# far away the view tips down toward a map view
	var far := smoothstep(log(4000.0), log(400000.0), log(dist))
	var p := lerpf(pitch, -1.5, far)
	var cx := focus_x + sin(yaw) * cos(p) * dist
	var cz := focus_z + cos(yaw) * cos(p) * dist
	var cy := ty - sin(p) * dist
	var need := _clearance(cx, cy, cz, focus_x, ty, focus_z)
	# rise fast, settle slowly: the camera never dips into something and never visibly bounces
	lift = lerpf(lift, need, 1.0 - exp(-(30.0 if need > lift else 2.5) * delta))
	lift = maxf(lift, need - 0.5)  # and never more than half a metre inside, even for one frame
	cy += lift
	global_position = Vector3(cx - streamer.origin_x, cy, cz - streamer.origin_z)
	var target := Vector3(focus_x - streamer.origin_x, ty, focus_z - streamer.origin_z)
	if global_position.distance_to(target) > 0.01:
		look_at(target, Vector3.UP if absf(p) < 1.49 else Vector3(sin(yaw), 0.0, cos(yaw)) * -1.0)


## How much higher the camera at (cx, cy, cz) must be to stay out of the ground, the sea and props, and to
## keep the focus in view over hills.
func _clearance(cx: float, cy: float, cz: float, fx: float, fy: float, fz: float) -> float:
	var data := streamer.data
	var floor_y := maxf(data.height_at(cx, cz), 0.0) + GROUND_CLEARANCE + dist * 0.01
	var props := streamer.content.top_at(cx, cz, 1.5) if streamer.content else -INF
	if props > -INF:
		floor_y = maxf(floor_y, props + PROP_CLEARANCE)
	var need := maxf(0.0, floor_y - cy)
	# the line from the camera to the focus must pass over the ground between them
	for i: int in range(1, 8):
		var t := float(i) / 8.0  # 0 at the focus, 1 at the camera
		var x := lerpf(fx, cx, t)
		var z := lerpf(fz, cz, t)
		var line_y := lerpf(fy, cy, t)
		var ground := maxf(data.height_at(x, z), 0.0) + 1.0
		if ground > line_y:
			need = maxf(need, (ground - line_y) / t)
	return need


## The world point (x, z) on the ground under a screen position of this camera's viewport, or [] when the
## ray misses the map (the sky). Marches the height query, then refines.
func pick(screen_pos: Vector2) -> PackedFloat64Array:
	if streamer == null:
		return PackedFloat64Array()
	var data := streamer.data
	var o := project_ray_origin(screen_pos)
	var d := project_ray_normal(screen_pos)
	var wo := streamer.to_world(o)
	var ox := wo[0]
	var oy := wo[1]
	var oz := wo[2]
	var step := maxf(0.5, (oy - maxf(data.height_at(ox, oz), 0.0)) * 0.02)
	var t := 0.0
	var prev := 0.0
	var limit := maxf(5000.0, dist * 8.0)
	while t < limit:
		var x := ox + float(d.x) * t
		var y := oy + float(d.y) * t
		var z := oz + float(d.z) * t
		if y <= maxf(data.height_at(x, z), 0.0):
			var lo := prev
			var hi := t
			for i: int in 24:
				var mid := (lo + hi) * 0.5
				var my := oy + float(d.y) * mid
				if my <= maxf(data.height_at(ox + float(d.x) * mid, oz + float(d.z) * mid), 0.0):
					hi = mid
				else:
					lo = mid
			var px := ox + float(d.x) * hi
			var pz := oz + float(d.z) * hi
			if px < 0.0 or pz < 0.0 or px > data.width_m or pz > data.depth_m:
				return PackedFloat64Array()
			return PackedFloat64Array([px, pz])
		prev = t
		t += step
		step *= 1.04
	return PackedFloat64Array()
