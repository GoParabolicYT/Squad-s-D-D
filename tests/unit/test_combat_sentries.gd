extends TestCase
## D3-SYS-03, sneaking past sentries: the heroes roll Stealth once; each sentry compares them with its passive
## Perception where they stand (dim light takes 5 off, darkness hides them, darkvision lifts the light one step
## within its range) and is fooled when at least half the heroes beat it. Invented heroes, SRD monsters.

const Kit := preload("res://tests/unit/test_combat_kit.gd")

var s: StateStore
var a := ""
var b := ""


func _setup(ambient: String) -> void:
	s = Kit.store()
	# No armour: plain Stealth +1 (Dex 12), one d20 each.
	a = Kit.pc(s, "Test Fighter", "p1", {"inventory": []})
	b = Kit.pc(s, "Sample Rogue", "p2", {"inventory": []})
	assert_ok(Kit.run(s, TableModule.MAP_CREATE, {"id": "m", "name": "Camp", "cols": 20, "rows": 20, "ambient": ambient}))
	Kit.token(s, "h1", [2.5, 2.5], {"name": "Test Fighter", "owner": "p1"})
	Kit.token(s, "h2", [3.5, 2.5], {"name": "Sample Rogue", "owner": "p2"})
	Kit.token(s, "wolf", [8.5, 2.5], {"name": "Wolf"})
	Kit.token(s, "eyes", [8.5, 4.5], {"name": "Wolf 2", "vision": {"darkvision": 60}})
	Kit.token(s, "gob", [8.5, 6.5], {"name": "Goblin"})


## Stealth about 10 and 3 (the d20 faces; these sheets add little or nothing).
func _check() -> Dictionary:
	var r := Kit.runner(s, [10, 3]).sentry_check([a, b], "m", ["wolf", "eyes", "gob"])
	assert_ok(r)
	return r.value


func _row(res: Dictionary, token: String) -> Dictionary:
	for rw: Dictionary in res["rows"]:
		if String(rw["token"]) == token:
			return rw
	return {}


func test_in_bright_light_each_sentry_judges_by_its_own_passive_perception() -> void:
	_setup("bright")
	var res := _check()
	assert_eq(int(_row(res, "wolf")["passive"]), 13)
	assert_eq(int(_row(res, "gob")["passive"]), 9)
	assert_eq(JSON.stringify(res["unaware"]), JSON.stringify(["gob"]), "11 beats the goblin's 9; nobody beats the wolves' 13")
	assert_has(String(res["text"]), "Goblin (passive 9): doesn't notice them")


func test_dim_light_hides_them_from_eyes_without_darkvision() -> void:
	_setup("dim")
	var res := _check()
	assert_true(bool(_row(res, "wolf")["fooled"]), "13 - 5 = 8: 11 beats it, and half the group is enough")
	assert_false(bool(_row(res, "eyes")["fooled"]), "darkvision: the dim light is as good as bright")
	assert_has(JSON.stringify(_row(res, "wolf")["notes"]), "lightly obscured")


func test_darkness_hides_them_entirely_without_darkvision() -> void:
	_setup("dark")
	var res := _check()
	assert_true(bool(_row(res, "wolf")["fooled"]))
	assert_has(JSON.stringify(_row(res, "wolf")["notes"]), "unseen")
	assert_true(bool(_row(res, "eyes")["fooled"]), "darkvision turns darkness only to dim: 13 - 5 = 8")


func test_nobody_to_check() -> void:
	_setup("bright")
	assert_err(Kit.runner(s).sentry_check([], "m", ["wolf"]), &"nobody")


func test_the_setup_marks_the_sentries_they_sneaked_past_as_surprised() -> void:
	_setup("bright")
	var send := func(type: StringName, payload: Dictionary) -> Result: return Kit.run(s, type, payload)
	var link := CombatLink.new(s, send, {"id": "dm", "role": "dm"}, CombatDice.scripted([10, 3]))
	link.map_id = "m"
	var setup := CombatSetupView.new(link)
	tree.root.add_child(setup)
	setup.call(&"_roll_sneak")
	assert_eq(JSON.stringify(setup.sneak_unaware), JSON.stringify(["gob"]))
	var surprised: Array[String] = []
	for sp: Variant in setup.specs():
		if bool((sp as Dictionary).get("surprised", false)):
			surprised.append(String((sp as Dictionary).get("name", "")))
	assert_eq(JSON.stringify(surprised), JSON.stringify(["Goblin"]), "only the goblin they slipped past")
	setup.queue_free()
