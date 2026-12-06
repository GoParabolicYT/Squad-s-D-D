class_name ActionSeed
extends RefCounted
## The actions that exist today, written into the shared ActionCatalog the first time anyone asks (Actions).
## Each one reaches the screen that's showing by duck typing (a method or a control's name), so nothing here
## needs other streams' files to change. When a stream registers its own action at the same path, theirs
## replaces this one. Actions that aren't built yet are listed with status "coming": the tree shows them
## greyed, and "Do it" opens their help topic instead.


static func register(c: ActionCatalog) -> void:
	_scene(c)
	_places(c)
	_party(c)
	_battle(c)
	_story(c)
	_sky(c)
	_sound(c)
	_dice(c)
	_time(c)
	_my_hero(c)
	_my_turn(c)
	_talk(c)
	_look(c)
	_world_map(c)
	_connection(c)
	_settings(c)
	_help(c)


## Opens the Help bar on a topic (for actions that are a place to go rather than one button).
static func guide(topic: String) -> Callable:
	return func() -> void: Actions.open_help(topic)


static func table(method: StringName, args: Array = []) -> Callable:
	return func() -> void: Actions.on_table(method, args)


static func route(id: StringName, params: Dictionary = {}) -> Callable:
	return func() -> void: Bus.go(id, params)


static func pick_tool(t: StringName) -> Callable:
	return func() -> void: Actions.use_tool(t)


## Presses the button called `control_name` where it shows (the table or the lobby use the same names), else
## opens the guide that says where it is.
static func press_or_guide(control_name: String, topic: String) -> Callable:
	return func() -> void: _press_or_guide(control_name, topic)


static func _press_or_guide(control_name: String, topic: String) -> void:
	if not Actions.press(control_name):
		Actions.open_help(topic)


## Opens `screen` if it isn't the one showing, then rings `control_name` there (HelpLayer.show_me).
static func show_on(screen: String, control_name: String, caption: String) -> Callable:
	return func() -> void: HelpLayer.call_on_layer(&"show_me", [{"show_me": {"screen": screen, "control": control_name}, "where": caption}])


## Opens the DM's Command Center (if it isn't showing) with one of its panels open ("soundboard", "npcs"…).
static func open_dm_panel(panel: StringName) -> void:
	if Actions.current_id() != &"dm":
		Bus.go(&"dm")
		var tree := Engine.get_main_loop() as SceneTree
		if tree == null:
			return
		await tree.process_frame
	var s := Actions.current_screen()
	var dock: Variant = s.get("dock") if s != null else null
	if dock is Object and (dock as Object).has_method(&"open_panel"):
		(dock as Object).call(&"open_panel", panel)


## Calls a method of the world map screen (overland_screen.gd) when it's the one showing.
static func overland(method: StringName) -> Callable:
	return func() -> void: _overland_call(method)


static func _overland_call(method: StringName) -> void:
	var s := Actions.current_screen()
	if s != null and s.screen_id == &"overland" and s.has_method(method):
		s.call(method)


## Rings the control called `control_name` in gold where it shows, else opens the guide.
static func ring_or_guide(control_name: String, caption: String, topic: String) -> Callable:
	return func() -> void: _ring_or_guide(control_name, caption, topic)


static func _ring_or_guide(control_name: String, caption: String, topic: String) -> void:
	var c := Actions.find_control(Actions.current_screen(), control_name)
	if c != null and c.is_visible_in_tree():
		HelpLayer.call_on_layer(&"ring", [control_name, caption])
	else:
		Actions.open_help(topic)


## Sends a keyboard shortcut's input action, so the action runs the same code as its key.
static func key(action: StringName) -> Callable:
	return func() -> void:
		if not InputMap.has_action(action):
			Bus.toast("That shortcut isn't set up on this PC.", Bus.INFO)
			return
		var down := InputEventAction.new()
		down.action = action
		down.pressed = true
		Input.parse_input_event(down)
		var up := InputEventAction.new()
		up.action = action
		up.pressed = false
		Input.parse_input_event(up)


static func undo() -> void:
	if Store.seat == null:
		Bus.toast("Undo works at a hosted table.", Bus.INFO)
		return
	var r := Store.undo()
	Bus.toast(r.message if not r.ok else "Undone.", Bus.INFO if not r.ok else Bus.SUCCESS)


static func redo() -> void:
	if Store.seat == null:
		Bus.toast("Redo works at a hosted table.", Bus.INFO)
		return
	var r := Store.redo()
	Bus.toast(r.message if not r.ok else "Put back.", Bus.INFO if not r.ok else Bus.SUCCESS)


## The table's menu (Esc): settings, the lobby, ending the session.
static func table_menu() -> void:
	var s := Actions.table_screen()
	if s == null:
		return
	var f: Variant = s.get("frame")
	if f is Object and (f as Object).has_method(&"open_menu"):
		(f as Object).call(&"open_menu")
	else:
		Bus.toast("This table has no menu.", Bus.INFO)


static func time_machine() -> void:
	var id := Vault.open_id()
	if id.is_empty():
		Bus.go(&"campaigns")
		Bus.toast("Pick the campaign, then press Time Machine on its row.", Bus.INFO)
		return
	Bus.go(&"time_machine", {"campaign_id": id})


static func set_scene() -> void:
	if not Actions.press("SetScene"):
		Bus.toast("Set the scene works at a hosted table (bottom right).", Bus.INFO)


static func my_sheet() -> void:
	if Actions.table_screen(false) != null:
		Actions.on_table(&"open_my_sheet")
	else:
		Bus.go(&"characters")


## Opens the battle panel and rings its "Battle:" AI switch.
static func enemy_ai() -> void:
	var s := Actions.table_screen()
	if s == null:
		return
	if s.has_method(&"fight_docked") and not bool(s.call(&"fight_docked")):
		Actions.on_table(&"open_fight")
	HelpLayer.call_on_layer(&"ring", ["BattleMode", "Enemy AI: Auto, Suggest or Manual"])


static func rewind() -> void:
	Actions.on_table(&"open_fight")
	Actions.open_help("combat.rewind")


# ------------------------------------------------------------------------------------------------ the DM

static func _scene(c: ActionCatalog) -> void:
	var dm := {"roles": "dm"}
	c.add("Scene and maps/Choose the map everyone sees", "The Table panel's map list: pick the map every player sees.", guide("table.switch_map"),
		dm.merged({"keywords": ["switch map", "change map", "active map"], "help": "table.switch_map"}))
	c.add("Scene and maps/Import a map image…", "Pick a battle-map picture, line its grid up, and make it a map.", table(&"_open_import"),
		dm.merged({"keywords": ["load map", "new map", "upload map", "battle map", "picture"], "help": "table.import_map", "when": Actions.when_table()}))
	c.add("Scene and maps/Add the sample dungeon", "A ready-made dungeon map to try things on.", table(&"_add_sample"),
		dm.merged({"keywords": ["test map", "example", "practice"], "help": "table.sample_dungeon", "when": Actions.when_table()}))
	c.add("Scene and maps/Save this scene…", "Saves the map with its walls, doors, lights, terrain and props to a file.", table(&"_save_scene"),
		dm.merged({"keywords": ["save map", "export scene"], "help": "table.save_scene", "when": Actions.when_table()}))
	c.add("Scene and maps/Load a saved scene…", "Opens a scene you saved earlier.", table(&"_load_scene"),
		dm.merged({"keywords": ["open scene", "load map"], "help": "table.load_scene", "when": Actions.when_table()}))
	c.add("Scene and maps/Set the scene (hide the table)", "Players see a waiting note while you build; Reveal brings the table back.", func() -> void: set_scene(),
		dm.merged({"keywords": ["hide map", "prep", "build", "curtain", "reveal"], "help": "table.set_scene",
			"when": func(x: Dictionary) -> bool: return bool(x.get("online", false)) and String(x.get("phase", "")) != "prep"}))
	c.add("Scene and maps/Quick room…", "A room to build on now: blank, a ready-made place or a copy of a map; players wait, or play on while you build privately.",
		table(&"_open_quick_room"), dm.merged({"keywords": ["blank map", "makeshift", "improvise", "new room", "fallback", "build"], "help": "table.quick_room",
		"when": Actions.when_table()}))
	c.add("Scene and maps/Bring players here…", "Tick who comes to the map you're looking at (all, some or one); the others stay put.",
		table(&"open_bring_players"), dm.merged({"keywords": ["teleport players", "bring party", "split party", "send back", "move players"],
		"help": "table.quick_room", "when": Actions.when_table()}))
	c.add("Scene and maps/Reveal the scene", "Players see the table again.", func() -> void: Actions.press("SetScene"),
		dm.merged({"keywords": ["show map", "unhide", "start"], "help": "table.set_scene",
			"when": func(x: Dictionary) -> bool: return String(x.get("phase", "")) == "prep"}))
	c.add("Scene and maps/See what a player sees", "The Table panel's \"See as\" list: the map as one player sees it, fog and all.", guide("table.see_as"),
		dm.merged({"keywords": ["view as", "preview", "player view", "fog"], "help": "table.see_as"}))
	c.add("Scene and maps/Walls and doors", "Draw the map's walls, doors and windows (key 7).", pick_tool(&"wall"),
		dm.merged({"keywords": ["wall", "door", "window", "draw walls"], "shortcut": "7", "help": "table.walls_tool", "when": Actions.when_table()}))
	c.add("Scene and maps/Fog: hide or reveal", "Hide or reveal parts of the map (key 8).", pick_tool(&"fog"),
		dm.merged({"keywords": ["fog of war", "reveal", "hide area"], "shortcut": "8", "help": "table.reveal_fog", "when": Actions.when_table()}))
	c.add("Scene and maps/Place props", "The scene builder: furniture, trees, crates and more from the prop catalogue (key 9).", pick_tool(&"prop"),
		dm.merged({"keywords": ["scenery", "furniture", "scene builder", "decorate", "objects"], "shortcut": "9", "help": "table.props_place", "when": Actions.when_table()}))
	c.add("Scene and maps/Difficult terrain and tall grass", "Mark areas of difficult terrain or cover on the map.", guide("table.terrain_area"),
		dm.merged({"keywords": ["terrain", "grass", "cover", "rubble"], "help": "table.terrain_area"}))
	c.add("Scene and maps/Traps", "Hide a trap, see who notices it, and deal its damage when it goes off.", guide("table.hide_trap"),
		dm.merged({"keywords": ["trap", "pit", "spikes", "perception"], "help": "table.hide_trap"}))
	c.add("Scene and maps/Set something on fire", "Fires that spread to what's next to them, with fire damage.", guide("table.set_fire"),
		dm.merged({"keywords": ["fire", "burn", "flames", "ignite"], "help": "table.set_fire"}))
	c.add("Scene and maps/Answer a player's request", "Players ask to move or open a door: Allow or No in the Table panel.", guide("table.approve_moves"),
		dm.merged({"keywords": ["request", "approve", "allow", "permission"], "help": "table.approve_moves"}))


static func _places(c: ActionCatalog) -> void:
	var dm := {"roles": "dm"}
	c.add("Places and doors/Load the interiors", "Builds every interior from the DM pack: each floor a map, with its doors and stairs.", table(&"load_interiors"),
		dm.merged({"keywords": ["interior", "buildings", "inside", "tavern", "floors"], "help": "world.load_interiors", "when": Actions.when_table()}))
	c.add("Places and doors/Doors and where they lead", "Every door, stair and cave mouth shows a sign with where it goes.", guide("world.which_door_where"),
		dm.merged({"keywords": ["door", "portal", "stairs", "exit", "entrance"], "help": "world.which_door_where"}))
	c.add("Places and doors/Lock or unlock a door", "Locked doors stop players until you open them.", guide("world.dm_lock_portal"),
		dm.merged({"keywords": ["lock", "unlock", "key", "locked door"], "help": "world.dm_lock_portal"}))
	c.add("Places and doors/Answer a door request", "A player asks to open a door: Allow or No.", guide("world.dm_door_requests"),
		dm.merged({"keywords": ["knock", "door request", "open door"], "help": "world.dm_door_requests"}))
	c.add("Places and doors/Open the world map", "The overland map: where the party is and where it's going.", route(&"overland"),
		dm.merged({"keywords": ["overland", "world", "travel", "atlas", "outside"], "help": "world.open_world_map"}))
	c.add("Places and doors/Travel the party", "Plan a trip on the world map and see how long it takes.", guide("world.travel_there"),
		dm.merged({"keywords": ["travel", "journey", "move party", "road"], "help": "world.travel_there"}))
	# At a table the interiors and powers streams replace these two with the real thing (same paths).
	c.add("Places and doors/Teleport the party", "The Table panel's \"Send heroes…\": everyone to another map, a door or stair there, or the world map.",
		guide("world.teleport_party"), dm.merged({"keywords": ["teleport", "move party", "warp", "send players"], "help": "world.teleport_party", "when": Actions.when_table()}))
	c.add("Places and doors/Put one hero on another map", "Select the hero's token, then \"Send … to…\" in the Table panel: the party can split across maps.",
		guide("world.move_one_player"), dm.merged({"keywords": ["teleport player", "move player", "split party"], "help": "world.move_one_player", "when": Actions.when_table()}))


static func _party(c: ActionCatalog) -> void:
	var dm := {"roles": "dm"}
	c.add("Party/Every hero (the party)", "Every character with their HP, AC and conditions, live.", route(&"characters"),
		dm.merged({"keywords": ["party", "characters", "heroes", "players", "sheets"], "help": "heroes.party_screen"}))
	c.add("Party/Open a hero's sheet", "Click a hero in the quick panel (top right), or open them from the party.", guide("heroes.dm_open_any_sheet"),
		dm.merged({"keywords": ["sheet", "character sheet", "edit hero"], "help": "heroes.dm_open_any_sheet"}))
	c.add("Party/Award XP", "Give experience to the whole party or chosen heroes.", func() -> void: Actions.go_then(&"characters", &"open_award"),
		dm.merged({"keywords": ["xp", "experience", "level", "reward"], "help": "heroes.award_xp"}))
	c.add("Party/Heal or hurt a hero", "Change HP on the hero's sheet, or from the battle panel in a fight.", guide("heroes.change_hp"),
		dm.merged({"keywords": ["heal", "damage", "hp", "hit points", "health"], "help": "heroes.change_hp"}))
	c.add("Party/Rest the party", "Short and long rests for everyone.", guide("heroes.party_rest"),
		dm.merged({"keywords": ["rest", "short rest", "long rest", "sleep", "camp"], "help": "heroes.party_rest"}))
	c.add("Party/Back to the lobby (everyone)", "The table's menu: everyone goes back to the lobby with you.", func() -> void: table_menu(),
		dm.merged({"keywords": ["lobby", "regroup", "pause"], "help": "setup.back_to_lobby_end", "when": Actions.when_table()}))
	c.add("Party/Let a latecomer in", "Someone who joins late waits at the door: press Let in next to their name. No need to go back to the lobby.",
		ring_or_guide("Door", "Latecomers wait here: press Let in", "setup.lobby_let_in"),
		dm.merged({"keywords": ["let in", "latecomer", "late", "waiting", "door", "join mid session", "admit"], "help": "setup.lobby_let_in", "when": Actions.when_online()}))


static func _battle(c: ActionCatalog) -> void:
	var dm := {"roles": "dm"}
	c.add("Battle/Start a fight", "Set up a fight: the party, monsters, the map's tokens, then roll initiative.", table(&"open_fight"),
		dm.merged({"keywords": ["combat", "fight", "initiative", "encounter", "battle"], "help": "combat.start_fight",
			"when": func(x: Dictionary) -> bool: return bool(x.get("online", false)) and not bool(x.get("fight", false))}))
	c.add("Battle/Back to the fight", "The initiative order and the turn panel, docked beside the board.", table(&"open_fight"),
		dm.merged({"keywords": ["combat", "initiative", "battle panel"], "help": "combat.battle_screen", "when": Actions.when_fight(true)}))
	c.add("Battle/Battle screen (all of it at once)", "The whole fight on one screen: the order, the turn panel, the log.", table(&"open_battle_screen"),
		dm.merged({"keywords": ["battle screen", "big view", "combat screen"], "help": "combat.battle_screen", "when": Actions.when_fight(true)}))
	c.add("Battle/Bring monsters in", "World powers ▸ Enemies: any compendium monster, how many, hidden or not.", func() -> void: Actions.open_powers("Enemies"),
		dm.merged({"keywords": ["monsters", "enemies", "spawn", "add monster", "goblin"], "help": "combat.add_monsters", "when": Actions.when_table()}))
	c.add("Battle/Story encounters", "The prepared encounters, with the right creatures and counts.", func() -> void: Actions.open_powers("Enemies"),
		dm.merged({"keywords": ["encounter", "preset", "ambush"], "help": "world.story_encounters", "when": Actions.when_table()}))
	c.add("Battle/Enemy AI: Auto, Suggest or Manual", "The battle panel's Enemy AI tab: enemies act by themselves, suggest a move for you to approve, or wait for you.",
		func() -> void: enemy_ai(), dm.merged({"keywords": ["ai", "auto", "manual", "suggest", "control monster", "by hand"], "help": "combat.ai_modes", "when": Actions.when_fight(true)}))
	c.add("Battle/Run a monster yourself", "Act for any enemy from the battle panel on its turn.", guide("combat.run_monster"),
		dm.merged({"keywords": ["control monster", "monster turn", "manual"], "help": "combat.run_monster"}))
	c.add("Battle/How hard is this fight?", "The difficulty for this party, from the setup.", guide("combat.difficulty"),
		dm.merged({"keywords": ["difficulty", "deadly", "cr", "balance"], "help": "combat.difficulty"}))
	c.add("Battle/End the fight", "Ends the fight; XP and the log stay.", guide("combat.end_fight"),
		dm.merged({"keywords": ["end combat", "stop fight", "finish"], "help": "combat.end_fight", "when": Actions.when_fight(true)}))


static func _story(c: ActionCatalog) -> void:
	var dm := {"roles": "dm"}
	c.add("Story/Command Center", "Every story tool in panels you can arrange: NPCs, quests, handouts, calendar, notes…", route(&"dm"),
		dm.merged({"keywords": ["command center", "dm tools", "panels", "dm screen"], "help": "story.open_command_center"}))
	c.add("Story/NPCs", "Find someone fast, see how they sound, reveal them to the players.", guide("story.add_npc"),
		dm.merged({"keywords": ["npc", "character", "people", "reveal npc"], "help": "story.add_npc"}))
	c.add("Story/Give a handout", "A letter, a map or a picture, to everyone or chosen players.", guide("story.send_handout"),
		dm.merged({"keywords": ["handout", "letter", "picture", "give"], "help": "story.send_handout"}))
	c.add("Story/Quests", "Add a quest, tick objectives off, finish it.", guide("story.add_quest"),
		dm.merged({"keywords": ["quest", "objective", "mission", "task"], "help": "story.add_quest"}))
	c.add("Story/Move time on (calendar)", "The calendar and world clock.", guide("story.advance_time"),
		dm.merged({"keywords": ["calendar", "date", "time", "days", "advance"], "help": "story.advance_time"}))
	c.add("Story/Roll on a random table", "Names, taverns, loot, trinkets, rumours, weather.", guide("story.random_table_roll"),
		dm.merged({"keywords": ["random", "generator", "names", "loot", "rumour"], "help": "story.random_table_roll"}))
	c.add("Story/My notes", "Your notes, pinned ones first, and secret notes for one player.", guide("story.dm_notes"),
		dm.merged({"keywords": ["notes", "memo", "secret note"], "help": "story.dm_notes"}))
	c.add("Story/Safety and the X-card", "What happens when someone taps the X-card, lines and veils, content notes.", guide("story.x_card_dm"),
		dm.merged({"keywords": ["x card", "safety", "lines", "veils"], "help": "story.x_card_dm"}))
	c.add("Story/Take a break", "A break banner with a timer for everyone.", guide("story.take_break"),
		dm.merged({"keywords": ["break", "pause", "snack"], "help": "story.take_break"}))


static func _sky(c: ActionCatalog) -> void:
	var dm := {"roles": "dm"}
	c.add("Sky/Change the weather", "World powers ▸ Sky: rain, snow, fog, storms, wind and lightning, for everyone at once.", func() -> void: Actions.open_powers("Sky"),
		dm.merged({"keywords": ["weather", "rain", "snow", "storm", "fog", "wind"], "help": "world.change_weather", "when": Actions.when_table()}))
	c.add("Sky/Time of day and light", "World powers ▸ Sky: dawn, day, dusk or night, and a tint for the sky.", func() -> void: Actions.open_powers("Sky"),
		dm.merged({"keywords": ["time of day", "night", "day", "dusk", "dawn", "light", "tint"], "help": "world.change_light", "when": Actions.when_table()}))
	c.add("Sky/Clear the weather", "World powers ▸ Sky: takes away weather, tint and darkness.", func() -> void: Actions.open_powers("Sky"),
		dm.merged({"keywords": ["clear weather", "reset sky", "sunny"], "help": "world.clear_weather", "when": Actions.when_table()}))
	c.add("Sky/How dark it is here", "Bright, dim or dark: decides who can see (darkvision, torches).", guide("table.darkness_darkvision"),
		dm.merged({"keywords": ["dark", "darkness", "darkvision", "dim light"], "help": "table.darkness_darkvision"}))
	c.add("Sky/Day and night cycle", "World powers ▸ Sky ▸ Time passes: let the hours go by while you play.", func() -> void: Actions.open_powers("Sky"),
		dm.merged({"keywords": ["cycle", "day night", "automatic time", "time passes"], "help": "world.day_night_cycle", "when": Actions.when_table()}))
	c.add("Sky/Weather cycle", "World powers ▸ Sky ▸ Pattern: weather that changes by itself while you play.", func() -> void: Actions.open_powers("Sky"),
		dm.merged({"keywords": ["weather cycle", "automatic weather", "storm building"], "help": "world.weather_cycle", "when": Actions.when_table()}))


static func _sound(c: ActionCatalog) -> void:
	c.add("Sound/Play a sound (soundboard)", "The Command Center's Soundboard: one press plays a cue for everyone (thunder, door slam, wolf howl…).",
		func() -> void: open_dm_panel(&"soundboard"),
		{"roles": "dm", "keywords": ["sound", "sfx", "soundboard", "effect", "ambience"], "help": "story.play_sound"})
	c.add("Sound/Change the music", "The Soundboard's \"Music (this place)\": Explore, Tension, Combat, Boss… or Stop music.",
		func() -> void: open_dm_panel(&"soundboard"),
		{"roles": "dm", "keywords": ["music", "song", "soundtrack", "stop music"], "help": "story.change_music"})
	c.add("Sound/Volumes", "Settings ▸ Audio: music, ambience, effects, interface and dice.", route(&"settings", {"tab": "Audio"}),
		{"roles": "both", "keywords": ["volume", "loud", "quiet", "mute", "sound"], "help": "settings.volume_overall"})


static func _dice(c: ActionCatalog) -> void:
	c.add("Dice/Roll in the chat", "Type /r 1d20+5 in the chat and press Enter.", guide("dice.chat_roll"),
		{"keywords": ["roll", "dice", "d20", "chat roll"], "help": "dice.chat_roll"})
	c.add("Dice/Roll from the sheet", "Click any number on a character sheet to roll it.", guide("dice.roll_from_sheet"),
		{"keywords": ["roll", "check", "save", "skill", "attack roll"], "help": "dice.roll_from_sheet"})
	c.add("Dice/Ask a player for a roll", "Ask for a check or a save; the player gets a big Roll button.", guide("dice.ask_for_roll"),
		{"roles": "dm", "keywords": ["ask roll", "check", "saving throw", "roll request"], "help": "dice.ask_for_roll"})
	c.add("Dice/Secret roll", "A roll only you (and the DM) see.", guide("dice.secret_roll"),
		{"keywords": ["secret", "hidden roll", "private roll"], "help": "dice.secret_roll"})
	c.add("Dice/Fair dice receipts", "Why every roll is fair, and its receipt.", guide("dice.receipt"),
		{"keywords": ["fair", "cheat", "receipt", "random"], "help": "dice.receipt"})


static func _time(c: ActionCatalog) -> void:
	var dm := {"roles": "dm"}
	c.add("Time machine/Undo", "Takes back the last action (the DM can take back anyone's).", func() -> void: undo(),
		dm.merged({"keywords": ["undo", "oops", "mistake", "take back"], "shortcut": "Ctrl+Z", "help": "table.undo"}))
	c.add("Time machine/Redo", "Puts back what you just undid.", func() -> void: redo(),
		dm.merged({"keywords": ["redo", "put back"], "shortcut": "Ctrl+Y", "help": "setup.undo_redo"}))
	c.add("Time machine/Rewind the fight", "In the battle panel's Log, ⟲ on a line rewinds the fight to just before it.", func() -> void: rewind(),
		dm.merged({"keywords": ["rewind", "undo fight", "go back", "tpk"], "help": "combat.rewind", "when": Actions.when_fight(true)}))
	c.add("Time machine/Restore an earlier moment", "The Time Machine: every session and action; restore any moment as a new timeline.", func() -> void: time_machine(),
		dm.merged({"keywords": ["time machine", "restore", "go back", "earlier", "backup", "revert"], "help": "setup.time_machine_restore"}))
	c.add("Time machine/Name a checkpoint", "Bookmark this moment so you can find it again in the Time Machine.", func() -> void: time_machine(),
		dm.merged({"keywords": ["checkpoint", "bookmark", "save point"], "help": "setup.time_machine_checkpoint"}))


# ------------------------------------------------------------------------------------------------ players

static func _my_hero(c: ActionCatalog) -> void:
	var pl := {"roles": "player"}
	c.add("My hero/My character sheet", "Your hero's sheet: abilities, attacks, spells, inventory.", func() -> void: my_sheet(),
		pl.merged({"keywords": ["sheet", "character", "stats", "my hero"], "help": "heroes.find_my_sheet"}))
	c.add("My hero/Journal", "What your hero has learned: lore, quests, handouts, recaps.", route(&"journal"),
		pl.merged({"keywords": ["journal", "lore", "quests", "notes"], "help": "story.open_journal"}))
	c.add("My hero/Handouts", "Every handout the DM has given you.", route(&"handouts"),
		pl.merged({"keywords": ["handout", "letter", "map", "picture"], "help": "story.open_handouts"}))
	c.add("My hero/Level up", "When the DM says so: the level-up button on your sheet.", guide("heroes.level_up"),
		pl.merged({"keywords": ["level up", "level", "xp"], "help": "heroes.level_up"}))
	c.add("My hero/Rest", "Short and long rests, and spending hit dice.", guide("heroes.short_rest"),
		pl.merged({"keywords": ["rest", "hit dice", "short rest", "long rest"], "help": "heroes.short_rest"}))
	c.add("My hero/Inventory", "Add, equip and give items; coins.", guide("heroes.add_item"),
		pl.merged({"keywords": ["inventory", "items", "equip", "gold", "coins"], "help": "heroes.add_item"}))
	c.add("My hero/Spells", "Cast a spell, spell slots, preparing spells.", guide("heroes.cast_spell"),
		pl.merged({"keywords": ["spell", "cast", "slots", "cantrip"], "help": "heroes.cast_spell"}))


static func _my_turn(c: ActionCatalog) -> void:
	var pl := {"roles": "player"}
	c.add("My turn/Plan my turn", "The Turns drawer: write how you approach it, add steps, send it to the DM.", table(&"toggle_turns"),
		pl.merged({"keywords": ["declare", "plan", "turn", "action", "what to do"], "help": "combat.plan_turn", "when": Actions.when_online()}))
	c.add("My turn/Join the fight", "The initiative order, your turn, your attacks.", table(&"open_fight"),
		pl.merged({"keywords": ["fight", "combat", "initiative", "battle"], "help": "combat.join_fight", "when": Actions.when_fight(true)}))
	c.add("My turn/Whose turn is it?", "The initiative order shows who's up; your hero bar glows on your turn.", guide("combat.read_order"),
		pl.merged({"keywords": ["whose turn", "order", "initiative", "waiting"], "help": "combat.read_order"}))
	c.add("My turn/What can I still do?", "Your action, bonus action, reaction and movement this turn.", guide("combat.whats_left"),
		pl.merged({"keywords": ["action left", "movement", "bonus action", "reaction"], "help": "combat.whats_left"}))
	c.add("My turn/Move my token", "The Move tool: click out a path, then Enter (key 2).", pick_tool(&"move"),
		pl.merged({"keywords": ["move", "walk", "token", "go"], "shortcut": "2", "help": "table.move_token", "when": Actions.when_table()}))
	c.add("My turn/End my turn", "How your turn ends and who's next.", guide("combat.end_my_turn"),
		pl.merged({"keywords": ["end turn", "pass", "done"], "help": "combat.end_my_turn"}))


static func _talk(c: ActionCatalog) -> void:
	c.add("Talk/Open the chat", "The table's chat, bottom left: say something, whisper, roll.", table(&"toggle_chat"),
		{"keywords": ["chat", "message", "talk", "type"], "help": "story.open_chat", "when": Actions.when_online()})
	c.add("Talk/Whisper to someone", "Type /w name message in the chat: only they (and the DM) see it.", guide("story.whisper"),
		{"keywords": ["whisper", "pm", "private", "secret message"], "help": "story.whisper"})
	c.add("Talk/Whisper to the DM", "Type /w dm message in the chat.", guide("story.whisper_dm"),
		{"roles": "player", "keywords": ["whisper dm", "tell dm", "private"], "help": "story.whisper_dm"})
	c.add("Talk/Raise your hand", "Get the DM's attention without interrupting. Press again to lower it.", press_or_guide("Hand", "setup.lobby_raise_hand"),
		{"roles": "player", "keywords": ["raise hand", "attention", "question"], "help": "setup.lobby_raise_hand"})
	c.add("Talk/Step away", "Mark yourself away for a moment; your seat and hero stay yours. Press again when you're back.", press_or_guide("Away", "setup.lobby_step_away"),
		{"roles": "player", "keywords": ["away", "afk", "brb", "break", "step away"], "help": "setup.lobby_step_away"})
	c.add("Talk/The X-card", "Tap it whenever something isn't OK. The DM never learns who.", press_or_guide("XCard", "story.x_card"),
		{"roles": "player", "keywords": ["x card", "safety", "uncomfortable", "stop"], "help": "story.x_card"})


## The world map (overland_screen.gd): travel, pace, the atlas, the journey, and the DM's reveals, road
## encounters and rations. The DM's rows sit under "Places and doors", the players' under "Look around".
static func _world_map(c: ActionCatalog) -> void:
	var on_map := Actions.when_screen("overland")
	for side: Array in [["Places and doors/World map: ", "dm"], ["Look around/World map: ", "player"]]:
		var at := String(side[0])
		var base := {"roles": String(side[1])}
		c.add(at + "travel somewhere", "Pick a place under Destination: the ruler shows the way, the miles and the days. Then press Travel there.",
			show_on("overland", "Destination", "Pick where to go, then press Travel there"),
			base.merged({"keywords": ["travel", "journey", "go to", "destination", "route", "road", "walk to", "ride to"], "help": "world.travel_there"}))
		c.add(at + "set the pace and hours", "Slow, normal or fast, and how many hours a day (past 8 is a forced march).",
			show_on("overland", "Pace", "The pace and the hours a day"),
			base.merged({"keywords": ["pace", "speed", "fast", "slow", "forced march", "hours", "stealth travel"], "help": "world.pace_hours"}))
		c.add(at + "find the party", "Bring the view back to the party's banner.", overland(&"focus_party"),
			base.merged({"keywords": ["find party", "where are we", "banner", "center view"], "shortcut": "F", "help": "world.world_map_controls", "when": on_map}))
		c.add(at + "the painted atlas", "The painted map of the whole land.", key(&"lantern_atlas"),
			base.merged({"keywords": ["atlas", "painted map", "whole map", "overview"], "shortcut": "Tab", "help": "world.atlas", "when": on_map}))
		c.add(at + "clear the ruler", "Remove the measuring line.", overland(&"clear_ruler"),
			base.merged({"keywords": ["clear ruler", "cancel route", "remove line"], "shortcut": "Esc", "help": "world.travel_there", "when": on_map}))
		c.add(at + "the journey report", "Days, miles, food and what happened on the road.",
			show_on("overland", "Journey", "The journey report"),
			base.merged({"keywords": ["journey report", "how long", "days travelled", "what happened"], "help": "world.journey_report"}))
	var dm := {"roles": "dm"}
	c.add("Places and doors/World map: reveal a hidden place or road", "Pick it in the DM tray's list, then press Reveal (press again to hide it).",
		show_on("overland", "DmTray", "Pick a hidden place or road, then Reveal"),
		dm.merged({"keywords": ["reveal", "hidden place", "secret road", "show place", "discover", "uncover"], "help": "world.dm_reveal_places"}))
	c.add("Places and doors/World map: reveal what the party knows", "Shows players every place and road the campaign file marks as known (Undo hides them).",
		overland(&"reveal_known"),
		dm.merged({"keywords": ["known places", "reveal known", "what they know", "starting map"], "help": "world.dm_reveal_places", "when": on_map}))
	c.add("Places and doors/World map: let players travel", "Let players set the pace and start journeys themselves; you still see every encounter roll.",
		show_on("overland", "DmTray", "Players may move the party"),
		dm.merged({"keywords": ["players travel", "players move party", "let players", "player control"], "help": "world.let_players_travel"}))
	c.add("Places and doors/World map: road encounters", "How often the road brings an encounter: a secret d20 for each day.",
		show_on("overland", "Encounters", "How often encounters happen"),
		dm.merged({"keywords": ["random encounter", "road encounter", "wandering monsters", "encounter chance"], "help": "world.road_encounters"}))
	c.add("Places and doors/World map: food and rations", "Days of food the party carries, and how many travellers eat from it.",
		show_on("overland", "DmTray", "Rations and travellers"),
		dm.merged({"keywords": ["food", "rations", "supplies", "starving", "hunger"], "help": "world.food_rations"}))
	c.add("Places and doors/World map: put the party at the ruler's end", "Click the map where they should be, then this: the banner moves there without travel time.",
		overland(&"put_party_here"),
		dm.merged({"keywords": ["move party", "place party", "set party position", "no travel time", "start somewhere"], "help": "world.move_party_instantly", "when": on_map}))


static func _look(c: ActionCatalog) -> void:
	var at_table := Actions.when_table()
	c.add("Look around/Measure a distance", "The Ruler (key 3).", pick_tool(&"ruler"),
		{"keywords": ["ruler", "measure", "distance", "feet", "range"], "shortcut": "3", "help": "table.measure_distance", "when": at_table})
	c.add("Look around/Spell area", "Cones, spheres, lines and cubes: who's caught in it (key 4).", pick_tool(&"template"),
		{"keywords": ["template", "cone", "sphere", "area", "aoe", "fireball"], "shortcut": "4", "help": "table.spell_templates", "when": at_table})
	c.add("Look around/Ping a spot", "Points everyone to a spot on the map (key 5).", pick_tool(&"ping"),
		{"keywords": ["ping", "point", "look here", "mark"], "shortcut": "5", "help": "table.ping", "when": at_table})
	c.add("Look around/Draw on the map", "Sketch on the map (key 6).", pick_tool(&"draw"),
		{"keywords": ["draw", "sketch", "pen", "annotate"], "shortcut": "6", "help": "table.draw", "when": at_table})
	c.add("Look around/Go to my hero", "Brings the view to your own token (F).", key(&"lantern_follow_mine"),
		{"keywords": ["find my token", "center", "where am i", "camera"], "shortcut": "F", "help": "table.go_to_my_hero", "when": at_table})
	c.add("Look around/Top-down view", "Looks straight down on the table, like a battle mat (T).", key(&"lantern_tactical_view"),
		{"keywords": ["top down", "tactical", "overhead", "2d"], "shortcut": "T", "help": "table.top_down", "when": at_table})
	c.add("Look around/See the whole map", "Fits the whole map in view (Home).", key(&"lantern_frame_map"),
		{"keywords": ["whole map", "zoom out", "overview"], "shortcut": "Home", "help": "table.camera_basics", "when": at_table})
	c.add("Look around/Photo mode", "A free camera for a picture of the table (P).", key(&"lantern_photo_mode"),
		{"keywords": ["photo", "screenshot", "picture", "camera"], "shortcut": "P", "help": "table.photo_mode", "when": at_table})
	c.add("Look around/The world map", "Where the party is on the overland map.", route(&"overland"),
		{"roles": "player", "keywords": ["world map", "overland", "where are we"], "help": "world.open_world_map", "when": Actions.when_online()})
	c.add("Look around/Compendium", "Look up any rule, spell, monster or item.", route(&"content"),
		{"keywords": ["rules", "compendium", "spell list", "monster", "look up"], "help": "heroes.open_compendium"})


# ------------------------------------------------------------------------------------------------ everyone

## Net's Fix-it doctor (phase 14): each opens the Connection Doctor on that problem (params "side", "fix").
## Agreed with net: the doctor runs that check first and shows its Fix it button; an unknown fix runs them all.
const FIXES := [
	["cant_join", "Fix it: can't join", "Checks the code, your network and the DM's PC, and fixes what it can.", ["can't join", "cannot connect", "join failed", "code doesn't work"]],
	["lobby_stuck", "Fix it: the lobby won't connect", "Stuck at the door or the lobby never loads: finds out why.", ["lobby stuck", "waiting at the door", "lobby won't load", "stuck"]],
	["lag", "Fix it: lag", "Slow or jumpy table: measures the connection and suggests the fix.", ["lag", "laggy", "slow", "delay", "rubber band", "ping"]],
	["out_of_sync", "Fix it: out of sync", "Tokens or HP look different from the DM's: resyncs your table.", ["out of sync", "desync", "different", "wrong position", "resync"]],
	["wrong_version", "Fix it: wrong version", "Your Lantern and the DM's don't match: how to get the same version.", ["version", "update", "mismatch", "outdated"]],
	["firewall", "Fix it: firewall", "Windows Firewall or an antivirus is blocking Lantern.", ["firewall", "antivirus", "blocked", "windows defender"]],
	["cant_host", "Fix it: the DM can't host", "Hosting fails or friends can't reach the DM's PC: router, port, firewall.", ["can't host", "hosting failed", "router", "port", "upnp", "cgnat"]],
	["lost_connection", "Fix it: lost connection", "Dropped out of the table: reconnect with your seat kept.", ["lost connection", "disconnected", "dropped", "reconnect", "kicked"]],
]


## The help writers' Fix-it case names (a topic's "fix_it": {"cases": [...]}) -> the doctor's fix ids above.
const CASES := {
	"wrong_code": "cant_join", "stale_code": "cant_join", "cant_reach": "cant_join",
	"stuck_join": "lobby_stuck", "stuck_lobby": "lobby_stuck",
	"slow_upload": "lag", "packet_loss": "lag",
	"resync": "out_of_sync", "version_mismatch": "wrong_version",
	"firewall": "firewall", "antivirus": "firewall", "vpn": "firewall",
	"port_in_use": "cant_host", "no_upnp": "cant_host", "cgnat": "cant_host", "double_nat": "cant_host",
	"friends_cant_reach": "cant_host", "no_network": "cant_host", "ipv6_fallback": "cant_host", "ipv6_only": "cant_host",
	"wifi_drop": "lost_connection", "rejoin": "lost_connection",
}


## The action path for a Fix-it case or fix id ("" when there's none): "stale_code" -> "Connection/Fix it: can't join".
static func fix_path(case_or_fix: String) -> String:
	var fix := String(CASES.get(case_or_fix, case_or_fix))
	if case_or_fix == "restore_backup":
		return "Time machine/Restore an earlier moment"
	for f: Array in FIXES:
		if String(f[0]) == fix:
			return "Connection/" + String(f[1])
	return ""


static func _connection(c: ActionCatalog) -> void:
	for f: Array in FIXES:
		var fix := String(f[0])
		var keys: Array = f[3]
		c.add("Connection/" + String(f[1]), String(f[2]), func() -> void: doctor(fix),
			{"roles": "dm" if fix == "cant_host" else "both", "keywords": keys, "help": "fixit." + fix})
	c.add("Connection/Copy the join code", "Copies the table's join code for a friend; they paste it on Join a game.",
		press_or_guide("CopyCode", "setup.share_code"),
		{"roles": "dm", "keywords": ["join code", "invite", "code", "copy code", "share", "friend"], "help": "setup.share_code", "when": Actions.when_online()})


static func doctor(fix: String) -> void:
	var dm := Net.seat != null and Net.seat.is_dm() or Net.is_hosting()
	Bus.go(&"doctor", {"side": "dm" if dm else "player", "fix": fix})

static func _settings(c: ActionCatalog) -> void:
	c.add("Settings/All settings", "Display, sound, controls and accessibility.", route(&"settings"),
		{"keywords": ["settings", "options", "preferences"], "help": "settings.open"})
	c.add("Settings/Graphics", "Quality, resolution, FSR and effects.", route(&"settings", {"tab": "Graphics"}),
		{"keywords": ["graphics", "quality", "fps", "resolution", "fsr"], "help": "settings.graphics_presets"})
	c.add("Settings/Keys and controls", "Every shortcut, and changing them.", route(&"settings", {"tab": "Controls"}),
		{"keywords": ["keys", "controls", "shortcuts", "rebind", "hotkeys"], "help": "settings.rebind"})
	c.add("Settings/Accessibility", "High contrast, reduced motion, interface size.", route(&"settings", {"tab": "Accessibility"}),
		{"keywords": ["accessibility", "contrast", "motion", "text size", "colour"], "help": "settings.high_contrast"})
	c.add("Settings/Connection check", "The Connection Doctor: what works between you and the DM, step by step.", route(&"doctor"),
		{"keywords": ["connection", "lag", "can't connect", "network", "doctor", "router"], "help": "setup.doctor_player"})
	c.add("Settings/Performance overlay", "Frame rate and network traffic, and a report to copy (F3).", func() -> void: Bus.diagnostics_toggled.emit(),
		{"keywords": ["fps", "performance", "ping", "diagnostics", "report"], "shortcut": "F3", "help": "setup.ts_diagnostics"})
	c.add("Settings/Full screen", "Full screen on or off (F11).", func() -> void: Settings.toggle_fullscreen(),
		{"keywords": ["fullscreen", "window", "windowed"], "shortcut": "F11", "help": "settings.fullscreen_f11"})
	c.add("Settings/The table's menu", "Settings, the books and the way out (Esc).", func() -> void: table_menu(),
		{"keywords": ["menu", "pause", "leave", "quit", "exit"], "shortcut": "Esc", "help": "table.menu", "when": Actions.when_table()})


static func _help(c: ActionCatalog) -> void:
	c.add("Help/Search the help", "How to do anything: type a few words (F1).", func() -> void: Actions.open_help(""),
		{"keywords": ["help", "how", "guide", "lost", "confused"], "shortcut": "F1", "help": "setup.main_menu"})
	c.add("Help/Take the tour", "A short guided walk round this screen.", func() -> void: HelpLayer.call_on_layer(&"start_tour"),
		{"keywords": ["tour", "tutorial", "walkthrough", "new", "first time"]})
	c.add("Help/Hints on or off", "The gentle hints at the bottom of the screen when you seem stuck.", func() -> void: HelpLayer.call_on_layer(&"toggle_hints"),
		{"keywords": ["hints", "coach", "tips", "nag", "turn off hints"]})
