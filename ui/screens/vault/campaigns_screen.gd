class_name CampaignsScreen
extends Screen
## The DM's campaigns (Phase 2): every campaign with when it was last played, its size and backups, and
## the actions that matter: Open (the one primary action), Time Machine, Duplicate, Export and Delete.
## Delete happens at once with Undo in the toast (nothing is final), so it never asks "are you sure?".
## There's no Save anywhere: everything is saved as you play.

const ROW_BUTTON_WIDTH := 112

var vault: VaultService
var list: VBoxContainer
var empty_state: Control
var scroll: ScrollContainer
var new_button: Button
var footer: Label

var _file_dialog: FileDialog = null


func _init() -> void:
	super()
	add_child(MenuBackdrop.new(MenuBackdrop.Mode.STILL, 0.55))  # the menu's night scene, held still and dimmed
	var column := layout_with_bar("Campaigns", "Main menu")
	var backups := button("Backups…", &"FlatButton", open_backup_settings)
	backups.name = "Backups"
	backups.tooltip_text = "How often backups are made, how many are kept, and an optional mirror folder."
	bar_row.add_child(backups)
	var import := button("Import…", &"", pick_import)
	import.name = "Import"
	import.tooltip_text = "Add a campaign from a .lantern file (a shared campaign or a backup)."
	bar_row.add_child(import)
	bar_row.add_child(DmPackImport.new())  # [release hook] "Load DM campaign pack…" (ui/screens/vault/dm_pack_import.gd); DM only
	new_button = button("New campaign", &"PrimaryButton", open_new_dialog)
	new_button.name = "New"
	new_button.tooltip_text = "Start a new campaign: a name and the rules edition. Everything after that is saved as you play."
	bar_row.add_child(new_button)

	var margin := MarginContainer.new()
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side: String in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, UiTokens.SPACE_6)
	margin.add_theme_constant_override("margin_top", UiTokens.SPACE_5)
	margin.add_theme_constant_override("margin_bottom", UiTokens.SPACE_4)
	column.add_child(margin)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", UiTokens.SPACE_4)
	margin.add_child(body)
	scroll = ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(scroll)
	list = VBoxContainer.new()
	list.name = "List"
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", UiTokens.SPACE_3)
	scroll.add_child(list)
	empty_state = _empty_state()
	empty_state.visible = false
	body.add_child(empty_state)
	footer = label("", &"Caption", true)
	footer.name = "Footer"
	body.add_child(footer)


func on_enter() -> void:
	vault = VaultUi.vault(get_tree())
	vault.campaigns_changed.connect(refresh)
	vault.problem.connect(_on_problem)
	refresh()


func on_resume() -> void:
	refresh()


func on_exit() -> void:
	vault.campaigns_changed.disconnect(refresh)
	vault.problem.disconnect(_on_problem)


func default_focus() -> Control:
	var first := list.get_child(0) if list.get_child_count() > 0 else null
	var open := first.find_child("Open", true, false) if first != null else null
	return open as Control if open is Control else new_button


# ------------------------------------------------------------------------------------------------ list

func refresh() -> void:
	for child in list.get_children():
		list.remove_child(child)
		child.queue_free()
	var campaigns := vault.list_campaigns()
	for c in campaigns:
		list.add_child(_row(c))
	scroll.visible = not campaigns.is_empty()
	empty_state.visible = campaigns.is_empty()
	var mirror := String(vault.policy.get("mirror_dir", ""))
	footer.text = "Everything is saved as you play: there's no Save button. Backups are made every %s while you play and when a session ends; the last %d are kept%s." % [
		VaultUi.plural(int(vault.policy.get("every_minutes", 60)), "minute"), int(vault.policy.get("keep", 30)),
		(", with a copy in %s" % mirror) if not mirror.is_empty() else ""]


func _row(c: Dictionary) -> Control:
	var id := String(c["id"])
	var panel := PanelContainer.new()
	panel.name = "Row_" + id
	panel.theme_type_variation = &"Card"
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiTokens.SPACE_4)
	panel.add_child(row)
	var text := VBoxContainer.new()
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.add_theme_constant_override("separation", UiTokens.SPACE_1)
	row.add_child(text)
	var title_row := HBoxContainer.new()
	title_row.add_theme_constant_override("separation", UiTokens.SPACE_3)
	text.add_child(title_row)
	var title := label(String(c["name"]), &"H3")
	title.name = "Name"
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.clip_text = true
	title_row.add_child(title)
	if vault.is_open(id):
		title_row.add_child(_chip("Open now", UiTokens.SUCCESS))
	var meta := PackedStringArray()
	meta.append("Played %s" % VaultUi.when(int(c["last_played"])) if int(c["last_played"]) > 0 else "Not played yet")
	meta.append(VaultUi.size(int(c["size"])))
	meta.append(VaultUi.plural(int(c["backups"]), "backup"))
	if CampaignManifest.RULESET_NAMES.has(String(c["ruleset"])):
		meta.append(String(CampaignManifest.RULESET_NAMES[String(c["ruleset"])]))
	if String(c["branch"]) != CampaignLayout.MAIN:
		meta.append("on a restored timeline")
	var meta_label := label("  ·  ".join(meta), &"Muted")
	meta_label.name = "Meta"
	text.add_child(meta_label)
	if not String(c["problem"]).is_empty():
		var problem := label(String(c["problem"]), &"Caption", true)
		problem.add_theme_color_override("font_color", UiTokens.WARNING)
		text.add_child(problem)

	var open := _row_button("Open", &"PrimaryButton", open_campaign.bind(id))
	open.tooltip_text = "Open this campaign at the table. Anything a crash left unfinished is recovered first."
	row.add_child(open)
	var tm := _row_button("Time Machine", &"", Bus.go.bind(&"time_machine", {"campaign_id": id}))
	tm.name = "TimeMachine"
	tm.custom_minimum_size.x = 140
	tm.tooltip_text = "See every session, checkpoint and action; preview or restore any point."
	row.add_child(tm)
	var copy := _row_button("Duplicate", &"FlatButton", duplicate_campaign.bind(id))
	copy.tooltip_text = "Makes a full copy, e.g. to try something out without touching the real campaign."
	row.add_child(copy)
	var export := _row_button("Export…", &"FlatButton", pick_export.bind(id, String(c["name"])))
	export.tooltip_text = "Saves the whole campaign as one .lantern file, to back it up or share it."
	row.add_child(export)
	var delete := _row_button("Delete", &"FlatButton", delete_campaign.bind(id, String(c["name"])))
	delete.add_theme_color_override("font_color", UiTokens.DANGER)
	delete.add_theme_color_override("font_hover_color", UiTokens.DANGER.lightened(0.2))
	delete.tooltip_text = "Moves it to Lantern's trash. Undo brings it back."
	row.add_child(delete)
	return panel


static func _tip(c: Control, text: String) -> Control:
	c.tooltip_text = text
	return c


func _row_button(text: String, variation: StringName, on_press: Callable) -> Button:
	var b := button(text, variation, on_press)
	b.name = text.trim_suffix("…").replace(" ", "")
	b.custom_minimum_size.x = ROW_BUTTON_WIDTH if variation != &"FlatButton" else 0
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return b


static func _chip(text: String, color: Color) -> Control:
	var chip := PanelContainer.new()
	chip.theme_type_variation = &"Chip"
	chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var l := label(text, &"Caption")
	l.add_theme_color_override("font_color", color)
	chip.add_child(l)
	return chip


func _empty_state() -> Control:
	var center := CenterContainer.new()
	center.name = "Empty"
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var c := card("No campaigns yet")
	(panel_of(c)).custom_minimum_size.x = 560
	c.add_child(label("A campaign keeps everything your table does. It's saved as you play, so there's no Save button, and the Time Machine can take you back to any moment.", &"Muted", true))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	c.add_child(row)
	row.add_child(_tip(button("Create your first campaign", &"PrimaryButton", open_new_dialog), "A name and the rules edition; everything after that is saved as you play."))
	row.add_child(_tip(button("Import a .lantern file…", &"FlatButton", pick_import), "Add a campaign someone shared with you, or one of your backups."))
	center.add_child(panel_of(c))
	return center


# ------------------------------------------------------------------------------------------------ actions

## Opens the campaign's saves under the "Opening the campaign…" loading screen (ScreenTransition), then
## the table setup.
func open_campaign(id: String) -> void:
	# Next: table setup (seats, join code). Net.host_* picks up the open campaign from the Vault.
	Bus.go(&"host", {"campaign_id": id, "load": _open_saves.bind(id)})


func _open_saves(id: String) -> bool:
	var r := vault.open_campaign(id)
	if not r.ok:
		Bus.toast(r.message, Bus.ERROR)
		return false
	var report: Dictionary = (r.value as Dictionary)["report"]
	var message := String(report.get("message", ""))
	if not message.is_empty():
		Bus.toast(message, Bus.WARNING if int(report.get("lost", 0)) > 0 else Bus.SUCCESS)
	return true


func duplicate_campaign(id: String) -> void:
	var r := vault.duplicate_campaign(id)
	if not r.ok:
		Bus.toast(r.message, Bus.ERROR)
		return
	Bus.toast("Made a copy: %s." % String(vault.library.describe(String(r.value))["name"]), Bus.SUCCESS)


func delete_campaign(id: String, campaign_name: String) -> void:
	var r := vault.delete_campaign(id)
	if not r.ok:
		Bus.toast(r.message, Bus.WARNING)
		return
	var entry := String(r.value)
	Bus.toast("Deleted \"%s\"." % campaign_name, Bus.INFO, "Undo", func() -> void:
		var back := vault.undelete_campaign(entry)
		Bus.toast("\"%s\" is back." % campaign_name if back.ok else back.message, Bus.SUCCESS if back.ok else Bus.ERROR))


func open_new_dialog() -> void:
	var d := Modal.new()
	d.set_title("New campaign")
	d.set_message("Give it a name and pick the rules. You can rename it later.")
	var name_field := LineEdit.new()
	name_field.name = "CampaignName"
	name_field.placeholder_text = CampaignManifest.DEFAULT_NAME
	name_field.max_length = CampaignManifest.MAX_NAME
	name_field.custom_minimum_size.y = UiTokens.TARGET_MIN
	d.body.add_child(label("Name", &"Caption"))
	d.body.add_child(name_field)
	var gap := Control.new()
	gap.custom_minimum_size.y = UiTokens.SPACE_2
	d.body.add_child(gap)
	d.body.add_child(label("Rules", &"Caption"))
	var rules := OptionButton.new()
	rules.name = "Ruleset"
	for key: String in CampaignManifest.RULESETS:
		rules.add_item(String(CampaignManifest.RULESET_NAMES[key]))
	rules.custom_minimum_size.y = UiTokens.TARGET_MIN
	d.body.add_child(rules)
	d.add_button("Cancel", false)
	var create := d.add_button("Create", true, &"PrimaryButton")
	d.closed.connect(func(accepted: bool) -> void:
		if accepted:
			_create(name_field.text, String(CampaignManifest.RULESETS[rules.selected])))
	name_field.text_submitted.connect(func(_t: String) -> void: create.pressed.emit())
	d.open()
	name_field.grab_focus.call_deferred()


func _create(campaign_name: String, ruleset: String) -> void:
	var r := vault.create_campaign(campaign_name, ruleset)
	if not r.ok:
		Bus.toast(r.message, Bus.ERROR)
		return
	Bus.toast("Created \"%s\". Open it to start playing." % CampaignManifest.clean_name(campaign_name), Bus.SUCCESS)


func pick_import() -> void:
	var d := _dialog(FileDialog.FILE_MODE_OPEN_FILE, "Import a campaign")
	d.file_selected.connect(func(path: String) -> void:
		var r := vault.import_campaign(path)
		if r.ok:
			Bus.toast("Imported \"%s\"." % String(vault.library.describe(String(r.value))["name"]), Bus.SUCCESS)
		else:
			Bus.toast(r.message, Bus.ERROR))
	d.popup_centered_ratio(0.7)


func pick_export(id: String, campaign_name: String) -> void:
	var d := _dialog(FileDialog.FILE_MODE_SAVE_FILE, "Export \"%s\"" % campaign_name)
	d.current_file = _safe_file_name(campaign_name) + Bundle.EXT
	d.file_selected.connect(func(path: String) -> void:
		var r := vault.export_campaign(id, path)
		if r.ok:
			var where := String((r.value as Dictionary)["path"])
			Bus.toast("Exported to %s." % where.get_file(), Bus.SUCCESS, "Show", func() -> void: OS.shell_show_in_file_manager(ProjectSettings.globalize_path(where)))
		else:
			Bus.toast(r.message, Bus.ERROR))
	d.popup_centered_ratio(0.7)


func _dialog(mode: FileDialog.FileMode, title_text: String) -> FileDialog:
	if _file_dialog != null:
		_file_dialog.queue_free()
	var d := FileDialog.new()
	d.file_mode = mode
	d.access = FileDialog.ACCESS_FILESYSTEM
	d.use_native_dialog = true
	d.title = title_text
	d.filters = PackedStringArray(["*.lantern ; Lantern campaign"])
	d.current_dir = OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS)
	add_child(d)
	_file_dialog = d
	return d


static func _safe_file_name(text: String) -> String:
	var out := ""
	for ch: String in text:
		out += ch if not "<>:\"/\\|?*".contains(ch) and ch.unicode_at(0) >= 32 else "_"
	return out.strip_edges() if not out.strip_edges().is_empty() else "campaign"


func open_backup_settings() -> void:
	var d := Modal.new()
	d.set_title("Backups")
	d.set_message("Lantern backs up each campaign while you play and when a session ends. Point the mirror folder at a OneDrive, Google Drive or Dropbox folder for a free copy off this PC.")
	var every := NumberField.new(int(vault.policy.get("every_minutes", 60)), 5, 1440)
	var keep := NumberField.new(int(vault.policy.get("keep", 30)), 1, 500)
	d.body.add_child(_setting_row("Back up every (minutes)", every))
	d.body.add_child(_setting_row("Backups to keep per campaign", keep))
	var mirror_row := HBoxContainer.new()
	mirror_row.add_theme_constant_override("separation", UiTokens.SPACE_2)
	var mirror := label(_mirror_text(), &"Muted", true)
	mirror.name = "Mirror"
	mirror.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mirror_row.add_child(mirror)
	mirror_row.add_child(button("Choose…", &"", func() -> void:
		var pick := FileDialog.new()
		pick.file_mode = FileDialog.FILE_MODE_OPEN_DIR
		pick.access = FileDialog.ACCESS_FILESYSTEM
		pick.use_native_dialog = true
		pick.title = "Choose a mirror folder"
		pick.dir_selected.connect(func(dir: String) -> void:
			var r := vault.set_mirror_folder(dir)
			mirror.text = _mirror_text()
			if not r.ok:
				Bus.toast(r.message, Bus.WARNING))
		d.add_child(pick)
		pick.popup_centered_ratio(0.7)))
	mirror_row.add_child(button("Turn off", &"FlatButton", func() -> void:
		vault.set_mirror_folder("")
		mirror.text = _mirror_text()))
	d.body.add_child(label("Mirror folder", &"Caption"))
	d.body.add_child(mirror_row)
	d.add_button("Close", true, &"PrimaryButton")
	d.closed.connect(func(_accepted: bool) -> void:
		every.commit()
		keep.commit()
		vault.set_backup_policy(every.value, keep.value)
		refresh())
	d.open()


func _mirror_text() -> String:
	var dir := String(vault.policy.get("mirror_dir", ""))
	return "Off" if dir.is_empty() else dir


static func _setting_row(text: String, field: Control) -> Control:
	var row := HBoxContainer.new()
	var l := label(text, &"")
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(l)
	row.add_child(field)
	return row


func _on_problem(message: String) -> void:
	Bus.toast(message, Bus.WARNING)
