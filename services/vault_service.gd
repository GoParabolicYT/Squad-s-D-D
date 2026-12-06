class_name VaultService
extends Node
## Autoload `Vault` (Phase 2): the DM's campaigns, kept so nothing is ever lost.
##
## - The open campaign's journal is the host StateStore's write-ahead sink (attach()): every accepted
##   action is on disk before it's applied or broadcast. There's no Save button because nothing is ever
##   unsaved.
## - Snapshots every N actions, rolling backups (hourly while something changed, and at session end) with an
##   optional mirror folder, crash recovery on open, and the Time Machine (preview any point; restoring
##   starts a new timeline and never deletes history).
## - Campaign library: create, open, duplicate, export/import .lantern bundles, delete with undo.
## The work is done by core/save and core/campaign; this keeps them in step with the app.

signal campaigns_changed
signal campaign_opened(campaign_id: String, report: Dictionary)
signal campaign_closed(campaign_id: String)
## The open campaign now shows a different point in time (a restore or a timeline switch). Whoever holds
## the host's StateStore reloads it with `table` (StateStore.load_snapshot); the journal stays attached.
signal table_replaced(table: Dictionary)
signal timeline_changed
signal backup_made(path: String)
signal problem(message: String)

const POLICY_KIND := "lantern.backup_policy"
const DAY_MS := 86400000

var campaigns_dir := ""
var characters_dir := ""
var policy_path := ""
var registry: ActionRegistry = Modules.registry()
var migrations := SaveMigrations.new()
var library: CampaignLibrary
var characters: CharacterLibrary
var session: CampaignSession = null
## What the open campaign loaded: {"state", "last_seq", "history", "report"} (StateStore.load_snapshot).
var loaded: Dictionary = {}
## Backup policy (core/save/schemas/backup_policy.schema.json): every_minutes, keep, at_session_end, mirror_dir.
var policy: Dictionary = {}
var clock: Callable = func() -> int: return int(Time.get_unix_time_from_system() * 1000.0)

var _store: StateStore = null
var _next_backup_msec := 0
var _changed_since_backup := false
var _opened_at_seq := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if library == null:
		configure(AppPaths.campaigns_dir(), AppPaths.characters_dir(), AppPaths.root() + "vault.json")


func _exit_tree() -> void:
	close_campaign()  # quitting closes cleanly: final snapshot, session-end backup, LOCK removed


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		close_campaign()


## Where the Vault keeps things (tests point it at a temporary folder).
func configure(campaigns: String, characters_folder: String, policy_file: String) -> void:
	campaigns_dir = campaigns
	characters_dir = characters_folder
	policy_path = policy_file
	library = CampaignLibrary.new(campaigns_dir, migrations)
	characters = CharacterLibrary.new(characters_dir)
	policy = _load_policy()
	library.purge_trash(now(), VaultDefaults.number("trash", "keep_days") * DAY_MS)


func now() -> int:
	return int(clock.call())


func _process(_delta: float) -> void:
	if session != null and _changed_since_backup and Time.get_ticks_msec() >= _next_backup_msec:
		backup_now("hourly")


# ------------------------------------------------------------------------------------------------ library

func list_campaigns() -> Array[Dictionary]:
	return library.list()


func create_campaign(campaign_name: String, ruleset: String = "2014") -> Result:
	var r := library.create(campaign_name, ruleset, Modules.initial_state(), now())
	if r.ok:
		campaigns_changed.emit()
	return r


func duplicate_campaign(campaign_id: String) -> Result:
	if is_open(campaign_id):
		session.snapshot_now(current_state(), current_seq())
	var r := library.duplicate_campaign(campaign_id, now())
	if r.ok:
		campaigns_changed.emit()
	return r


## Moves a campaign to the trash. Value: the entry to pass to undelete_campaign() (the Undo in the toast).
func delete_campaign(campaign_id: String) -> Result:
	if is_open(campaign_id):
		return Result.fail(&"open", "That campaign is open. Close it before deleting it.")
	var r := library.delete(campaign_id, now())
	if r.ok:
		campaigns_changed.emit()
	return r


func undelete_campaign(trash_entry: String) -> Result:
	var r := library.undelete(trash_entry)
	if r.ok:
		campaigns_changed.emit()
	return r


## Writes a .lantern file of a campaign to `dest_path`.
func export_campaign(campaign_id: String, dest_path: String) -> Result:
	if not library.exists(campaign_id):
		return Result.fail(&"missing", "That campaign isn't there any more.")
	if is_open(campaign_id):
		session.snapshot_now(current_state(), current_seq())
	var path := dest_path if dest_path.ends_with(Bundle.EXT) else dest_path + Bundle.EXT
	return Bundle.pack(library.folder(campaign_id), path, now())


## Imports a .lantern file (a shared campaign or a backup) as a new campaign. Value: its id.
func import_campaign(bundle_path: String) -> Result:
	var r := library.import_bundle(bundle_path, now())
	if r.ok:
		campaigns_changed.emit()
	return r


# ------------------------------------------------------------------------------------------------ open / close

func is_open(campaign_id: String = "") -> bool:
	return session != null and (campaign_id.is_empty() or session.layout.id() == campaign_id)


func open_id() -> String:
	return session.layout.id() if session != null else ""


## Opens a campaign, recovering anything a crash left. Value: {"state", "last_seq", "history", "report"};
## report["message"] is what to tell the DM ("Recovered your session: 0 actions lost.").
func open_campaign(campaign_id: String) -> Result:
	if is_open(campaign_id):
		return Result.success(loaded)
	close_campaign()
	if not library.exists(campaign_id):
		return Result.fail(&"missing", "That campaign isn't there any more.")
	var s := CampaignSession.new(library.folder(campaign_id), registry, migrations)
	s.clock = clock
	var r := s.open()
	if not r.ok:
		return r
	session = s
	loaded = r.value
	_opened_at_seq = s.last_seq()
	_changed_since_backup = false
	_schedule_backup()
	campaign_opened.emit(campaign_id, loaded["report"])
	campaigns_changed.emit()
	return r


## Closes the open campaign cleanly: final snapshot, session record, a session-end backup if anything
## happened, LOCK removed.
func close_campaign() -> Result:
	if session == null:
		return Result.success()
	var id := session.layout.id()
	var played := session.last_seq() != _opened_at_seq
	var r := session.close(current_state(), current_seq())
	session = null
	detach()
	loaded = {}
	if played and bool(policy.get("at_session_end", true)):
		backup_now("session_end", id)
	campaign_closed.emit(id)
	campaigns_changed.emit()
	return r


## Makes the open campaign's journal the write-ahead sink of `store` (the host's StateStore), which must
## already hold the loaded table (store.load_snapshot(Vault.loaded)). Events are then on disk before the
## store applies them, and so before HostSession broadcasts them.
func attach(store: StateStore) -> Result:
	detach()
	if session == null:
		return Result.fail(&"not_open", "Open a campaign first.")
	if store.last_seq != session.last_seq():
		return Result.fail(&"out_of_step", "The table and the campaign's journal disagree (#%d vs #%d). Load the table from Vault.loaded first." % [store.last_seq, session.last_seq()])
	_store = store
	store.journal = _journal_sink
	store.events_applied.connect(_on_events_applied)
	return Result.success()


func detach() -> void:
	if _store == null:
		return
	if _store.events_applied.is_connected(_on_events_applied):
		_store.events_applied.disconnect(_on_events_applied)
	_store.journal = Callable()
	if session != null:  # keep the table as it is now, so a close after detaching saves the right state
		var kept: Array[Dictionary] = []
		for e: GameEvent in _store.history:
			kept.append(e.to_dict())
		loaded["state"] = _store.state.duplicate(true)
		loaded["last_seq"] = _store.last_seq
		loaded["history"] = kept
	_store = null


## The open campaign's current state: the attached store's, or what was loaded.
func current_state() -> Dictionary:
	if _store != null:
		return _store.state
	return loaded.get("state", {})


## The action number current_state() is at.
func current_seq() -> int:
	if _store != null:
		return _store.last_seq
	return int(loaded.get("last_seq", -1))


func _journal_sink(events: Array[GameEvent]) -> Result:
	if session == null:
		return Result.fail(&"not_open", "No campaign is open, so that couldn't be saved.")
	var r := session.append(events)
	if r.ok:
		_changed_since_backup = true
	else:
		problem.emit(r.message)
	return r


func _on_events_applied(_applied: Array[GameEvent]) -> void:
	if session != null and _store != null:
		session.after_applied(_store.state, _store.last_seq)


# ------------------------------------------------------------------------------------------------ time machine

func timeline(campaign_id: String) -> CampaignTimeline:
	if is_open(campaign_id):
		return session.timeline
	return CampaignTimeline.new(library.folder(campaign_id), EventReplayer.new(registry, migrations), VaultDefaults.number("journal", "events_per_segment"))


## The timeline a campaign is on, and where it ends: {"branch", "seq"}.
func position(campaign_id: String) -> Dictionary:
	if is_open(campaign_id):
		return {"branch": session.branch, "seq": session.last_seq()}
	var tl := timeline(campaign_id)
	var m := AtomicWriter.read_json(tl.layout.manifest())
	var b := String((m.value as Dictionary).get("current_branch", CampaignLayout.MAIN)) if m.ok else CampaignLayout.MAIN
	if tl.branch_info(b).is_empty():
		b = CampaignLayout.MAIN
	return {"branch": b, "seq": int(tl.end_of(b)["seq"])}


## The table as it was just after action `seq` of `branch`: {"state", "seq", "hash"}.
func preview(campaign_id: String, branch: String, seq: int) -> Result:
	return timeline(campaign_id).state_at(branch, seq)


## "Added 5 to the counter": what a saved action did, for the Time Machine.
func describe_event(e: Dictionary) -> String:
	var r := GameEvent.from_dict(e)
	if not r.ok:
		return "An unreadable action"
	var ev: GameEvent = r.value
	return registry.describe(ev) if registry.has_event(ev.type) else String(ev.type)


## Restores action `seq` of `branch` as a new timeline (nothing is deleted). If the campaign is open, the
## table moves there (table_replaced). Value: the new branch id.
func restore(campaign_id: String, branch: String, seq: int, branch_name: String) -> Result:
	var tl := timeline(campaign_id)
	if is_open(campaign_id):
		session.snapshot_now(current_state(), current_seq())
	var r := tl.restore_as_branch(branch, seq, branch_name, now())
	if not r.ok:
		return r
	if is_open(campaign_id):
		var reopened := _reopen(campaign_id)
		if not reopened.ok:
			return reopened
	timeline_changed.emit()
	campaigns_changed.emit()
	return r


## Moves a campaign to another of its timelines (nothing is deleted).
func switch_branch(campaign_id: String, branch: String) -> Result:
	if is_open(campaign_id) and session.branch == branch:
		return Result.success(branch)
	var r := timeline(campaign_id).switch_to(branch)
	if not r.ok:
		return r
	if is_open(campaign_id):
		var reopened := _reopen(campaign_id)
		if not reopened.ok:
			return reopened
	timeline_changed.emit()
	return Result.success(branch)


func add_checkpoint(campaign_id: String, branch: String, seq: int, checkpoint_name: String) -> Result:
	var r: Result
	if is_open(campaign_id) and branch == session.branch and seq == session.last_seq():
		r = session.add_checkpoint(checkpoint_name, current_state(), current_seq())
	else:
		r = timeline(campaign_id).add_checkpoint(branch, seq, checkpoint_name, now())
	if r.ok:
		timeline_changed.emit()
	return r


func rename_checkpoint(campaign_id: String, checkpoint_id: String, new_name: String) -> Result:
	var r := timeline(campaign_id).rename_checkpoint(checkpoint_id, new_name)
	if r.ok:
		timeline_changed.emit()
	return r


func remove_checkpoint(campaign_id: String, checkpoint_id: String) -> Result:
	var r := timeline(campaign_id).remove_checkpoint(checkpoint_id)
	if r.ok:
		timeline_changed.emit()
	return r


## Closes and reopens the open campaign on its (new) current timeline, keeping the store attached.
func _reopen(campaign_id: String) -> Result:
	var store := _store
	session.close(current_state(), current_seq())
	session = null
	detach()
	var s := CampaignSession.new(library.folder(campaign_id), registry, migrations)
	s.clock = clock
	var r := s.open()
	if not r.ok:
		loaded = {}
		campaign_closed.emit(campaign_id)
		return r
	session = s
	loaded = r.value
	_opened_at_seq = s.last_seq()
	if store != null:
		var reloaded := store.load_snapshot(loaded)
		if reloaded.ok:
			attach(store)
	table_replaced.emit(loaded)
	return Result.success(loaded)


# ------------------------------------------------------------------------------------------------ backups

func backups(campaign_id: String) -> Array[Dictionary]:
	return CampaignBackups.list_in(CampaignLayout.new(library.folder(campaign_id)).backups_dir())


## Backs a campaign up now (the open one by default) and copies it to the mirror folder if one is set.
func backup_now(reason: String = "manual", campaign_id: String = "") -> Result:
	var id := campaign_id if not campaign_id.is_empty() else open_id()
	if not library.exists(id):
		return Result.fail(&"missing", "There's no campaign to back up.")
	if is_open(id):
		session.snapshot_now(current_state(), current_seq())
	var layout := CampaignLayout.new(library.folder(id))
	var r := CampaignBackups.new(layout.backups_dir(), int(policy["keep"])).make(layout.root, reason, now())
	if not r.ok:
		problem.emit("The backup didn't work: %s" % r.message)
		return r
	if is_open(id):
		_changed_since_backup = false
		_schedule_backup()
	var mirrored := CampaignBackups.mirror(String(r.value), String(policy.get("mirror_dir", "")), id, int(policy["keep"]))
	if not mirrored.ok:
		problem.emit(mirrored.message)
	backup_made.emit(String(r.value))
	return r


## Imports a backup as a new campaign called "<name> (backup <when>)". Nothing is overwritten.
func restore_backup(backup_path: String) -> Result:
	return import_campaign(backup_path)


func set_mirror_folder(path: String) -> Result:
	if not path.is_empty() and not DirAccess.dir_exists_absolute(path):
		return Result.fail(&"missing", "That folder doesn't exist.")
	policy["mirror_dir"] = path
	return _save_policy()


func set_backup_policy(every_minutes: int, keep: int) -> Result:
	policy["every_minutes"] = clampi(every_minutes, 5, 24 * 60)
	policy["keep"] = clampi(keep, 1, 500)
	_schedule_backup()
	return _save_policy()


func _schedule_backup() -> void:
	_next_backup_msec = Time.get_ticks_msec() + int(policy.get("every_minutes", 60)) * 60000


func _load_policy() -> Dictionary:
	var p := {
		"kind": POLICY_KIND, "schema_version": SaveMigrations.CURRENT,
		"every_minutes": VaultDefaults.number("backups", "every_minutes"), "keep": VaultDefaults.number("backups", "keep"),
		"at_session_end": VaultDefaults.flag("backups", "at_session_end"), "mirror_dir": "",
	}
	if FileAccess.file_exists(policy_path):
		var r := AtomicWriter.read_json(policy_path)
		if r.ok:
			var d: Dictionary = r.value
			for key: String in ["every_minutes", "keep"]:
				if d.get(key) is int and int(d[key]) > 0:
					p[key] = d[key]
			if d.get("at_session_end") is bool:
				p["at_session_end"] = d["at_session_end"]
			if d.get("mirror_dir") is String:
				p["mirror_dir"] = d["mirror_dir"]
	return p


func _save_policy() -> Result:
	return AtomicWriter.write_json(policy_path, policy)
