class_name VfxTrack
extends RefCounted
## One timed piece of a playing effect (an emitter, a ring, a light, a shake...), owned by VfxPlayer.
## Times are seconds on the player's clock. `node` is a pooled node, returned to the pool when the track ends.

const PARTICLES := 0
const MESH := 1
const LIGHT := 2
const RIBBON := 3
const TRAVEL := 4
const SHAKE := 5
const SOUND := 6
const DISSOLVE := 7
const SCREEN_FLASH := 8
const CALL := 9

var type := 0
var effect := 0          # the effect id this track belongs to
var start := 0.0
var end := 0.0
var node: Node3D = null
var started := false
var done := false
var critical := false
var data: Dictionary = {}


func progress(now: float) -> float:
	return clampf((now - start) / maxf(end - start, 0.0001), 0.0, 1.0)
