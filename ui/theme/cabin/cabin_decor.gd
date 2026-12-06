class_name CabinDecor
extends RefCounted
## The hunting cabin's lived-in things (ui/theme/cabin/cabin_scene.gd), in metres: the old cathedral radio on the
## mantel that plays the menu music, shelves of books and jars, binoculars and a compass, the rifle on its pegs, a
## rocking chair by the fire with a fur rug before it, boots drying at the hearth, a chest, a crate, and a little
## lantern burning on the window sill. Library models are Poly Haven's (assets/hq/polyhaven/, CC0); the radio,
## the shelves, the jars, the antlers and the rug are made here.

const FUR_SHADER := preload("res://ui/theme/cabin/shaders/cabin_fur.gdshader")
const BOARD_FLAME := preload("res://game/dice/shaders/board_flame.gdshader")
const SHELF_X := Vector2(-2.7, -1.6)          # the shelves' ends on the back wall, left of the window
const SHELF_Y: Array[float] = [1.12, 1.5]
const SHELF_DEPTH := 0.24

var scene: CabinScene
var kit: CabinKit
var root: Node3D
## Where the radio's speaker is (cabin units): the music comes from here.
var radio_point := Vector3.ZERO
var radio: Node3D
var _rng := RandomNumberGenerator.new()


func _init(owner_scene: CabinScene) -> void:
	scene = owner_scene
	kit = owner_scene.kit
	_rng.seed = 4410


func build() -> void:
	root = Node3D.new()
	root.name = "Decor"
	scene.room.add_child(root)
	_radio()
	_shelves()
	_rifle()
	_fireside()
	_floor_things()
	_sill_lantern()


# ------------------------------------------------------------------------------------------------ the radio

## The radio on the mantel's left end (the fire's corner), its dial glowing amber.
func _radio() -> void:
	var hearth := scene.hearth
	radio = make_radio(kit)
	var holder: Node3D = hearth.root
	radio.position = Vector3(-0.47, CabinHearth.MANTEL.y, CabinHearth.FRONT + 0.06)
	radio.rotation.y = 0.12
	holder.add_child(radio)
	CabinKit.rest_on(radio, scene.room, CabinHearth.MANTEL.y)
	CabinKit.mark_prop(radio)
	var speaker := CabinKit.relative_xform(radio, scene.room) * Vector3(0, 0.15, 0.1)
	radio_point = speaker * CabinScene.UNIT
	var dial := CabinKit.relative_xform(radio, scene.room) * Vector3(0, 0.075, 0.12)
	var l := OmniLight3D.new()
	l.name = "RadioDial"
	l.light_color = Color(1.0, 0.62, 0.28)
	l.light_energy = 0.5
	l.omni_range = 0.45 * CabinScene.UNIT
	l.omni_attenuation = 1.6
	l.shadow_enabled = false
	l.set_meta(&"no_haze", true)
	l.position = dial * CabinScene.UNIT
	scene.fx.add_child(l)


## A 1930s cathedral radio (metres, base centre at the origin, its face toward +z): a lacquered walnut case with an
## arched top, a cloth grille behind fretwork, a glowing dial and two knobs.
static func make_radio(k: CabinKit) -> Node3D:
	var r := Node3D.new()
	r.name = "Radio"
	var walnut := k.plain(Color(0.26, 0.12, 0.05), 0.32, 0.0, {"clearcoat": 0.7, "clearcoat_roughness": 0.25, "noise": 0.6, "noise_strength": 0.06, "noise_scale": 30.0})
	var dark := k.plain(Color(0.12, 0.05, 0.02), 0.4, 0.0, {"clearcoat": 0.5})
	var cloth := k.plain(Color(0.36, 0.26, 0.16), 0.95, 0.0, {"noise": 3.0, "noise_strength": 0.35, "noise_scale": 60.0})
	var w := 0.3
	var d := 0.17
	k.box(r, Vector3(w + 0.03, 0.025, d + 0.02), Vector3(0, 0.0125, 0), dark, "Plinth")
	k.box(r, Vector3(w, 0.2, d), Vector3(0, 0.025 + 0.1, 0), walnut, "Case")
	var arch := CylinderMesh.new()
	arch.top_radius = w * 0.5
	arch.bottom_radius = w * 0.5
	arch.height = d
	arch.radial_segments = 32
	var top := k.place(r, arch, Vector3(0, 0.225, 0), walnut, "Arch")
	top.rotation.x = PI * 0.5
	# The grille: cloth in a gothic opening, with three fretwork bars, standing just proud of the face.
	var face := d * 0.5
	k.box(r, Vector3(0.17, 0.15, 0.006), Vector3(0, 0.2, face + 0.001), cloth, "Grille")
	var grille_top := CylinderMesh.new()
	grille_top.top_radius = 0.085
	grille_top.bottom_radius = 0.085
	grille_top.height = 0.006
	grille_top.radial_segments = 24
	var gt := k.place(r, grille_top, Vector3(0, 0.275, face + 0.001), cloth, "GrilleArch")
	gt.rotation.x = PI * 0.5
	for i in range(3):
		var bx := (float(i) - 1.0) * 0.05
		k.box(r, Vector3(0.012, 0.2 - absf(bx) * 0.9, 0.01), Vector3(bx, 0.24 - absf(bx) * 0.45, face + 0.005), dark, "Fret")
	# The dial, lit from behind, and its knobs.
	var dial := CylinderMesh.new()
	dial.top_radius = 0.028
	dial.bottom_radius = 0.028
	dial.height = 0.006
	dial.radial_segments = 24
	var glow := k.plain(Color(1.0, 0.78, 0.45), 0.3, 0.0, {"emission": Color(1.0, 0.62, 0.26), "emission_energy": 2.2})
	var dm := k.place(r, dial, Vector3(0, 0.075, face + 0.003), glow, "Dial")
	dm.rotation.x = PI * 0.5
	var brass := k.plain(Color(0.72, 0.52, 0.26), 0.3, 1.0)
	var bezel := TorusMesh.new()
	bezel.inner_radius = 0.027
	bezel.outer_radius = 0.033
	bezel.rings = 24
	bezel.ring_segments = 6
	var bz := k.place(r, bezel, Vector3(0, 0.075, face + 0.004), brass, "Bezel")
	bz.rotation.x = PI * 0.5
	for sx: float in [-1.0, 1.0]:
		var knob := k.cylinder(r, 0.014, 0.016, Vector3(sx * 0.095, 0.06, face + 0.008), dark, 16)
		knob.rotation.x = PI * 0.5
		knob.name = "Knob"
	return r


# ------------------------------------------------------------------------------------------------ shelves

func _shelves() -> void:
	var wall := -CabinRoom.D + CabinRoom.wall_inset()
	var plank := kit.pbr("rough_wood", {"triplanar": true, "tile": 0.5, "tint": Color(0.6, 0.45, 0.33), "fallback": Color(0.22, 0.15, 0.1)})
	var iron := kit.plain(Color(0.06, 0.055, 0.05), 0.6, 0.8)
	var length := SHELF_X.y - SHELF_X.x
	var mid := (SHELF_X.x + SHELF_X.y) * 0.5
	var z := wall + SHELF_DEPTH * 0.5
	for y: float in SHELF_Y:
		var board := kit.box(root, Vector3(length, 0.035, SHELF_DEPTH), Vector3(mid, y - 0.0175, z), plank, "Shelf")
		board.set_meta(&"support_surface", true)
		for bx: float in [SHELF_X.x + 0.15, SHELF_X.y - 0.15]:
			kit.box(root, Vector3(0.025, 0.16, 0.025), Vector3(bx, y - 0.035 - 0.08, wall + 0.0125), iron, "Bracket")
			var strut := kit.box(root, Vector3(0.02, 0.02, SHELF_DEPTH * 0.95), Vector3(bx, y - 0.035 - 0.07, wall + SHELF_DEPTH * 0.48), iron, "Strut")
			strut.rotation.x = -0.55
	var low: float = SHELF_Y[0]
	var high: float = SHELF_Y[1]
	# Upper shelf: the encyclopaedias, a jar or two.
	var books := kit.prop(root, scene.room, "book_encyclopedia_set_01", Vector3(mid - 0.22, high, z), 0.0, high)
	if books != null:
		_fit_depth(books, wall)
	_jar(Vector3(SHELF_X.y - 0.2, high, z + 0.01), 0.05, 0.14, Color(0.55, 0.3, 0.08), 0)
	_jar(Vector3(SHELF_X.y - 0.33, high, z - 0.02), 0.042, 0.11, Color(0.86, 0.8, 0.66), 1)
	# Lower shelf: jars of beans and honey, the binoculars, the compass and a pocket watch.
	_jar(Vector3(SHELF_X.x + 0.14, low, z), 0.055, 0.17, Color(0.42, 0.16, 0.08), 2)
	_jar(Vector3(SHELF_X.x + 0.27, low, z + 0.02), 0.045, 0.13, Color(0.78, 0.5, 0.1), 3)
	_jar(Vector3(SHELF_X.x + 0.38, low, z - 0.03), 0.04, 0.1, Color(0.3, 0.36, 0.14), 4)
	kit.prop(root, scene.room, "vintage_binocular", Vector3(mid + 0.12, low, z + 0.02), 70.0, low)
	kit.prop(root, scene.room, "seadogs_compass", Vector3(SHELF_X.y - 0.2, low, z + 0.03), 20.0, low)
	kit.prop(root, scene.room, "pocket_watch", Vector3(SHELF_X.y - 0.34, low, z + 0.05), -30.0, low)


## Keeps a model on its shelf: if it sticks out past the shelf's front or into the wall, slides it.
func _fit_depth(node: Node3D, wall: float) -> void:
	var box := CabinKit.solid_aabb(node, scene.room)
	if box.position.z < wall + 0.005:
		node.position.z += wall + 0.005 - box.position.z
	elif box.end.z > wall + SHELF_DEPTH:
		node.position.z -= box.end.z - (wall + SHELF_DEPTH)


## A glass storage jar with a lid and something in it (`what` picks the lid).
func _jar(at: Vector3, radius: float, height: float, contents: Color, what: int) -> void:
	var jar := Node3D.new()
	jar.name = "Jar"
	jar.position = at
	root.add_child(jar)
	var glass := StandardMaterial3D.new()
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.albedo_color = Color(0.75, 0.82, 0.8, 0.18)
	glass.roughness = 0.08
	glass.metallic_specular = 0.7
	glass.cull_mode = BaseMaterial3D.CULL_BACK
	var profile := PackedVector2Array([Vector2(0.0, 0.0), Vector2(radius * 0.92, 0.0), Vector2(radius, 0.008), Vector2(radius, height * 0.82),
		Vector2(radius * 0.82, height * 0.9), Vector2(radius * 0.8, height)])
	var shell := kit.place(jar, kit.lathe(profile, 28), Vector3.ZERO, glass, "Glass")
	shell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var fill := kit.plain(contents, 0.7, 0.0, {"noise": 2.0, "noise_strength": 0.6, "noise_scale": 30.0})
	var inside := kit.cylinder(jar, radius * 0.9, height * 0.62, Vector3(0, 0.004 + height * 0.31, 0), fill, 20)
	inside.name = "Contents"
	var lids: Array[Color] = [Color(0.6, 0.45, 0.2), Color(0.12, 0.1, 0.09), Color(0.45, 0.12, 0.08), Color(0.62, 0.6, 0.55), Color(0.25, 0.18, 0.1)]
	var lid := kit.plain(lids[what % lids.size()], 0.45, 0.6 if what % 2 == 0 else 0.0)
	var cap := kit.cylinder(jar, radius * 0.86, 0.02, Vector3(0, height + 0.009, 0), lid, 24)
	cap.name = "Lid"
	if what == 3:   # a cloth cover tied over the honey
		var cover := kit.cylinder(jar, radius * 0.95, 0.012, Vector3(0, height + 0.024, 0), kit.plain(Color(0.6, 0.18, 0.12), 0.9), 24, radius * 0.7)
		cover.name = "Cloth"
	CabinKit.rest_on(jar, scene.room, at.y)
	CabinKit.mark_prop(jar)


# ------------------------------------------------------------------------------------------------ the rifle

## The rifle on two pegs on the back wall, above the shelves.
func _rifle() -> void:
	var gun := kit.model("bolt_action_rifle_7_62")
	var wall_z := -CabinRoom.D + CabinRoom.wall_inset()
	var y := 1.97
	var xc := (SHELF_X.x + SHELF_X.y) * 0.5
	var pegs := Node3D.new()
	pegs.name = "RiflePegs"
	root.add_child(pegs)
	var peg_wood := kit.plain(Color(0.25, 0.16, 0.09), 0.6)
	for dx: float in [-0.32, 0.3]:
		var peg := kit.cylinder(pegs, 0.012, 0.09, Vector3(xc + dx, y - 0.03, wall_z + 0.045), peg_wood, 10)
		peg.rotation.x = PI * 0.5
	CabinKit.mark_prop(pegs, "wall", Vector3(0, 0, 1))
	if gun == null:
		return
	root.add_child(gun)
	var box := CabinKit.solid_aabb(gun, scene.room)
	if box.size.z > box.size.x:
		gun.rotation.y = PI * 0.5
	box = CabinKit.solid_aabb(gun, scene.room)
	gun.position += Vector3(xc - box.get_center().x, y - box.position.y, wall_z + 0.004 - box.position.z)
	CabinKit.mark_prop(gun, "wall", Vector3(0, 0, 1))


# ------------------------------------------------------------------------------------------------ by the fire

func _fireside() -> void:
	var hearth := scene.hearth
	# The rug: a bear pelt of stacked shells before the hearth.
	var rug_at := hearth.to_room(Vector3(0.05, 0.0, 2.15))
	var rug := Node3D.new()
	rug.name = "FurRug"
	rug.position = rug_at
	rug.rotation.y = hearth.root.rotation.y + 0.08
	root.add_child(rug)
	var fur := ShaderMaterial.new()
	fur.shader = FUR_SHADER
	fur.set_shader_parameter(&"seed", 2.7)
	var plane := PlaneMesh.new()
	plane.size = Vector2(1.7, 1.15)
	var shells := 18 if scene.tier() == "high" or scene.tier() == "ultra" else (10 if scene.tier() == "medium" else 6)
	for i in range(shells):
		var s := MeshInstance3D.new()
		s.name = "Shell%d" % i
		s.mesh = plane
		s.material_override = fur
		s.position.y = 0.003
		s.set_instance_shader_parameter(&"shell", float(i) / float(shells - 1))
		s.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if i > 0 else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		if i > 0:
			CabinKit.not_solid(s)
		rug.add_child(s)
	CabinKit.rest_on(rug, scene.room, 0.0)
	CabinKit.mark_prop(rug)
	# The rocking chair, turned to the fire, a blanket over its arm.
	var rock := kit.prop(root, scene.room, "Rockingchair_01", hearth.to_room(Vector3(1.15, 0.0, 2.05)), rad_to_deg(hearth.root.rotation.y) + CabinScene.ROCKER_YAW, 0.0)
	if rock != null:
		rock.name = "RockingChair"
	# Muddy boots kicked off in front of the door (cabin_life.gd); the pair is 0.89 m end to end, so it runs along the wall.
	var boots := kit.prop(root, scene.room, "rubber_boots", Vector3(-CabinRoom.W + 0.5, 0.0, CabinLife.DOOR_Z + 0.05), 84.0, 0.0)
	if boots != null:
		boots.name = "Boots"


# ------------------------------------------------------------------------------------------------ the floor

func _floor_things() -> void:
	var back := -CabinRoom.D + CabinRoom.wall_inset()
	var chest := kit.prop(root, scene.room, "treasure_chest", Vector3(-2.0, 0.0, back + 0.4), 4.0, 0.0, 0.85)
	if chest != null:
		var box := CabinKit.solid_aabb(chest, scene.room)
		if box.position.z < back + 0.02:
			chest.position.z += back + 0.02 - box.position.z
	var crate := kit.prop(root, scene.room, "wooden_crate_01", Vector3(-2.7, 0.0, back + 0.45), -12.0, 0.0)
	if crate != null:
		var box2 := CabinKit.solid_aabb(crate, scene.room)
		if box2.position.z < back + 0.02:
			crate.position.z += back + 0.02 - box2.position.z
		# The chest's lid and the crate's top: a stack of logbooks and an enamel pot.
		kit.prop(root, scene.room, "pot_enamel_01", Vector3(box2.get_center().x, 0.0, box2.get_center().z), 30.0, box2.end.y)


# ------------------------------------------------------------------------------------------------ the window

## A small lantern lit on the window sill's right end: a warm point against the cold glass.
func _sill_lantern() -> void:
	var span := CabinRoom.window_span()
	var sill_z := -CabinRoom.D + CabinRoom.wall_inset() + 0.02
	var lantern := kit.prop(root, scene.room, "Lantern_01", Vector3(span.y - 0.28, 0.0, sill_z), 25.0, CabinRoom.WIN_SILL, 0.8)
	if lantern == null:
		return
	lantern.name = "SillLantern"
	var box := CabinKit.solid_aabb(lantern, scene.room)
	var glow := Vector3(box.get_center().x, box.position.y + box.size.y * 0.42, box.get_center().z)
	var fm := ShaderMaterial.new()
	fm.shader = BOARD_FLAME
	fm.set_shader_parameter(&"energy", 4.0)
	fm.set_shader_parameter(&"flicker_seed", 7.1)
	scene.add_motion(fm)
	var q := QuadMesh.new()
	q.size = Vector2(0.014, 0.032) * CabinScene.UNIT
	var flame := MeshInstance3D.new()
	flame.name = "SillFlame"
	flame.mesh = q
	flame.material_override = fm
	flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	flame.position = glow * CabinScene.UNIT
	CabinKit.not_solid(flame)
	scene.fx.add_child(flame)
	var l := OmniLight3D.new()
	l.name = "SillLanternLight"
	l.light_color = Color(1.0, 0.62, 0.3)
	l.light_energy = 1.6
	l.omni_range = 1.4 * CabinScene.UNIT
	l.omni_attenuation = 1.4
	l.shadow_enabled = false
	l.set_meta(&"no_haze", true)
	l.position = (glow + Vector3(0, 0.02, 0.03)) * CabinScene.UNIT
	scene.fx.add_child(l)
	scene.add_flicker(l, 0.1, 1.1)


# ------------------------------------------------------------------------------------------------ antlers

## A stag's antlers on a round oak plaque (metres): the plaque's back centre at the origin, facing +z.
static func make_antlers(k: CabinKit, wood: Material) -> Node3D:
	var a := Node3D.new()
	a.name = "Antlers"
	var plaque := CylinderMesh.new()
	plaque.top_radius = 0.15
	plaque.bottom_radius = 0.16
	plaque.height = 0.03
	plaque.radial_segments = 32
	var p := k.place(a, plaque, Vector3(0, 0, 0.015), wood, "Plaque")
	p.rotation.x = PI * 0.5
	var bone := k.plain(Color(0.72, 0.64, 0.52), 0.55, 0.0, {"noise": 1.5, "noise_strength": 0.5, "noise_scale": 20.0})
	var tips := k.plain(Color(0.86, 0.82, 0.74), 0.45)
	var skull := SphereMesh.new()
	skull.radius = 0.05
	skull.height = 0.06
	k.place(a, skull, Vector3(0, 0.0, 0.045), bone, "Skull")
	for sx: float in [-1.0, 1.0]:
		var beam := PackedVector3Array([Vector3(sx * 0.03, 0.02, 0.05), Vector3(sx * 0.08, 0.06, 0.09), Vector3(sx * 0.16, 0.12, 0.12),
			Vector3(sx * 0.23, 0.22, 0.12), Vector3(sx * 0.26, 0.33, 0.09), Vector3(sx * 0.23, 0.44, 0.06)])
		var radii := PackedFloat32Array([0.019, 0.017, 0.015, 0.012, 0.01, 0.006])
		k.place(a, k.tube(beam, radii, 10), Vector3.ZERO, bone, "Beam")
		# Tines: brow, bez and trez, curving up and forward.
		for t: Array in [[1, Vector3(sx * 0.02, 0.1, 0.07), 0.11], [2, Vector3(sx * 0.0, 0.13, 0.05), 0.13], [3, Vector3(sx * -0.03, 0.12, 0.02), 0.12], [4, Vector3(sx * -0.05, 0.08, 0.0), 0.09]]:
			var from: Vector3 = beam[int(t[0])]
			var dir: Vector3 = t[1]
			var tine := PackedVector3Array([from, from + dir * 0.5 + Vector3(0, 0.01, 0.0), from + dir])
			var tr := PackedFloat32Array([radii[int(t[0])] * 0.8, radii[int(t[0])] * 0.55, 0.003])
			k.place(a, k.tube(tine, tr, 8), Vector3.ZERO, tips, "Tine")
	return a
