extends Control
## A look at the Connection Doctor without touching any network: a demo probe gives made-up answers
## (documentation addresses only), and the screen runs them on its worker thread as it would for real.
##
##   Godot --path . res://ui/screens/doctor/doctor_preview.tscn -- [--side=player] [--guide] [--at=0.5] [--scale=1.25] [--scroll=400] [--shot=<abs path>.png]
##
## --shot saves a 1366x768 screenshot once the checks finish (or after --at seconds) and quits. The
## interface size is 100% unless --scale says otherwise (the app's automatic size follows the monitor).

const SIZE := Vector2i(1366, 768)

var screen: DoctorScreen


func _ready() -> void:
	var args := _args()
	if DisplayServer.get_name() != "headless":
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = SIZE
	get_tree().root.theme = ThemeFactory.build(bool(Settings.get_value("access/high_contrast")))
	get_tree().root.content_scale_factor = float(args.get("scale", "1.0"))
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := Panel.new()
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var side := String(args.get("side", "dm"))
	screen = DoctorScreen.new()
	screen.params = {"side": side, "probe": DemoProbe.new(), "context": _context(side)}
	add_child(screen)
	screen.on_enter()

	var started := Time.get_ticks_msec()
	var at := float(args.get("at", "-1"))
	while true:
		await get_tree().process_frame
		var elapsed := (Time.get_ticks_msec() - started) / 1000.0
		if at >= 0.0 and elapsed >= at:
			break
		if at < 0.0 and not screen.is_running() and elapsed > 0.3:
			break
		if elapsed > 15.0:
			break
	if args.has("guide"):
		_open_first_guide(screen)
	for i in range(6):
		await get_tree().process_frame
	if args.has("scroll"):
		var steps: ScrollContainer = screen.find_child("StepsScroll", true, false)
		steps.scroll_vertical = int(args["scroll"])
		for i in range(4):
			await get_tree().process_frame
	if args.has("shot"):
		var path := String(args["shot"])
		var err := get_viewport().get_texture().get_image().save_png(path)
		print("doctor preview: saved %s (%s)" % [path, error_string(err)])
		get_tree().quit()


func _context(side: String) -> Dictionary:
	if side == "player":
		var code := InviteCode.create("203.0.113.7", InviteCode.DEFAULT_PORT, PackedByteArray([7, 1, 4, 2]))
		return {"code_text": (code.value as InviteCode).text(), "v6_address": "2001:db8::7"}
	return {"port": InviteCode.DEFAULT_PORT}


func _open_first_guide(root: Node) -> void:
	for b in root.find_children("*", "Button", true, false):
		var btn := b as Button
		if btn != null and btn.text == DoctorScreen.GUIDE_SHOW:
			btn.pressed.emit()
			return


func _args() -> Dictionary:
	var out := {}
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--"):
			var kv := a.substr(2).split("=", true, 1)
			out[kv[0]] = kv[1] if kv.size() > 1 else "true"
	return out


## Made-up answers: a home router that refuses UPnP forwards, no firewall rule yet, and (for a player) a
## DM who answers over IPv6 but not IPv4. Each answer takes a moment, like the real thing.
class DemoProbe:
	extends NetDoctor.Probe

	func local_addresses() -> PackedStringArray:
		_pause()
		return PackedStringArray(["127.0.0.1", "192.168.1.20", "::1", "fe80::1%3", "2001:db8:1::20"])

	func can_listen(_port: int) -> bool:
		_pause()
		return true

	func firewall_rule(_rule_name: String) -> StringName:
		_pause()
		return NetDoctor.RULE_MISSING

	func discover_router() -> Dictionary:
		_pause()
		return {"code": RouterDoor.OK, "gateway": "192.168.1.1"}

	func try_mapping(_port: int) -> Dictionary:
		_pause()
		return {"code": RouterDoor.NOT_AUTHORIZED, "external": ""}

	func external_address() -> String:
		return "203.0.113.7"

	func reach(address: String, _port: int, timeout_ms: int) -> Dictionary:
		_pause()
		if address.contains(":"):
			return {"code": "ok", "ms": 46}
		return {"code": "timeout", "ms": timeout_ms}

	func _pause() -> void:
		OS.delay_msec(120)
