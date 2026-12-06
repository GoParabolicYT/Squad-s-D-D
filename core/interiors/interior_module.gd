class_name InteriorModule
extends RefCounted
## Interiors, Fallout style: the inside of a tavern, a cellar, each floor of a tower, a cave or a dungeon level
## is its own battle map, loaded on its own and apart from the overland world. Portals (doors, stairs,
## ladders, trapdoors, cave mouths, gates) join two places: an interior map and the overland, or two maps.
## Going through one moves the heroes' minis between maps in the same undoable step.
##
## It also answers "which place does each screen show?" (view_for), set by the DM:
## - "turn" (the default): everyone sees the place of the hero whose turn it is (the DM's spotlight or the
##   initiative turn). A split party never waits on a screen they can't use: the table follows the action.
## - "own": everyone sees their own hero's place (a free-roaming party).
## - "focus": the DM points every camera at one spot, in any place ("everyone, look at this").
## A place the DM marks private (a secret scene) is never followed by players who aren't in it. Players can
## opt out of following (their own setting), just like the DM's "Look here".
##
## State, under ROOT:
##   spaces:  {map id: {kind, name, place, private, art_tags, subtitle, tips: [{text, example}], ambience, music,
##            emitters: [{at, sound, radius (ft), label}]}}   which maps are interiors (or street and battle maps
##            round them); tips are the place's own loading-screen tips; ambience/music name audio_mix.json
##            ambience scenes and music states; emitters are point sounds (a river, a forge)
##   portals: {id: {id, name, kind, a: end, b: end, locked, hidden, one_way}}
##            end = {space: "overland" | map id, at: [x, y] (cells; world metres x, z on the overland), place}
##   where:   {hero id: {space, at, token?}}      token = the hero's mini, kept while they're out on the overland
##   camera:  {mode: "turn" | "own" | "focus", turn: hero id, focus: {space, at, zoom, by}, before: mode}
##   held:    {hero id: {...}}   what each hero is carrying (PropHandling)
##   helping: {hero id: "map/prop"}   heroes standing ready to help lift or drag a prop (PropHandling)
## A hero's real place is where their mini stands: a token on a map wins over "where", so the DM moving a
## token to another map with the table's own tools never leaves this module behind.
##
## Same shape as CounterModule: handlers read and validate, reducers are pure, every event can be undone.
## Wire it in core/modules.gd after TableModule (a trip moves tokens with table events):
##   InteriorModule.register(reg)   and   InteriorModule.initial(state)

const ROOT := "interiors"
const OVERLAND := "overland"
const ELSEWHERE := "elsewhere"

const SPACE_SET := &"interiors.space.set"          # DM: mark a map as an interior (or clear it)
const PORTAL_SET := &"interiors.portal.set"        # DM: add or replace a portal
const PORTAL_REMOVE := &"interiors.portal.remove"  # DM
const PORTAL_LOCK := &"interiors.portal.lock"      # DM: {id, locked}
const PORTAL_REVEAL := &"interiors.portal.reveal"  # DM: {id, hidden?=false}
const USE := &"interiors.portal.use"               # players (their own heroes) and the DM: {portal, heroes}
const PLACE := &"interiors.place"                  # DM: put heroes somewhere directly {heroes, space, at}
const TELEPORT := &"interiors.teleport"            # DM: send heroes (or "all") to a place, a spot or a door {heroes, space, at, portal}
const TURN := &"interiors.turn"                    # DM / host: whose turn the cameras follow {hero}
const MODE := &"interiors.camera.mode"             # DM: {mode: "turn" | "own"}
const FOCUS := &"interiors.focus"                  # DM: every camera to {space, at, zoom}
const RELEASE := &"interiors.focus.release"        # DM: back to following

const SPACE_CHANGED := &"interiors.space.changed"
const PORTAL_CHANGED := &"interiors.portal.changed"
const WHERE_CHANGED := &"interiors.where.changed"
const CAMERA_CHANGED := &"interiors.camera.changed"
const HELD_CHANGED := &"interiors.held.changed"        # PropHandling
const HELPING_CHANGED := &"interiors.helping.changed"  # PropHandling

const MODE_TURN := "turn"
const MODE_OWN := "own"
const MODE_FOCUS := "focus"
const SPACE_KINDS: Array[String] = ["interior", "tavern", "inn", "hall", "house", "cottage", "shop", "temple", "tower",
	"keep", "vault", "cellar", "cave", "lair", "dungeon", "sewer", "ship", "village", "outdoors", "other"]
const PORTAL_KINDS: Array[String] = ["door", "stairs", "ladder", "trapdoor", "cave_mouth", "gate", "secret", "path", "portal"]
## Places that count as "outside" for a door's wording ("Out to Millford" rather than "Enter").
const OUTSIDE_KINDS: Array[String] = ["village", "outdoors"]
const ALL := "all"
const MAX_ID := 64
const MAX_HEROES := 12
## How close (in squares, beyond the mini's own base) a hero must stand to use a portal on a map.
const REACH := 1.5


static func register(reg: ActionRegistry) -> void:
	reg.command(SPACE_SET, _handle_space_set)
	reg.command(PORTAL_SET, _handle_portal_set)
	reg.command(PORTAL_REMOVE, _handle_portal_remove)
	reg.command(PORTAL_LOCK, _handle_portal_lock)
	reg.command(PORTAL_REVEAL, _handle_portal_reveal)
	reg.command(USE, _handle_use)
	reg.command(PLACE, _handle_place)
	reg.command(TELEPORT, _handle_teleport)
	reg.command(TURN, _handle_turn)
	reg.command(MODE, _handle_mode)
	reg.command(FOCUS, _handle_focus)
	reg.command(RELEASE, _handle_release)
	reg.event(SPACE_CHANGED, _reduce_entry.bind("spaces", "map"), _invert_swap, _describe_space)
	reg.event(PORTAL_CHANGED, _reduce_entry.bind("portals", "id"), _invert_swap, _describe_portal)
	reg.event(WHERE_CHANGED, _reduce_entry.bind("where", "hero"), _invert_swap, _describe_where)
	reg.event(CAMERA_CHANGED, _reduce_camera, _invert_swap, _describe_camera)
	reg.event(HELD_CHANGED, _reduce_entry.bind("held", "hero"), _invert_swap, PropHandling.describe_held)
	reg.event(HELPING_CHANGED, _reduce_helping, _invert_swap, PropHandling.describe_helping)
	PropHandling.register(reg)


static func initial(state: Dictionary) -> void:
	state[ROOT] = fresh()


static func fresh() -> Dictionary:
	return {"spaces": {}, "portals": {}, "where": {}, "held": {}, "helping": {},
		"camera": {"mode": MODE_TURN, "turn": "", "focus": {}, "before": MODE_TURN}}


# ------------------------------------------------------------------------------------------------ readers

static func root(state: Dictionary) -> Dictionary:
	var r: Variant = state.get(ROOT, null)
	return r if r is Dictionary else fresh()


static func spaces(state: Dictionary) -> Dictionary:
	return root(state).get("spaces", {})


static func portals(state: Dictionary) -> Dictionary:
	return root(state).get("portals", {})


static func camera(state: Dictionary) -> Dictionary:
	return root(state).get("camera", {})


static func is_private(state: Dictionary, space: String) -> bool:
	return bool((spaces(state).get(space, {}) as Dictionary).get("private", false))


## A place's name for people: the interior's own name, else the map's, else "the open road".
static func space_name(state: Dictionary, space: String) -> String:
	if space == OVERLAND or space.is_empty():
		return "the open road"
	var named := String((spaces(state).get(space, {}) as Dictionary).get("name", ""))
	if not named.is_empty():
		return named
	var m := TableData.map_of(state, space)
	return String(m.get("name", "another place")) if not m.is_empty() else "another place"


## The mini standing for `hero` on `map` ({} when there is none).
static func hero_token(map: Dictionary, hero: String) -> Dictionary:
	if map.is_empty() or hero.is_empty():
		return {}
	var toks := TableData.items(map, "tokens")
	var ids := toks.keys()
	ids.sort()
	for id: Variant in ids:
		var t: Dictionary = toks[id]
		if TokenModule.hero_of(t) == hero:
			return t
	return {}


## Where `hero` is: {space, at, token?}. Their mini on a map wins; then what this module last recorded; else
## they are out on the overland with the party.
static func location(state: Dictionary, hero: String) -> Dictionary:
	var w: Dictionary = (root(state).get("where", {}) as Dictionary).get(hero, {})
	var space := String(w.get("space", ""))
	if not space.is_empty() and space != OVERLAND:
		var t := hero_token(TableData.map_of(state, space), hero)
		if not t.is_empty():
			return {"space": space, "at": TableData.arr(TableData.token_pos(t))}
	var maps := TableData.maps(state)
	var ids := maps.keys()
	ids.sort()
	for mid: Variant in ids:
		var t2 := hero_token(maps[mid], hero)
		if not t2.is_empty():
			return {"space": String(mid), "at": TableData.arr(TableData.token_pos(t2))}
	var out := {"space": OVERLAND, "at": w.get("at", [])}
	if w.get("token") is Dictionary:
		out["token"] = (w["token"] as Dictionary).duplicate(true)
	return out


## Which place a screen shows and why: {space, at, zoom, reason: "focus" | "turn" | "own", who, elsewhere}.
## `hero` is the viewer's own hero ("" for the DM or a spectator); `follow` is false when the viewer has
## opted out of following the turn and the DM's focus.
static func view_for(state: Dictionary, hero: String, is_dm: bool, follow: bool = true) -> Dictionary:
	var cam := camera(state)
	var mode := String(cam.get("mode", MODE_TURN))
	if mode == MODE_FOCUS and follow:
		var f: Dictionary = cam.get("focus", {})
		return {"space": String(f.get("space", OVERLAND)), "at": f.get("at", []), "zoom": float(f.get("zoom", 0.0)),
			"reason": "focus", "who": "", "elsewhere": ""}
	var own: Dictionary = location(state, hero) if not hero.is_empty() else {}
	var turn := String(cam.get("turn", ""))
	var elsewhere := ""
	if mode == MODE_TURN and follow and not turn.is_empty() and turn != hero:
		var t := location(state, turn)
		var sp := String(t.get("space", OVERLAND))
		if is_dm or not is_private(state, sp) or String(own.get("space", "")) == sp:
			return {"space": sp, "at": t.get("at", []), "zoom": 0.0, "reason": "turn", "who": turn, "elsewhere": ""}
		elsewhere = turn
	if own.is_empty():
		var active := String(TableData.root(state).get("active_map", ""))
		return {"space": active if not active.is_empty() else OVERLAND, "at": [], "zoom": 0.0, "reason": "own", "who": "", "elsewhere": elsewhere}
	return {"space": String(own.get("space", OVERLAND)), "at": own.get("at", []), "zoom": 0.0, "reason": "own", "who": hero, "elsewhere": elsewhere}


## The portals on one side of `space` (for drawing doors and stairs, and the "go through" button).
static func portals_in(state: Dictionary, space: String, is_dm: bool = true) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var ps := portals(state)
	var ids := ps.keys()
	ids.sort()
	for id: Variant in ids:
		var p: Dictionary = ps[id]
		if bool(p.get("hidden", false)) and not is_dm:
			continue
		for side: String in ["a", "b"]:
			if String((p.get(side, {}) as Dictionary).get("space", "")) == space:
				var entry := p.duplicate(true)
				entry["side"] = side
				out.append(entry)
	return out


## Is `space` outside (the overland, a street or village map, open country) rather than in a building?
static func is_outside(state: Dictionary, space: String) -> bool:
	if space == OVERLAND or space.is_empty():
		return true
	var sp: Dictionary = spaces(state).get(space, {})
	return sp.is_empty() or String(sp.get("kind", "")) in OUTSIDE_KINDS


## A portals_in() entry's other end: where going through it takes you.
static func leads_to(portal: Dictionary) -> Dictionary:
	var other := "b" if String(portal.get("side", "a")) == "a" else "a"
	return portal.get(other, {}) if portal.get(other) is Dictionary else {}


## The name of where a portal end is, for players: an interior's player-safe name, else the world map's name
## for the place ("Millford"), else the name of the outdoor map that stands for that place (its street, for a
## place the world map doesn't name), else "the open road".
static func end_name(state: Dictionary, end: Dictionary) -> String:
	var space := String(end.get("space", OVERLAND))
	if space != OVERLAND and not space.is_empty():
		return space_name(state, space)
	var place := String(end.get("place", ""))
	if place.is_empty():
		return space_name(state, OVERLAND)
	var named := String(OverlandPlaces.place(place).get("name", ""))
	if named.is_empty():
		var all := spaces(state)
		for id: String in all:
			var sp: Dictionary = all[id]
			if String(sp.get("place", "")) == place and String(sp.get("kind", "")) in OUTSIDE_KINDS:
				named = String(sp.get("name", ""))
				if not named.is_empty():
					break
	return named if not named.is_empty() else space_name(state, OVERLAND)


## What a door, stair or path says on hover and on its button, for a portals_in() entry on `here` (the map it's
## drawn on): "Enter The Great Hall", "Out to Millford", "Up the ladder to The Old Tower: Upper",
## "On to The Mill Road", plus " (locked)". Player-safe: it only uses names players may see.
static func portal_hint(state: Dictionary, portal: Dictionary) -> String:
	var here := String((portal.get(String(portal.get("side", "a")), {}) as Dictionary).get("space", ""))
	var dest := leads_to(portal)
	var dest_space := String(dest.get("space", OVERLAND))
	var locked := " (locked)" if bool(portal.get("locked", false)) else ""
	# both ends on this map (a gate in a palisade, a door inside a dungeon): say what it is, not where
	if dest_space == here and not here.is_empty():
		var what := {"stairs": "Take the stairs", "ladder": "Climb the ladder", "trapdoor": "Through the trapdoor",
			"path": "Along the path", "cave_mouth": "Through the cave mouth", "gate": "Through the gate",
			"secret": "Through the hidden door"}
		return String(what.get(String(portal.get("kind", "door")), "Through the door")) + locked
	var to_name := end_name(state, dest)
	# out on a village's own street, its road out to the world map at that same place leads away: it's the open
	# road, not "Millford" (a building's door onto its town still names the town)
	var here_place := String((spaces(state).get(here, {}) as Dictionary).get("place", ""))
	if dest_space == OVERLAND and is_outside(state, here) and not here_place.is_empty() and String(dest.get("place", "")) == here_place:
		to_name = space_name(state, OVERLAND)
	var going_out := not is_outside(state, here) and is_outside(state, dest_space)
	var going_in := is_outside(state, here) and not is_outside(state, dest_space)
	var text := ""
	match String(portal.get("kind", "door")):
		"stairs":
			text = "Take the stairs to %s" % to_name
		"ladder":
			text = "Climb the ladder to %s" % to_name
		"trapdoor":
			text = "Through the trapdoor to %s" % to_name
		"path":
			text = "On to %s" % to_name
		"cave_mouth":
			text = ("Into %s" if going_in else ("Out to %s" if going_out else "Through to %s")) % to_name
		"gate":
			text = ("Out through the gate to %s" if going_out else "Through the gate to %s") % to_name
		_:
			text = ("Enter %s" if going_in else ("Out to %s" if going_out else "Through to %s")) % to_name
	return text + locked


## The ways out of `space` a player can see: its portals that aren't hidden and lead somewhere else.
static func exits(state: Dictionary, space: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for p in portals_in(state, space, false):
		if bool(p.get("one_way", false)) and String(p.get("side", "a")) == "b":
			continue
		if String(leads_to(p).get("space", "")) != space:
			out.append(p)
	return out


## The interiors with no visible way out (a hidden or missing door): nobody should ever wonder how to leave,
## so the DM's checks and the pack's tests flag these.
static func spaces_without_exit(state: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var sp := spaces(state)
	var ids := sp.keys()
	ids.sort()
	for id: Variant in ids:
		if exits(state, String(id)).is_empty():
			out.append(String(id))
	return out


## Every hero with a mini on the table (on any map, or waiting on the overland), sorted: who "all" sends.
static func heroes_in_play(state: Dictionary) -> Array[String]:
	var seen: Dictionary = {}
	var maps := TableData.maps(state)
	for mid: Variant in maps:
		var toks := TableData.items(maps[mid], "tokens")
		for id: Variant in toks:
			var h := TokenModule.hero_of(toks[id])
			if not h.is_empty():
				seen[h] = true
	var where: Dictionary = root(state).get("where", {})
	for hero: Variant in where:
		var w: Dictionary = where[hero]
		if String(w.get("space", "")) == OVERLAND and w.get("token") is Dictionary:
			seen[String(hero)] = true
	var out: Array[String] = []
	for h: Variant in seen:
		out.append(String(h))
	out.sort()
	if out.size() > MAX_HEROES:
		out.resize(MAX_HEROES)
	return out


## Where the DM can send people, for a menu: [{space, name, kind, spots: [{label, at, portal}]}]: the world map
## first, then every map on the table by name. A map's spots are its doors, stairs and paths (hidden ones too:
## it's the DM's menu); sending someone "to" one puts them just inside it, on this map.
static func destinations(state: Dictionary) -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	var maps := TableData.maps(state)
	for mid: Variant in maps:
		var space := String(mid)
		var spots: Array[Dictionary] = []
		for p in portals_in(state, space, true):
			var end: Dictionary = p[String(p["side"])]
			spots.append({"label": "By %s (to %s)%s" % [String(p.get("name", "the door")), end_name(state, leads_to(p)),
				" (hidden)" if bool(p.get("hidden", false)) else ""], "at": end.get("at", []), "portal": String(p["id"])})
		rows.append({"space": space, "name": space_name(state, space), "kind": String((spaces(state).get(space, {}) as Dictionary).get("kind", "map")),
			"spots": spots})
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return String(a["name"]).naturalnocasecmp_to(String(b["name"])) < 0)
	var out: Array[Dictionary] = [{"space": OVERLAND, "name": "The world map", "kind": OVERLAND, "spots": []}]
	out.append_array(rows)
	return out


## A teleport command ready for TableLink.request (the DM's "Send heroes" action): `heroes` is a list of hero
## ids or "all"; `space` a map id (or "overland"), with a spot [x, y] in cells, or a portal id to arrive by
## that door (then `space` may be "": its end on a map is used). Value: {"type", "payload"}.
static func teleport_command(heroes: Variant, space: String, at: Array = [], portal: String = "") -> Dictionary:
	var payload := {"heroes": (heroes as Array).duplicate() if heroes is Array else String(heroes)}
	if not space.is_empty():
		payload["space"] = space
	if at.size() >= 2:
		payload["at"] = [float(at[0]), float(at[1])]
	if not portal.is_empty():
		payload["portal"] = portal
	return {"type": TELEPORT, "payload": payload}


## Where a teleport lands: {space, at, place}. With a portal, its end on `space` (or its end on a map when no
## space is given), at that end unless `at` says otherwise. A map with no spot given: the first door into it
## that players can see, else the map's middle (the minis then spread to free squares round it).
static func teleport_target(state: Dictionary, payload: Dictionary) -> Result:
	var space := TableModule.text(payload.get("space", payload.get("map", "")), MAX_ID)
	var at: Variant = payload.get("at")
	var place := TableModule.text(payload.get("place", ""), MAX_ID)
	var pid := TableModule.text(payload.get("portal", ""), MAX_ID)
	if not pid.is_empty():
		var p: Dictionary = portals(state).get(pid, {})
		if p.is_empty():
			return Result.fail(&"no_portal", "That door or stair isn't there any more.")
		var side := ""
		for s: String in ["a", "b"]:
			var sp := String((p.get(s, {}) as Dictionary).get("space", ""))
			if (not space.is_empty() and sp == space) or (space.is_empty() and sp != OVERLAND and not sp.is_empty()):
				side = s
				break
		if side.is_empty():
			return Result.fail(&"not_here", "That door doesn't open onto that place.")
		var end: Dictionary = p[side]
		space = String(end.get("space", OVERLAND))
		place = String(end.get("place", place))
		if not (at is Array and (at as Array).size() >= 2):
			at = end.get("at", [])
	if space.is_empty():
		return Result.fail(&"no_place", "Pick where to send them.")
	if space == OVERLAND:
		return _end(state, {"space": OVERLAND, "at": at if at is Array else [], "place": place})
	var m := TableData.map_of(state, space)
	if m.is_empty():
		return Result.fail(&"no_map", "That place isn't on the table. Load it first.")
	if at is Array and (at as Array).size() >= 2:
		if not TableModule.on_map(m, TableModule.point(at)):
			return Result.fail(&"off_map", "Pick a spot on that map.")
	else:
		var doors := exits(state, space)
		at = TableData.arr(TableModule.point((doors[0][String(doors[0]["side"])] as Dictionary).get("at"))) if not doors.is_empty() \
			else TableData.arr(TableGrid.bounds(m).get_center())
	return _end(state, {"space": space, "at": at, "place": place})


## What a player may receive (the spoiler firewall): hidden portals are left out, and heroes in a private
## place show as "elsewhere" to anyone who doesn't play them.
static func project(state: Dictionary, viewer: Dictionary) -> Dictionary:
	var r := root(state).duplicate(true)
	if String(viewer.get("role", "")) == "dm":
		return r
	var ps: Dictionary = r.get("portals", {})
	for id: Variant in ps.keys():
		if bool((ps[id] as Dictionary).get("hidden", false)):
			ps.erase(id)
	var vid := String(viewer.get("id", ""))
	var where: Dictionary = r.get("where", {})
	for hero: Variant in where.keys():
		var sp := String((where[hero] as Dictionary).get("space", ""))
		if is_private(state, sp) and not _plays(state, vid, String(hero)):
			where[hero] = {"space": ELSEWHERE}
	var cam: Dictionary = r.get("camera", {})
	if String(cam.get("mode", "")) != MODE_FOCUS:
		cam["focus"] = {}
	return r


## The firewall's per-player copy of an interiors event (core/net/visibility.gd), by the same rules as
## project(); null = send that player a fresh snapshot instead. Spaces, held props and helpers go as they
## are (project() sends those parts whole). A door that is hidden before or after never goes out; a hero
## moving into or out of a private place, seen by someone who doesn't play them, means a fresh snapshot; a
## hidden door is never named; the DM's focus point only travels while the cameras are focused.
static func project_event(e: Dictionary, viewer: Dictionary, state: Dictionary) -> Variant:
	if String(viewer.get("role", "")) == "dm":
		return e
	var p: Dictionary = (e.get("payload", {}) as Dictionary).duplicate(true) if e.get("payload") is Dictionary else {}
	match StringName(str(e.get("type", ""))):
		SPACE_CHANGED, HELD_CHANGED, HELPING_CHANGED:
			pass
		PORTAL_CHANGED:
			for side: String in ["before", "after"]:
				var d: Variant = p.get(side, {})
				if d is Dictionary and bool((d as Dictionary).get("hidden", false)):
					return null  # a hidden door, or one just hidden or revealed: the snapshot gets it right
		WHERE_CHANGED:
			if not _plays(state, String(viewer.get("id", "")), String(p.get("hero", ""))):
				for side: String in ["before", "after"]:
					var d: Variant = p.get(side, {})
					if d is Dictionary and is_private(state, String((d as Dictionary).get("space", ""))):
						return null  # a hero alone somewhere private: the snapshot hides it, as project() does
			var ps := portals(state)
			for id: Variant in ps:
				var portal: Dictionary = ps[id]
				if bool(portal.get("hidden", false)) and String(portal.get("name", "the door")) == String(p.get("via", "")):
					p.erase("via")  # never name a hidden door
		CAMERA_CHANGED:
			for side: String in ["before", "after"]:
				var cam: Variant = p.get(side, {})
				if cam is Dictionary and not (cam as Dictionary).is_empty() and String((cam as Dictionary).get("mode", "")) != MODE_FOCUS:
					(cam as Dictionary)["focus"] = {}
		_:
			return null
	var out := e.duplicate()
	out["payload"] = p
	return out


# ------------------------------------------------------------------------------------------------ commands

static func _handle_space_set(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM decides which maps are interiors.")
	var mid := String(cmd.payload.get("map", ""))
	if TableData.map_of(state, mid).is_empty():
		return Result.fail(&"no_map", "That map isn't on the table any more.")
	var before: Dictionary = spaces(state).get(mid, {})
	var after: Dictionary = {}
	if not bool(cmd.payload.get("clear", false)):
		after = before.duplicate(true)
		for k: String in ["name", "place", "subtitle"]:
			if cmd.payload.has(k):
				after[k] = TableModule.text(cmd.payload[k], 120 if k == "subtitle" else 64)
		var kind := TableModule.text(cmd.payload.get("kind", after.get("kind", "interior")), 24, "interior")
		after["kind"] = kind if kind in SPACE_KINDS else "interior"
		after["private"] = bool(cmd.payload.get("private", after.get("private", false)))
		if cmd.payload.get("art_tags") is Array:
			var tags: Array[String] = []
			for t: Variant in (cmd.payload["art_tags"] as Array).slice(0, 8):
				var tag := TableModule.text(t, 24)
				if not tag.is_empty():
					tags.append(tag)
			after["art_tags"] = tags
		if cmd.payload.get("tips") is Array:
			var tips: Array[Dictionary] = []
			for t: Variant in (cmd.payload["tips"] as Array).slice(0, 6):
				if t is Dictionary:
					var text := TableModule.text((t as Dictionary).get("text", ""), 240)
					if not text.is_empty():
						tips.append({"text": text, "example": TableModule.text((t as Dictionary).get("example", ""), 160)})
			after["tips"] = tips
		for k: String in ["ambience", "music"]:
			if cmd.payload.has(k):
				after[k] = TableModule.text(cmd.payload[k], 24)
		if cmd.payload.get("emitters") is Array:
			var ems: Array[Dictionary] = []
			for e: Variant in (cmd.payload["emitters"] as Array).slice(0, 16):
				if not (e is Dictionary):
					continue
				var at := TableModule.point((e as Dictionary).get("at"))
				var sound := TableModule.text((e as Dictionary).get("sound", ""), 48)
				if is_finite(at.x) and is_finite(at.y) and not sound.is_empty():
					ems.append({"at": [at.x, at.y], "sound": sound, "radius": TableModule.number((e as Dictionary).get("radius"), 30.0, 5.0, 300.0),
						"label": TableModule.text((e as Dictionary).get("label", ""), 64)})
			after["emitters"] = ems
	if JsonUtil.stringify(before) == JsonUtil.stringify(after):
		return Result.fail(&"no_change", "Nothing about that place would change.")
	return Result.success([{"type": SPACE_CHANGED, "payload": {"map": mid, "before": before, "after": after}}])


static func _handle_portal_set(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM adds doors and stairs between places.")
	var raw: Dictionary = cmd.payload.get("portal", {}) if cmd.payload.get("portal") is Dictionary else {}
	var a := _end(state, raw.get("a"))
	if not a.ok:
		return a
	var b := _end(state, raw.get("b"))
	if not b.ok:
		return b
	var ea: Dictionary = a.value
	var eb: Dictionary = b.value
	if String(ea["space"]) == String(eb["space"]) and JsonUtil.stringify(ea.get("at")) == JsonUtil.stringify(eb.get("at")):
		return Result.fail(&"same_place", "Both ends of that portal are the same spot.")
	var all := portals(state)
	var id := TableModule.new_id("portal_", cmd, 0, raw.get("id"), {})
	var kind := TableModule.text(raw.get("kind"), 24, "door")
	var p := {"id": id, "name": TableModule.text(raw.get("name"), 64, "the door"), "kind": kind if kind in PORTAL_KINDS else "door",
		"a": ea, "b": eb, "locked": bool(raw.get("locked", false)), "hidden": bool(raw.get("hidden", false)),
		"one_way": bool(raw.get("one_way", false))}
	var before: Dictionary = all.get(id, {})
	if JsonUtil.stringify(before) == JsonUtil.stringify(p):
		return Result.fail(&"no_change", "That portal is already set up that way.")
	return Result.success([{"type": PORTAL_CHANGED, "payload": {"id": id, "before": before, "after": p}}])


static func _handle_portal_remove(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var found := _portal_for_dm(state, cmd, ctx)
	if not found.ok:
		return found
	var p: Dictionary = found.value
	return Result.success([{"type": PORTAL_CHANGED, "payload": {"id": String(p["id"]), "before": p, "after": {}}}])


static func _handle_portal_lock(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	return _portal_flag(state, cmd, ctx, "locked", bool(cmd.payload.get("locked", true)))


static func _handle_portal_reveal(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	return _portal_flag(state, cmd, ctx, "hidden", bool(cmd.payload.get("hidden", false)))


static func _portal_flag(state: Dictionary, cmd: Command, ctx: CommandContext, flag: String, on: bool) -> Result:
	var found := _portal_for_dm(state, cmd, ctx)
	if not found.ok:
		return found
	var p: Dictionary = found.value
	if bool(p.get(flag, false)) == on:
		return Result.fail(&"no_change", "It's already like that.")
	var after := p.duplicate(true)
	after[flag] = on
	return Result.success([{"type": PORTAL_CHANGED, "payload": {"id": String(p["id"]), "before": p, "after": after}}])


static func _portal_for_dm(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM changes doors and stairs between places.")
	var p: Dictionary = portals(state).get(String(cmd.payload.get("id", "")), {})
	if p.is_empty():
		return Result.fail(&"no_portal", "That door or stair isn't there any more.")
	return Result.success(p)


## Heroes go through a portal: payload {portal, heroes: [hero ids]} (or "hero": id).
static func _handle_use(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if ctx.role == CommandContext.SPECTATOR:
		return Result.fail(&"spectator", "Spectators can watch the table but not change it.")
	var p: Dictionary = portals(state).get(String(cmd.payload.get("portal", "")), {})
	if p.is_empty() or (bool(p.get("hidden", false)) and not ctx.is_dm()):
		return Result.fail(&"no_portal", "There's no way through there that you know of.")
	var heroes := _hero_list(cmd.payload.get("heroes", cmd.payload.get("hero")))
	if heroes.is_empty():
		return Result.fail(&"no_heroes", "Pick who goes through.")
	var label := String(p.get("name", "the door"))
	var from_side := ""
	for hero in heroes:
		if not may_act_for(state, ctx, hero):
			return Result.fail(&"not_yours", "You can only move the heroes you play.")
		var loc := location(state, hero)
		var side := _side_of(p, loc)
		if side.is_empty():
			return Result.fail(&"not_here", "%s isn't at %s." % [hero_name(state, hero), label])
		if from_side.is_empty():
			from_side = side
		elif side != from_side:
			return Result.fail(&"split", "Everyone going through has to start on the same side.")
		if not ctx.is_dm() and String(loc.get("space", "")) != OVERLAND:
			var end: Dictionary = p[side]
			var tok := hero_token(TableData.map_of(state, String(loc["space"])), hero)
			var reach := REACH + float(TableData.footprint(String(tok.get("size", "medium"))) - 1) * 0.5
			var d := TableData.token_pos(tok) - TableModule.point(end.get("at"))
			if maxf(absf(d.x), absf(d.y)) > reach:
				return Result.fail(&"too_far", "Walk up to %s first." % label)
	if bool(p.get("one_way", false)) and from_side == "b":
		return Result.fail(&"one_way", "That way only goes one way.")
	if bool(p.get("locked", false)) and not ctx.is_dm():
		return Result.fail(&"locked", "%s is locked. Declare how you'll get through (a key, picking the lock, forcing it), or ask the DM." % label.capitalize())
	var src: Dictionary = p[from_side]
	if not ctx.is_dm() and String(src.get("space", "")) == OVERLAND and not String(src.get("place", "")).is_empty():
		var at_place := _party_place(state)
		if not at_place.is_empty() and at_place != String(src["place"]):
			return Result.fail(&"not_here", "The party isn't there on the world map. Travel there first.")
	var dest: Dictionary = p["b" if from_side == "a" else "a"]
	return _travel(state, cmd, heroes, dest, label)


static func _handle_place(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM can move heroes straight to another place.")
	var heroes := _hero_list(cmd.payload.get("heroes", cmd.payload.get("hero")))
	if heroes.is_empty():
		return Result.fail(&"no_heroes", "Pick who to move.")
	var dest := _end(state, {"space": cmd.payload.get("space", OVERLAND), "at": cmd.payload.get("at", []), "place": cmd.payload.get("place", "")})
	if not dest.ok:
		return dest
	return _travel(state, cmd, heroes, dest.value, "")


## The DM sends heroes somewhere at once: payload {heroes: [hero ids] | "all", space: map id | "overland",
## at?: [x, y], portal?: portal id, place?: world-map place id} (see teleport_target). Their minis land on free
## squares round the spot, never inside a wall; every screen follows by the usual rules (whose turn it is, or
## each player's own hero), so players get the travelling screen; one undo puts everyone back.
static func _handle_teleport(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM can send heroes somewhere directly.")
	var raw: Variant = cmd.payload.get("heroes", cmd.payload.get("hero"))
	var everyone := (raw is String or raw is StringName) and String(raw) == ALL
	var heroes := heroes_in_play(state) if everyone else _hero_list(raw)
	if heroes.is_empty():
		return Result.fail(&"no_heroes", "There's nobody to send yet: put the party's minis on the table first." if everyone else "Pick who to send.")
	var target := teleport_target(state, cmd.payload)
	if not target.ok:
		return target
	return _travel(state, cmd, heroes, target.value, "", "teleport")


static func _handle_turn(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "The DM (or the turn order) decides whose turn the table follows.")
	var hero := TableModule.text(cmd.payload.get("hero", ""), MAX_ID)
	var cam := camera(state)
	if String(cam.get("turn", "")) == hero:
		return Result.fail(&"no_change", "The table is already following that turn.")
	var after := cam.duplicate(true)
	after["turn"] = hero
	return _camera_spec(state, cam, after)


static func _handle_mode(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM changes how the cameras follow the party.")
	var mode := String(cmd.payload.get("mode", ""))
	if mode != MODE_TURN and mode != MODE_OWN:
		return Result.fail(&"bad_mode", "Pick \"turn\" (follow whose turn it is) or \"own\" (everyone sees their own hero).")
	var cam := camera(state)
	if String(cam.get("mode", "")) == mode:
		return Result.fail(&"no_change", "The cameras already work that way.")
	var after := cam.duplicate(true)
	after["mode"] = mode
	after["before"] = mode
	after["focus"] = {}
	return _camera_spec(state, cam, after)


## The DM points every camera at one spot: payload {space, at, zoom}. On a map this also glides the cameras
## there with the table's own "Look here".
static func _handle_focus(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM can point everyone's camera.")
	var e := _end(state, {"space": cmd.payload.get("space", OVERLAND), "at": cmd.payload.get("at", []), "place": ""})
	if not e.ok:
		return e
	var end: Dictionary = e.value
	var cam := camera(state)
	var after := cam.duplicate(true)
	var zoom := TableModule.number(cmd.payload.get("zoom"), 0.0, 0.0, 200.0)
	after["focus"] = {"space": String(end["space"]), "at": end.get("at", []), "zoom": zoom, "by": ctx.actor, "at_ms": ctx.now_ms}
	if String(cam.get("mode", MODE_TURN)) != MODE_FOCUS:
		after["before"] = String(cam.get("mode", MODE_TURN))
	after["mode"] = MODE_FOCUS
	var specs: Array = [{"type": CAMERA_CHANGED, "payload": {"before": cam, "after": after}}]
	specs.append_array(follow_specs(state, after, {}))
	var at: Array = end.get("at", [])
	if String(end["space"]) != OVERLAND and at.size() >= 2:
		specs.append({"type": TableModule.LOOK_REQUESTED, "payload": {"map": String(end["space"]), "x": float(at[0]), "y": float(at[1]),
			"zoom": zoom, "by": ctx.actor, "at_ms": ctx.now_ms}})
	return Result.success(specs)


static func _handle_release(state: Dictionary, _cmd: Command, ctx: CommandContext) -> Result:
	if not ctx.is_dm():
		return Result.fail(&"dm_only", "Only the DM can let the cameras go.")
	var cam := camera(state)
	if String(cam.get("mode", "")) != MODE_FOCUS:
		return Result.fail(&"no_change", "The cameras aren't held on anything.")
	var after := cam.duplicate(true)
	var back := String(cam.get("before", MODE_TURN))
	after["mode"] = back if back == MODE_OWN else MODE_TURN
	after["focus"] = {}
	return _camera_spec(state, cam, after)


static func _camera_spec(state: Dictionary, before: Dictionary, after: Dictionary) -> Result:
	var specs: Array = [{"type": CAMERA_CHANGED, "payload": {"before": before, "after": after}}]
	specs.append_array(follow_specs(state, after, {}))
	return Result.success(specs)


## The table events that make every screen show what view_for says once a change lands, using the table's own
## active map and split-party views (so the table screen follows without knowing about interiors):
## - "turn" (with a turn set) and the DM's focus: the active map becomes that place and players' own views
##   are cleared, so everyone (the DM too) is taken there; a player kept out of a private place keeps a
##   view of their own hero's map;
## - "own", or "turn" before anyone's turn: each player's view is their own hero's map.
## `moves` is {hero: space} for heroes this same command moves.
static func follow_specs(state: Dictionary, cam: Dictionary, moves: Dictionary) -> Array:
	var specs: Array = []
	var t := TableData.root(state)
	var active := String(t.get("active_map", ""))
	var views: Dictionary = t.get("views", {})
	var mode := String(cam.get("mode", MODE_TURN))
	var lead := ""
	if mode == MODE_FOCUS:
		lead = String((cam.get("focus", {}) as Dictionary).get("space", ""))
	elif mode == MODE_TURN and not String(cam.get("turn", "")).is_empty():
		lead = _space_after(state, String(cam["turn"]), moves)
	var lead_map := lead if lead != OVERLAND and not TableData.map_of(state, lead).is_empty() else ""
	var new_active := active
	if not lead_map.is_empty() and lead_map != active:
		specs.append({"type": TableModule.ACTIVE_CHANGED, "payload": {"before": active, "after": lead_map}})
		new_active = lead_map
	var private_lead := mode != MODE_FOCUS and not lead_map.is_empty() and is_private(state, lead_map)
	var players := _players(state)
	var actors := players.keys()
	actors.sort()
	for actor: Variant in actors:
		var own := _space_after(state, String(players[actor]), moves)
		var own_map := own if own != OVERLAND and not TableData.map_of(state, own).is_empty() else ""
		var want := ""
		if lead_map.is_empty():
			want = own_map
		elif private_lead and own_map != lead_map:
			want = own_map if not own_map.is_empty() else (active if active != lead_map else "")
		if want == new_active:
			want = ""
		var before := String(views.get(actor, ""))
		if before != want:
			specs.append({"type": TableModule.VIEW_CHANGED, "payload": {"actor": String(actor), "before": before, "after": want}})
	return specs


static func _space_after(state: Dictionary, hero: String, moves: Dictionary) -> String:
	if moves.has(hero):
		return String(moves[hero])
	return String(location(state, hero).get("space", OVERLAND))


## {player actor: hero} for every hero mini with an owner, on a map or waiting on the overland (one hero
## per player: the first by id).
static func _players(state: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	var found: Array[Dictionary] = []
	var maps := TableData.maps(state)
	for mid: Variant in maps:
		var toks := TableData.items(maps[mid], "tokens")
		for id: Variant in toks:
			found.append(toks[id])
	var where: Dictionary = root(state).get("where", {})
	for hero: Variant in where:
		var w: Dictionary = where[hero]
		if String(w.get("space", "")) == OVERLAND and w.get("token") is Dictionary:
			found.append(w["token"])
	found.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return TokenModule.hero_of(a) < TokenModule.hero_of(b))
	for tok: Dictionary in found:
		var hero := TokenModule.hero_of(tok)
		var owner := String(tok.get("owner", ""))
		if not hero.is_empty() and not owner.is_empty() and not out.has(owner):
			out[owner] = hero
	return out


# ------------------------------------------------------------------------------------------------ travel

## The events that take `heroes` to `dest`: their minis leave the map they're on and appear around the
## arrival point (spread out, never behind a wall), the fog opens up around them, and "where" records it.
## `how` is "" for a portal or the DM's PLACE, "teleport" for the DM's send (it only changes the history line).
static func _travel(state: Dictionary, cmd: Command, heroes: Array[String], dest: Dictionary, label: String, how: String = "") -> Result:
	var dest_space := String(dest.get("space", OVERLAND))
	var dest_map: Dictionary = {}
	if dest_space != OVERLAND:
		dest_map = TableData.map_of(state, dest_space)
		if dest_map.is_empty():
			return Result.fail(&"no_map", "The place on the other side isn't on the table any more.")
	var copy := dest_map.duplicate(true)
	var taken: Array[Vector2] = []
	var specs: Array = []
	var stored: Dictionary = root(state).get("where", {})
	for i in heroes.size():
		var hero := heroes[i]
		var loc := location(state, hero)
		var src_space := String(loc.get("space", OVERLAND))
		if src_space == dest_space:
			# same map (a gate drawn on one map, or the DM moving someone across a room): the mini just moves
			var here := hero_token(copy, hero)
			if dest_space == OVERLAND or here.is_empty() or (dest.get("at", []) as Array).size() < 2:
				continue
			var spot0 := NavGrid.free_spot(copy, here, TableModule.point(dest.get("at")), taken)
			taken.append(spot0)
			var patch := {"x": spot0.x, "y": spot0.y}
			var who0 := hero_owner(state, hero, here)
			if String(here.get("owner", "")).is_empty() and not who0.is_empty():
				patch["owner"] = who0  # an ownerless mini would leave its player's fog black
			var moved := TableModule.changed(dest_space, "tokens", here, patch)
			if moved.is_empty():
				continue
			((copy["tokens"] as Dictionary)[String(here["id"])] as Dictionary).merge(patch, true)
			specs.append(moved)
			specs.append({"type": WHERE_CHANGED, "payload": {"hero": hero, "name": hero_name(state, hero), "before": stored.get(hero, {}),
				"after": {"space": dest_space, "at": TableData.arr(spot0)}, "via": label, "how": how, "to_name": space_name(state, dest_space)}})
			continue
		var tok: Dictionary = {}
		if src_space != OVERLAND:
			tok = hero_token(TableData.map_of(state, src_space), hero)
			if not tok.is_empty():
				specs.append(TableModule.removed(src_space, "tokens", tok))
		elif loc.get("token") is Dictionary:
			tok = (loc["token"] as Dictionary).duplicate(true)
		# the mini goes on belonging to the hero's player (a fresh one, or one the DM laid down without an
		# owner, gets them), so their fog sees through it on the other side
		var who := hero_owner(state, hero, tok)
		if not tok.is_empty() and String(tok.get("owner", "")).is_empty() and not who.is_empty():
			tok = tok.duplicate(true)
			tok["owner"] = who
		var after := {"space": dest_space, "at": dest.get("at", [])}
		if dest_space == OVERLAND:
			if not tok.is_empty():
				after["token"] = tok
		else:
			var arrive := TableModule.point(dest.get("at"))
			if not TableModule.on_map(copy, arrive):
				arrive = TableGrid.bounds(copy).get_center()
			var toks: Dictionary = copy.get_or_add("tokens", {})
			var newtok: Dictionary = tok.duplicate(true) if not tok.is_empty() else _fresh_token(state, hero, copy, arrive)
			if String(newtok.get("owner", "")).is_empty() and not who.is_empty():
				newtok["owner"] = who
			if toks.has(String(newtok.get("id", ""))):
				newtok["id"] = TableModule.new_id("tokens", cmd, i + 1, null, toks)
			var spot := NavGrid.free_spot(copy, newtok, arrive, taken)
			taken.append(spot)
			newtok["x"] = spot.x
			newtok["y"] = spot.y
			toks[String(newtok["id"])] = newtok
			specs.append(TableModule.added(dest_space, "tokens", newtok))
			after["at"] = TableData.arr(spot)
		specs.append({"type": WHERE_CHANGED, "payload": {"hero": hero, "name": hero_name(state, hero), "before": stored.get(hero, {}),
			"after": after, "via": label, "how": how, "to_name": space_name(state, dest_space)}})
	if specs.is_empty():
		return Result.fail(&"no_change", "They're already there.")
	if not copy.is_empty():
		specs.append_array(TableModule.explored_growth(state, copy))
	var moves: Dictionary = {}
	for hero2 in heroes:
		moves[hero2] = dest_space
	specs.append_array(follow_specs(state, camera(state), moves))
	return Result.success(specs)


static func _fresh_token(state: Dictionary, hero: String, map: Dictionary, at: Vector2) -> Dictionary:
	var id := "hero_" + hero.to_lower().replace(" ", "_")
	return TokenModule.sanitize({"name": hero_name(state, hero), "hero": hero, "model": hero, "at": [at.x, at.y]}, id, map)


## Who a hero's mini belongs to, so that player's fog sees through it: the mini's own owner, else the player
## who claimed the hero's character (its meta.owner, the character on that seat or with the hero's id), else
## the owner of another mini of that hero; "" (the DM's) while nobody has claimed the hero.
static func hero_owner(state: Dictionary, hero: String, tok: Dictionary = {}) -> String:
	var own := String(tok.get("owner", ""))
	if not own.is_empty() or hero.is_empty():
		return own
	var chars: Dictionary = (state.get("heroes", {}) as Dictionary).get("characters", {}) if state.get("heroes") is Dictionary else {}
	var ids := chars.keys()
	ids.sort()
	for id: Variant in ids:
		var c: Dictionary = chars[id] if chars[id] is Dictionary else {}
		var meta: Dictionary = c.get("meta", {}) if c.get("meta") is Dictionary else {}
		if (String(id) == hero or String(meta.get("seat", "")) == hero) and not String(meta.get("owner", "")).is_empty():
			return String(meta["owner"])
	var players := _players(state)
	for actor: Variant in players:
		if String(players[actor]) == hero:
			return String(actor)
	return ""


## The character sheet linked to a hero seat (its meta.seat, or a character whose id is the hero id); {}
## when there's none.
static func hero_sheet(state: Dictionary, hero: String) -> Dictionary:
	var chars: Dictionary = (state.get("heroes", {}) as Dictionary).get("characters", {}) if state.get("heroes") is Dictionary else {}
	if chars.has(hero) and (chars[hero] as Dictionary).get("sheet") is Dictionary:
		return (chars[hero] as Dictionary)["sheet"]
	var ids := chars.keys()
	ids.sort()
	for id: Variant in ids:
		var c: Dictionary = chars[id]
		var meta: Dictionary = c.get("meta", {}) if c.get("meta") is Dictionary else {}
		if String(meta.get("seat", "")) == hero and c.get("sheet") is Dictionary:
			return c["sheet"]
	return {}


## A hero's name for messages: their character's name when one is linked to that seat, else the seat id.
static func hero_name(state: Dictionary, hero: String) -> String:
	var nm := String(hero_sheet(state, hero).get("name", ""))
	return nm if not nm.is_empty() else hero.capitalize()


## May `ctx` act for `hero`? The DM always; a player for the heroes they play (the lobby's seats when it
## knows them, else the mini's owner, else the player whose id is the hero id).
static func may_act_for(state: Dictionary, ctx: CommandContext, hero: String) -> bool:
	if ctx.is_dm():
		return true
	if ctx.role == CommandContext.SPECTATOR:
		return false
	return _plays(state, ctx.actor, hero)


static func _plays(state: Dictionary, actor: String, hero: String) -> bool:
	var loc := location(state, hero)
	var tok: Dictionary = {}
	if String(loc.get("space", OVERLAND)) != OVERLAND:
		tok = hero_token(TableData.map_of(state, String(loc["space"])), hero)
	elif loc.get("token") is Dictionary:
		tok = loc["token"]
	if not tok.is_empty():
		return TablePermissions.controls_token(tok, actor)
	if TablePermissions.control.is_valid():
		var says: Variant = TablePermissions.control.call(actor, hero)
		if says is bool:
			return bool(says)
	return hero == actor


static func _side_of(p: Dictionary, loc: Dictionary) -> String:
	var space := String(loc.get("space", OVERLAND))
	var sa := String((p.get("a", {}) as Dictionary).get("space", ""))
	var sb := String((p.get("b", {}) as Dictionary).get("space", ""))
	if sa == space and sb != space:
		return "a"
	if sb == space and sa != space:
		return "b"
	if sa == space and sb == space:
		# both ends on one map (a trapdoor to a lower level drawn on the same map): the nearer end
		var here := TableModule.point(loc.get("at"))
		var da := here.distance_to(TableModule.point((p["a"] as Dictionary).get("at")))
		var db := here.distance_to(TableModule.point((p["b"] as Dictionary).get("at")))
		return "a" if da <= db else "b"
	return ""


## The overland party's current place id ("" when the overland isn't set up).
static func _party_place(state: Dictionary) -> String:
	var ov: Variant = state.get("overland", null)
	if not (ov is Dictionary):
		return ""
	var parties: Dictionary = (ov as Dictionary).get("parties", {})
	var party: Dictionary = parties.get("party", {})
	return String(party.get("place", ""))


static func _hero_list(v: Variant) -> Array[String]:
	var out: Array[String] = []
	var raw: Array = v if v is Array else ([v] if v is String or v is StringName else [])
	for h: Variant in raw:
		var id := TableModule.text(h, MAX_ID)
		if not id.is_empty() and not id in out and out.size() < MAX_HEROES:
			out.append(id)
	return out


## A checked portal end: {space, at, place}.
static func _end(state: Dictionary, v: Variant) -> Result:
	if not (v is Dictionary):
		return Result.fail(&"bad_end", "Say where each side of the portal is.")
	var raw: Dictionary = v
	var space := TableModule.text(raw.get("space", OVERLAND), MAX_ID, OVERLAND)
	var place := TableModule.text(raw.get("place", ""), MAX_ID)
	if space == OVERLAND:
		var at: Array = []
		var p := TableModule.point(raw.get("at"))
		if is_finite(p.x) and is_finite(p.y):
			at = [p.x, p.y]
		return Result.success({"space": OVERLAND, "at": at, "place": place})
	var m := TableData.map_of(state, space)
	if m.is_empty():
		return Result.fail(&"no_map", "That map isn't on the table any more.")
	var q := TableModule.point(raw.get("at"))
	if not TableModule.on_map(m, q):
		return Result.fail(&"off_map", "Put that end of the portal on the map.")
	return Result.success({"space": space, "at": [q.x, q.y], "place": place})


# ------------------------------------------------------------------------------------------------ events

static func _root_mut(state: Dictionary) -> Dictionary:
	if not (state.get(ROOT) is Dictionary):
		state[ROOT] = fresh()
	return state[ROOT]


static func _reduce_entry(state: Dictionary, e: GameEvent, coll: String, key_field: String) -> PackedStringArray:
	var d: Dictionary = _root_mut(state).get_or_add(coll, {})
	var key := String(e.payload.get(key_field, ""))
	var after: Variant = e.payload.get("after", {})
	if after is Dictionary and not (after as Dictionary).is_empty():
		d[key] = (after as Dictionary).duplicate(true)
	else:
		d.erase(key)
	return PackedStringArray([ROOT + "/" + coll])


static func _reduce_helping(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var d: Dictionary = _root_mut(state).get_or_add("helping", {})
	var key := String(e.payload.get("hero", ""))
	var after := String(e.payload.get("after", ""))
	if after.is_empty():
		d.erase(key)
	else:
		d[key] = after
	return PackedStringArray([ROOT + "/helping"])


static func _reduce_camera(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var after: Variant = e.payload.get("after", {})
	_root_mut(state)["camera"] = (after as Dictionary).duplicate(true) if after is Dictionary else fresh()["camera"]
	return PackedStringArray([ROOT + "/camera"])


static func _invert_swap(e: GameEvent) -> Array:
	var p := e.payload.duplicate(true)
	p["before"] = e.payload.get("after", {})
	p["after"] = e.payload.get("before", {})
	return [{"type": e.type, "payload": p}]


static func _describe_space(e: GameEvent) -> String:
	if (e.payload.get("after", {}) as Dictionary).is_empty():
		return "Made a map an ordinary map again"
	return "Set up %s as an interior" % String((e.payload.get("after", {}) as Dictionary).get("name", "a map"))


static func _describe_portal(e: GameEvent) -> String:
	var after: Dictionary = e.payload.get("after", {})
	var before: Dictionary = e.payload.get("before", {})
	if after.is_empty():
		return "Removed %s" % String(before.get("name", "a portal"))
	if before.is_empty():
		return "Added %s" % String(after.get("name", "a portal"))
	if bool(after.get("locked", false)) != bool(before.get("locked", false)):
		return ("Locked %s" if bool(after.get("locked", false)) else "Unlocked %s") % String(after.get("name", "a portal"))
	if bool(after.get("hidden", false)) != bool(before.get("hidden", false)):
		return ("Hid %s" if bool(after.get("hidden", false)) else "Revealed %s") % String(after.get("name", "a portal"))
	return "Changed %s" % String(after.get("name", "a portal"))


static func _describe_where(e: GameEvent) -> String:
	var who := String(e.payload.get("name", e.payload.get("hero", "someone")))
	var via := String(e.payload.get("via", ""))
	var to := String(e.payload.get("to_name", "another place"))
	if String(e.payload.get("how", "")) == "teleport":
		return "Sent %s to %s" % [who, to]
	if via.is_empty():
		return "Moved %s to %s" % [who, to]
	return "%s went through %s to %s" % [who, via, to]


static func _describe_camera(e: GameEvent) -> String:
	var after: Dictionary = e.payload.get("after", {})
	var before: Dictionary = e.payload.get("before", {})
	match String(after.get("mode", "")):
		MODE_FOCUS:
			return "Pointed everyone's camera at one spot"
		MODE_OWN:
			if String(before.get("mode", "")) == MODE_FOCUS:
				return "Let the cameras go"
			return "Let everyone see their own hero"
	if String(before.get("mode", "")) == MODE_FOCUS:
		return "Let the cameras go"
	if String(before.get("mode", "")) != MODE_TURN:
		return "Cameras follow whose turn it is"
	var turn := String(after.get("turn", ""))
	return "Cameras follow %s's turn" % turn.capitalize() if not turn.is_empty() else "Cameras stop following a turn"
