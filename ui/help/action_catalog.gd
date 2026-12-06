class_name ActionCatalog
extends RefCounted
## Every DM and player action in one list, sorted into a tree by its path ("Sky/Change the weather"), so the
## DM's action tree (ActionTree), the Help bar's "Do it" buttons and the coach all read the same thing.
##
## Reach the shared catalog through `Actions` (ui/help/actions.gd), never by building one: other streams add
## their actions with ONE line, usually when their screen opens, bound to the live screen:
##
##   Actions.add("Battle/Start a fight", "Set up a fight and roll initiative.", open_fight,
##       {"roles": "dm", "keywords": ["combat", "initiative"], "when": Actions.when_fight(false)})
##
## An action: {path, label, category, tooltip, keywords, roles ("dm" | "player" | "both"), shortcut, when
## (func(ctx: Dictionary) -> bool, optional), call (func() -> void), help (a help topic id), status ("ready" |
## "coming"), order}. A Callable bound to a freed screen simply stops being offered. Adding the same path
## again replaces it, so a screen that opens twice never doubles its actions.

const ROLES: Array[String] = ["dm", "player", "both"]

## The DM tree's top level, in the order it shows (paths whose first part isn't here sort after them).
const DM_CATEGORIES: Array[String] = ["Scene and maps", "Places and doors", "Party", "Battle", "Story", "Sky",
	"Sound", "Dice", "Time machine", "Connection", "Settings", "Help"]
## The players' shorter tree.
const PLAYER_CATEGORIES: Array[String] = ["My hero", "My turn", "Talk", "Dice", "Look around", "Connection", "Settings", "Help"]

var actions: Dictionary[String, Dictionary] = {}
var _next_order := 0


## Adds (or replaces) an action. `opts`: roles, keywords, shortcut, when, help, status ("coming" for an action
## that isn't built yet: it shows in the tree, greyed, and explains itself), order.
func add(path: String, tooltip: String, call: Callable, opts: Dictionary = {}) -> void:
	var clean := path.strip_edges().trim_prefix("/").trim_suffix("/")
	if clean.is_empty():
		return
	var parts := clean.split("/", false)
	var roles := String(opts.get("roles", "both"))
	if not ROLES.has(roles):
		roles = "both"
	var words := PackedStringArray()
	for k: Variant in opts.get("keywords", []):
		words.append(String(k).to_lower())
	var order := int(opts.get("order", -1))
	if order < 0:
		order = int((actions.get(clean, {}) as Dictionary).get("order", _next_order))
		_next_order += 1
	actions[clean] = {
		"path": clean, "label": parts[parts.size() - 1], "category": parts[0],
		"tooltip": tooltip, "keywords": words, "roles": roles,
		"shortcut": String(opts.get("shortcut", "")),
		"when": opts.get("when", Callable()) as Callable,
		"call": call,
		"help": String(opts.get("help", "")),
		"status": String(opts.get("status", "ready")),
		"order": order,
	}


func remove(path: String) -> void:
	actions.erase(path)


func has(path: String) -> bool:
	return actions.has(path)


## The action at `path`, or {} when there is none.
func find(path: String) -> Dictionary:
	return actions.get(path, {})


func size() -> int:
	return actions.size()


## Whether this role sees the action at all ("dm" sees "dm" and "both"; "player" sees "player" and "both").
static func for_role(a: Dictionary, role: String) -> bool:
	var r := String(a.get("roles", "both"))
	return r == "both" or r == role or (role == "dm" and r == "dm")


## Whether the action can run now: built, its call still alive, and its `when` (if any) says yes.
static func available(a: Dictionary, ctx: Dictionary) -> bool:
	if a.is_empty() or String(a.get("status", "ready")) == "coming":
		return false
	var call: Callable = a.get("call", Callable())
	if not call.is_valid():
		return false
	var when: Callable = a.get("when", Callable())
	if when.is_valid():
		return bool(when.call(ctx))
	return true


## The actions this role sees, in tree order (by category as listed for the role, then as added).
func listed(role: String) -> Array[Dictionary]:
	var cats: Array[String] = DM_CATEGORIES if role == "dm" else PLAYER_CATEGORIES
	var out: Array[Dictionary] = []
	for path: String in actions:
		var a: Dictionary = actions[path]
		if for_role(a, role):
			out.append(a)
	out.sort_custom(func(x: Dictionary, y: Dictionary) -> bool:
		var cx := cats.find(String(x["category"]))
		var cy := cats.find(String(y["category"]))
		cx = cats.size() if cx < 0 else cx
		cy = cats.size() if cy < 0 else cy
		if cx != cy:
			return cx < cy
		if String(x["category"]) != String(y["category"]):
			return String(x["category"]) < String(y["category"])
		return int(x["order"]) < int(y["order"]))
	return out


## Runs the action at `path`. Plain-English failures, for a toast.
func run(path: String, ctx: Dictionary = {}) -> Result:
	var a := find(path)
	if a.is_empty():
		return Result.fail(&"unknown", "There's no action called \"%s\"." % path)
	if String(a.get("status", "ready")) == "coming":
		return Result.fail(&"coming", "\"%s\" isn't built yet. %s" % [String(a["label"]), String(a["tooltip"])])
	var call: Callable = a["call"]
	if not call.is_valid():
		return Result.fail(&"gone", "\"%s\" isn't available on this screen." % String(a["label"]))
	var when: Callable = a.get("when", Callable())
	if when.is_valid() and not bool(when.call(ctx)):
		return Result.fail(&"not_now", "\"%s\" isn't available right now." % String(a["label"]))
	call.call()
	return Result.success(path)


## Actions whose words match `text` (every word, prefix match), best first: label, then keywords, then the tip.
func search(text: String, role: String, limit: int = 8) -> Array[Dictionary]:
	var words := HelpText.words(text)
	var out: Array[Dictionary] = []
	if words.is_empty():
		return out
	var scored: Array[Array] = []
	for a: Dictionary in listed(role):
		var score := 0.0
		var hay_label := HelpText.words(String(a["label"]) + " " + String(a["category"]))
		var hay_keys := HelpText.words(" ".join(a["keywords"]))
		var hay_tip := HelpText.words(String(a["tooltip"]))
		var all_found := true
		for w: String in words:
			var s := maxf(HelpText.match_score(w, hay_label) * 3.0, maxf(HelpText.match_score(w, hay_keys) * 2.5, HelpText.match_score(w, hay_tip)))
			if s <= 0.0:
				all_found = false
			score += s
		if score > 0.0 and (all_found or score >= 3.0 * words.size() * 0.6):
			scored.append([score + (1.0 if all_found else 0.0), a])
	scored.sort_custom(func(x: Array, y: Array) -> bool: return float(x[0]) > float(y[0]))
	for s: Array in scored.slice(0, limit):
		out.append(s[1] as Dictionary)
	return out
