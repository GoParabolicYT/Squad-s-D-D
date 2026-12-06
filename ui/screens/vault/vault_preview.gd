extends Control
## A visual check of the Vault's screens with sample campaigns, in a separate profile (never your real
## campaigns). Run it from a mirror (tools/dev/mirror_test.sh <name> --scene=res://ui/screens/vault/
## vault_preview.tscn -- --screen=<campaigns|time_machine|new|empty|backups> --shot=<absolute .png path>):
## it shows the screen at 1366x768, saves a screenshot, and quits.

const SIZE := Vector2i(1366, 768)

var screen := "campaigns"
var shot := ""


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--screen="):
			screen = arg.substr(9)
		elif arg.begins_with("--shot="):
			shot = arg.substr(7)
	get_window().mode = Window.MODE_WINDOWED
	get_window().content_scale_factor = 1.0
	get_window().size = SIZE
	get_tree().root.theme = ThemeFactory.build(false)
	var root := "user://profiles/vault_preview/"
	FileTree.remove(root)
	var vault := VaultService.new()
	vault.name = "Vault"
	vault.configure(root + "campaigns/", root + "characters/", root + "vault.json")
	get_tree().root.add_child.call_deferred(vault)
	await get_tree().process_frame
	var played := "" if screen == "empty" else _sample(vault)
	var s: Screen
	if screen == "time_machine":
		s = TimeMachineScreen.new()
		s.params = {"campaign_id": played}
	else:
		s = CampaignsScreen.new()
	add_child(s)
	s.on_enter()
	await _frames(4)
	if screen == "time_machine":
		(s as TimeMachineScreen).select(9)
	elif screen == "new":
		(s as CampaignsScreen).open_new_dialog()
	elif screen == "backups":
		(s as CampaignsScreen).open_backup_settings()
	await _frames(12)
	if not shot.is_empty():
		get_viewport().get_texture().get_image().save_png(shot)
		print("saved ", shot)
	s.on_exit()
	vault.close_campaign()
	get_tree().quit()


func _frames(n: int) -> void:
	for i in range(n):
		await get_tree().process_frame


## Three campaigns; one has two sessions (one recovered after a crash), checkpoints and a restored timeline.
func _sample(vault: VaultService) -> String:
	var hour := 3_600_000
	var now := int(Time.get_unix_time_from_system() * 1000.0)
	var t := [now - 30 * 24 * hour]
	vault.clock = func() -> int: return int(t[0])
	vault.create_campaign("One-shot: The Goblin Market", "2024")
	t[0] = now - 9 * 24 * hour
	var main_id := String(vault.create_campaign("The Sunken Road", "2014").value)
	t[0] = now - 3 * 24 * hour
	var other := String(vault.create_campaign("Winter of the Long Night", "mixed").value)
	_play(vault, other, 12, now - 3 * 24 * hour, t)
	_play(vault, main_id, 18, now - 2 * 24 * hour - 2 * hour, t)
	vault.add_checkpoint(main_id, CampaignLayout.MAIN, 6, "Before the vault door")
	_play(vault, main_id, 14, now - 26 * hour, t, true)
	_play(vault, main_id, 9, now - 2 * hour, t)
	vault.add_checkpoint(main_id, CampaignLayout.MAIN, 38, "The bridge collapses")
	return main_id


func _play(vault: VaultService, id: String, count: int, start: int, t: Array, crash: bool = false) -> void:
	t[0] = start
	var opened := vault.open_campaign(id)
	var store := StateStore.new(vault.registry, Modules.initial_state())
	store.load_snapshot(opened.value)
	vault.attach(store)
	for i in range(count):
		t[0] = start + i * 95_000
		var by := (i * 7) % 11 - 4
		store.dispatch(Command.create(CounterModule.ADD, {"amount": by if by != 0 else 2}), CommandContext.new("dm" if i % 3 else "player_2", CommandContext.DM if i % 3 else CommandContext.PLAYER, int(t[0])))
	t[0] = start + count * 95_000 + 60_000
	if crash:
		vault.session.abandon()
		vault.session = null
		vault.detach()
	else:
		vault.close_campaign()
