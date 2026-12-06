extends TestCase
## Chatter and Undo (ActionRegistry.ambient): Ctrl+Z and Ctrl+Y act on table actions and step over chat
## lines and typing, so "move a token, then say something, then Ctrl+Z" undoes the move and the line stays.

const Kit := preload("res://tests/unit/test_table_kit.gd")

var s: StateStore


func before_each() -> void:
	var reg := ActionRegistry.new()
	TableModule.register(reg)
	ChatModule.register(reg)
	PresenceModule.register(reg)
	var state := {"format": 1}
	TableModule.initial(state)
	ChatModule.initial(state)
	PresenceModule.initial(state)
	s = StateStore.new(reg, state)
	assert_ok(Kit.blank_map(s))
	assert_ok(Kit.token(s, "mine", [1.5, 1.5], {"owner": "p1"}))


func as_player(type: StringName, payload: Dictionary = {}, actor: String = "p1") -> Result:
	return Kit.run(s, type, payload, actor, Kit.PLAYER)


func lines() -> Array:
	return ChatModule.log_of(s.state)


func test_ctrl_z_undoes_the_move_and_the_chat_line_stays() -> void:
	assert_ok(as_player(TokenModule.MOVE, {"map": "m", "id": "mine", "path": [[1.5, 4.5]]}))
	assert_almost(float(Kit.tok(s, "mine")["y"]), 4.5)
	assert_ok(as_player(PresenceModule.TYPING, {"on": true}))
	assert_ok(as_player(ChatModule.POST, {"kind": "say", "text": "I hide behind the crate."}))
	assert_eq(lines().size(), 1)

	assert_ok(as_player(StateStore.UNDO))
	assert_almost(float(Kit.tok(s, "mine")["y"]), 1.5, 1e-6, "Ctrl+Z undid the move")
	assert_eq(lines().size(), 1, "and the chat line stays")
	assert_eq(String(lines()[0]["text"]), "I hide behind the crate.")

	assert_ok(as_player(StateStore.REDO))
	assert_almost(float(Kit.tok(s, "mine")["y"]), 4.5, 1e-6, "Ctrl+Y puts the move back")
	assert_eq(lines().size(), 1, "and still one chat line")


func test_chat_never_clears_redo_or_locks_a_players_undo() -> void:
	assert_ok(as_player(TokenModule.MOVE, {"map": "m", "id": "mine", "path": [[1.5, 4.5]]}))
	assert_ok(as_player(StateStore.UNDO))
	assert_ok(as_player(ChatModule.POST, {"kind": "say", "text": "wait, no"}))
	assert_ok(as_player(StateStore.REDO), "talking isn't a new action, so the redo is still there")
	assert_almost(float(Kit.tok(s, "mine")["y"]), 4.5)
	# The DM talking isn't the DM acting: the player can still undo their own move.
	assert_ok(Kit.run(s, ChatModule.POST, {"kind": "say", "text": "Roll stealth."}))
	assert_ok(as_player(StateStore.UNDO))
	assert_almost(float(Kit.tok(s, "mine")["y"]), 1.5)
	assert_eq(lines().size(), 2)


func test_only_chatter_is_ambient() -> void:
	for t: StringName in ChatModule.AMBIENT + PresenceModule.AMBIENT:
		assert_true(s.registry.is_ambient(t), "%s is chatter" % t)
	for t: StringName in [TokenModule.MOVED, PresenceModule.CHANGED, ChatModule.POST]:
		assert_false(s.registry.is_ambient(t), "%s is not" % t)
