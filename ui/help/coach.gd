class_name Coach
extends RefCounted
## The coach: one gentle next-step hint from what's happening, for someone who seems stuck. Pure: it reads a
## context (Actions.context() plus a few extras) and returns the hint, or {} when there's nothing worth
## saying. The ribbon (CoachRibbon) decides when to show it, how often, and remembers what was dismissed.
##
## Extras in the context: idle (seconds since the last key or click), maps (on the table), requests (players
## waiting on the DM), party_down (every hero at 0 HP in a fight), has_hero (this player has one), dock_open
## (the battle panel is showing), first_visit (first time on this screen this run).
##
## A hint: {id, text, action (an ActionCatalog path, optional), topic (a help id, optional), urgent (bool),
## seconds (how long it stays)}.

const IDLE_TURN := 20.0
const IDLE_MONSTER := 25.0
const IDLE_LOST := 75.0


static func next_hint(c: Dictionary) -> Dictionary:
	var role := String(c.get("role", "none"))
	var screen := String(c.get("screen", ""))
	var idle := float(c.get("idle", 0.0))
	var at_table := screen in ["table", "tabletop"]
	var fight := bool(c.get("fight", false))
	var who := String(c.get("turn_name", ""))
	if who.is_empty():
		who = "the next one"

	if at_table and role == "dm":
		if int(c.get("requests", 0)) > 0:
			return _hint("dm_requests", "A player is waiting on you: answer their request with Allow or No in the Table panel.",
				"", "table.approve_moves", true)
		if fight and bool(c.get("party_down", false)):
			return _hint("party_down", "Everyone is down. If that was a mistake: Undo (Ctrl+Z), rewind the fight from its Log (⟲), or restore a moment in the Time Machine.",
				"Time machine/Rewind the fight", "combat.rewind", true, 20.0)
		if fight and String(c.get("turn_kind", "")) in ["monster", "npc"] and idle >= IDLE_MONSTER:
			return _hint("monster_turn:" + String(c.get("turn_id", "")), "It's %s's turn, and it's yours to run: act for it in the battle panel, then end its turn." % who,
				"Battle/Back to the fight", "combat.run_monster")
		if int(c.get("maps", 1)) == 0:
			return _hint("no_map", "Start with a map: Actions ▸ Scene and maps ▸ Import a map image…, or try the sample dungeon.",
				"Scene and maps/Import a map image…", "table.import_map")

	if at_table and role == "player":
		if fight and bool(c.get("my_turn", false)) and idle >= IDLE_TURN:
			return _hint("my_turn:" + String(c.get("turn_id", "")), "It's your turn, %s: plan it in Turns, move your token (key 2), or tell the DM what you do." % who,
				"My turn/Plan my turn", "combat.my_turn", true)
		if fight and not bool(c.get("dock_open", true)):
			return _hint("join_fight", "A fight is on! Press Join the fight (bottom right) to see the order and your turn.",
				"My turn/Join the fight", "combat.join_fight", true)
		if fight and not bool(c.get("my_turn", false)) and not String(c.get("turn_id", "")).is_empty():
			return _hint("waiting:" + String(c.get("turn_id", "")), "Waiting for %s's turn. Plan yours meanwhile in Turns." % who,
				"My turn/Plan my turn", "combat.read_order", false, 6.0)
		if String(c.get("phase", "")) == "prep" and idle >= 10.0:
			return _hint("prep", "The DM is setting the scene. Meanwhile, check your sheet (Sheet, top right) or chat.",
				"My hero/My character sheet", "table.map_shrouded")
		if bool(c.get("online", false)) and not bool(c.get("has_hero", true)):
			return _hint("no_hero", "You haven't got a hero yet: ask the DM to give you one in the lobby.", "", "setup.lobby_pick_hero")

	if screen == "join" and idle >= 25.0:
		return _hint("join_idle", "Paste the code your DM posted (it looks like 235G-0W87-9H0M-WN10), type your name, then Join the table.",
			"", "setup.join_game")
	if screen == "lobby" and role == "player" and idle >= 30.0:
		return _hint("lobby_player", "Pick a hero marked Free, then press I'm ready. The DM starts the session.", "", "setup.lobby_pick_hero")
	if screen == "lobby" and role == "dm" and idle >= 45.0:
		return _hint("lobby_dm", "When everyone is ready, start the session. Friends join with the code on this screen.", "", "setup.lobby_start_session")
	if screen == "menu" and bool(c.get("first_visit", false)):
		return _hint("menu_first", "New here? Host a game if you're the DM, or Join a game with your DM's code. F1 opens help any time.",
			"", "setup.main_menu", false, 10.0)
	if at_table and not fight and idle >= IDLE_LOST:
		if role == "dm":
			return _hint("dm_lost", "Every DM action is sorted in the action tree: press F2, or ☰ at the bottom left.", "", "")
		return _hint("player_lost", "Lost? Press F1 and type what you want to do, like \"whisper\" or \"move my token\".", "", "")
	return {}


static func _hint(id: String, text: String, action: String, topic: String, urgent: bool = false, seconds: float = 12.0) -> Dictionary:
	return {"id": id, "text": text, "action": action, "topic": topic, "urgent": urgent, "seconds": seconds}


## True when every hero in the fight is at 0 HP (a likely wipe, or a mistake to rewind).
static func party_down(state: Dictionary) -> bool:
	if not CombatState.is_active(state):
		return false
	var heroes := 0
	for id: String in CombatState.combatants(state):
		var cb := CombatState.combatant(state, id)
		if String(cb.get("kind", "")) != "pc":
			continue
		heroes += 1
		if int(CombatState.hp(state, cb).get("cur", 1)) > 0:
			return false
	return heroes > 0
