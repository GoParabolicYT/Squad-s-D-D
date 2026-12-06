class_name LooksDirector
extends Node
## Keeps a scene's environment on a look and eases it to the next one (the DM's day/night and weather cycles, the
## clock moving on): LooksLibrary.blend from where it is now to the new look over a few seconds, applied each
## frame only while it moves (then it stops processing: no cost while the look holds). Drives the scene's
## LooksExtras too, if it has one.
##
##   var looks := LooksDirector.new()
##   add_child(looks)
##   looks.bind(env, sun)                  # and optionally looks.extras = <a LooksExtras in the scene>
##   looks.show_now(look)                  # a new map: straight there
##   looks.ease_to(look, 3.0)              # the state moved on: ease there

signal look_changed(look: Dictionary)

var env: Environment
var sun: DirectionalLight3D
var extras: LooksExtras
var quality_tier := ""            # "" = the Graphics tier (and Graphics scales the result)
var current: Dictionary = {}
var _from: Dictionary = {}
var _to: Dictionary = {}
var _t := 1.0
var _seconds := 1.0


func _ready() -> void:
	set_process(false)


func bind(environment: Environment, light: DirectionalLight3D) -> void:
	env = environment
	sun = light
	if not current.is_empty():
		_apply()


func show_now(look: Dictionary) -> void:
	current = look
	_t = 1.0
	set_process(false)
	_apply()


func ease_to(look: Dictionary, seconds: float = 3.0) -> void:
	if current.is_empty() or seconds <= 0.0:
		show_now(look)
		return
	_from = current
	_to = look
	_t = 0.0
	_seconds = seconds
	set_process(true)


func is_easing() -> bool:
	return _t < 1.0


func _process(delta: float) -> void:
	_t = minf(1.0, _t + delta / maxf(_seconds, 0.001))
	current = LooksLibrary.blend(_from, _to, smoothstep(0.0, 1.0, _t))
	_apply()
	if _t >= 1.0:
		set_process(false)


func _apply() -> void:
	if env == null:
		return
	LooksLibrary.apply(env, sun, current, quality_tier)
	if extras != null:
		extras.apply(current, quality_tier if not quality_tier.is_empty() else LooksLibrary.current_tier())
	look_changed.emit(current)
