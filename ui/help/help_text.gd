class_name HelpText
extends RefCounted
## Words for the Help bar's search: splitting what someone typed into words, dropping the filler ("how do I"),
## widening slang to the words the guides use ("pm" -> whisper, "hp" -> hit points), and forgiving typos
## ("wisper", "inititive") and half-typed words ("lev" while typing "level"). Pure functions, no state.

## Words that carry no meaning in a question.
const STOP := ["a", "an", "the", "i", "me", "my", "mine", "we", "our", "you", "your", "it", "its", "is", "are", "am",
	"be", "do", "does", "did", "how", "what", "where", "when", "why", "which", "who", "can", "could", "should",
	"would", "will", "to", "of", "on", "in", "at", "for", "with", "and", "or", "into", "onto", "from", "by",
	"this", "that", "there", "here", "get", "want", "need", "please", "help", "way", "some", "any", "so", "just",
	"im", "dont", "cant", "isnt", "doesnt", "wont", "about"]

## Slang and synonyms: a typed word also searches for these (each may be a phrase).
const SYNONYMS := {
	"pm": ["whisper", "private"], "dm": ["dm", "game master"], "gm": ["dm"], "msg": ["chat", "message"],
	"message": ["chat", "whisper"], "talk": ["chat"], "text": ["chat"], "say": ["chat"], "private": ["whisper"],
	"hp": ["hit points", "health"], "health": ["hit points", "hp"], "heal": ["healing", "hit points"],
	"hurt": ["damage"], "dmg": ["damage"], "ac": ["armor class"], "armour": ["armor"],
	"lvl": ["level"], "levelup": ["level up"], "ding": ["level up"], "exp": ["xp"], "experience": ["xp"],
	"inv": ["inventory"], "items": ["inventory", "item"], "gear": ["inventory", "equipment"], "loot": ["inventory", "item"],
	"bag": ["inventory"], "backpack": ["inventory"], "gold": ["coins", "currency"], "money": ["coins", "currency"],
	"char": ["character", "hero"], "character": ["hero", "sheet"], "hero": ["character"], "pc": ["hero", "character"],
	"stats": ["sheet", "abilities"], "sheet": ["character sheet"],
	"roll": ["dice"], "dice": ["roll"], "d20": ["roll", "dice"], "die": ["dice"],
	"spell": ["spells", "cast"], "cast": ["spell"], "magic": ["spell"],
	"fight": ["combat", "battle"], "combat": ["fight", "battle"], "battle": ["fight", "combat"], "encounter": ["fight", "monsters"],
	"init": ["initiative"], "order": ["initiative", "turn"], "turn": ["turns"], "whose": ["turn"],
	"monster": ["enemy", "monsters"], "enemy": ["monster", "enemies"], "mob": ["monster"], "npc": ["npcs"],
	"ai": ["enemy ai", "auto"], "auto": ["ai"],
	"undo": ["undo", "rewind", "time machine"], "rewind": ["undo", "time machine"], "oops": ["undo"], "mistake": ["undo", "rewind"],
	"revert": ["undo", "restore"], "restore": ["time machine"], "backup": ["backups", "time machine"],
	"teleport": ["move", "portal", "map"], "tp": ["teleport", "move"], "warp": ["teleport"],
	"move": ["moving", "token"], "walk": ["move"], "token": ["mini", "miniature"], "mini": ["token"],
	"door": ["doors", "portal"], "doors": ["door", "portal"], "stairs": ["portal", "upstairs", "downstairs"],
	"inside": ["interior"], "building": ["interior"], "interior": ["inside", "building"], "outside": ["overland", "world map"],
	"travel": ["overland", "world map"], "world": ["overland", "world map"], "map": ["maps"],
	"weather": ["sky", "rain"], "rain": ["weather"], "storm": ["weather"], "night": ["time of day", "light"], "day": ["time of day"],
	"dark": ["darkness", "light"], "light": ["lighting"], "sky": ["weather", "time of day"], "time": ["time of day", "calendar"],
	"music": ["sound"], "sound": ["audio", "volume"], "audio": ["sound"], "volume": ["sound"], "sfx": ["sound"],
	"lag": ["slow", "connection", "fps"], "laggy": ["lag"], "slow": ["fps", "performance", "lag"], "fps": ["performance", "frame rate"],
	"stutter": ["fps", "lag"], "crash": ["crashed", "report"], "freeze": ["crash", "frozen"],
	"join": ["join code", "connect"], "connect": ["join", "connection"], "code": ["join code", "invite"], "invite": ["join code"],
	"host": ["hosting"], "router": ["port", "upnp"], "port": ["router"], "firewall": ["router", "connection"],
	"disconnect": ["reconnect", "rejoin"], "dc": ["disconnect"], "rejoin": ["reconnect"],
	"settings": ["options"], "options": ["settings"], "graphics": ["quality"], "keys": ["controls", "shortcuts"],
	"keybind": ["controls"], "bind": ["controls"], "hotkey": ["shortcut", "controls"], "shortcut": ["controls", "keys"],
	"zoom": ["camera"], "camera": ["view"], "view": ["camera"], "rotate": ["turn", "camera"],
	"measure": ["ruler", "distance"], "distance": ["ruler"], "ping": ["point"], "draw": ["drawing"],
	"fog": ["vision", "hidden"], "vision": ["fog"], "see": ["vision"], "blind": ["vision"],
	"rest": ["short rest", "long rest"], "sleep": ["long rest"], "camp": ["rest"],
	"die_": ["dying"], "dead": ["dying", "death saves"], "dying": ["death saves"], "down": ["dying"],
	"quest": ["quests"], "handout": ["handouts"], "note": ["notes"], "journal": ["lore"],
	"xcard": ["x card", "safety"], "safety": ["x card"], "break": ["pause"], "pause": ["menu", "break"],
	"quit": ["leave", "exit"], "exit": ["leave", "quit"], "leave": ["quit"], "lobby": ["lobby"],
}

## The meaningful words in `text`, lowercase, without punctuation or filler, lightly stemmed ("doors" -> "door").
static func words(text: String) -> PackedStringArray:
	var out := PackedStringArray()
	var clean := ""
	for ch: String in text.to_lower():
		clean += ch if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9") else " "
	for w: String in clean.split(" ", false):
		if STOP.has(w):
			continue
		out.append(stem(w))
	return out


## A light English stem, so "doors", "rolling" and "healed" meet "door", "roll" and "heal".
static func stem(w: String) -> String:
	if w.length() > 5 and w.ends_with("ing"):
		return w.substr(0, w.length() - 3)
	if w.length() > 4 and w.ends_with("ies"):
		return w.substr(0, w.length() - 3) + "y"
	if w.length() > 4 and w.ends_with("ed") and not w.ends_with("eed"):
		return w.substr(0, w.length() - 2)
	if w.length() > 3 and w.ends_with("s") and not w.ends_with("ss") and not w.ends_with("us"):
		return w.substr(0, w.length() - 1)
	return w


## The typed word plus what it may also mean, as stemmed words (synonym phrases split into words).
static func expand(word: String) -> PackedStringArray:
	var out := PackedStringArray([word])
	for key: String in [word, word + "s", word + "_"]:
		if SYNONYMS.has(key):
			for phrase: Variant in SYNONYMS[key]:
				for w: String in words(String(phrase)):
					if not out.has(w):
						out.append(w)
	return out


## How well one typed word matches a set of words: 1 exact, 0.85 a prefix (typing in progress), 0.7 a near
## miss (one typo in a short word, two in a long one), 0 none.
static func match_score(word: String, hay: PackedStringArray) -> float:
	var best := 0.0
	for h: String in hay:
		var s := pair_score(word, h)
		if s >= 1.0:
			return 1.0
		best = maxf(best, s)
	return best


## How well one typed word matches one known word (see match_score).
static func pair_score(word: String, h: String) -> float:
	if word.is_empty():
		return 0.0
	if h == word:
		return 1.0
	if word.length() >= 2 and h.begins_with(word):
		return 0.85 if word.length() >= 3 else 0.5
	if word.length() >= 4 and absi(h.length() - word.length()) <= 2:
		var allowed := 1 if word.length() <= 6 else 2
		if distance(word, h, allowed) <= allowed:
			return 0.7
	return 0.0


## Edit distance (insert, delete, change, swap two neighbours), giving up early above `cap`.
static func distance(a: String, b: String, cap: int = 2) -> int:
	var n := a.length()
	var m := b.length()
	if absi(n - m) > cap:
		return cap + 1
	var prev2 := PackedInt32Array()
	var prev := PackedInt32Array()
	prev.resize(m + 1)
	for j in m + 1:
		prev[j] = j
	for i in range(1, n + 1):
		var cur := PackedInt32Array()
		cur.resize(m + 1)
		cur[0] = i
		var row_min := cur[0]
		for j in range(1, m + 1):
			var cost := 0 if a[i - 1] == b[j - 1] else 1
			var v := mini(mini(prev[j] + 1, cur[j - 1] + 1), prev[j - 1] + cost)
			if i > 1 and j > 1 and a[i - 1] == b[j - 2] and a[i - 2] == b[j - 1] and prev2.size() > 0:
				v = mini(v, prev2[j - 2] + 1)
			cur[j] = v
			row_min = mini(row_min, v)
		if row_min > cap:
			return cap + 1
		prev2 = prev
		prev = cur
	return prev[m]
