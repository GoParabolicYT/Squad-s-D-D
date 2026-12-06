class_name VaultTestCase
extends TestCase
## Shared set-up for the Vault's tests (no tests of its own): a fresh folder under user://test_tmp/ for
## each test, removed afterwards, and helpers to make campaigns and drive a table the way the host does.

const NOTE_ADD := &"test.note.add"
const NOTE_ADDED := &"test.note.added"

var tmp := ""
var _stores: Array[StateStore] = []


func before_each() -> void:
	tmp = "user://test_tmp/%s/" % Ids.make("t_").to_lower()
	DirAccess.make_dir_recursive_absolute(tmp)


func after_each() -> void:
	release_stores()
	FileTree.remove(tmp)


## attached_store() connects a lambda that holds the store to the store's own signal (a reference
## cycle); this breaks it so nothing leaks at exit.
func release_stores() -> void:
	for store in _stores:
		for c: Dictionary in store.events_applied.get_connections():
			store.events_applied.disconnect(c["callable"] as Callable)
		store.journal = Callable()
	_stores.clear()


## The app's modules plus a test module whose events carry text (unicode included), nested data and
## fractions, to stress the journal's canonical JSON.
static func registry() -> ActionRegistry:
	var reg := Modules.registry()
	reg.command(NOTE_ADD, func(_state: Dictionary, cmd: Command, _ctx: CommandContext) -> Result:
		var n := int(cmd.payload.get("count", 1))
		var specs: Array = []
		for i in range(n):
			specs.append({"type": NOTE_ADDED, "payload": {"text": String(cmd.payload.get("text", "")), "i": i, "weight": cmd.payload.get("weight", 0.5), "tags": {"b": [1, 2], "a": "x"}}})
		return Result.success(specs))
	reg.event(NOTE_ADDED, func(state: Dictionary, e: GameEvent) -> PackedStringArray:
		var notes: Array = state.get_or_add("notes", [])
		notes.append(e.payload.duplicate(true))
		return PackedStringArray(["notes"]),
		func(_e: GameEvent) -> Array: return [])
	return reg


func library() -> CampaignLibrary:
	return CampaignLibrary.new(tmp + "campaigns/")


## Makes a campaign and returns its folder.
func new_campaign(campaign_name: String = "Test campaign") -> String:
	var lib := library()
	var r := lib.create(campaign_name, "2014", Modules.initial_state(), 1_000)
	assert_ok(r, "create a campaign")
	return lib.folder(String(r.value))


func session_for(dir: String, every: int = 50, per_segment: int = 40) -> CampaignSession:
	var s := CampaignSession.new(dir, registry())
	s.snapshot_every = every
	s.per_segment = per_segment
	s.history_for_undo = 20
	s.clock = func() -> int: return 5_000
	return s


## A store wired to `session` the way the Vault wires the host's: journal first, snapshots after.
func attached_store(session: CampaignSession, table: Dictionary) -> StateStore:
	var store := StateStore.new(registry(), Modules.initial_state())
	assert_ok(store.load_snapshot(table), "load the table")
	store.journal = session.append
	store.events_applied.connect(func(_a: Array[GameEvent]) -> void: session.after_applied(store.state, store.last_seq))
	_stores.append(store)
	return store


func add(store: StateStore, amount: int) -> Result:
	return store.dispatch(Command.create(CounterModule.ADD, {"amount": amount}), CommandContext.new("dm", CommandContext.DM, 1_000))


func note(store: StateStore, text: String, count: int = 1) -> Result:
	return store.dispatch(Command.create(NOTE_ADD, {"text": text, "count": count, "weight": 0.25}), CommandContext.new("dm", CommandContext.DM, 1_000))


## A deterministic walk of counter changes that stays in range: the amount for step `i` given `value`.
static func step_amount(i: int, value: int) -> int:
	var amount := (i * 7919) % 17 - 8
	if amount == 0:
		amount = 3
	if absi(value + amount) > 900:
		amount = -amount
	return amount


func counter(state: Dictionary) -> int:
	return CounterModule.value(state)
