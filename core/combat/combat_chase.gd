class_name CombatChase
extends RefCounted
## Chases (D2-SYS-61), an optional tracker beside the order: the quarry and the pursuers each have a position
## along the chase (feet run since it began; the quarry starts with a head start). On its turn a runner moves
## its speed, or twice that with a Dash. Each can Dash freely 3 + its Constitution modifier times; every Dash
## after that asks for a DC 10 Constitution check, and a failure costs a level of exhaustion. The gap to the
## nearest runner on the other side gives a band (in reach, close, near, far, losing sight). Complications: a
## d20 at the end of a runner's turn, 1-4 brings one (Lantern's own short list; the DM rules the details).
## Pure reads of the combat root's "chase": {"rows": {combatant id: {"ft", "dashes", "side"}}, "lead"}.

const FREE_DASHES := 3
const DASH_DC := 10
const COMPLICATION_ON := 4
const BANDS: Array = [[5, "in reach"], [30, "close"], [60, "near"], [120, "far"]]
const FAR_LABEL := "losing sight"
const COMPLICATIONS: Array[String] = [
	"Something blocks the way (a cart, a fallen branch): DC 10 Dexterity (Acrobatics) to vault it, or lose 10 feet.",
	"Loose ground underfoot: DC 10 Dexterity save, or fall prone.",
	"A crowd, a herd or thick brush slows them: they lose 10 feet.",
	"A sharp turn: DC 10 Wisdom (Perception) to spot it, or lose 10 feet.",
	"A low branch, a sign, a washing line: DC 10 Dexterity save, or take 1d4 bludgeoning damage.",
	"A short cut: DC 10 Wisdom (Survival) to take it and gain 10 feet.",
	"A stitch in the side: DC 10 Constitution save, or no Dash on the next turn.",
	"A dead end ahead: they lose 10 feet doubling back.",
]


static func chase(state: Dictionary) -> Dictionary:
	var ch: Variant = CombatState.root(state).get("chase")
	return ch if ch is Dictionary else {}


static func is_on(state: Dictionary) -> bool:
	var rows: Variant = chase(state).get("rows")
	return rows is Dictionary and not (rows as Dictionary).is_empty()


static func row(state: Dictionary, id: String) -> Dictionary:
	var rows: Variant = chase(state).get("rows")
	if rows is Dictionary and (rows as Dictionary).get(id) is Dictionary:
		return (rows as Dictionary)[id]
	return {}


## Free Dashes before the Constitution checks start: 3 + its Constitution modifier (at least 0).
static func free_dashes(state: Dictionary, c: Dictionary) -> int:
	return maxi(0, FREE_DASHES + CombatState.ability_mod(state, c, "con"))


## Whether its next Dash needs the DC 10 Constitution check.
static func dash_needs_check(state: Dictionary, c: Dictionary) -> bool:
	return int(row(state, String(c.get("id", ""))).get("dashes", 0)) >= free_dashes(state, c)


## The gap in feet to the nearest runner on the other side (-1 when there's none): ahead of a pursuer, behind
## the quarry. Negative gaps don't happen: a pursuer that passes the quarry is level with it (0).
static func gap(state: Dictionary, id: String) -> int:
	var me := row(state, id)
	if me.is_empty():
		return -1
	var best := -1
	var rows: Dictionary = chase(state)["rows"]
	for k: Variant in rows:
		var o: Dictionary = rows[k]
		if String(o.get("side", "")) == String(me.get("side", "")):
			continue
		var q := int(me["ft"]) if String(me["side"]) == "quarry" else int(o["ft"])
		var p := int(o["ft"]) if String(me["side"]) == "quarry" else int(me["ft"])
		var g := maxi(0, q - p)
		if best < 0 or g < best:
			best = g
	return best


static func band(gap_ft: int) -> String:
	if gap_ft < 0:
		return ""
	for b: Variant in BANDS:
		if gap_ft <= int((b as Array)[0]):
			return String((b as Array)[1])
	return FAR_LABEL
