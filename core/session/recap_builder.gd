class_name RecapBuilder
extends RefCounted
## Drafts the "Previously on..." intro and the end-of-session recap from the event history (Phase 9.13).
## The DM edits the draft before anyone sees it.
##
## Drafts are spoiler-safe by construction: they only mention what the whole table could see when the draft
## is made (lore revealed to everyone or a whole party, shared quests, public handouts, visible tracks, the
## passing of time). Secret quests, personal reveals, hidden objectives and DM-only tracks never appear.
## Undone actions are left out.
##
## Other phases add lines for their own events through `extra`: {event_type: func(e: GameEvent, state:
## Dictionary) -> String} ("" skips the event).


## The events of session `record` (start_seq < seq <= end_seq, or to the end of history while it runs),
## without undone actions or the undo and redo events themselves.
static func session_events(history: Array[GameEvent], record: Dictionary) -> Array[GameEvent]:
	var start := int(record.get("start_seq", 0))
	var stop := int(record.get("end_seq", 0))
	var undone := {}
	for e in history:
		if e.is_undo():
			undone[e.undoes] = true
		elif e.is_redo():
			undone.erase(e.redoes)
	var out: Array[GameEvent] = []
	for e in history:
		if e.seq <= start or (stop > 0 and e.seq > stop):
			continue
		if e.is_undo() or e.is_redo() or undone.has(e.tx):
			continue
		out.append(e)
	return out


## One line per notable public event, in order, with repeats merged ("Sample Faction rose by 5" twice
## becomes one line with the total).
static func highlights(state: Dictionary, events: Array[GameEvent], extra: Dictionary = {}) -> PackedStringArray:
	var lines := PackedStringArray()
	var track_moves := {}   # track id -> {"name", "by", "first_index"}
	var minutes := 0
	for e in events:
		var fn: Callable = extra.get(e.type, Callable())
		if fn.is_valid():
			var custom := String(fn.call(e, state))
			if not custom.is_empty():
				lines.append(custom)
			continue
		match e.type:
			CalendarModule.ADVANCED:
				minutes += int(e.payload.get("by", 0))
			TrackModule.ADJUSTED:
				var t := TrackModule.track(state, String(e.payload.get("id", "")))
				if t.is_empty() or String(t.get("display", "hidden")) == "hidden" or not _table_sees(t.get("vis")):
					continue
				var key := String(t["id"])
				if not track_moves.has(key):
					track_moves[key] = {"track": t, "by": 0, "at": lines.size()}
					lines.append("")  # placeholder, filled in below so the line sits where it first happened
				track_moves[key]["by"] = int(track_moves[key]["by"]) + int(e.payload.get("by", 0))
			_:
				var line := _line_for(state, e)
				if not line.is_empty() and not lines.has(line):
					lines.append(line)
	for key: String in track_moves:
		var move: Dictionary = track_moves[key]
		var t: Dictionary = move["track"]
		var by := int(move["by"])
		var text := ""
		if by != 0:
			match String(t.get("display", "label")):
				"exact":
					text = "%s %s by %d (now %s)" % [t.get("name", ""), "rose" if by > 0 else "fell", absi(by), TrackMath.label(t)]
				"label":
					text = "%s %s (now %s)" % [t.get("name", ""), "rose" if by > 0 else "fell", TrackMath.label(t)]
				_:
					text = "%s %s" % [t.get("name", ""), "rose" if by > 0 else "fell"]
		lines[int(move["at"])] = text
	var out := PackedStringArray()
	for l in lines:
		if not l.is_empty():
			out.append(l)
	if minutes > 0:
		out.append("%s passed in the world." % CalendarMath.describe_duration(minutes, CalendarModule.definition(state)))
	return out


## Could the whole table (everyone, or a whole party) see something with this rule?
static func _table_sees(vis: Variant) -> bool:
	var rule := String(Vis.normalize(vis)["rule"])
	return rule == Vis.EVERYONE or rule == Vis.PARTY


static func _line_for(state: Dictionary, e: GameEvent) -> String:
	var id := String(e.payload.get("id", ""))
	match e.type:
		CodexModule.CHANGED:
			if not bool(e.payload.get("reveal", false)):
				return ""
			var p := CodexModule.page(state, id)
			if p.is_empty() or not _table_sees(p.get("vis")):
				return ""
			return "Learned about %s." % p.get("title", "")
		NpcModule.CHANGED:
			if not bool(e.payload.get("reveal", false)):
				return ""
			var n := NpcModule.npc(state, id)
			if n.is_empty():
				return ""
			match String(e.payload.get("what", "exists")):
				"exists":
					return ("Met %s." % NpcModule.display_name(n)) if _table_sees(n.get("vis")) else ""
				"name":
					if _table_sees(n.get("name_vis")) and String(n.get("known_as", "")) != String(n.get("true_name", "")):
						return "Learned that %s's true name is %s." % [n.get("known_as", ""), n.get("true_name", "")]
			return ""
		HandoutModule.CHANGED:
			var h := HandoutModule.handout(state, id)
			if bool(e.payload.get("reveal", false)) and not h.is_empty() and _table_sees(h.get("vis")):
				return "Received %s." % _quoted(String(h.get("title", "")))
			return ""
		QuestModule.CREATED:
			var q := QuestModule.quest(state, id)
			return ("New quest: %s." % q.get("title", "")) if not q.is_empty() and _table_sees(QuestModule.vis_of(q)) else ""
		QuestModule.CHANGED:
			var q := QuestModule.quest(state, id)
			if q.is_empty() or not _table_sees(QuestModule.vis_of(q)):
				return ""
			if e.payload.has("status"):
				match String(e.payload["status"]):
					"done":
						return "Completed the quest %s." % _quoted(String(q.get("title", "")))
					"failed":
						return "Failed the quest %s." % _quoted(String(q.get("title", "")))
					"abandoned":
						return "Gave up on the quest %s." % _quoted(String(q.get("title", "")))
			if e.payload.get("objective") is Dictionary:
				var o: Dictionary = e.payload["objective"]
				if bool(o.get("hidden", false)):
					return ""
				match String(o.get("state", "")):
					"done":
						return "%s: %s (done)." % [q.get("title", ""), o.get("text", "")]
					"added":
						return "%s: new lead: %s." % [q.get("title", ""), o.get("text", "")]
			return ""
		TrackModule.CHANGED:
			var t := TrackModule.track(state, id)
			if bool(e.payload.get("reveal", false)) and not t.is_empty() and _table_sees(t.get("vis")) and String(t.get("display", "")) != "hidden":
				return "Started tracking %s." % t.get("name", "")
			return ""
		TrackModule.RELATION_CHANGED:
			var l := StoryUtil.dict_at(state, TrackModule.RELATIONS + "/" + id)
			if bool(e.payload.get("reveal", false)) and not l.is_empty() and _table_sees(l.get("vis")):
				var words := {"ally": "are allies", "rival": "are rivals", "cooperation": "work together"}
				return "Learned that %s and %s %s." % [l.get("a_name", ""), l.get("b_name", ""), words.get(String(l.get("kind", "")), "are linked")]
			return ""
		RandomTableModule.ROLLED:
			return ""
	return ""


static func _quoted(title: String) -> String:
	return "\"%s\"" % title


## The "Previously on..." draft for the next session: the last finished session's recap when the DM wrote
## one, else its highlights.
static func previously_on(state: Dictionary, history: Array[GameEvent], campaign: String = "", extra: Dictionary = {}) -> String:
	var last := SessionModule.last_finished(state)
	var heading := "Previously on %s..." % campaign if not campaign.is_empty() else "Previously..."
	if last.is_empty():
		return heading + "\nOur story begins."
	var written := String(last.get("recap", "")).strip_edges()
	if not written.is_empty():
		return heading + "\n" + written
	var lines := highlights(state, session_events(history, last), extra)
	if lines.is_empty():
		return heading + "\nA quiet session: nothing the whole party saw has been recorded."
	return heading + "\n" + "\n".join(Array(lines).map(func(l: String) -> String: return "- " + l))


## The DM's recap draft for session `n`: what happened, as bullets (the DM edits it).
static func recap_draft(state: Dictionary, history: Array[GameEvent], n: int, extra: Dictionary = {}) -> String:
	var record := SessionModule.record(state, n)
	if record.is_empty():
		return ""
	var lines := highlights(state, session_events(history, record), extra)
	if lines.is_empty():
		return "- (Nothing the whole party saw has been recorded yet.)"
	return "\n".join(Array(lines).map(func(l: String) -> String: return "- " + l))


## The recap as text to paste into Discord: title, the dates in the world, who came, what happened, XP.
static func discord_text(state: Dictionary, n: int, history: Array[GameEvent] = [], campaign: String = "") -> String:
	var record := SessionModule.record(state, n)
	if record.is_empty():
		return ""
	var def := CalendarModule.definition(state)
	var title := String(record.get("title", ""))
	var out := PackedStringArray()
	out.append("**%sSession %d%s**" % [(campaign + ": ") if not campaign.is_empty() else "", n, (": " + title) if not title.is_empty() else ""])
	var w0 := int(record.get("world_start", 0))
	var w1 := int(record.get("world_end", 0)) if int(record.get("end_seq", 0)) > 0 else CalendarModule.now(state)
	if w1 > w0:
		out.append("*%s to %s (%s)*" % [CalendarMath.short_date(def, w0), CalendarMath.format(def, w1, false), CalendarMath.describe_duration(w1 - w0, def)])
	else:
		out.append("*%s*" % CalendarMath.format(def, w0, false))
	var present := PackedStringArray()
	var absent := PackedStringArray()
	var attendance: Dictionary = record.get("attendance", {})
	var ids := attendance.keys()
	ids.sort()
	for pid: Variant in ids:
		var who := SessionModule.display_name(state, String(pid))
		if String(attendance[pid]) == "absent":
			absent.append(who)
		else:
			present.append(who)
	if not present.is_empty():
		out.append("**At the table:** " + ", ".join(present) + ((" (missed: %s)" % ", ".join(absent)) if not absent.is_empty() else ""))
	out.append("")
	var body := String(record.get("recap", "")).strip_edges()
	if body.is_empty():
		body = recap_draft(state, history, n)
	out.append(body)
	var xp := int(record.get("xp", 0))
	if xp > 0:
		out.append("")
		out.append("**XP:** %d each" % xp)
	return "\n".join(out)
