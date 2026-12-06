class_name VfxHeatShimmer
extends MeshInstance3D
## Heat shimmer for any warm light: a plume of hot air above a torch, campfire, candle, lantern or brazier
## that bends what lies behind it (game/vfx/shaders/vfx_heat_shimmer.gdshader). One line attaches it:
##
##     light.add_child(VfxHeatShimmer.new())                    # sized from the light's range and colour
##     light.add_child(VfxHeatShimmer.new(&"campfire"))         # or a kind: candle, lantern, torch,
##                                                             #   standing_torch, brazier, campfire, bonfire
##     light.add_child(VfxHeatShimmer.new(&"campfire", 1.8))    # or a kind and a width in metres
##     VfxHeatShimmer.kind_for("Wall torch") -> &"torch"        # a light's label to a kind (&"" = no heat)
##
## The plume starts just under the light (lights sit a little above their flames) and climbs straight up in
## the world, whatever the parent's rotation. All shimmers share one material; each one's strength, warmth
## and seed are instance uniforms, so a room full of torches is one shader. Cost: one card per light and a
## copy of the opaque scene per frame, shared with every other screen-reading effect. It hides itself on
## the Low tier and whenever lantern_distortion is 0 (post-processing Off, or Reduce motion on), following
## Graphics `changed` and the Settings key, so it costs nothing there.
##
## A parent Light3D gets meta "no_haze" so Graphics doesn't add its own generic haze on top; if Graphics
## got there first, its card is hidden (not freed) while this one lives.

const SHADER := preload("res://game/vfx/shaders/vfx_heat_shimmer.gdshader")
## kind -> [width m, height m, how far below the light the plume starts (m), strength]
const KINDS := {
	&"candle": [0.1, 0.32, 0.08, 0.55],
	&"lantern": [0.2, 0.5, 0.12, 0.6],
	&"torch": [0.34, 1.0, 0.28, 1.0],
	&"standing_torch": [0.38, 1.1, 0.3, 1.0],
	&"brazier": [0.75, 1.5, 0.4, 1.1],
	&"campfire": [1.1, 2.1, 0.55, 1.2],
	&"bonfire": [2.2, 4.0, 1.0, 1.35],
}
const GRAPHICS_HAZE_NAME := "HeatHaze"

static var _material: ShaderMaterial
static var _quad: QuadMesh

@export var kind: StringName = &"auto"
@export var width_m := 0.0             ## 0 = the kind's width; height follows the kind's proportions
@export var strength := 1.0            ## multiplies the kind's own strength
## For tests and previews: "" follows Graphics, else "low" | "medium" | "high" | "ultra".
var tier_override := ""
## For tests: true/false forces the distortion on or off; null follows Graphics and Settings.
var distortion_override: Variant = null

var _fitted := ""
var _hidden_haze: Node3D


func _init(kind_name: StringName = &"auto", width: float = 0.0) -> void:
	kind = kind_name
	width_m = width
	name = "HeatShimmer"
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	set_meta(&"gfx_ignore", true)


## A light's label (as maps name them) to a kind: &"" for lights that give off no heat worth showing.
static func kind_for(label: String) -> StringName:
	var l := label.to_lower()
	for pair: Array in [["bonfire", &"bonfire"], ["pyre", &"bonfire"], ["campfire", &"campfire"], ["camp fire", &"campfire"],
			["hearth", &"campfire"], ["fireplace", &"campfire"], ["brazier", &"brazier"], ["forge", &"brazier"],
			["standing torch", &"standing_torch"], ["torch", &"torch"], ["sconce", &"torch"], ["lantern", &"lantern"],
			["lamp", &"lantern"], ["candle", &"candle"]]:
		if l.contains(String(pair[0])):
			return pair[1]
	for cold: String in ["chest", "crystal", "glow", "moon", "magic", "darkness", "light spell", "dancing lights", "faerie"]:
		if l.contains(cold):
			return &""
	return &"auto"


func _enter_tree() -> void:
	var lamp := get_parent() as Light3D
	if lamp != null:
		lamp.set_meta(&"no_haze", true)
		var other := lamp.get_node_or_null(GRAPHICS_HAZE_NAME) as Node3D
		if other != null and other != self and other.visible:
			other.visible = false
			_hidden_haze = other


func _exit_tree() -> void:
	if _hidden_haze != null and is_instance_valid(_hidden_haze):
		_hidden_haze.visible = true
	_hidden_haze = null


func _ready() -> void:
	if _material == null:
		_material = ShaderMaterial.new()
		_material.shader = SHADER
		_material.render_priority = -64  # before flames, sparks and glows, which stay crisp on top
		_quad = QuadMesh.new()
		_quad.size = Vector2.ONE
	mesh = _quad
	material_override = _material
	custom_aabb = AABB(Vector3(-0.5, -0.5, -0.5), Vector3.ONE)
	fit()
	var g := get_node_or_null(^"/root/Graphics")
	if g != null and g.has_signal(&"changed") and not g.is_connected(&"changed", refresh):
		g.connect(&"changed", refresh)
	var s := get_node_or_null(^"/root/Settings")
	if s != null and s.has_signal(&"changed") and not s.is_connected(&"changed", _on_setting):
		s.connect(&"changed", _on_setting)
	refresh()


## Re-sizes the plume from `kind`, `width_m`, `strength` and the parent light (call after changing them).
func fit() -> void:
	if not is_inside_tree():
		return
	var k := resolved_kind()
	var spec: Array = KINDS[k]
	var w := float(spec[0])
	var h := float(spec[1])
	if width_m > 0.0:
		h *= width_m / w
		w = width_m
	var drop := float(spec[2]) * w / float(spec[0])
	var lamp := get_parent() as Light3D
	var warm := 1.0
	if lamp != null:
		var c := lamp.light_color
		warm = clampf((c.r - c.b) * 1.6 + 0.15, 0.0, 1.0)
	# Upright and unscaled whatever the parent does; the shader faces it to the camera.
	var parent3 := get_parent() as Node3D
	var base := parent3.global_position if parent3 != null else global_position
	global_transform = Transform3D(Basis.from_scale(Vector3(w, h, w)), base + Vector3(0.0, h * 0.5 - drop, 0.0))
	set_instance_shader_parameter(&"strength", clampf(float(spec[3]) * strength, 0.0, 2.0))
	set_instance_shader_parameter(&"warmth", warm)
	set_instance_shader_parameter(&"seed", float(get_instance_id() % 997) * 0.37)
	_fitted = String(k)


## The kind in use: `kind`, or for &"auto" one picked from the parent light's range.
func resolved_kind() -> StringName:
	if KINDS.has(kind):
		return kind
	var omni := get_parent() as OmniLight3D
	var reach := omni.omni_range if omni != null else 6.0
	if reach < 2.0:
		return &"candle"
	if reach < 4.5:
		return &"lantern"
	if reach < 11.0:
		return &"torch"
	if reach < 16.0:
		return &"brazier"
	return &"campfire"


## Shows or hides the plume for the current tier and distortion setting.
func refresh() -> void:
	visible = active()


## Whether the shimmer draws: not on Low, and only while distortion is on.
func active() -> bool:
	var t := tier_override
	if t.is_empty():
		var g := get_node_or_null(^"/root/Graphics") if is_inside_tree() else null
		t = String(g.call(&"tier")) if g != null and g.has_method(&"tier") else "high"
	if t == "low":
		return false
	if distortion_override != null:
		return bool(distortion_override)
	var s := get_node_or_null(^"/root/Settings") if is_inside_tree() else null
	if s != null and s.has_method(&"get_value") and bool(s.call(&"get_value", "access/reduce_motion")):
		return false
	var g2 := get_node_or_null(^"/root/Graphics") if is_inside_tree() else null
	if g2 != null and g2.has_method(&"feature"):
		var on: Variant = g2.call(&"feature", "distortion")
		if on != null and not bool(on):
			return false
	return true


func _on_setting(key: String, _value: Variant) -> void:
	if key == "access/reduce_motion" or key.begins_with("graphics/"):
		refresh()
