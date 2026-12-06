class_name FixIt
extends RefCounted
## Fix it (phase 14): every connection problem Lantern knows, in plain words, each with a one-button fix
## or the one step only the person can do. The cases live in res://core/net/data/fix_it.json; the
## Connection Doctor shows them (DoctorScreen params {"fix": id}, and a Fix it button on a failed check),
## and the Help bar opens the doctor with the id (ui/help/action_seed.gd).
##
##   var fix := FixIt.new()
##   fix.cases_for("cant_join", &"player")   # [{"id", "title", "says", "button", "action", "only_you"}]
##   fix.can_run("resync")                     # this PC can do it right now
##   fix.run("resync")                         # Result: ok with what happened, or why not
##
## Actions other parts of Lantern own (a new port, an IPv6 code, restoring a backup) register themselves:
##   FixIt.register("new_port", func() -> Result: ..., func() -> bool: return Net.is_online_host())

const DATA_PATH := "res://core/net/data/fix_it.json"
const FIREWALL_SCRIPT := "lantern_firewall.cmd"

## action -> {"run": Callable() -> Result, "ready": Callable() -> bool}
static var _actions: Dictionary[String, Dictionary] = {}

var data: Dictionary = {}


func _init(fix_data: Dictionary = {}) -> void:
	data = fix_data if not fix_data.is_empty() else load_data()


static func load_data() -> Dictionary:
	var r := JsonUtil.read_file(DATA_PATH)
	if not r.ok or not (r.value is Dictionary):
		push_error("FixIt: couldn't read %s: %s" % [DATA_PATH, r.message])
		return {}
	return r.value


## Lets another part of Lantern provide an action: `run` does it, `ready` says whether it can right now.
static func register(action: String, run_fn: Callable, ready_fn: Callable = Callable()) -> void:
	_actions[action] = {"run": run_fn, "ready": ready_fn}


static func unregister(action: String) -> void:
	_actions.erase(action)


## The cases for a Help bar id ("cant_join") or a case id ("firewall"), for one side ("dm" or "player").
func cases_for(ask: String, side: StringName) -> Array[Dictionary]:
	var ids: Array = (data.get("asks", {}) as Dictionary).get(ask, [ask])
	var out: Array[Dictionary] = []
	for raw: Variant in ids:
		var c := case(str(raw))
		if not c.is_empty() and _fits(c, side):
			out.append(c)
	return out


## The cases a Connection Doctor check points at, when it fails or warns.
func cases_for_step(step_id: String, side: StringName) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var all: Dictionary = data.get("cases", {})
	for id: Variant in all:
		var c := case(str(id))
		if (c.get("steps", []) as Array).has(step_id) and _fits(c, side):
			out.append(c)
	return out


## One case with its id filled in ({} when there's no such case).
func case(id: String) -> Dictionary:
	var raw: Variant = (data.get("cases", {}) as Dictionary).get(id)
	if not (raw is Dictionary):
		return {}
	var c := (raw as Dictionary).duplicate(true)
	c["id"] = id
	return c


## Can this PC do `action` right now (so the case shows its Fix it button)?
func can_run(action: String) -> bool:
	if action.is_empty():
		return false
	if _actions.has(action):
		var ready_fn: Callable = _actions[action]["ready"]
		return not ready_fn.is_valid() or bool(ready_fn.call())
	match action:
		"resync":
			return Net.is_joined() and Net.seat != null and Net.seat.is_joined()
		"rejoin":
			return not Net.is_hosting() and not str(PlayerIdentity.last_table().get("code", "")).is_empty()
		"open_join", "run_checks":
			return true
		"firewall_rule":
			return OS.get_name() == "Windows" and FileAccess.file_exists(firewall_script())
	return false


## Does it. Ok: what happened, in a sentence for a toast. Not ok: why not, and what to do instead.
func run(action: String) -> Result:
	if _actions.has(action):
		var r: Variant = (_actions[action]["run"] as Callable).call()
		return r if r is Result else Result.success("Done.")
	match action:
		"resync":
			if not can_run("resync"):
				return Result.fail(&"not_joined", "You're not at a table right now, so there's nothing to refresh.")
			Net.seat.transport.send(Net.seat.host_peer, Envelope.encode(&"sync"))
			return Result.success("Asked the DM's PC for a fresh copy of the table. You keep your seat.")
		"rejoin":
			var last := PlayerIdentity.last_table()
			var read := InviteCode.read(str(last.get("code", "")))
			if not read.ok:
				return Result.fail(&"no_code", "There's no table to rejoin yet: paste the DM's code into Join.")
			Net.cancel_join()
			var joined := Net.join(read.value, PlayerIdentity.display_name())
			return Result.success("Joining %s again: your seat is kept." % str(last.get("name", "the table"))) if joined.ok else joined
		"open_join":
			Bus.go(&"join")
			return Result.success("")
		"firewall_rule":
			return add_firewall_rule()
	return Result.fail(&"not_here", "This fix isn't available here yet: do the step below instead.")


## Runs the installer's lantern_firewall.cmd as administrator (Windows asks the person once).
func add_firewall_rule() -> Result:
	var path := firewall_script()
	if OS.get_name() != "Windows" or not FileAccess.file_exists(path):
		return Result.fail(&"no_script", "Lantern's firewall helper isn't next to Lantern on this PC: add the rule by hand (step below).")
	var command := "Start-Process -FilePath '%s' -Verb RunAs" % path.replace("'", "''")
	var pid := OS.create_process("powershell", PackedStringArray(["-NoProfile", "-WindowStyle", "Hidden", "-Command", command]))
	if pid <= 0:
		return Result.fail(&"not_started", "Windows didn't start the firewall helper: add the rule by hand (step below).")
	return Result.success("Windows will ask to let Lantern add its firewall rule: say Yes, then run the checks again.")


static func firewall_script() -> String:
	return OS.get_executable_path().get_base_dir().path_join(FIREWALL_SCRIPT)


static func _fits(c: Dictionary, side: StringName) -> bool:
	var s := str(c.get("side", "both"))
	return s == "both" or s == String(side)
