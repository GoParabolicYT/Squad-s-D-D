class_name HelpIndex
extends RefCounted
## Every help guide (content/help/*.json) and the search over them, for the Help bar.
##
## A file: {"about": "...", "topics": [topic, ...]}. A topic:
##   id        "table.move_token" (unique; the prefix is the file's)
##   title     "Move my token" (how a person would say the task)
##   roles     "player" | "dm" | "both" (players never see "dm" topics)
##   category  "Tokens and moving"
##   keywords  ["move", "walk", ...] (synonyms and slang; typos are forgiven by the search)
##   summary   one sentence: the answer
##   steps     3-6 short steps naming controls exactly as on screen
##   where     "Game table ▸ top right ▸ Sheet"
##   show_me   optional {"screen": route id or "" (the current screen), "control": a node name to ring in gold}
##   keys      optional shortcut text; tip optional; see_also optional ids
##   status    "ready" | "coming" (not built yet: says what to do meanwhile)
## Search: words are cleaned and widened (HelpText), matched against a vocabulary once per query, and scored
## by where they land (title, keywords, summary, the rest), with a bonus when every word is found.

const DIR := "res://content/help"
const REQUIRED: Array[String] = ["id", "title", "summary", "steps"]
const W_TITLE := 6.0
const W_KEYS := 5.0
const W_SUMMARY := 2.0
const W_REST := 1.0

## What to offer before anything is typed, best first, by who you are and where.
const SUGGEST := {
	"player_fight": ["combat.my_turn", "combat.whats_left", "combat.player_attack", "dice.roll_from_sheet", "combat.end_my_turn", "story.whisper_dm", "heroes.cast_spell"],
	"player_table": ["heroes.find_my_sheet", "table.move_token", "dice.roll_from_sheet", "story.whisper", "combat.plan_turn", "table.go_to_my_hero", "world.open_door", "heroes.level_up"],
	"player": ["setup.join_game", "setup.ts_cant_join", "setup.lobby_pick_hero", "setup.join_rejoin", "setup.ts_friend_cant_connect", "settings.slow_game", "heroes.find_my_sheet"],
	"dm_fight": ["combat.run_monster", "combat.deal_damage", "combat.next_turn", "combat.rewind", "combat.add_midfight", "combat.end_fight", "combat.xp"],
	"dm_table": ["table.import_map", "combat.start_fight", "combat.add_monsters", "world.change_weather", "world.change_light", "table.undo", "world.teleport_party", "world.load_interiors", "setup.time_machine_restore"],
	"dm": ["setup.host_game", "setup.ts_cant_host", "setup.share_code", "setup.lobby_start_session", "setup.lobby_let_in", "setup.ts_friend_cant_connect", "setup.time_machine_open"],
}

var topics: Array[Dictionary] = []
var by_id: Dictionary[String, Dictionary] = {}
## Files or topics that couldn't be used, in plain words (the tests read these).
var problems: PackedStringArray = []

var _fields: Dictionary[String, Dictionary] = {}  # topic id -> {"title", "keys", "summary", "rest": PackedStringArray, "phrases": PackedStringArray}
var _vocab: Dictionary[String, bool] = {}


## Loads every .json file in `dir`. Returns how many topics there are now.
func load_dir(dir: String = DIR) -> int:
	var files := DirAccess.get_files_at(dir)
	var names := Array(files)
	names.sort()
	for f: Variant in names:
		var file_name := String(f)
		if file_name.ends_with(".json"):
			load_file(dir.path_join(file_name))
	return topics.size()


func load_file(path: String) -> void:
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		problems.append("%s: empty or missing" % path.get_file())
		return
	var data: Variant = JSON.parse_string(text)
	if not data is Dictionary or not (data as Dictionary).get("topics") is Array:
		problems.append("%s: not a help file" % path.get_file())
		return
	for t: Variant in (data as Dictionary)["topics"]:
		if t is Dictionary:
			add_topic(t as Dictionary, path.get_file())


## Adds one topic (checked: an id, a title, a summary and steps). Returns false when it can't be used.
func add_topic(t: Dictionary, source: String = "") -> bool:
	for k: String in REQUIRED:
		if not t.has(k):
			problems.append("%s: a topic without %s (%s)" % [source, k, String(t.get("id", "?"))])
			return false
	var id := String(t["id"])
	if by_id.has(id):
		problems.append("%s: the id %s is used twice" % [source, id])
		return false
	if not t.get("steps") is Array:
		problems.append("%s: %s's steps aren't a list" % [source, id])
		return false
	topics.append(t)
	by_id[id] = t
	var keys := PackedStringArray()
	var phrases := PackedStringArray()
	for k: Variant in t.get("keywords", []):
		keys.append_array(HelpText.words(String(k)))
		var p := " ".join(HelpText.words(String(k)))
		if p.contains(" "):
			phrases.append(p)
	var rest_text := " ".join(PackedStringArray([String(t.get("where", "")), String(t.get("category", "")), String(t.get("tip", "")), String(t.get("keys", ""))]))
	for s: Variant in t.get("steps", []):
		rest_text += " " + String(s)
	var f := {"title": HelpText.words(String(t["title"])), "keys": keys, "summary": HelpText.words(String(t["summary"])),
		"rest": HelpText.words(rest_text), "phrases": phrases}
	_fields[id] = f
	for field: String in ["title", "keys", "summary", "rest"]:
		for w: String in f[field]:
			_vocab[w] = true
	return true


func get_topic(id: String) -> Dictionary:
	return by_id.get(id, {})


## Whether this role sees the topic (the DM sees everything; players never see DM-only guides).
static func visible_to(t: Dictionary, role: String) -> bool:
	return role != "player" or String(t.get("roles", "both")) != "dm"


## The best guides for what was typed, best first. `role`: "dm", "player" (or "" for everything).
func search(query: String, role: String = "", limit: int = 12) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var words := HelpText.words(query)
	if words.is_empty():
		return out
	if by_id.has(query.strip_edges()):  # an exact id ("table.move_token") is a direct link
		out.append(by_id[query.strip_edges()])
		return out
	# For each typed word: every vocabulary word it may mean, with how well (synonyms count a little less).
	var per_word: Array[Dictionary] = []
	for w: String in words:
		var hits: Dictionary[String, float] = {}
		var expanded := HelpText.expand(w)
		for i in expanded.size():
			var e := expanded[i]
			var weight := 1.0 if i == 0 else 0.75
			for v: String in _vocab:
				var s := HelpText.pair_score(e, v) * weight
				if s > float(hits.get(v, 0.0)):
					hits[v] = s
		per_word.append(hits)
	var phrase := " ".join(words)
	var scored: Array[Array] = []
	for t: Dictionary in topics:
		if not role.is_empty() and not visible_to(t, role):
			continue
		var f: Dictionary = _fields[String(t["id"])]
		var total := 0.0
		var found := 0
		for hits: Dictionary in per_word:
			var best := maxf(_best(f["title"], hits) * W_TITLE, _best(f["keys"], hits) * W_KEYS)
			best = maxf(best, maxf(_best(f["summary"], hits) * W_SUMMARY, _best(f["rest"], hits) * W_REST))
			if best >= W_REST * 0.7:
				found += 1
			total += best
		if found == 0:
			continue
		var cover := float(found) / float(per_word.size())
		total += 6.0 * cover * cover
		for p: String in f["phrases"]:
			if phrase.contains(p):
				total += 5.0
		if " ".join(f["title"]).contains(phrase) and phrase.length() > 3:
			total += 4.0
		if role == "dm" and String(t.get("roles", "both")) != "player":
			total += 0.5
		elif role == "player" and String(t.get("roles", "both")) == "player":
			total += 0.5
		if String(t.get("status", "ready")) == "coming":
			total -= 1.0
		if per_word.size() > 1 and cover < 0.5:
			total *= 0.6
		scored.append([total, t])
	scored.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) > float(b[0]))
	var floor_score := 3.0
	for s: Array in scored:
		if out.size() >= limit or float(s[0]) < floor_score:
			break
		out.append(s[1] as Dictionary)
	return out


## Guides worth offering before anything is typed, for who you are and what's happening (Actions.context()).
func suggested(ctx: Dictionary, limit: int = 8) -> Array[Dictionary]:
	var role := String(ctx.get("role", "none"))
	var at_table := String(ctx.get("screen", "")) in ["table", "tabletop"]
	var key := "dm" if role == "dm" else "player"
	if at_table:
		key += "_fight" if bool(ctx.get("fight", false)) else "_table"
	var out: Array[Dictionary] = []
	for id: Variant in SUGGEST.get(key, []):
		var t := get_topic(String(id))
		if not t.is_empty() and out.size() < limit:
			out.append(t)
	return out


static func _best(field: PackedStringArray, hits: Dictionary) -> float:
	var best := 0.0
	for w: String in field:
		var s := float(hits.get(w, 0.0))
		if s > best:
			best = s
	return best
