class_name DmPackImport
extends Button
## "Load DM campaign pack…" on the Campaigns screen (the DM's screen: Main menu > Host a game). Picks a
## .lanterndm file, checks it and unpacks it into <user folder>/campaign/ (DmPack, CampaignFiles), then says
## what happened in plain words, with counts only: the file names are the DM's secrets.
##
## Hidden while this PC sits at someone else's table as a player. The unpacking runs on a thread behind the
## app's loading screen (SceneLoadingScreen, the same one as opening a campaign or the lobby), so the window
## never looks frozen.

const FILTER := "*.lanterndm ; Lantern DM campaign pack"

var _dialog: FileDialog = null
var _thread: Thread = null
var _busy: SceneLoadingScreen = null


func _init() -> void:
	name = "DmPack"
	text = "Load DM campaign pack…"
	theme_type_variation = &"FlatButton"
	custom_minimum_size.y = UiTokens.TARGET_MIN
	tooltip_text = "For the DM: load the private campaign files (a .lanterndm file) that the players' installer never contains."
	pressed.connect(pick)
	set_process(false)


func _enter_tree() -> void:
	visible = allowed(get_tree())


func _exit_tree() -> void:
	if _thread != null:
		_thread.wait_to_finish()
		_thread = null


## Only the host or DM sees it: hidden while this PC is joined to someone else's table as a player.
static func allowed(tree: SceneTree) -> bool:
	if tree == null:
		return true
	var net := tree.root.get_node_or_null("Net")
	if net != null and net.has_method(&"is_joined"):
		return not bool(net.call(&"is_joined"))
	return true


func pick() -> void:
	if _thread != null:
		return
	if _dialog != null:
		_dialog.queue_free()
	var d := FileDialog.new()
	d.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	d.access = FileDialog.ACCESS_FILESYSTEM
	d.use_native_dialog = true
	d.title = "Load a DM campaign pack"
	d.filters = PackedStringArray([FILTER])
	d.current_dir = OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS)
	d.file_selected.connect(load_pack)
	add_child(d)
	_dialog = d
	d.popup_centered_ratio(0.7)


## Checks and loads `path` in the background, then shows the result.
func load_pack(path: String) -> void:
	if _thread != null:
		return
	_busy = SceneLoadingScreen.new()
	_busy.name = "DmPackBusy"
	_busy.open_in(get_tree())
	_busy.show_destination({"caps": "DM campaign pack", "title": "Loading the DM campaign pack…",
		"subtitle": "Checking the file, then unpacking it. This can take a few seconds.", "mode": "enter",
		"art_tags": ["overland", "travel"], "tips_tags": ["dm"]})
	_busy.set_progress(-1.0, "Unpacking the campaign files")
	_thread = Thread.new()
	_thread.start(DmPack.install.bind(path, CampaignFiles.user_dir()))
	set_process(true)


func _process(_delta: float) -> void:
	if _thread == null or _thread.is_alive():
		return
	var r: Result = _thread.wait_to_finish()
	_thread = null
	set_process(false)
	if is_instance_valid(_busy):
		_busy.finished.connect(show_result.bind(r), CONNECT_ONE_SHOT)
		_busy.finish()
	else:
		show_result(r)
	_busy = null


## The plain-English outcome in a dialog.
static func show_result(r: Result) -> Modal:
	var d := Modal.new()
	d.name = "DmPackResult"
	d.set_title("DM campaign pack loaded" if r.ok else "Couldn't load the DM campaign pack")
	d.set_message(result_text(r))
	d.add_button("Close", true, &"PrimaryButton")
	d.open()
	return d


static func result_text(r: Result) -> String:
	return DmPack.describe(r.value as Dictionary) if r.ok else r.message
