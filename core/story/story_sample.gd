class_name StorySample
extends RefCounted
## A small invented campaign ("Testville", "Sample Faction", "Brother Example") built through real commands,
## for tests, the DM screen's demo and screenshots. Nothing here is from a real campaign.

const DM_CTX_ACTOR := "dm"
## Lines & Veils for a demo lobby's table setup (TableSetup "safety/lines" and "safety/veils").
const SAMPLE_LINES: Array[String] = ["Harm to children"]
const SAMPLE_VEILS: Array[String] = ["Torture", "Spiders, in detail"]
const PLAYERS := {
	"ana": {"name": "Ana", "character": "Rook Ashdown", "party": "lanterns", "languages": ["common", "elvish"]},
	"ben": {"name": "Ben", "character": "Pip Tealeaf", "party": "lanterns", "languages": ["common", "halfling"]},
	"cai": {"name": "Cai", "character": "Vesper Vantre", "party": "lanterns", "languages": ["common", "infernal"]},
	"dee": {"name": "Dee", "character": "Hulda Flintfist", "party": "lanterns", "languages": ["common", "dwarvish"]},
}


## Every module's commands, whether or not core/modules.gd already includes the Storyteller.
static func registry() -> ActionRegistry:
	var reg := Modules.registry()
	if not reg.has_command(CodexModule.CREATE):
		StoryModules.register_all(reg)
	return reg


static func initial_state() -> Dictionary:
	var state := Modules.initial_state()
	if not state.has("story"):
		StoryModules.initial_all(state)
	return state


## A store with the sample campaign in it. `at_ms` pins the clock (tests).
static func store(at_ms: int = 1_700_000_000_000, filled: bool = true) -> StateStore:
	var s := StateStore.new(registry(), initial_state())
	if filled:
		fill(s, at_ms)
	return s


static func run(s: StateStore, type: StringName, payload: Dictionary, at_ms: int = 1_700_000_000_000, actor: String = DM_CTX_ACTOR, role: StringName = CommandContext.DM) -> Result:
	return s.dispatch(Command.create(type, payload), CommandContext.new(actor, role, at_ms))


## Fills the store; returns what was refused (nothing, unless a module changed under the sample).
static func fill(s: StateStore, at_ms: int = 1_700_000_000_000) -> PackedStringArray:
	var problems: Array[String] = []  # an Array, so the lambda adds to this one (packed arrays are copied)
	var go := func(type: StringName, payload: Dictionary) -> void:
		var r := run(s, type, payload, at_ms)
		if not r.ok:
			problems.append("%s: %s" % [type, r.message])
	go.call(SessionModule.SET_PARTY, {"id": "lanterns", "name": "The Lantern Bearers"})
	for pid: String in PLAYERS:
		var p: Dictionary = PLAYERS[pid]
		go.call(SessionModule.SET_PLAYER, {"player": pid, "name": p["name"], "character": p["character"], "party": p["party"], "languages": p["languages"]})

	# Codex
	go.call(CodexModule.CREATE, {"id": "testville", "template": "settlement", "title": "Testville", "tags": ["town", "river"], "sections": {
		"overview": {"body": "A market town where three roads meet a slow brown river. Famous for its bell tower and its terrible cheese.", "fields": {"population": 2400, "region": "The Sample Vale"}},
		"sites": {"fields": {"notable_sites": ["The Gilded Goose (tavern)", "The Old Bell Tower", "Ferry Landing", "Market Square"]}},
		"secrets": {"body": "The bell tower's crypt connects to the smugglers' tunnels under the river."}}})
	go.call(CodexModule.CREATE, {"id": "sample_faction", "template": "faction", "title": "Sample Faction", "aka": ["The Lamplighters"], "tags": ["guild"], "sections": {
		"identity": {"fields": {"motto": "Light for every door", "colors": ["#e3ac5c", "#1a1723"], "sigil": "A lantern within a ring", "type": "Guild", "region": "The Sample Vale"}},
		"overview": {"body": "A guild of lamplighters and night-watch volunteers who keep the roads of [[Testville]] lit."},
		"relations": {"fields": {"allies": ["river_wardens"], "rivals": ["night_market"]}},
		"secrets": {"body": "The guild's founder is still alive, and is not entirely human."}}})
	go.call(CodexModule.CREATE, {"id": "river_wardens", "template": "faction", "title": "River Wardens", "tags": ["militia"], "sections": {
		"identity": {"fields": {"motto": "The river remembers", "type": "Militia", "region": "The Sample Vale"}},
		"overview": {"body": "Ferry guards and toll keepers who patrol the river by night."}}})
	go.call(CodexModule.CREATE, {"id": "night_market", "template": "faction", "title": "The Night Market", "tags": ["criminal"], "sections": {
		"identity": {"fields": {"motto": "Everything has a price", "type": "Criminal", "region": "Down River"}},
		"overview": {"body": "A market that appears after midnight in a different cellar each week."}}})
	go.call(CodexModule.CREATE, {"id": "brother_example", "template": "npc", "title": "Brother Example", "tags": ["priest"], "sections": {
		"identity": {"fields": {"known_as": "Brother Example", "ancestry": "Human", "occupation": "Bell-ringer of the Old Bell Tower"}},
		"appearance": {"body": "A stooped man in a patched grey habit, with ink-stained fingers and a kind, tired face."},
		"personality": {"body": "Soft-spoken, endlessly patient, hums while he works."},
		"secrets": {"body": "He keeps the smugglers' ledger hidden inside the great bell."}}})
	go.call(CodexModule.CREATE, {"id": "lantern_of_dawn", "template": "artifact", "title": "The Lantern of Dawn", "sections": {
		"overview": {"fields": {"rarity": "Legendary", "attunement": "Requires attunement"}},
		"appearance": {"body": "A brass lantern whose flame burns pale gold and casts no smoke."},
		"secrets": {"body": "Each dawn it remembers one thing its bearer forgot."}}})
	go.call(CodexModule.CREATE, {"id": "court_ranks", "template": "reference", "title": "Ranks of the Town Watch", "sections": {
		"table": {"fields": {"table": {"columns": ["Rank", "Badge", "Duties"], "rows": [["Watchman", "Tin", "Patrols"], ["Sergeant", "Copper", "Leads a patrol"], ["Captain", "Silver", "Runs the watch"]]}}}}})
	go.call(CodexModule.CREATE, {"id": "marsh_wyrm", "template": "creature", "title": "Marsh Wyrm", "sections": {
		"overview": {"fields": {"rarity": "Uncommon", "suggested_cr": "4", "habitat": "Reed marshes"}},
		"abilities": {"fields": {"abilities": ["Mud ambush", "Choking coils", "Hold breath (1 hour)"]}}}})
	go.call(CodexModule.REVEAL, {"id": "testville", "sections": ["overview", "sites"], "to": Vis.everyone()})
	go.call(CodexModule.REVEAL, {"id": "sample_faction", "sections": ["identity", "overview"], "to": Vis.everyone()})
	go.call(CodexModule.REVEAL, {"id": "brother_example", "sections": ["identity", "appearance"], "to": Vis.everyone()})
	go.call(CodexModule.REVEAL, {"id": "court_ranks", "sections": ["*"], "to": Vis.everyone()})
	go.call(CodexModule.REVEAL, {"id": "lantern_of_dawn", "sections": ["appearance"], "to": Vis.players(["ana"])})

	# NPCs
	go.call(NpcModule.CREATE, {"id": "npc_brother", "true_name": "Brother Example", "role": "Bell-ringer", "location": "Testville", "codex": "brother_example",
		"stat_block": "srd:monster:priest", "voice": "Slow, gentle, pauses mid-sentence to listen to the bells.", "notes": "Knows about the tunnels. Will lie once, badly."})
	go.call(NpcModule.CREATE, {"id": "npc_mara", "true_name": "Lady Placeholder", "known_as": "Mara the Fishwife", "role": "Fishmonger (in disguise)", "location": "Ferry Landing",
		"stat_block": "srd:monster:spy", "voice": "Loud market patter; drops it when nervous.", "notes": "Agent of the Night Market."})
	go.call(NpcModule.CREATE, {"id": "npc_keeper", "true_name": "Hesta Kettle", "role": "Keeper of the Gilded Goose", "location": "Testville", "stat_block": "srd:monster:commoner",
		"voice": "Warm, quick, calls everyone 'pet'."})
	go.call(NpcModule.ATTITUDE, {"id": "npc_brother", "character": "ana", "attitude": "friendly"})
	go.call(NpcModule.ATTITUDE, {"id": "npc_mara", "character": "cai", "attitude": "hostile"})
	go.call(NpcModule.ATTITUDE, {"id": "npc_keeper", "character": "ben", "attitude": "friendly"})
	go.call(NpcModule.REVEAL, {"id": "npc_brother", "what": "exists", "to": Vis.everyone()})
	go.call(NpcModule.REVEAL, {"id": "npc_mara", "what": "exists", "to": Vis.everyone()})
	go.call(NpcModule.REVEAL, {"id": "npc_keeper", "what": "exists", "to": Vis.everyone()})

	# Handouts
	go.call(HandoutModule.CREATE, {"id": "ho_letter", "kind": "letter", "title": "A letter sealed in black wax", "language": "elvish",
		"body": "To the bearer of the lantern:\nThe bell rings thirteen times at midnight. Count them, and go down when the last one fades.\n- A friend",
		"style": {"paper": "parchment", "seal": "black", "font": "hand"}})
	go.call(HandoutModule.CREATE, {"id": "ho_notice", "kind": "letter", "title": "Notice on the tavern door", "body": "REWARD: 50 gold pieces for news of the missing ferryman. Ask for Hesta at the Gilded Goose.",
		"style": {"paper": "plain", "seal": "none", "font": "print"}})
	go.call(HandoutModule.CREATE, {"id": "ho_map", "kind": "map", "title": "Sketch of the river tunnels", "body": "A rough sketch in charcoal: three tunnels, one marked with a bell."})
	go.call(HandoutModule.REVEAL, {"id": "ho_letter", "to": Vis.everyone()})
	go.call(HandoutModule.REVEAL, {"id": "ho_notice", "to": Vis.everyone()})

	# Quests
	go.call(QuestModule.CREATE, {"id": "q_ferryman", "title": "The Missing Ferryman", "summary": "The Testville ferryman vanished three nights ago. Hesta at the Gilded Goose is offering a reward.",
		"scope": "shared", "giver": "npc_keeper", "rewards": "50 gp", "xp": 300, "objectives": [{"text": "Ask around the Ferry Landing"}, {"text": "Search the river bank at night"}, {"text": "Find the smugglers' tunnel", "hidden": true}]})
	go.call(QuestModule.CREATE, {"id": "q_debt", "title": "An Old Debt", "summary": "Someone from Vesper's past has come to collect.", "scope": "personal", "owners": ["cai"], "objectives": [{"text": "Find out who sent the letter"}]})
	go.call(QuestModule.CREATE, {"id": "q_secret", "title": "The Founder's Return", "summary": "The Sample Faction's founder plans to reclaim the Lantern of Dawn.", "scope": "secret"})
	go.call(QuestModule.SET_OBJECTIVE, {"id": "q_ferryman", "objective": "o1", "state": "done"})

	# Notes
	go.call(NotesModule.CREATE, {"title": "Tonight's beats", "text": "1. Open at the Gilded Goose.\n2. The bell rings thirteen times.\n3. Mara follows them to the landing.", "pinned": true})
	go.call(NotesModule.CREATE, {"title": "Vesper's secret", "text": "Her contract has a clause she hasn't read.", "about": "cai"})

	# Tracks
	go.call(TrackModule.CREATE, {"id": "inf_lamp", "preset": "influence", "name": "Sample Faction", "value": 72, "attached": {"kind": "faction", "id": "sample_faction", "name": "Sample Faction"},
		"group": {"region": "The Sample Vale", "type": "Guilds"}, "display": "label", "vis": Vis.everyone()})
	go.call(TrackModule.CREATE, {"id": "inf_wardens", "preset": "influence", "name": "River Wardens", "value": 48, "attached": {"kind": "faction", "id": "river_wardens", "name": "River Wardens"},
		"group": {"region": "The Sample Vale", "type": "Militias"}, "display": "bar", "vis": Vis.everyone()})
	go.call(TrackModule.CREATE, {"id": "inf_night", "preset": "influence", "name": "The Night Market", "value": 88, "attached": {"kind": "faction", "id": "night_market", "name": "The Night Market"},
		"group": {"region": "Down River", "type": "Criminal groups"}})
	go.call(TrackModule.CREATE, {"id": "inf_bell", "preset": "influence", "name": "Bell Tower Chapter", "value": 22, "group": {"region": "The Sample Vale", "type": "Guilds"}})
	go.call(TrackModule.CREATE, {"id": "inf_toll", "preset": "influence", "name": "Toll Keepers' Lodge", "value": 37, "group": {"region": "Down River", "type": "Guilds"}})
	go.call(TrackModule.CREATE, {"id": "clk_flood", "preset": "clock", "name": "The river floods", "value": 2, "max": 6})
	go.call(TrackModule.CREATE, {"id": "clk_ritual", "preset": "clock", "name": "The founder's ritual", "value": 4, "max": 6})
	go.call(TrackModule.CREATE, {"id": "clk_watch", "preset": "clock", "name": "The watch closes in", "value": 1, "max": 4, "vis": Vis.everyone(), "display": "exact"})
	go.call(TrackModule.CREATE, {"id": "std_testville", "preset": "standing", "name": "Testville", "party": "lanterns", "value": 4, "attached": {"kind": "settlement", "id": "testville", "name": "Testville"}, "vis": Vis.everyone()})
	go.call(TrackModule.CREATE, {"id": "stance_crown", "preset": "stance", "name": "Toward the Crown", "value": 1, "attached": {"kind": "party", "id": "lanterns", "name": "The Lantern Bearers"}})
	go.call(TrackModule.ADJUST, {"id": "inf_lamp", "by": 6, "why": "The party relit the east road"})
	go.call(TrackModule.ADJUST, {"id": "inf_night", "by": -5, "why": "A smuggling run was stopped"})
	go.call(TrackModule.RELATE, {"a": "sample_faction", "b": "river_wardens", "a_name": "Sample Faction", "b_name": "River Wardens", "kind": "ally"})
	go.call(TrackModule.RELATE, {"a": "sample_faction", "b": "night_market", "a_name": "Sample Faction", "b_name": "The Night Market", "kind": "rival"})
	go.call(TrackModule.RELATE, {"a": "river_wardens", "b": "night_market", "a_name": "River Wardens", "b_name": "The Night Market", "kind": "cooperation", "note": "Bribes"})
	go.call(TrackModule.RELATE, {"a": "night_market", "b": "toll_lodge", "a_name": "The Night Market", "b_name": "Toll Keepers' Lodge", "kind": "ally"})
	go.call(TrackModule.REVEAL_RELATION, {"id": TrackModule.relation_id("sample_faction", "river_wardens"), "to": Vis.everyone()})

	# Calendar
	go.call(CalendarModule.SCHEDULE, {"title": "Harvest Home festival", "date": {"month": 8, "day": 30, "hour": 18}, "repeat": "yearly", "vis": Vis.everyone()})
	go.call(CalendarModule.SCHEDULE, {"title": "The smugglers' boat arrives", "in_minutes": 26 * 60})
	go.call(CalendarModule.SCHEDULE, {"title": "The founder's ritual begins", "in_minutes": 5 * 24 * 60})

	# Session Zero (Lines & Veils live in the lobby's table setup: see SAMPLE_LINES)
	for item: String in ["tone", "x_card", "open_door", "pvp", "rules"]:
		go.call(SessionModule.ZERO, {"item": item, "status": "agreed"})
	go.call(SessionModule.ZERO, {"item": "death", "status": "talk", "note": "Ask about resurrection costs"})
	return PackedStringArray(problems)


## Plays a short sample session on top of fill(): starts, reveals a few things, moves time, ends it.
static func play_session(s: StateStore, at_ms: int = 1_700_000_100_000) -> PackedStringArray:
	var problems: Array[String] = []  # an Array, so the lambda adds to this one (packed arrays are copied)
	var go := func(type: StringName, payload: Dictionary) -> void:
		var r := run(s, type, payload, at_ms)
		if not r.ok:
			problems.append("%s: %s" % [type, r.message])
	go.call(SessionModule.START, {"title": "The Thirteenth Bell"})
	go.call(SessionModule.ATTENDANCE, {"player": "dee", "status": "absent"})
	go.call(CodexModule.REVEAL, {"id": "river_wardens", "sections": ["identity", "overview"], "to": Vis.everyone()})
	go.call(NpcModule.REVEAL, {"id": "npc_mara", "what": "name", "to": Vis.everyone()})
	go.call(QuestModule.SET_OBJECTIVE, {"id": "q_ferryman", "objective": "o2", "state": "done"})
	go.call(QuestModule.SET_OBJECTIVE, {"id": "q_ferryman", "objective": "o3", "hidden": false})
	go.call(TrackModule.ADJUST, {"id": "inf_lamp", "by": 4, "why": "Saved the ferryman"})
	go.call(TrackModule.ADJUST, {"id": "clk_ritual", "by": 1, "why": "The party wasted a night"})
	go.call(CalendarModule.ADVANCE, {"hours": 30, "why": "Searching the river"})
	go.call(HandoutModule.REVEAL, {"id": "ho_map", "to": Vis.everyone()})
	go.call(SessionModule.FEEDBACK, {"kind": "star", "text": "The bell scene was spooky in the best way."})
	go.call(SessionModule.FEEDBACK, {"kind": "wish", "text": "More time in town to shop."})
	go.call(SessionModule.END, {"xp": 300})
	return PackedStringArray(problems)
