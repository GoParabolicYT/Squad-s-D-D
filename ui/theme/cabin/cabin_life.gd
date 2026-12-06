class_name CabinLife
extends RefCounted
## The hunter's things and the cabin's small life (docs/data/cabin_spec.json, "detail"), in metres under the room:
## the plank door with its strap hinges, a peg rail beside it with a knitted scarf, a quiver of arrows and the hunting
## bow, a chopping stump with the axe in it, snowshoes on the wall over the rocking chair, bundles of herbs drying
## from the beam by the window, the iron kettle on its crane over the fire and the enamel coffee pot keeping warm on
## the hearth stones (both steaming), soot over the firebox, a fur throw and a jacket over the chairs' backs, on the
## table a rule book, bread, a croissant and pears, cup rings and wax drips, and in the air the heat shimmer over every
## flame and dust drifting in the moonbeam. Library models are Poly Haven's (assets/hq/polyhaven/, CC0).

const SHIMMER_SHADER := preload("res://ui/theme/cabin/shaders/cabin_shimmer.gdshader")
const BOARD_FLAME := preload("res://game/dice/shaders/board_flame.gdshader")
const STEAM_SHADER := preload("res://ui/theme/cabin/shaders/cabin_steam.gdshader")
## The door on the left wall (z of its middle, width, height) and the peg rail beside it.
const DOOR_Z := -2.0
const DOOR_W := 0.9
const DOOR_H := 1.95
const PEGS_Z := Vector2(-1.38, -0.62)
const PEGS_Y := 1.6

var scene: CabinScene
var kit: CabinKit
var root: Node3D
var shimmers: Array[MeshInstance3D] = []
var dust: GPUParticles3D
var _rng := RandomNumberGenerator.new()
var _iron: Material
var _wood: Material
var _leather: Material


func _init(owner_scene: CabinScene) -> void:
	scene = owner_scene
	kit = owner_scene.kit
	_rng.seed = 6120


func build() -> void:
	root = Node3D.new()
	root.name = "Life"
	scene.room.add_child(root)
	_iron = kit.plain(Color(0.05, 0.045, 0.045), 0.55, 0.85, {"noise": 0.05, "noise_strength": 0.4, "noise_scale": 6.0})
	_wood = kit.pbr("rough_wood", {"triplanar": true, "tile": 0.5, "tint": Color(0.55, 0.42, 0.32), "fallback": Color(0.2, 0.14, 0.1)})
	_leather = kit.pbr("brown_leather", {"triplanar": true, "tile": 0.4, "tint": Color(0.75, 0.6, 0.5), "fallback": Color(0.24, 0.13, 0.07)})
	_door()
	_door_lantern()
	_pegs()
	_stump()
	_snowshoes()
	_herbs()
	_hearth_pots()
	_drapes()
	_table_things()
	_marks()
	if scene.tier() != "low":
		_shimmer()
		_dust()


## The tier's extras on the table's candles: on High two of them cast soft shadows (Ultra: the board does them all).
func apply_tier() -> void:
	var board: DiceBoard = scene.tray.board if scene.tray != null else null
	if board == null or scene.tier() != "high":
		return
	var centre := Vector3(CabinTable.MAP_AT.x, CabinTable.TOP_Y, CabinTable.MAP_AT.y) * CabinScene.UNIT
	var lights: Array[OmniLight3D] = []
	for l: OmniLight3D in board.background_lights:
		if l != null and l.is_inside_tree() and l.visible:
			lights.append(l)
	lights.sort_custom(func(a: OmniLight3D, b: OmniLight3D) -> bool: return a.global_position.distance_to(centre) < b.global_position.distance_to(centre))
	for i in range(mini(2, lights.size())):
		lights[i].shadow_enabled = true
		lights[i].shadow_blur = 2.0
		lights[i].light_size = 0.012 * CabinScene.UNIT


# ------------------------------------------------------------------------------------------------ the door and pegs

## A ledged plank door in the left wall near the back corner, its frame proud of the logs.
func _door() -> void:
	var wall := -CabinRoom.W + CabinRoom.wall_inset()
	var door := Node3D.new()
	door.name = "Door"
	door.position = Vector3(wall, 0.0, DOOR_Z)
	root.add_child(door)
	var planks := kit.pbr("dark_wooden_planks", {"triplanar": true, "tile": 2.0, "tint": Color(0.7, 0.58, 0.5), "fallback": Color(0.2, 0.14, 0.1)})
	var n := 5
	var pw := DOOR_W / n
	for i in range(n):
		var z := -DOOR_W * 0.5 + pw * (i + 0.5)
		var board := kit.box(door, Vector3(0.04, DOOR_H - 0.01, pw - 0.006), Vector3(0.03, DOOR_H * 0.5 + 0.01, z), planks, "Plank")
		board.rotation.x = _rng.randf_range(-0.004, 0.004)
	for y: float in [0.28, 1.0, 1.7]:
		kit.box(door, Vector3(0.03, 0.12, DOOR_W - 0.08), Vector3(0.065, y, 0.0), _wood, "Ledge")
		# A strap hinge on the hinge side (toward the corner), nailed across the ledge.
		kit.box(door, Vector3(0.006, 0.045, DOOR_W * 0.62), Vector3(0.083, y, -DOOR_W * 0.19), _iron, "Hinge")
		kit.cylinder(door, 0.014, 0.07, Vector3(0.06, y, -DOOR_W * 0.5 - 0.01), _iron, 10)
	# The thumb latch and its ring.
	kit.box(door, Vector3(0.012, 0.16, 0.035), Vector3(0.056, 1.02, DOOR_W * 0.38), _iron, "Latch")
	var ring := TorusMesh.new()
	ring.inner_radius = 0.022
	ring.outer_radius = 0.03
	var r := kit.place(door, ring, Vector3(0.07, 0.94, DOOR_W * 0.38), _iron, "Ring")
	r.rotation.z = PI * 0.5
	# The frame: two jambs and a head, standing on the floor.
	for sz: float in [-1.0, 1.0]:
		kit.box(door, Vector3(0.05, DOOR_H + 0.1, 0.1), Vector3(0.025, (DOOR_H + 0.1) * 0.5, sz * (DOOR_W * 0.5 + 0.05)), _wood, "Jamb")
	kit.box(door, Vector3(0.06, 0.12, DOOR_W + 0.22), Vector3(0.03, DOOR_H + 0.1, 0.0), _wood, "DoorHead")
	kit.box(door, Vector3(0.08, 0.03, DOOR_W + 0.04), Vector3(0.04, 0.015, 0.0), _wood, "Threshold")
	CabinKit.mark_prop(door, "wall", Vector3.RIGHT)


## A lantern on an iron hook beside the door, burning low: warm light on the logs, the door and the hunter's gear.
func _door_lantern() -> void:
	var wall := -CabinRoom.W + CabinRoom.wall_inset()
	var at := Vector3(wall, 1.78, DOOR_Z - DOOR_W * 0.5 - 0.17)   # between the door and the back corner
	var hook := PackedVector3Array([Vector3(0.0, 0.0, 0.0), Vector3(0.09, 0.0, 0.0), Vector3(0.13, -0.02, 0.0), Vector3(0.14, -0.05, 0.0)])
	kit.place(root, kit.tube(hook, PackedFloat32Array([0.007, 0.006, 0.005, 0.004]), 8), at, _iron, "LanternHook")
	var lantern := kit.model("Lantern_01")
	if lantern == null:
		return
	lantern.name = "DoorLantern"
	lantern.position = at + Vector3(0.14, 0.0, 0.0)
	root.add_child(lantern)
	var box := CabinKit.solid_aabb(lantern, scene.room)
	lantern.position.y += (at.y - 0.05) - box.end.y
	CabinKit.mark_prop(lantern, "hang")
	var glow := box.get_center() + Vector3(0, (at.y - 0.05) - box.end.y, 0)
	var fm := ShaderMaterial.new()
	fm.shader = BOARD_FLAME
	fm.set_shader_parameter(&"energy", 4.5)
	fm.set_shader_parameter(&"flicker_seed", 7.1)
	scene.add_motion(fm)
	var q := QuadMesh.new()
	q.size = Vector2(0.014, 0.032) * CabinScene.UNIT
	var flame := MeshInstance3D.new()
	flame.name = "LanternFlame"
	flame.mesh = q
	flame.material_override = fm
	flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	flame.position = (glow - Vector3(0, 0.025, 0)) * CabinScene.UNIT
	CabinKit.not_solid(flame)
	scene.fx.add_child(flame)
	var l := OmniLight3D.new()
	l.name = "DoorLanternLight"
	l.light_color = Color(1.0, 0.62, 0.3)
	l.light_energy = 3.2
	l.omni_range = 3.2 * CabinScene.UNIT
	l.omni_attenuation = 1.0
	l.shadow_enabled = false
	l.light_volumetric_fog_energy = 0.0
	l.set_meta(&"no_haze", true)
	l.position = (glow + Vector3(0.06, 0.0, 0.0)) * CabinScene.UNIT   # just in front of the glass, out from the wall
	scene.fx.add_child(l)
	scene.add_flicker(l, 0.08, 0.85)


## The peg rail by the door: the bow across two pegs above, a knitted scarf and the quiver hanging below.
func _pegs() -> void:
	var wall := -CabinRoom.W + CabinRoom.wall_inset()
	var rail := Node3D.new()
	rail.name = "PegRail"
	rail.position = Vector3(wall, 0.0, 0.0)
	root.add_child(rail)
	var length := PEGS_Z.y - PEGS_Z.x
	var mid := (PEGS_Z.x + PEGS_Z.y) * 0.5
	kit.box(rail, Vector3(0.03, 0.09, length), Vector3(0.015, PEGS_Y, mid), _wood, "Rail")
	var pegs: Array[float] = [PEGS_Z.x + 0.12, mid, PEGS_Z.y - 0.12]
	for z: float in pegs:
		var peg := kit.cylinder(rail, 0.011, 0.1, Vector3(0.075, PEGS_Y + 0.01, z), _wood, 10)
		peg.rotation.z = PI * 0.5 - 0.25
	# Two high pegs and the bow on them.
	kit.box(rail, Vector3(0.03, 0.07, length * 0.9), Vector3(0.015, PEGS_Y + 0.38, mid), _wood, "BowRail")
	for z: float in [mid - 0.24, mid + 0.24]:
		var peg2 := kit.cylinder(rail, 0.01, 0.09, Vector3(0.07, PEGS_Y + 0.38, z), _wood, 10)
		peg2.rotation.z = PI * 0.5 - 0.25
	var bow := _bow()
	# Its limbs rest on the pegs' tops (0.24 m either side of the grip).
	var t := 0.24 / 0.62
	var limb_low := 0.07 * (1.0 - t * t) - 0.02 * pow(t, 6.0) - lerpf(0.014, 0.0055, t)
	bow.position = Vector3(0.075, PEGS_Y + 0.38 + 0.01 - limb_low, mid)
	rail.add_child(bow)
	# A knitted scarf over the first peg: two tails hanging, one longer.
	var wool := kit.plain(Color(0.42, 0.08, 0.06), 0.95, 0.0, {"noise": 0.35, "noise_strength": 0.6, "noise_scale": 22.0})
	var stripe := kit.plain(Color(0.78, 0.7, 0.55), 0.95, 0.0, {"noise": 0.35, "noise_strength": 0.6, "noise_scale": 22.0})
	var z0 := pegs[0]
	var loop := kit.cylinder(rail, 0.03, 0.15, Vector3(0.09, PEGS_Y + 0.035, z0), wool, 12)
	loop.rotation.x = PI * 0.5
	for side: float in [-1.0, 1.0]:
		var tail_len := 0.62 if side < 0.0 else 0.46
		var tail := kit.box(rail, Vector3(0.022, tail_len, 0.13), Vector3(0.1 + side * 0.012, PEGS_Y + 0.03 - tail_len * 0.5, z0 + side * 0.045), wool, "Scarf")
		tail.rotation.x = side * 0.06
		kit.box(rail, Vector3(0.024, 0.04, 0.132), Vector3(0.1 + side * 0.012, PEGS_Y + 0.03 - tail_len + 0.06, z0 + side * 0.045 + side * tail_len * 0.06), stripe, "Stripe")
	# The quiver on the last peg, arrows fletched in grey goose.
	var quiver := Node3D.new()
	quiver.name = "Quiver"
	quiver.position = Vector3(0.1, PEGS_Y - 0.08, pegs[2])
	quiver.rotation.x = -0.12
	rail.add_child(quiver)
	var body := kit.place(quiver, kit.lathe(PackedVector2Array([Vector2(0.0, -0.52), Vector2(0.04, -0.52), Vector2(0.048, -0.48), Vector2(0.05, -0.1), Vector2(0.052, 0.0), Vector2(0.046, 0.01)]), 20), Vector3.ZERO, _leather, "Body")
	body.position.y = 0.0
	kit.box(quiver, Vector3(0.012, 0.12, 0.02), Vector3(-0.045, 0.04, 0.0), _leather, "Strap")
	var shaft := kit.plain(Color(0.55, 0.42, 0.28), 0.7)
	var feather := kit.plain(Color(0.62, 0.6, 0.56), 0.9)
	for i in range(5):
		var a := float(i) * 1.3
		var off := Vector3(cos(a) * 0.022, 0.0, sin(a) * 0.022)
		var arrow := kit.cylinder(quiver, 0.0045, 0.2, off + Vector3(0, 0.08 + 0.01 * i, 0), shaft, 6)
		arrow.rotation.z = (float(i) - 2.0) * 0.04
		for k in range(3):
			var vane := kit.box(quiver, Vector3(0.002, 0.07, 0.016), off + Vector3(0, 0.13 + 0.01 * i, 0), feather, "Fletch")
			vane.rotation.y = float(k) * TAU / 3.0
	CabinKit.mark_prop(rail, "wall", Vector3.RIGHT)


## A hunting bow (metres, its grip at the origin, lying along z in the wall's plane, belly down): a tapering limb
## along a gentle curve, a leather grip, the string.
func _bow() -> Node3D:
	var bow := Node3D.new()
	bow.name = "Bow"
	var pts := PackedVector3Array()
	var radii := PackedFloat32Array()
	var half := 0.62
	for i in range(17):
		var t := float(i) / 16.0 * 2.0 - 1.0
		var z := t * half
		var y := 0.07 * (1.0 - t * t) - 0.02 * pow(absf(t), 6.0)   # the limbs curve away and the tips recurve a touch
		pts.append(Vector3(0.0, y, z))
		radii.append(lerpf(0.014, 0.0055, absf(t)))
	var yew := kit.plain(Color(0.42, 0.24, 0.12), 0.45, 0.0, {"clearcoat": 0.4, "noise": 0.6, "noise_strength": 0.25, "noise_scale": 30.0})
	kit.place(bow, kit.tube(pts, radii, 10), Vector3.ZERO, yew, "Limbs")
	var grip := kit.cylinder(bow, 0.017, 0.11, Vector3(0.0, 0.07, 0.0), _leather, 10)
	grip.rotation.x = PI * 0.5
	var string_len := pts[0].distance_to(pts[16])
	var s := kit.cylinder(bow, 0.0015, string_len, (pts[0] + pts[16]) * 0.5, kit.plain(Color(0.8, 0.76, 0.66), 0.8), 4)
	s.rotation.x = PI * 0.5
	return bow


## The chopping stump inside the door with the axe sunk in its top.
func _stump() -> void:
	var at := Vector3(-2.62, 0.0, -1.05)
	var bark := kit.pbr("bark_brown_02", {"uv": Vector2(1.0, 0.6), "tint": Color(0.8, 0.7, 0.6), "fallback": Color(0.22, 0.15, 0.1)})
	var stump := Node3D.new()
	stump.name = "Stump"
	stump.position = at
	root.add_child(stump)
	var h := 0.42
	var trunk := kit.place(stump, kit.log_mesh(h, 0.19, 4242, 18, 3), Vector3(0, h * 0.5, 0), bark, "Bark")
	trunk.rotation.z = PI * 0.5
	var grain := kit.plain(Color(0.5, 0.36, 0.24), 0.85, 0.0, {"noise": 1.5, "noise_strength": 0.6, "noise_scale": 9.0})
	var top := kit.cylinder(stump, 0.178, 0.012, Vector3(0, h - 0.006, 0), grain, 24)
	top.name = "Top"
	CabinKit.rest_on(stump, scene.room, 0.0)
	CabinKit.mark_prop(stump)
	var top_y := CabinKit.solid_aabb(stump, scene.room).end.y
	var axe := kit.model("hatchet")
	if axe == null:
		return
	axe.name = "Axe"
	axe.scale = Vector3.ONE * 1.6   # a felling axe's size, not a hand hatchet's
	# The hatchet stands on its handle with the bit toward +z: tipped 110 degrees about x its handle rises 20
	# degrees from the stump and the bit's edge (which runs along the handle) bites down into the top.
	axe.rotation = Vector3(deg_to_rad(110.0), deg_to_rad(-30.0), 0.0)
	root.add_child(axe)
	# The middle of the edge over the stump's middle; the toe, the lowest point, 4 cm into the wood.
	var edge_mid := axe.transform * Vector3(0.0, 0.185, 0.076)
	axe.position += Vector3(at.x - edge_mid.x, 0.0, at.z + 0.01 - edge_mid.z)
	var low := CabinKit.lowest_point(axe, scene.room)
	axe.position.y += (top_y - 0.04) - low
	CabinKit.mark_prop(axe)


## Snowshoes crossed on the right wall over the rocking chair: bent ash frames laced with rawhide.
func _snowshoes() -> void:
	var wall := CabinRoom.W - CabinRoom.wall_inset()
	var pair := Node3D.new()
	pair.name = "Snowshoes"
	pair.position = Vector3(wall, 1.5, -1.05)
	pair.rotation.y = -PI * 0.5   # their face toward the room (-x)
	root.add_child(pair)
	var ash := kit.plain(Color(0.56, 0.42, 0.26), 0.6, 0.0, {"noise": 0.6, "noise_strength": 0.3, "noise_scale": 25.0})
	var hide := kit.plain(Color(0.66, 0.55, 0.38), 0.8)
	for k in range(2):
		var shoe := Node3D.new()
		shoe.position = Vector3((float(k) - 0.5) * 0.06, 0.0, 0.013 + 0.024 * k)
		shoe.rotation.z = (float(k) - 0.5) * 0.55
		pair.add_child(shoe)
		var pts := PackedVector3Array()
		var radii := PackedFloat32Array()
		var steps := 36
		for i in range(steps + 1):
			var a := TAU * float(i) / steps
			# A teardrop: round toe at the top, the frame closing to a tail below.
			var y := 0.3 * sin(a - PI * 0.5) * -1.0
			var w := 0.15 * cos(a - PI * 0.5) * (0.55 + 0.45 * clampf((y + 0.3) / 0.6, 0.0, 1.0))
			pts.append(Vector3(w, y * 1.25, 0.0))
			radii.append(0.011)
		kit.place(shoe, kit.tube(pts, radii, 8), Vector3.ZERO, ash, "Frame")
		for j in range(6):
			var yy := -0.22 + 0.09 * j
			var half_w := 0.13 * (0.6 + 0.4 * clampf((yy + 0.35) / 0.7, 0.0, 1.0))
			var lace := kit.cylinder(shoe, 0.0025, half_w * 1.85, Vector3(0, yy, 0), hide, 4)
			lace.rotation.z = PI * 0.5
		for x: float in [-0.05, 0.0, 0.05]:
			kit.cylinder(shoe, 0.0025, 0.5, Vector3(x, 0.0, 0.0), hide, 4)
	var nail := kit.cylinder(pair, 0.012, 0.06, Vector3(0.0, 0.31, 0.03), _wood, 10)
	nail.rotation.x = PI * 0.5
	CabinKit.mark_prop(pair, "wall", Vector3.LEFT)


## Bundles of herbs and dried flowers hanging head-down from the tie beam in front of the window's left pane.
func _herbs() -> void:
	var beam_z: float = CabinRoom.TIE_BEAMS[0]
	var under := CabinRoom.TIE_Y - 0.1
	var twine := kit.plain(Color(0.6, 0.5, 0.34), 0.9)
	var colours: Array[Color] = [Color(0.3, 0.33, 0.16), Color(0.42, 0.3, 0.14), Color(0.38, 0.36, 0.22), Color(0.45, 0.2, 0.12), Color(0.33, 0.3, 0.2)]
	# (Over the shelves and by the hearth, not across the window: against the bright glass they read as black pods.)
	var xs: Array[float] = [-2.5, -2.3, -2.12, 2.28, 2.46]
	for i in range(xs.size()):
		var bundle := Node3D.new()
		bundle.name = "Herbs"
		var drop := 0.06 + 0.05 * float(i % 3)
		bundle.position = Vector3(xs[i], under - drop, beam_z + _rng.randf_range(-0.02, 0.02))
		root.add_child(bundle, true)   # readable names (Herbs2...), not "@Node3D@41"
		kit.cylinder(bundle, 0.0018, drop + 0.02, Vector3(0, drop * 0.5, 0), twine, 4)
		var leaf := kit.plain(colours[i], 0.9, 0.0, {"noise": 2.0, "noise_strength": 0.9, "noise_scale": 14.0})
		var length := _rng.randf_range(0.22, 0.32)
		var prof := PackedVector2Array([Vector2(0.0, -length), Vector2(0.045, -length + 0.03), Vector2(0.06, -length * 0.55),
			Vector2(0.035, -0.07), Vector2(0.014, -0.02), Vector2(0.012, 0.0), Vector2(0.0, 0.0)])
		var head := kit.place(bundle, kit.lathe(prof, 9, false), Vector3.ZERO, leaf, "Leaves")
		head.rotation.y = _rng.randf() * TAU
		head.scale = Vector3(1.0, 1.0, _rng.randf_range(0.6, 0.9))
		kit.cylinder(bundle, 0.016, 0.02, Vector3(0, -0.01, 0), twine, 10)
		CabinKit.mark_prop(bundle, "hang")


# ------------------------------------------------------------------------------------------------ the hearth

## The iron kettle on its crane over the fire, and the enamel coffee pot on the hearth stones: both steaming.
func _hearth_pots() -> void:
	var h := scene.hearth
	var post_x := -CabinHearth.OPEN_HALF + 0.07
	var post_z := CabinHearth.FRONT - 0.42
	var top := CabinHearth.OPEN_TOP - 0.06
	var crane := Node3D.new()
	crane.name = "Crane"
	h.root.add_child(crane)
	kit.cylinder(crane, 0.014, top - CabinHearth.HEARTH_TOP, Vector3(post_x, (top + CabinHearth.HEARTH_TOP) * 0.5, post_z), _iron, 8)
	var arm_len := 0.42
	var arm := kit.cylinder(crane, 0.011, arm_len, Vector3(post_x + arm_len * 0.5, top - 0.03, post_z), _iron, 8)
	arm.rotation.z = PI * 0.5
	var brace := kit.cylinder(crane, 0.008, 0.3, Vector3(post_x + 0.1, top - 0.13, post_z), _iron, 6)
	brace.rotation.z = PI * 0.25
	var hook_x := post_x + arm_len - 0.04
	kit.cylinder(crane, 0.005, 0.12, Vector3(hook_x, top - 0.1, post_z), _iron, 6)
	CabinKit.mark_prop(crane, "hang")
	var kettle := _kettle()
	kettle.position = Vector3(hook_x, top - 0.16, post_z)
	h.root.add_child(kettle)
	CabinKit.mark_prop(kettle, "hang")
	_steam(kettle, Vector3(0.18, -0.13, 0.0), 0.12, 0.25, 0.2)
	var pot := _coffee_pot()
	pot.position = Vector3(0.66, CabinHearth.HEARTH_TOP, CabinHearth.FRONT + 0.24)
	pot.rotation.y = 2.4
	h.root.add_child(pot)
	CabinKit.rest_on(pot, scene.room, CabinHearth.HEARTH_TOP)
	CabinKit.mark_prop(pot)
	_steam(pot, Vector3(0.12, 0.18, 0.0), 0.09, 0.18, 0.13)
	_soot()


## A cast-iron kettle (metres, hanging from its bail's top at the origin): a squat body, a lid with a knob, a spout.
func _kettle() -> Node3D:
	var k := Node3D.new()
	k.name = "Kettle"
	var body_prof := PackedVector2Array([Vector2(0.0, -0.3), Vector2(0.07, -0.3), Vector2(0.1, -0.285), Vector2(0.118, -0.25),
		Vector2(0.12, -0.21), Vector2(0.11, -0.175), Vector2(0.085, -0.16), Vector2(0.075, -0.155), Vector2(0.0, -0.155)])
	kit.place(k, kit.lathe(body_prof, 32), Vector3.ZERO, _iron, "Body")
	var lid := PackedVector2Array([Vector2(0.0, -0.13), Vector2(0.02, -0.132), Vector2(0.07, -0.15), Vector2(0.078, -0.157), Vector2(0.0, -0.157)])
	kit.place(k, kit.lathe(lid, 24), Vector3.ZERO, _iron, "Lid")
	kit.cylinder(k, 0.012, 0.025, Vector3(0, -0.125, 0), _iron, 10)
	var spout := PackedVector3Array([Vector3(0.1, -0.25, 0), Vector3(0.14, -0.22, 0), Vector3(0.165, -0.17, 0), Vector3(0.18, -0.14, 0)])
	kit.place(k, kit.tube(spout, PackedFloat32Array([0.022, 0.016, 0.012, 0.011]), 10), Vector3.ZERO, _iron, "Spout")
	var bail := PackedVector3Array()
	var radii := PackedFloat32Array()
	for i in range(13):
		var a := PI * float(i) / 12.0
		bail.append(Vector3(0.0, -0.2 + sin(a) * 0.2, cos(a) * 0.115))
		radii.append(0.0045)
	kit.place(k, kit.tube(bail, radii, 6), Vector3.ZERO, _iron, "Bail")
	return k


## A granite-ware coffee pot (blue enamel speckled white, metres, base centre at the origin).
func _coffee_pot() -> Node3D:
	var p := Node3D.new()
	p.name = "CoffeePot"
	var enamel := kit.plain(Color(0.07, 0.12, 0.26), 0.22, 0.0, {"clearcoat": 0.8, "clearcoat_roughness": 0.2, "noise": 6.0, "noise_strength": 0.15, "noise_scale": 14.0})
	var prof := PackedVector2Array([Vector2(0.0, 0.0), Vector2(0.075, 0.0), Vector2(0.08, 0.008), Vector2(0.078, 0.05), Vector2(0.066, 0.16),
		Vector2(0.056, 0.2), Vector2(0.06, 0.205), Vector2(0.0, 0.205)])
	kit.place(p, kit.lathe(prof, 36), Vector3.ZERO, enamel, "Body")
	var lid := PackedVector2Array([Vector2(0.0, 0.205), Vector2(0.056, 0.205), Vector2(0.04, 0.228), Vector2(0.012, 0.236), Vector2(0.0, 0.236)])
	kit.place(p, kit.lathe(lid, 24), Vector3.ZERO, enamel, "Lid")
	kit.place(p, kit.lathe(PackedVector2Array([Vector2(0.0, 0.234), Vector2(0.012, 0.236), Vector2(0.01, 0.25), Vector2(0.0, 0.252)]), 12), Vector3.ZERO, _iron, "Knob")
	var spout := PackedVector3Array([Vector3(0.068, 0.05, 0), Vector3(0.1, 0.1, 0), Vector3(0.112, 0.15, 0), Vector3(0.122, 0.175, 0)])
	kit.place(p, kit.tube(spout, PackedFloat32Array([0.016, 0.012, 0.009, 0.008]), 10), Vector3.ZERO, enamel, "Spout")
	var handle := PackedVector3Array()
	var radii := PackedFloat32Array()
	for i in range(11):
		var a := PI * float(i) / 10.0
		handle.append(Vector3(-0.07 - sin(a) * 0.045, 0.1 + cos(a) * 0.06, 0.0))
		radii.append(0.007)
	kit.place(p, kit.tube(handle, radii, 8), Vector3.ZERO, enamel, "Handle")
	# Chips in the enamel show the black iron.
	for c: Vector3 in [Vector3(0.0, 0.02, 0.079), Vector3(-0.05, 0.12, 0.05)]:
		var dot := SphereMesh.new()
		dot.radius = 0.006
		dot.height = 0.009
		dot.radial_segments = 10
		dot.rings = 5
		var chip := kit.place(p, dot, c, kit.plain(Color(0.03, 0.03, 0.035), 0.5, 0.6), "Chip")
		var out := Vector3(c.x, 0.0, c.z).normalized()
		chip.transform = Transform3D(Basis.looking_at(out, Vector3.UP) * Basis.from_scale(Vector3(1.0, 1.0, 0.35)), c)
		CabinKit.not_solid(chip)
	return p


## A wisp of steam rising from `at` (the parent's metres).
func _steam(parent: Node3D, at: Vector3, width: float, height: float, strength: float) -> void:
	var m := ShaderMaterial.new()
	m.shader = STEAM_SHADER
	m.set_shader_parameter(&"seed", _rng.randf() * 10.0)
	m.set_shader_parameter(&"strength", strength)
	scene.add_motion(m)
	var q := QuadMesh.new()
	q.size = Vector2(width, height)
	var mi := kit.place(parent, q, at + Vector3(0, height * 0.5, 0), m, "Steam")
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	CabinKit.not_solid(mi)


## Soot climbing the stones over the firebox: a decal on the lintel and the breast above it.
func _soot() -> void:
	var h := scene.hearth
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	for y in range(64):
		for x in range(64):
			var u := (float(x) + 0.5) / 64.0 - 0.5
			var v := (float(y) + 0.5) / 64.0
			var spread := 0.28 + 0.2 * v
			var a := (1.0 - smoothstep(spread * 0.4, spread, absf(u))) * smoothstep(0.0, 0.9, v)
			a *= 0.75 + 0.25 * sin(u * 37.0 + v * 11.0) * sin(u * 13.0 - v * 23.0)
			img.set_pixel(x, y, Color(0.02, 0.018, 0.016, clampf(a, 0.0, 1.0) * 0.85))
	var d := Decal.new()
	d.name = "Soot"
	d.texture_albedo = ImageTexture.create_from_image(img)
	d.size = Vector3(CabinHearth.OPEN_HALF * 2.4, 0.2, 0.55) * CabinScene.UNIT
	d.cull_mask = CabinScene.ROOM_LAYER
	d.upper_fade = 0.2
	d.lower_fade = 0.2
	var at_m := h.to_room(Vector3(0.0, CabinHearth.OPEN_TOP + 0.24, CabinHearth.FRONT + 0.03))
	d.position = at_m * CabinScene.UNIT
	d.rotation = Vector3(PI * 0.5, h.root.rotation.y, 0.0)
	d.rotation_order = EULER_ORDER_YXZ
	scene.fx.add_child(d)


# ------------------------------------------------------------------------------------------------ the chairs and table

## A fur throw over one chair's back, a jacket over another's: the friends' things.
func _drapes() -> void:
	var chairs: Array[Node3D] = []
	for c: Node in scene.room.get_children():
		if String(c.name).begins_with("Chair") and c is Node3D:
			chairs.append(c as Node3D)
	if chairs.size() < 2:
		return
	var fur := kit.plain(Color(0.36, 0.27, 0.19), 1.0, 0.0, {"noise": 3.0, "noise_strength": 1.2, "noise_scale": 18.0})
	_drape(chairs[0], fur, 0.5, 0.36, 0.022)
	var jacket := kit.pbr("brown_leather", {"triplanar": true, "tile": 0.35, "tint": Color(0.62, 0.42, 0.3), "fallback": Color(0.2, 0.11, 0.06)})
	_drape(chairs[1], jacket, 0.42, 0.5, 0.014)


## Cloth folded over a chair's top rail: a roll along the rail, a short fall on the seat side, a long one behind.
func _drape(chair: Node3D, mat: Material, width: float, fall: float, thick: float) -> void:
	var box := CabinKit.solid_aabb(chair, scene.room)
	var yaw := chair.rotation.y
	var back := Vector3(sin(yaw), 0.0, cos(yaw))   # the chair's back is away from the table
	var rail := Vector3(box.get_center().x, box.end.y, box.get_center().z) - back * 0.0
	# The rail's top line: find the highest point at the chair's back.
	var drape := Node3D.new()
	drape.name = "Drape"
	drape.position = rail + back * (minf(box.size.x, box.size.z) * 0.5 - 0.05)
	drape.rotation.y = yaw
	scene.room.add_child(drape, true)
	var roll := kit.cylinder(drape, thick * 1.6, width, Vector3(0, -thick * 0.4, 0), mat, 14)
	roll.rotation.z = PI * 0.5
	var behind := kit.box(drape, Vector3(width, fall, thick), Vector3(0, -fall * 0.5, 0.03), mat, "Fall")
	behind.rotation.x = 0.12
	var front := kit.box(drape, Vector3(width * 0.94, fall * 0.45, thick), Vector3(0, -fall * 0.22, -0.035), mat, "Front")
	front.rotation.x = -0.18
	CabinKit.mark_prop(drape, "hang")


## On the table: the rule book at the DM's end, and snacks half eaten at the far side.
func _table_things() -> void:
	var top := CabinTable.TOP_Y
	var t := scene.table.root
	# The rule book: a thick leather tome, gilt on the cover.
	var book := Node3D.new()
	book.name = "RuleBook"
	book.position = Vector3(-0.72, top, -1.1)   # by the DM screen, clear of the far friend's mug (-0.48, -1.14)
	book.rotation.y = deg_to_rad(-78.0)
	t.add_child(book)
	var cover := kit.pbr("brown_leather", {"triplanar": true, "tile": 0.25, "tint": Color(0.55, 0.2, 0.16), "fallback": Color(0.3, 0.08, 0.06)})
	var gold := kit.plain(Color(0.78, 0.58, 0.26), 0.3, 0.9)
	kit.box(book, Vector3(0.22, 0.045, 0.29), Vector3(0, 0.0225, 0), cover, "Cover")
	kit.box(book, Vector3(0.2, 0.037, 0.008), Vector3(0, 0.0225, 0.142), kit.plain(Color(0.86, 0.8, 0.66), 0.9), "Pages")
	kit.box(book, Vector3(0.012, 0.037, 0.27), Vector3(0.106, 0.0225, 0), kit.plain(Color(0.86, 0.8, 0.66), 0.9), "PagesSide")
	kit.box(book, Vector3(0.11, 0.0012, 0.022), Vector3(0, 0.0456, -0.07), gold, "Title")
	var emblem := kit.cylinder(book, 0.032, 0.0012, Vector3(0, 0.0456, 0.03), gold, 24)
	emblem.name = "Emblem"
	CabinKit.mark_prop(book)
	# A wooden plate with bread rolls and half a croissant, and a bowl of pears.
	var plate := kit.prop(t, scene.room, "carved_wooden_plate", Vector3(0.78, 0.0, -1.12), 20.0, top)
	if plate != null:
		# On the plate (its children, so they ride with it): a row of small rolls and a croissant side by side,
		# clear of each other and inside the carved rim (the plate is 0.27 m across; the rolls' row 0.18 m).
		var surface := CabinKit.solid_aabb(plate, scene.room).position.y + 0.012
		var buns := kit.prop(plate, scene.room, "hamburger_buns", Vector3(0.0, 0.0, 0.034), 0.0, surface, 0.45)
		if buns != null:
			buns.name = "Bread"
		var croissant := kit.prop(plate, scene.room, "croissant", Vector3(0.0, 0.0, -0.05), 4.0, surface, 0.62)
		if croissant != null:
			croissant.name = "Croissant"
	var bowl := kit.prop(t, scene.room, "wooden_bowl_01", Vector3(1.18, 0.0, -1.08), -15.0, top, 0.85)
	if bowl != null:
		var bb := CabinKit.solid_aabb(bowl, scene.room)
		var pears := kit.prop(t, scene.room, "food_pears_asian_01", bb.get_center(), 40.0, bb.position.y + 0.02)
		if pears != null:
			pears.name = "Pears"
	for g: Node3D in [book, plate, bowl]:
		if g != null:
			_table_layer(g)
	for c: Node in t.get_children():
		if c.name in [&"Bread", &"Croissant", &"Pears"]:
			_table_layer(c)


func _table_layer(node: Node) -> void:
	var g := node as GeometryInstance3D
	if g != null:
		g.layers = CabinScene.TABLE_LAYER | CabinScene.ROOM_LAYER
		g.set_meta(&"keep_layers", true)
	for c: Node in node.get_children():
		_table_layer(c)


## Rings left by cups on the oak, and wax run off the candles: decals on the table top only.
func _marks() -> void:
	var ring := _ring_texture()
	var u := CabinScene.UNIT
	var top := CabinTable.TOP_Y
	for at: Vector3 in [Vector3(0.27, top, -0.02), Vector3(-0.42, top, -1.02), Vector3(-0.88, top, -0.3), Vector3(1.28, top, 0.12)]:
		var d := Decal.new()
		d.name = "CupRing"
		d.texture_albedo = ring
		var s := _rng.randf_range(0.085, 0.1)
		d.size = Vector3(s, 0.02, s) * u
		d.position = at * u
		d.rotation.y = _rng.randf() * TAU
		d.modulate = Color(1, 1, 1, _rng.randf_range(0.45, 0.7))
		d.cull_mask = CabinScene.TABLE_LAYER
		scene.fx.add_child(d, true)
	var board: DiceBoard = scene.tray.board if scene.tray != null else null
	if board == null:
		return
	var wax := _wax_texture()
	for l: OmniLight3D in board.background_lights:
		if l == null:
			continue
		var candle := l.get_parent() as Node3D
		if candle == null:
			continue
		var base := candle.global_position
		var d := Decal.new()
		d.name = "WaxDrip"
		d.texture_albedo = wax
		var s := _rng.randf_range(0.07, 0.11) * u
		d.size = Vector3(s, 0.02 * u, s)
		d.position = Vector3(base.x, top * u, base.z) + Vector3(_rng.randf_range(-0.01, 0.01), 0, _rng.randf_range(-0.01, 0.01)) * u
		d.rotation.y = _rng.randf() * TAU
		d.cull_mask = CabinScene.TABLE_LAYER
		scene.fx.add_child(d, true)


static func _ring_texture() -> ImageTexture:
	var img := Image.create(96, 96, false, Image.FORMAT_RGBA8)
	for y in range(96):
		for x in range(96):
			var p := Vector2(float(x) + 0.5, float(y) + 0.5) / 96.0 * 2.0 - Vector2.ONE
			var r := p.length()
			var ang := atan2(p.y, p.x)
			var wobble := 0.02 * sin(ang * 5.0) + 0.015 * sin(ang * 11.0 + 1.3)
			var edge := 1.0 - smoothstep(0.0, 0.07, absf(r - 0.8 - wobble))
			var gap := smoothstep(-0.3, 0.6, sin(ang * 2.0 + 0.7))   # a ring is never whole
			var a := edge * (0.35 + 0.65 * gap) + (1.0 - smoothstep(0.7, 0.8, r)) * 0.07
			img.set_pixel(x, y, Color(0.18, 0.09, 0.04, clampf(a, 0.0, 1.0)))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


static func _wax_texture() -> ImageTexture:
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	var blobs: Array[Vector3] = [Vector3(0.0, 0.0, 0.42), Vector3(0.35, 0.2, 0.22), Vector3(-0.3, 0.32, 0.16), Vector3(0.1, -0.45, 0.14), Vector3(-0.45, -0.2, 0.1)]
	for y in range(64):
		for x in range(64):
			var p := Vector2(float(x) + 0.5, float(y) + 0.5) / 64.0 * 2.0 - Vector2.ONE
			var a := 0.0
			for b: Vector3 in blobs:
				a = maxf(a, 1.0 - smoothstep(b.z * 0.8, b.z, p.distance_to(Vector2(b.x, b.y))))
			img.set_pixel(x, y, Color(0.93, 0.88, 0.76, a * 0.92))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


# ------------------------------------------------------------------------------------------------ the air

## Heat shimmer over every flame on the table and over the fire.
func _shimmer() -> void:
	var board: DiceBoard = scene.tray.board if scene.tray != null else null
	var flames: Array[MeshInstance3D] = []
	if board != null:
		_find_flames(board, flames)
	for f: MeshInstance3D in flames:
		var q := f.mesh as QuadMesh
		var w := q.size.x if q != null else 0.2
		_shimmer_card(f.get_parent() as Node3D, f.position + Vector3(0, w * 3.2, 0), Vector2(w * 3.2, w * 6.0), 0.0022)
	var h := scene.hearth
	if h != null and h.fire_light != null:
		_shimmer_card(scene.fx, h.fire_light.position + Vector3(0, 0.32, 0) * CabinScene.UNIT, Vector2(0.75, 0.7) * CabinScene.UNIT, 0.003)


func _find_flames(node: Node, out: Array[MeshInstance3D]) -> void:
	var mi := node as MeshInstance3D
	if mi != null and mi.name == &"Flame" and mi.mesh is QuadMesh:
		out.append(mi)
	for c: Node in node.get_children():
		_find_flames(c, out)


func _shimmer_card(parent: Node3D, at: Vector3, size: Vector2, strength: float) -> void:
	if parent == null:
		return
	var m := ShaderMaterial.new()
	m.shader = SHIMMER_SHADER
	m.set_shader_parameter(&"seed", _rng.randf() * 10.0)
	m.set_shader_parameter(&"strength", strength)
	scene.add_motion(m)
	var q := QuadMesh.new()
	q.size = size
	var mi := MeshInstance3D.new()
	mi.name = "Shimmer"
	mi.mesh = q
	mi.material_override = m
	mi.position = at
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.set_meta(&"keep_layers", true)
	mi.set_meta(&"floats", "heat shimmer: not solid")
	CabinKit.not_solid(mi)
	parent.add_child(mi)
	shimmers.append(mi)


## Dust drifting slowly through the moonbeam between the window and the floor (lit only where the moon falls).
func _dust() -> void:
	var u := CabinScene.UNIT
	var p := GPUParticles3D.new()
	p.name = "DustMotes"
	p.amount = 160
	p.lifetime = 14.0
	p.preprocess = 14.0
	p.position = Vector3(0.35, 0.95, -1.85) * u
	p.visibility_aabb = AABB(Vector3(-1.0, -1.0, -1.2) * u, Vector3(2.0, 2.0, 2.4) * u)
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(0.55, 0.7, 0.9) * u
	pm.direction = Vector3(0.2, 0.3, 0.1)
	pm.spread = 180.0
	pm.initial_velocity_min = 0.004 * u
	pm.initial_velocity_max = 0.012 * u
	pm.gravity = Vector3(0, -0.0004, 0) * u
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 0.6
	pm.turbulence_noise_scale = 3.0
	pm.turbulence_influence_min = 0.02
	pm.turbulence_influence_max = 0.06
	pm.scale_min = 0.6
	pm.scale_max = 1.4
	var fade := Gradient.new()
	fade.offsets = PackedFloat32Array([0.0, 0.2, 0.8, 1.0])
	fade.colors = PackedColorArray([Color(1, 1, 1, 0), Color(1, 1, 1, 1), Color(1, 1, 1, 1), Color(1, 1, 1, 0)])
	var ramp := GradientTexture1D.new()
	ramp.gradient = fade
	pm.color_ramp = ramp
	p.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(0.0035, 0.0035) * u
	var m := StandardMaterial3D.new()
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.vertex_color_use_as_albedo = true
	m.albedo_color = Color(0.92, 0.94, 1.0, 0.55)
	m.roughness = 1.0
	m.disable_receive_shadows = false
	m.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
	q.material = m
	p.draw_pass_1 = q
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	CabinKit.not_solid(p)
	scene.fx.add_child(p)
	scene.add_particles(p)
	dust = p
