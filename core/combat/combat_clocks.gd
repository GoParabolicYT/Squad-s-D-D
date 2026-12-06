class_name CombatClocks
extends RefCounted
## Clocks in a fight (D5-SYS-10): a ritual being finished, water rising, reinforcements on the way. A clock has
## stages and moves one stage on every `every` rounds (at the top of each round); reaching a stage logs what it
## brings (its "effects" line for that stage, the DM's words), and the last stage completes it. Heroes can set it
## back (disrupting the ritual: "push" by -1). A clock is the DM's unless "visible": then players read its lines.
## Pure reads of the combat root's "clocks": {id: {id, name, stages, every, stage, rounds, effects, visible, done}}.

const MAX_STAGES := 12
const MAX_EVERY := 10
## Skill challenges (D5-SYS-03) are clocks of kind "challenge": {need, fails, ok, bad} and no rounds: N successes
## before M failures, each marked by the DM after a check ("mark" success | failure); the round doesn't move them.
const MAX_NEED := 12


static func is_challenge(clk: Dictionary) -> bool:
	return String(clk.get("kind", "")) == "challenge"


## A challenge's tally for the log and the panel: "2 of 4 successes, 1 of 3 failures".
static func tally(clk: Dictionary) -> String:
	return "%d of %d successes, %d of %d failures" % [int(clk.get("ok", 0)), int(clk.get("need", 1)), int(clk.get("bad", 0)), int(clk.get("fails", 1))]


static func clocks(state: Dictionary) -> Dictionary:
	var c: Variant = CombatState.root(state).get("clocks")
	return c if c is Dictionary else {}


static func clock(state: Dictionary, id: String) -> Dictionary:
	var c: Variant = clocks(state).get(id)
	return c if c is Dictionary else {}


## What a clock brings on reaching `stage`: its effects line for that stage, or "".
static func effect(clk: Dictionary, stage: int) -> String:
	var fx: Array = clk.get("effects", []) if clk.get("effects") is Array else []
	return String(fx[stage - 1]) if stage >= 1 and stage <= fx.size() else ""


## The log line for a clock reaching `stage`.
static func stage_line(clk: Dictionary, stage: int) -> String:
	var fx := effect(clk, stage)
	var stages := int(clk.get("stages", 1))
	var head := ("%s is complete" % clk.get("name", "The clock")) if stage >= stages else ("%s reaches stage %d of %d" % [clk.get("name", "The clock"), stage, stages])
	return head + (": " + fx if not fx.is_empty() else ".")


## How the clock stands, for the DM's panel: "Stage 2 of 4 · next in 1 round" (or "complete").
static func status(clk: Dictionary) -> String:
	if is_challenge(clk):
		if bool(clk.get("done", false)):
			return "succeeded" if int(clk.get("ok", 0)) >= int(clk.get("need", 1)) else "failed"
		return tally(clk)
	var stages := int(clk.get("stages", 1))
	var stage := int(clk.get("stage", 0))
	if bool(clk.get("done", false)) or stage >= stages:
		return "complete"
	var left := maxi(1, int(clk.get("every", 1)) - int(clk.get("rounds", 0)))
	return "stage %d of %d · next in %d round%s" % [stage, stages, left, "" if left == 1 else "s"]
