class_name CalendarModule
extends RefCounted
## The calendar and world clock (Phase 9.7): the DM's own calendar, the time in the world, and scheduled
## events (secret or shared). Time moves only by events, so it can be undone and the recap knows how many
## days passed.
##
## state["calendar"] = {"def": <calendar definition (CalendarMath)>, "now": <minutes since the epoch>,
##   "events": {id: {"id", "title", "at": minutes, "repeat": "" | "yearly", "notes", "done": bool, "vis"}}}

const ADVANCE := &"calendar.clock.advance"
const SET_TIME := &"calendar.clock.set"
const DEFINE := &"calendar.def.set"
const SCHEDULE := &"calendar.event.schedule"
const EDIT_EVENT := &"calendar.event.edit"
const REVEAL_EVENT := &"calendar.event.reveal"
const CANCEL := &"calendar.event.cancel"

const ADVANCED := &"calendar.clock.advanced"
const DEF_CHANGED := &"calendar.def.changed"
const EVENT_CREATED := &"calendar.event.created"
const EVENT_CHANGED := &"calendar.event.changed"
const EVENT_DELETED := &"calendar.event.deleted"

const ROOT := "calendar"
const EVENTS := "calendar/events"
const MAX_STEP := 100 * 400 * 24 * 60  # a century of minutes in one go is plenty


static func register(reg: ActionRegistry) -> void:
	reg.command(ADVANCE, _handle_advance)
	reg.command(SET_TIME, _handle_set_time)
	reg.command(DEFINE, _handle_define)
	reg.command(SCHEDULE, _handle_schedule)
	reg.command(EDIT_EVENT, _handle_edit_event)
	reg.command(REVEAL_EVENT, _handle_reveal_event)
	reg.command(CANCEL, _handle_cancel)
	reg.event(ADVANCED, _reduce_advanced, _invert_advanced, _describe_advanced)
	reg.event(DEF_CHANGED, _reduce_def, _invert_def, _describe_def)
	StoryUtil.register_collection(reg, EVENT_CREATED, EVENT_CHANGED, EVENT_DELETED, EVENTS, _describe_event)


static func initial(state: Dictionary) -> void:
	var def := CalendarMath.default_calendar()
	state["calendar"] = {"def": def, "now": CalendarMath.start_minutes(def), "events": {}}


static func definition(state: Dictionary) -> Dictionary:
	var d := StoryUtil.dict_at(state, ROOT + "/def")
	return d if not d.is_empty() else CalendarMath.default_calendar()


static func now(state: Dictionary) -> int:
	return int(StateStore.read(state, ROOT + "/now", 0))


static func events(state: Dictionary) -> Dictionary:
	return StoryUtil.dict_at(state, EVENTS)


static func now_text(state: Dictionary, with_time: bool = true) -> String:
	return CalendarMath.format(definition(state), now(state), with_time)


# ------------------------------------------------------------------------------------------------ commands

## {"minutes"?, "hours"?, "days"?, "why"?}: they add up (negative goes back in time).
static func _handle_advance(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "move the world clock")
	if not allowed.ok:
		return allowed
	var def := definition(state)
	var total := 0
	for pair: Array in [["minutes", 1], ["hours", 60], ["days", CalendarMath.minutes_per_day(def)]]:
		if cmd.payload.has(pair[0]):
			var n := StoryUtil.whole(cmd.payload[pair[0]], String(pair[0]), -MAX_STEP, MAX_STEP)
			if not n.ok:
				return n
			total += int(n.value) * int(pair[1])
	return _advance_by(state, cmd, total)


## {"year", "month", "day", "hour"?, "minute"?}
static func _handle_set_time(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "set the world clock")
	if not allowed.ok:
		return allowed
	var def := definition(state)
	var months: Array = def.get("months", [])
	var y := StoryUtil.whole(cmd.payload.get("year"), "year", -1000000, 1000000)
	var m := StoryUtil.whole(cmd.payload.get("month", 1), "month", 1, months.size())
	if not y.ok:
		return y
	if not m.ok:
		return m
	var d := StoryUtil.whole(cmd.payload.get("day", 1), "day", 1, int((months[int(m.value) - 1] as Dictionary).get("days", 30)))
	var h := StoryUtil.whole(cmd.payload.get("hour", 0), "hour", 0, int(def.get("hours_per_day", 24)) - 1)
	var mi := StoryUtil.whole(cmd.payload.get("minute", 0), "minute", 0, 59)
	for r: Result in [d, h, mi]:
		if not r.ok:
			return r
	var target := CalendarMath.to_minutes(def, y.value, m.value, d.value, h.value, mi.value)
	return _advance_by(state, cmd, target - now(state))


static func _advance_by(state: Dictionary, cmd: Command, by: int) -> Result:
	if by == 0:
		return Result.fail(&"no_change", "The clock wouldn't move.")
	if absi(by) > MAX_STEP:
		return Result.fail(&"too_far", "That's more than a century in one step. Set the date instead.")
	var why := StoryUtil.text(cmd.payload.get("why", ""), 200, "reason")
	if not why.ok:
		return why
	return Result.success([{"type": ADVANCED, "payload": {"by": by, "why": why.value, "from": now(state)}}])


static func _handle_define(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "change the calendar")
	if not allowed.ok:
		return allowed
	var checked := CalendarMath.validate(cmd.payload.get("def"))
	if not checked.ok:
		return checked
	var before := definition(state)
	if JsonUtil.stringify(before) == JsonUtil.stringify(checked.value):
		return Result.fail(&"no_change", "That's already the calendar.")
	return Result.success([{"type": DEF_CHANGED, "payload": {"set": checked.value, "was": before}}])


## {"title", "at"?: minutes | "date": {"year", "month", "day", "hour", "minute"}, "repeat"?, "notes"?, "vis"?}
static func _handle_schedule(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "schedule events")
	if not allowed.ok:
		return allowed
	var title := StoryUtil.text(cmd.payload.get("title"), 120, "title", true)
	if not title.ok:
		return title
	var at := _time_from(state, cmd.payload)
	if not at.ok:
		return at
	var id := StoryUtil.new_id("cal_", cmd, events(state))
	if not id.ok:
		return id
	var notes := StoryUtil.text(cmd.payload.get("notes", ""), 4000, "notes")
	if not notes.ok:
		return notes
	var repeat := String(cmd.payload.get("repeat", ""))
	var entity := {"id": id.value, "title": title.value, "at": at.value, "repeat": "yearly" if repeat == "yearly" else "",
		"notes": notes.value, "done": false, "vis": Vis.normalize(cmd.payload.get("vis", Vis.dm_only()))}
	return Result.success([StoryUtil.created_spec(EVENT_CREATED, id.value, entity)])


static func _time_from(state: Dictionary, payload: Dictionary) -> Result:
	if payload.get("date") is Dictionary:
		var d: Dictionary = payload["date"]
		var def := definition(state)
		return Result.success(CalendarMath.to_minutes(def, int(d.get("year", CalendarMath.date(def, now(state))["year"])), int(d.get("month", 1)),
			int(d.get("day", 1)), int(d.get("hour", 0)), int(d.get("minute", 0))))
	if payload.has("in_minutes"):
		var n := StoryUtil.whole(payload["in_minutes"], "time from now", 0, MAX_STEP)
		return Result.success(now(state) + int(n.value)) if n.ok else n
	return StoryUtil.whole(payload.get("at"), "time", -2000000000000, 2000000000000)


static func _handle_edit_event(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "edit scheduled events")
	if not allowed.ok:
		return allowed
	var ev := StoryUtil.dict_at(state, EVENTS + "/" + String(cmd.payload.get("id", "")))
	if ev.is_empty():
		return Result.fail(&"not_found", "That event isn't scheduled any more.")
	var changes := {}
	if cmd.payload.has("title"):
		var t := StoryUtil.text(cmd.payload["title"], 120, "title", true)
		if not t.ok:
			return t
		changes["title"] = t.value
	if cmd.payload.has("notes"):
		changes["notes"] = String(cmd.payload["notes"]).left(4000)
	if cmd.payload.has("done"):
		changes["done"] = bool(cmd.payload["done"])
	if cmd.payload.has("at") or cmd.payload.has("date") or cmd.payload.has("in_minutes"):
		var at := _time_from(state, cmd.payload)
		if not at.ok:
			return at
		changes["at"] = at.value
	var specs := StoryUtil.changed_specs(EVENT_CHANGED, ev["id"], ev, changes)
	return Result.success(specs) if not specs.is_empty() else Result.fail(&"no_change", "Nothing changed.")


static func _handle_reveal_event(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "reveal scheduled events")
	if not allowed.ok:
		return allowed
	var ev := StoryUtil.dict_at(state, EVENTS + "/" + String(cmd.payload.get("id", "")))
	if ev.is_empty():
		return Result.fail(&"not_found", "That event isn't scheduled any more.")
	var who: Variant = cmd.payload.get("to", Vis.everyone())
	if not Vis.is_valid(who):
		return Result.fail(&"bad_audience", "Choose who should know about it.")
	var hide := bool(cmd.payload.get("hide", false))
	var specs := StoryUtil.changed_specs(EVENT_CHANGED, ev["id"], ev, {"vis": Vis.narrow(ev.get("vis"), who) if hide else Vis.widen(ev.get("vis"), who)})
	return Result.success(specs) if not specs.is_empty() else Result.fail(&"no_change", "They already know.")


static func _handle_cancel(state: Dictionary, cmd: Command, ctx: CommandContext) -> Result:
	var allowed := StoryUtil.dm_only(ctx, "cancel scheduled events")
	if not allowed.ok:
		return allowed
	var ev := StoryUtil.dict_at(state, EVENTS + "/" + String(cmd.payload.get("id", "")))
	if ev.is_empty():
		return Result.fail(&"not_found", "That event isn't scheduled any more.")
	return Result.success([StoryUtil.deleted_spec(EVENT_DELETED, ev["id"], ev.duplicate(true))])


# ------------------------------------------------------------------------------------------------ events

static func _reduce_advanced(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var cal: Dictionary = state.get_or_add("calendar", {})
	cal["now"] = int(cal.get("now", 0)) + int(e.payload.get("by", 0))
	return PackedStringArray([ROOT + "/now"])


static func _invert_advanced(e: GameEvent) -> Array:
	return [{"type": ADVANCED, "payload": {"by": -int(e.payload.get("by", 0)), "why": "Undo", "from": int(e.payload.get("from", 0)) + int(e.payload.get("by", 0))}}]


static func _reduce_def(state: Dictionary, e: GameEvent) -> PackedStringArray:
	var cal: Dictionary = state.get_or_add("calendar", {})
	cal["def"] = (e.payload.get("set", {}) as Dictionary).duplicate(true)
	return PackedStringArray([ROOT + "/def"])


static func _invert_def(e: GameEvent) -> Array:
	return [{"type": DEF_CHANGED, "payload": {"set": e.payload.get("was", {}), "was": e.payload.get("set", {})}}]


static func _describe_advanced(e: GameEvent) -> String:
	var by := int(e.payload.get("by", 0))
	var why := String(e.payload.get("why", ""))
	var text := ("%s passed" if by > 0 else "Turned the clock back %s") % CalendarMath.describe_duration(by)
	return text + (" (%s)" % why if not why.is_empty() and why != "Undo" else "")


static func _describe_def(_e: GameEvent) -> String:
	return "Changed the calendar"


static func _describe_event(e: GameEvent) -> String:
	var title := StoryUtil.name_in(e)
	match e.type:
		EVENT_CREATED:
			return "Scheduled \"%s\"" % title
		EVENT_DELETED:
			return "Cancelled \"%s\"" % title
	return "Changed the scheduled event \"%s\"" % title


## The calendar and the time are public; scheduled events only when revealed, without the DM's notes.
static func project(state: Dictionary, viewer: Dictionary) -> Dictionary:
	if Vis.is_dm(viewer):
		return StoryUtil.dict_at(state, ROOT).duplicate(true)
	var shown := {}
	var all := events(state)
	for id: String in all:
		var ev: Dictionary = all[id]
		if Vis.can_see(ev.get("vis"), viewer, state):
			shown[id] = {"id": id, "title": ev.get("title", ""), "at": ev.get("at", 0), "repeat": ev.get("repeat", ""), "done": ev.get("done", false)}
	return {"def": definition(state).duplicate(true), "now": now(state), "events": shown}
