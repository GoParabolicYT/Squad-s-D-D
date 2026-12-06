class_name TableSetup
extends RefCounted
## Everything a DM decides before a session: the table, the seats, the rules, how the table is run, the
## campaign's own systems, safety tools and the connection. One list of fields drives the host screen, the
## lobby, validation, saving and what players are allowed to see.
##
## Each field says whether players may see it (`players`). The host sends each player only those
## (TableLobby.view_for), so DM-only choices such as notes or the fudging policy never reach a player's PC
## (MASTER_PLAN §4.5, the spoiler firewall).
##
## The "Campaign" section comes from the campaign layer (MASTER_PLAN §6): mechanics only, no story.

const VERSION := 1
const MAX_SEATS := 12
const MAX_LIST_ITEMS := 40
const MAX_LIST_TEXT := 160
const SEAT_COLORS: PackedStringArray = ["#e3ac5c", "#86c48f", "#92b6e6", "#e2735f", "#c58fe0", "#5fc9c2", "#e8d36a", "#e892b8", "#a8b3c4", "#d99a6c", "#7fd17a", "#8aa0ff"]
const SKILLS: PackedStringArray = ["Acrobatics", "Animal Handling", "Arcana", "Athletics", "Deception", "History", "Insight", "Intimidation", "Investigation", "Medicine", "Nature", "Perception", "Performance", "Persuasion", "Religion", "Sleight of Hand", "Stealth", "Survival"]

## Section names in the order the host screen shows them.
const SECTIONS: PackedStringArray = ["Story", "Table", "Seats", "Rules", "At the table", "Campaign", "Safety", "Connection"]

const PRESET_STANDARD_2014 := &"standard_2014"
const PRESET_STANDARD_2024 := &"standard_2024"
const PRESET_OUR_CAMPAIGN := &"our_campaign"
const PRESET_ONE_SHOT := &"one_shot"


## The fields, in screen order. Keys: key, section, group, label, type, default, players, help, and per type
## min/max (int), max (text), options ([value, label] pairs; choice and multi), when (a bool field that
## must be on for this one to matter).
static var _fields: Array[Dictionary] = []
static var _index: Dictionary = {}


static func fields() -> Array[Dictionary]:
	if _fields.is_empty():
		_fields = _build()
		for f in _fields:
			_index[String(f["key"])] = f
	return _fields


static func _build() -> Array[Dictionary]:
	return [
		# ---------------------------------------------------------------- Story (where the party is)
		_f("story/start", "Story", "Your heroes", "Tonight the heroes…", "choice", "continue", true, "Players are told which you chose.", {"options": [["continue", "Continue where we left off (I'll update each hero's sheet to catch up)"], ["fresh", "Start over (everyone begins with a fresh sheet)"]]}),
		_f("story/catch_up_note", "Story", "Your heroes", "What changed for the heroes", "text", "", true, "Players read this in the lobby, e.g. \"Everyone is level 2 after the first day.\"", {"max": 200}),
		_f("story/day", "Story", "Where we are", "Day of the adventure", "int", 1, true, "Players see the day number only.", {"min": 1, "max": 999}),
		_f("story/chapter", "Story", "Where we are", "Chapter", "chapter", "", false, "From your story outline. Only you see it; titles stay hidden until you tick Show details."),
		_f("story/confirmed", "Story", "", "Confirmed for session", "int", 0, false, "", {"min": 0, "max": 9999, "hidden": true}),
		# ---------------------------------------------------------------- Table
		_f("table/campaign_name", "Table", "The campaign", "Campaign name", "text", "My campaign", true, "Shown in the lobby and on everyone's screen.", {"max": 60}),
		_f("table/session_number", "Table", "The campaign", "Session number", "int", 1, true, "Goes up by one each time you host this table.", {"min": 0, "max": 9999}),
		_f("table/session_title", "Table", "The campaign", "Tonight's title", "text", "", true, "Optional, e.g. \"The road north\". Players see it in the lobby.", {"max": 80}),
		_f("table/dm_name", "Table", "The campaign", "Your name at the table", "text", "DM", true, "What players see as the DM's name.", {"max": 32}),
		_f("table/recap", "Table", "For the players", "Previously on…", "multiline", "", true, "A player-safe recap. Players read it in the lobby while everyone arrives. Write only what the party knows.", {"max": 2000}),
		_f("table/announcement", "Table", "For the players", "Lobby message", "text", "", true, "A one-line note at the top of the lobby, e.g. \"Starting at 7:30, grab a snack!\"", {"max": 140}),
		_f("table/dm_notes", "Table", "Only for you", "Your notes for tonight", "multiline", "", false, "Never sent to players. A reminder list for yourself: who owes the party money, what to foreshadow.", {"max": 4000}),
		_f("table/max_players", "Table", "Who can join", "Player seats", "int", 6, true, "How many players can sit at the table (you don't count).", {"min": 1, "max": MAX_SEATS}),
		_f("table/spectators", "Table", "Who can join", "Allow spectators", "bool", false, true, "People who can watch but not act. When the table is full, newcomers can still watch."),
		_f("table/approve_joins", "Table", "Who can join", "Let people in yourself", "bool", false, true, "Everyone with the code waits at the door until you click Let in. Good if the code might get passed around."),
		_f("table/late_join", "Table", "Who can join", "Allow joining after the session starts", "bool", true, true, "Latecomers go straight to the table. Reconnecting players always can."),
		# ---------------------------------------------------------------- Seats (custom editor)
		_f("seats", "Seats", "", "Seats", "seats", [], true, "Reserve a seat for each regular player. When they join, they pick their seat and their character comes with it."),
		_f("seats/absent", "Seats", "When someone can't make it", "Absent player's character", "choice", "background", true, "What happens to a character whose player isn't here tonight.", {"options": [["background", "Stays in the background (doesn't act)"], ["dm_pilots", "The DM plays them"], ["shared", "Another player plays them"], ["away", "Away from the party this session"]]}),
		_f("seats/claim", "Seats", "When someone can't make it", "Players pick their own seat", "bool", true, true, "Off: you assign everyone a seat yourself from the lobby."),
		# ---------------------------------------------------------------- Rules
		_f("rules/ruleset", "Rules", "Edition", "Rules", "choice", "2014", true, "Which 5e rules the table uses. Each rule can still be changed below and in House rules.", {"options": [["2014", "5e (2014)"], ["2024", "5e (2024)"], ["mix", "A mix of both"]]}),
		_f("rules/mix_notes", "Rules", "Edition", "Which 2024 parts you use", "text", "", true, "Only for a mix, e.g. \"2024 weapon mastery and exhaustion\".", {"max": 200}),
		_f("rules/ability_scores", "Rules", "Characters", "Ability scores", "choice", "point_buy", true, "", {"options": [["standard_array", "Standard array (15, 14, 13, 12, 10, 8)"], ["point_buy", "Point buy (27 points)"], ["roll", "Roll 4d6, drop the lowest"], ["roll_dm", "Roll 4d6 drop lowest, in front of the DM"], ["manual", "Anything, with DM approval"]]}),
		_f("rules/hp_on_level", "Rules", "Characters", "Hit points on level-up", "choice", "player_choice", true, "", {"options": [["average", "Take the average"], ["roll", "Roll"], ["player_choice", "Player chooses: roll or average"], ["roll_reroll_ones", "Roll, reroll 1s"]]}),
		_f("rules/levelling", "Rules", "Characters", "Levelling", "choice", "milestone", true, "", {"options": [["milestone", "Milestones (the DM says when)"], ["xp", "Experience points"]]}),
		_f("rules/starting_level", "Rules", "Characters", "Starting level", "int", 1, true, "For new characters.", {"min": 1, "max": 20}),
		_f("rules/max_level", "Rules", "Characters", "Highest level", "int", 20, true, "", {"min": 1, "max": 20}),
		_f("rules/starting_gold", "Rules", "Characters", "Starting equipment", "choice", "class", true, "", {"options": [["class", "Class and background equipment"], ["gold", "Roll or take starting gold and buy"], ["dm", "The DM decides"]]}),
		_f("rules/feats", "Rules", "Optional rules", "Feats", "bool", true, true, ""),
		_f("rules/multiclassing", "Rules", "Optional rules", "Multiclassing", "bool", true, true, ""),
		_f("rules/flanking", "Rules", "Optional rules", "Flanking", "choice", "off", true, "", {"options": [["off", "No flanking"], ["advantage", "Flanking gives advantage"], ["plus_two", "Flanking gives +2 to hit"]]}),
		_f("rules/encumbrance", "Rules", "Optional rules", "Carrying", "choice", "standard", true, "", {"options": [["off", "Don't track weight"], ["standard", "Carrying capacity only"], ["variant", "Variant encumbrance (speed drops)"]]}),
		_f("rules/potion_bonus", "Rules", "Optional rules", "Drinking a potion is a bonus action", "bool", true, true, ""),
		_f("rules/crits", "Rules", "Optional rules", "Critical hits", "choice", "double_dice", true, "", {"options": [["double_dice", "Roll the damage dice twice"], ["max_plus_roll", "Maximum damage plus a roll"], ["double_total", "Double the total"]]}),
		_f("rules/fumbles", "Rules", "Optional rules", "A natural 1 on an attack", "choice", "miss", true, "", {"options": [["miss", "Just a miss"], ["fumble_table", "Roll on a fumble table"], ["dm", "The DM describes a mishap"]]}),
		_f("rules/rests", "Rules", "Optional rules", "Rests", "choice", "standard", true, "", {"options": [["standard", "Standard (1 h short, 8 h long)"], ["gritty", "Gritty realism (8 h short, 7 days long)"], ["epic", "Epic heroism (5 min short, 1 h long)"]]}),
		_f("rules/slow_healing", "Rules", "Optional rules", "Slow natural healing (no free HP on a long rest)", "bool", false, true, ""),
		_f("rules/lingering_injuries", "Rules", "Optional rules", "Lingering injuries", "bool", false, true, "On a crit taken or when dropping to 0 HP."),
		_f("rules/massive_damage", "Rules", "Optional rules", "Massive damage", "bool", false, true, "Half your max HP in one hit means a Constitution save."),
		_f("rules/inspiration", "Rules", "Optional rules", "Inspiration", "choice", "standard", true, "", {"options": [["standard", "Inspiration as written"], ["hero_points", "Hero points"], ["off", "No inspiration"]]}),
		_f("rules/death_saves", "Rules", "Death", "Death saving throws", "choice", "open", true, "", {"options": [["open", "Rolled openly"], ["secret", "Rolled secretly (only the DM knows)"]]}),
		_f("rules/death_rules", "Rules", "Death", "Death and revival", "multiline", "", true, "Your house rules for death, resurrection and their costs.", {"max": 1000}),
		_f("rules/house_rules", "Rules", "House rules", "House rules", "list", [], true, "One rule per line. Players can read these in the lobby at any time."),
		# ---------------------------------------------------------------- At the table
		_f("play/automation", "At the table", "Automation", "Automation", "choice", "assist", true, "How much Lantern does for you.", {"options": [["off", "Off: I track everything myself"], ["assist", "Assist: Lantern fills things in, I confirm"], ["auto", "Auto: Lantern applies results"]]}),
		_f("play/declarations", "At the table", "Turns", "Players declare their turn for your approval", "choice", "always", true, "Players lay out their turn step by step (move, action, bonus action…) and you approve, change or send it back before it happens.", {"options": [["always", "Always (in and out of combat)"], ["combat", "Only on their turn in combat"], ["off", "Off: players just say what they do"]]}),
		_f("play/secret_rolls", "At the table", "Rolls", "Checks the DM rolls secretly", "multi", ["Insight", "Perception"], true, "When a player asks for one of these, the result goes only to you.", {"options": _skill_options()}),
		_f("play/player_rolls", "At the table", "Rolls", "Players' rolls", "choice", "public", true, "", {"options": [["public", "Everyone sees them"], ["dm_and_roller", "Only the roller and the DM"]]}),
		_f("play/dm_rolls", "At the table", "Rolls", "The DM's rolls", "choice", "hidden", true, "", {"options": [["hidden", "Hidden unless the DM shows them"], ["public", "Everyone sees them"]]}),
		_f("play/roll_presets", "At the table", "Rolls", "Your roll presets", "list", ["Everyone: Perception", "Everyone: Stealth group", "Everyone: Dexterity save", "Secret: Perception", "Secret: Insight"], false, "Quick picks for Ask for a roll. One per line, e.g. \"Everyone: Wisdom save DC 13\". Add \"secret\" to roll behind the screen, \"group\" for a group check."),
		_f("play/manual_dice", "At the table", "Rolls", "Physical dice", "bool", true, true, "Players may roll real dice and type the result."),
		_f("play/fudging", "At the table", "Rolls", "Changing a die result", "choice", "never", false, "Only you see this choice.", {"options": [["never", "Never: dice fall where they fall"], ["privately", "I may adjust my hidden rolls"], ["openly", "I may adjust, and the table is told"]]}),
		_f("play/initiative", "At the table", "Combat", "Initiative", "choice", "individual", true, "", {"options": [["individual", "Everyone rolls"], ["group", "One roll per group of monsters"], ["side", "Side initiative (players vs monsters)"], ["popcorn", "Popcorn (whoever acted picks who's next)"]]}),
		_f("play/monster_hp", "At the table", "Combat", "Monster health shown to players", "choice", "status", true, "", {"options": [["hidden", "Nothing"], ["status", "Healthy, Bloodied, Near death"], ["exact", "Exact hit points"]]}),
		_f("play/monster_names", "At the table", "Combat", "Monster names", "choice", "when_known", true, "", {"options": [["always", "Always shown"], ["when_known", "\"Unknown creature\" until identified"]]}),
		_f("play/party_hp", "At the table", "Combat", "What players see of each other's health", "choice", "exact", true, "", {"options": [["exact", "Exact hit points"], ["status", "Healthy, Bloodied, Down"], ["hidden", "Nothing"]]}),
		_f("play/token_moves", "At the table", "Combat", "Players move their tokens", "choice", "own_turn", true, "", {"options": [["free", "Any time"], ["own_turn", "Freely outside combat, on their turn in combat"], ["dm_only", "Only the DM moves tokens"]]}),
		_f("play/pings", "At the table", "Table talk", "Players can ping the map", "bool", true, true, ""),
		_f("play/drawing", "At the table", "Table talk", "Players can draw on the map", "bool", true, true, ""),
		_f("play/whispers", "At the table", "Table talk", "Private messages between players", "bool", true, true, "You always see a note that a whisper happened, never its words, unless you turn on Read whispers."),
		_f("play/dm_reads_whispers", "At the table", "Table talk", "Read whispers", "bool", false, true, "Players are told when this is on.", {"when": "play/whispers"}),
		_f("play/player_sheets", "At the table", "Sheets", "What players may change on their own hero sheet", "choice", "inventory", true, "", {"options": [["none", "Nothing: the DM keeps every sheet"], ["inventory", "Inventory, coins, notes and current hit points"], ["all", "Everything"]]}),
		_f("play/break_minutes", "At the table", "Pacing", "Remind me to call a break every", "int", 90, false, "Minutes. 0 turns the reminder off.", {"min": 0, "max": 300}),
		_f("play/session_hours", "At the table", "Pacing", "Planned session length (hours)", "int", 4, true, "", {"min": 1, "max": 12}),
		# ---------------------------------------------------------------- Campaign (mechanics from the campaign layer, no story)
		_f("campaign/parties", "Campaign", "Parties", "More than one party in this world", "bool", false, false, "Separate rosters and separate knowledge for each party. Each party only learns what it has found."),
		_f("campaign/party_name", "Campaign", "Parties", "Tonight's party", "text", "", true, "Which party plays tonight.", {"max": 40, "when": "campaign/parties"}),
		_f("campaign/influence", "Campaign", "Faction influence", "Track faction influence", "bool", false, false, "A rating per faction, grouped by region and type, with a full history of changes."),
		_f("campaign/influence_shown", "Campaign", "Faction influence", "What players see of influence", "choice", "labels", true, "", {"options": [["never", "Nothing"], ["labels", "Labels only (\"Very High\")"], ["vague", "A vague bar"], ["exact", "Exact numbers"], ["per_track", "I decide for each faction"]], "when": "campaign/influence"}),
		_f("campaign/influence_range", "Campaign", "Faction influence", "Range", "choice", "clamp", false, "", {"options": [["clamp", "0 to 100"], ["open", "Can go below 0 and above 100"]], "when": "campaign/influence"}),
		_f("campaign/influence_scale", "Campaign", "Faction influence", "Scale", "choice", "absolute", false, "", {"options": [["absolute", "Absolute"], ["relative", "Relative (the strongest is 100)"]], "when": "campaign/influence"}),
		_f("campaign/influence_tiers", "Campaign", "Faction influence", "Tier names, highest first", "list", ["Supreme", "Very High", "High", "Moderate", "Low", "Minor"], true, "The labels players see when influence is shown as labels.", {"when": "campaign/influence"}),
		_f("campaign/character_standing", "Campaign", "Faction influence", "Characters have their own standing with factions", "bool", false, false, "", {"when": "campaign/influence"}),
		_f("campaign/clocks", "Campaign", "Progress clocks", "Use progress clocks", "bool", false, false, "Segmented clocks you tick up or down. Lantern alerts you when one fills."),
		_f("campaign/clock_segments", "Campaign", "Progress clocks", "Segments in a new clock", "choice", "6", false, "", {"options": [["4", "4"], ["6", "6"], ["8", "8"]], "when": "campaign/clocks"}),
		_f("campaign/clocks_shown", "Campaign", "Progress clocks", "What players see of clocks", "choice", "never", true, "", {"options": [["never", "Nothing"], ["some", "Only the clocks I reveal"], ["all", "Every clock"]], "when": "campaign/clocks"}),
		_f("campaign/clock_full", "Campaign", "Progress clocks", "When a clock fills", "choice", "alert", false, "", {"options": [["alert", "Alert me"], ["alert_sound", "Alert me with a sound"], ["alert_card", "Alert me and show a card I can reveal"]], "when": "campaign/clocks"}),
		_f("campaign/standing", "Campaign", "Settlement standing", "Track the party's standing in settlements", "bool", false, false, ""),
		_f("campaign/standing_levels", "Campaign", "Settlement standing", "Standing levels, best first", "list", ["Honored", "Welcome", "Neutral", "Watched", "Banned"], true, "", {"when": "campaign/standing"}),
		_f("campaign/calendar", "Campaign", "World", "Calendar", "choice", "simple", true, "Custom months, weekdays and moons are set up in the world tools.", {"options": [["simple", "Simple (Day 1, Day 2…)"], ["custom", "My world's own calendar"]]}),
		_f("campaign/currency", "Campaign", "World", "Money", "choice", "standard", true, "", {"options": [["standard", "Copper, silver, electrum, gold, platinum"], ["gold_only", "Gold only"], ["regional", "Regional currencies with exchange rates"]]}),
		_f("campaign/travel", "Campaign", "World", "Track travel time between regions", "bool", false, true, ""),
		_f("campaign/water_travel", "Campaign", "World", "Boats and water travel", "bool", false, true, "", {"when": "campaign/travel"}),
		_f("campaign/contests", "Campaign", "Events", "Contest events (tournaments, games, races)", "bool", false, true, "Teams, scoreboards and wagers."),
		_f("campaign/contest_scoring", "Campaign", "Events", "How a contest is won", "choice", "points", true, "", {"options": [["points", "Most points"], ["elimination", "Last one standing"], ["best", "Best single result"]], "when": "campaign/contests"}),
		_f("campaign/wagers", "Campaign", "Events", "Wagers use the party's real gold", "bool", true, true, "", {"when": "campaign/contests"}),
		_f("campaign/homebrew_creatures", "Campaign", "Events", "Homebrew creatures", "bool", false, false, "Turn creature write-ups into stat blocks with the builder and CR calculator."),
		# ---------------------------------------------------------------- Safety
		_f("safety/lines", "Safety", "Lines and veils", "Lines (never in the game)", "list", [], true, "Content that won't appear at all. Agreed in session zero; anyone can add one privately through the DM."),
		_f("safety/veils", "Safety", "Lines and veils", "Veils (happens off-screen)", "list", [], true, "Content that can happen in the story, but the scene fades out."),
		_f("safety/content_notes", "Safety", "Lines and veils", "Content notes for tonight", "text", "", true, "e.g. \"Spiders, a funeral\". Shown in the lobby before the session starts.", {"max": 200}),
		_f("safety/x_card", "Safety", "Tools", "X-card", "bool", true, true, "Anyone can tap it at any time. You're told someone tapped it, never who."),
		_f("safety/open_door", "Safety", "Tools", "Open door", "bool", true, true, "Anyone may step away or leave at any time, no explanation needed."),
		_f("safety/stars_wishes", "Safety", "Tools", "Stars and wishes at the end", "bool", true, true, "Players can share what they loved and what they'd like next time."),
		# ---------------------------------------------------------------- Connection
		_f("connection/port", "Connection", "Connection", "Port", "int", InviteCode.DEFAULT_PORT, false, "The network port Lantern uses. Only change it if something else already uses 24850.", {"min": 1024, "max": 65535}),
		_f("connection/open_router", "Connection", "Connection", "Ask my router to open the port", "bool", true, false, "Uses UPnP, which talks only to the router in your home. If your router says no, Lantern shows you how to open the port yourself."),
		_f("connection/address", "Connection", "Connection", "Address in the join code", "choice", "auto", false, "", {"options": [["auto", "Automatic (internet if possible, otherwise home network)"], ["internet", "My internet address"], ["home", "My home network only"], ["this_pc", "This PC only (testing)"], ["custom", "An address I type"]]}),
		_f("connection/custom_address", "Connection", "Connection", "Address to use", "text", "", false, "Your public IPv4 or IPv6 address, or the address on a virtual network your group already uses.", {"max": 64}),
	]


## One seat per party starter character (content/characters/party/*.json, core/character), with the colors
## the showcase gives them. The seat id is the hero id, which links the seat to its character (LobbyHeroes).
static func party_seats() -> Array:
	var colors := {"greythorn": "#ffc752", "avander": "#b86bff", "itachi": "#4dbfff", "brisky": "#73eb6b", "vax": "#ff8fd0"}
	var out: Array = []
	var have: Array[String] = []
	for c in CharacterIO.starters():
		have.append(str(c.get("id", "")))
		var id := str(c.get("id", ""))
		if id.is_empty():
			continue
		out.append({"id": id, "character": str(c.get("name", id)), "player": "", "color": str(colors.get(id, SEAT_COLORS[out.size() % SEAT_COLORS.size()]))})
	# The table seats six: until the owner supplies a sixth hero, a generic one holds the place.
	while out.size() < 6:
		var n := out.size() + 1
		out.append({"id": "hero%d" % n, "character": "Hero %d" % n, "player": "", "color": SEAT_COLORS[(n - 1) % SEAT_COLORS.size()]})
	return out


static func sections() -> PackedStringArray:
	return SECTIONS


static func fields_in(section: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for f in fields():
		if String(f["section"]) == section:
			out.append(f)
	return out


static func field(key: String) -> Dictionary:
	fields()
	return _index.get(key, {})


static func defaults() -> Dictionary:
	var d := {}
	for f in fields():
		d[String(f["key"])] = _copy(f["default"])
	return d


## A starting point for a new table.
static func presets() -> Array[Dictionary]:
	return [
		{"id": PRESET_OUR_CAMPAIGN, "name": "Our campaign", "text": "2014 rules with this campaign's systems switched on: faction influence, 6-segment progress clocks, settlement standing, regional travel and boats, contests with wagers, more than one party, homebrew creatures."},
		{"id": PRESET_STANDARD_2014, "name": "Standard 5e (2014)", "text": "The 2014 rules as written, with feats and multiclassing. No campaign extras."},
		{"id": PRESET_STANDARD_2024, "name": "Standard 5e (2024)", "text": "The 2024 rules as written. No campaign extras."},
		{"id": PRESET_ONE_SHOT, "name": "One-shot", "text": "A single evening: level 3 characters, standard array, quick to start."},
	]


static func preset(id: StringName) -> Dictionary:
	var v := defaults()
	match id:
		PRESET_OUR_CAMPAIGN:
			v["table/campaign_name"] = "Our campaign"
			v["seats"] = party_seats()
			v["story/day"] = 2  # the group played day 1 before Lantern existed
			v["campaign/parties"] = true
			v["campaign/influence"] = true
			v["campaign/clocks"] = true
			v["campaign/standing"] = true
			v["campaign/currency"] = "regional"
			v["campaign/travel"] = true
			v["campaign/water_travel"] = true
			v["campaign/contests"] = true
			v["campaign/homebrew_creatures"] = true
			v["campaign/calendar"] = "custom"
		PRESET_STANDARD_2024:
			v["rules/ruleset"] = "2024"
			v["table/campaign_name"] = "New campaign"
		PRESET_ONE_SHOT:
			v["table/campaign_name"] = "One-shot"
			v["rules/starting_level"] = 3
			v["rules/ability_scores"] = "standard_array"
			v["rules/levelling"] = "milestone"
			v["play/session_hours"] = 3
		_:
			v["table/campaign_name"] = "New campaign"
	return v


## Checks one value. Ok carries the cleaned value (trimmed text, clamped number, known options only).
static func validate(key: String, value: Variant) -> Result:
	var f := field(key)
	if f.is_empty():
		return Result.fail(&"unknown_setting", "There's no setting called %s." % key)
	var what := String(f["label"])
	match String(f["type"]):
		"bool":
			if not (value is bool):
				return Result.fail(&"bad_value", "%s is either on or off." % what)
			return Result.success(value)
		"int":
			if not (value is int or value is float):
				return Result.fail(&"bad_value", "%s needs a whole number." % what)
			var n := int(value)
			var lo := int(f.get("min", -999999))
			var hi := int(f.get("max", 999999))
			if n < lo or n > hi:
				return Result.fail(&"out_of_range", "%s goes from %d to %d." % [what, lo, hi])
			return Result.success(n)
		"text", "multiline":
			if not (value is String):
				return Result.fail(&"bad_value", "%s needs text." % what)
			var s := str(value) if String(f["type"]) == "multiline" else str(value).strip_edges()
			var most := int(f.get("max", 200))
			if s.length() > most:
				return Result.fail(&"too_long", "%s can be at most %d characters (this is %d)." % [what, most, s.length()])
			return Result.success(s)
		"choice":
			var c := str(value)
			if not _option_values(f).has(c):
				return Result.fail(&"bad_value", "That isn't one of the choices for %s." % what)
			return Result.success(c)
		"multi":
			if not (value is Array):
				return Result.fail(&"bad_value", "%s needs a list." % what)
			var allowed := _option_values(f)
			var picked: Array[String] = []
			for item: Variant in value as Array:
				var s := str(item)
				if not allowed.has(s):
					return Result.fail(&"bad_value", "%s isn't one of the choices for %s." % [s, what])
				if not picked.has(s):
					picked.append(s)
			return Result.success(picked)
		"list":
			if not (value is Array):
				return Result.fail(&"bad_value", "%s needs a list." % what)
			var lines: Array[String] = []
			for item: Variant in value as Array:
				var s := str(item).strip_edges()
				if s.is_empty():
					continue
				if s.length() > MAX_LIST_TEXT:
					return Result.fail(&"too_long", "Each line of %s can be at most %d characters." % [what, MAX_LIST_TEXT])
				lines.append(s)
			if lines.size() > MAX_LIST_ITEMS:
				return Result.fail(&"too_many", "%s can have at most %d lines." % [what, MAX_LIST_ITEMS])
			return Result.success(lines)
		"seats":
			return validate_seats(value)
		"chapter":
			var id := str(value).strip_edges()
			if id.length() > 40 or (not id.is_empty() and not id.is_valid_ascii_identifier()):
				return Result.fail(&"bad_value", "That isn't a chapter from your outline.")
			return Result.success(id)
	return Result.fail(&"unknown_type", "Can't check %s." % what)


## Seats: [{"id", "character", "player", "color"}]. Ids are kept or made; colors default by position.
static func validate_seats(value: Variant) -> Result:
	if not (value is Array):
		return Result.fail(&"bad_value", "Seats need a list.")
	var list := value as Array
	if list.size() > MAX_SEATS:
		return Result.fail(&"too_many", "A table can have at most %d seats." % MAX_SEATS)
	var out: Array[Dictionary] = []
	var used_ids: Array[String] = []
	for i in list.size():
		if not (list[i] is Dictionary):
			return Result.fail(&"bad_value", "Seat %d couldn't be read." % (i + 1))
		var s := list[i] as Dictionary
		var character := str(s.get("character", "")).strip_edges()
		var player := str(s.get("player", "")).strip_edges()
		if character.length() > 48 or player.length() > 32:
			return Result.fail(&"too_long", "Seat %d: names can be at most 48 characters (character) and 32 (player)." % (i + 1))
		if character.is_empty() and player.is_empty():
			continue  # an empty row in the editor
		var id := str(s.get("id", ""))
		if id.is_empty() or used_ids.has(id) or not id.is_valid_ascii_identifier():
			id = "seat_%d" % (used_ids.size() + 1)
			while used_ids.has(id):
				id += "b"
		used_ids.append(id)
		var color := str(s.get("color", ""))
		if not Color.html_is_valid(color):
			color = SEAT_COLORS[out.size() % SEAT_COLORS.size()]
		out.append({"id": id, "character": character, "player": player, "color": color})
	return Result.success(out)


## Makes any saved or received setup safe to use: every field present, unknown keys dropped, and bad
## values replaced by the default (listed in `problems`, plain words).
static func clean(values: Dictionary, problems: PackedStringArray = PackedStringArray()) -> Dictionary:
	var out := defaults()
	for f in fields():
		var key := String(f["key"])
		if not values.has(key):
			continue
		var r := validate(key, values[key])
		if r.ok:
			out[key] = r.value
		else:
			problems.append(r.message)
	return out


## Only what players may see. A player-visible field that depends on a DM-only switch is sent only while
## that switch is on (and the switch itself never is), so "What players see of influence" reaches players
## when influence is tracked, without telling them anything when it isn't.
static func player_view(values: Dictionary) -> Dictionary:
	var out := {}
	for f in fields():
		if bool(f["players"]):
			var key := String(f["key"])
			var when := String(f.get("when", ""))
			if not when.is_empty() and not bool(values.get(when, false)):
				continue
			out[key] = _copy(values.get(key, f["default"]))
	return out


static func is_player_visible(key: String) -> bool:
	return bool(field(key).get("players", false))


## Whether a field matters with these values (its `when` switch is on).
static func is_active(key: String, values: Dictionary) -> bool:
	var when := String(field(key).get("when", ""))
	return when.is_empty() or not values.has(when) or bool(values.get(when, false))


## A value in words: the option's label, "On"/"Off", or the list joined.
static func describe(key: String, value: Variant) -> String:
	var f := field(key)
	match String(f.get("type", "")):
		"bool":
			return "On" if bool(value) else "Off"
		"choice":
			for o: Array in f["options"]:
				if String(o[0]) == str(value):
					return String(o[1])
		"multi", "list":
			var parts := PackedStringArray()
			for item: Variant in (value as Array if value is Array else []):
				parts.append(str(item))
			return ", ".join(parts) if not parts.is_empty() else "None"
		"seats":
			return "%d reserved" % (value as Array).size() if value is Array else "None"
	return str(value) if value != null else ""


## Short chips for the top of the lobby, e.g. "5e (2014) · Point buy · Milestones".
static func headline(values: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	out.append(describe("rules/ruleset", values.get("rules/ruleset")))
	out.append(describe("rules/ability_scores", values.get("rules/ability_scores")).get_slice(" (", 0))
	out.append("Milestones" if String(values.get("rules/levelling")) == "milestone" else "XP")
	out.append("Levels %d–%d" % [int(values.get("rules/starting_level", 1)), int(values.get("rules/max_level", 20))])
	if bool(values.get("rules/feats", false)):
		out.append("Feats")
	if bool(values.get("rules/multiclassing", false)):
		out.append("Multiclassing")
	return out


## The rules as readable lines for the lobby's "Table rules" card, grouped. Only fields present in
## `values` are described, so a player's view (player_view) gives a player's card.
static func rules_card(values: Dictionary) -> Array[Dictionary]:
	var groups: Array[Dictionary] = []
	for section: String in ["Rules", "At the table", "Campaign", "Safety"]:
		var lines := PackedStringArray()
		for f in fields_in(section):
			var key := String(f["key"])
			if not values.has(key) or not is_active(key, values):
				continue
			var v: Variant = values[key]
			var t := String(f["type"])
			if t in ["list", "multiline", "text"]:
				if (v is Array and (v as Array).is_empty()) or (v is String and String(v).strip_edges().is_empty()):
					continue
			if t == "bool" and section == "Campaign" and not bool(v):
				continue  # an unused campaign system isn't news
			lines.append("%s: %s" % [String(f["label"]), describe(key, v)])
		if not lines.is_empty():
			groups.append({"heading": section, "lines": lines})
	return groups


static func _f(key: String, section: String, group: String, label: String, type: String, default: Variant, players: bool, help: String, extra: Dictionary = {}) -> Dictionary:
	var d := {"key": key, "section": section, "group": group, "label": label, "type": type, "default": default, "players": players, "help": help}
	d.merge(extra)
	return d


static func _skill_options() -> Array:
	var out := []
	for s in SKILLS:
		out.append([s, s])
	return out


static func _option_values(f: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	for o: Array in f.get("options", []):
		out.append(String(o[0]))
	return out


static func _copy(v: Variant) -> Variant:
	if v is Array:
		return (v as Array).duplicate(true)
	if v is Dictionary:
		return (v as Dictionary).duplicate(true)
	return v
