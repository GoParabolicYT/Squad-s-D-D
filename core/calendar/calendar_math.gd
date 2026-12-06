class_name CalendarMath
extends RefCounted
## Custom calendars and world time (Phase 9.7), as pure functions over a calendar definition (see
## core/calendar/data/default_calendar.json). World time is a whole number of minutes since the start of
## the calendar's epoch year, so durations are subtraction and the clock never drifts.
##
## Travel uses the 5e paces: slow 18, normal 24, fast 30 miles a day, over 8 hours of travel a day.

const DEFAULT_FILE := "res://core/calendar/data/default_calendar.json"
const MINUTES_PER_HOUR := 60
const TRAVEL_HOURS_PER_DAY := 8
const PACES := {"slow": 18, "normal": 24, "fast": 30}
const PHASES: Array[String] = ["New", "Waxing Crescent", "First Quarter", "Waxing Gibbous", "Full", "Waning Gibbous", "Last Quarter", "Waning Crescent"]

static var _default: Dictionary = {}


static func default_calendar() -> Dictionary:
	if _default.is_empty():
		var r := JsonUtil.read_file(DEFAULT_FILE)
		if r.ok and r.value is Dictionary:
			_default = r.value
			_default.erase("about")
		if _default.is_empty():
			_default = {"name": "Calendar", "year_suffix": "", "epoch_year": 1, "weekday_offset": 0, "hours_per_day": 24,
				"months": [{"name": "Month", "days": 30}], "weekdays": ["Day"], "moons": [], "holidays": [], "start": {"year": 1}}
	return _default.duplicate(true)


## Checks a calendar definition; Result.value is the cleaned definition.
static func validate(raw: Variant) -> Result:
	if not (raw is Dictionary):
		return Result.fail(&"bad_calendar", "That calendar couldn't be read.")
	var d: Dictionary = raw
	var months: Array = []
	for m: Variant in d.get("months", []):
		if not (m is Dictionary):
			return Result.fail(&"bad_calendar", "Each month needs a name and a number of days.")
		var name := String((m as Dictionary).get("name", "")).strip_edges().left(40)
		var days := int((m as Dictionary).get("days", 0))
		if name.is_empty() or days < 1 or days > 400:
			return Result.fail(&"bad_calendar", "Each month needs a name and 1 to 400 days.")
		months.append({"name": name, "days": days})
	if months.is_empty() or months.size() > 40:
		return Result.fail(&"bad_calendar", "A calendar needs between 1 and 40 months.")
	var weekdays := StoryUtil.strings(d.get("weekdays", []), 20, 40)
	if weekdays.is_empty():
		return Result.fail(&"bad_calendar", "A calendar needs at least one weekday.")
	var moons: Array = []
	for m: Variant in d.get("moons", []):
		if m is Dictionary and float((m as Dictionary).get("cycle", 0)) >= 1.0:
			moons.append({"name": String((m as Dictionary).get("name", "Moon")).left(40), "cycle": float((m as Dictionary)["cycle"]), "offset": float((m as Dictionary).get("offset", 0))})
	var holidays: Array = []
	for h: Variant in d.get("holidays", []):
		if h is Dictionary:
			var hd: Dictionary = h
			var month := int(hd.get("month", 0))
			if month >= 1 and month <= months.size() and int(hd.get("day", 0)) >= 1 and int(hd.get("day", 0)) <= int(months[month - 1]["days"]):
				holidays.append({"name": String(hd.get("name", "Holiday")).left(60), "month": month, "day": int(hd["day"])})
	var hours := clampi(int(d.get("hours_per_day", 24)), 1, 100)
	return Result.success({"name": String(d.get("name", "Calendar")).left(60), "year_suffix": String(d.get("year_suffix", "")).left(12),
		"epoch_year": int(d.get("epoch_year", 1)), "weekday_offset": int(d.get("weekday_offset", 0)), "hours_per_day": hours,
		"months": months, "weekdays": weekdays, "moons": moons.slice(0, 6), "holidays": holidays.slice(0, 100),
		"start": (d.get("start", {}) as Dictionary).duplicate() if d.get("start") is Dictionary else {}})


static func days_in_year(def: Dictionary) -> int:
	var total := 0
	for m: Variant in def.get("months", []):
		total += int((m as Dictionary).get("days", 0))
	return maxi(total, 1)


static func minutes_per_day(def: Dictionary) -> int:
	return int(def.get("hours_per_day", 24)) * MINUTES_PER_HOUR


## Minutes since the epoch for a date (months and days count from 1).
static func to_minutes(def: Dictionary, year: int, month: int = 1, day: int = 1, hour: int = 0, minute: int = 0) -> int:
	var months: Array = def.get("months", [])
	month = clampi(month, 1, maxi(months.size(), 1))
	var day_index := (year - int(def.get("epoch_year", 1))) * days_in_year(def)
	for i in range(month - 1):
		day_index += int((months[i] as Dictionary).get("days", 0))
	day_index += day - 1
	return day_index * minutes_per_day(def) + hour * MINUTES_PER_HOUR + minute


## The start of a new campaign's clock.
static func start_minutes(def: Dictionary) -> int:
	var s: Dictionary = def.get("start", {})
	return to_minutes(def, int(s.get("year", def.get("epoch_year", 1))), int(s.get("month", 1)), int(s.get("day", 1)), int(s.get("hour", 8)), int(s.get("minute", 0)))


## {"year", "month", "month_name", "day", "weekday", "weekday_name", "hour", "minute", "day_index", "day_of_year"}
static func date(def: Dictionary, minutes: int) -> Dictionary:
	var per_day := minutes_per_day(def)
	var day_index := floori(float(minutes) / float(per_day))
	var in_day := minutes - day_index * per_day
	var year_len := days_in_year(def)
	var year_offset := floori(float(day_index) / float(year_len))
	var doy := day_index - year_offset * year_len
	var months: Array = def.get("months", [])
	var month := 1
	var day := doy + 1
	for i in months.size():
		var len_i := int((months[i] as Dictionary).get("days", 0))
		if day <= len_i:
			month = i + 1
			break
		day -= len_i
	var weekdays: Array = def.get("weekdays", ["Day"])
	var wd := posmod(day_index + int(def.get("weekday_offset", 0)), maxi(weekdays.size(), 1))
	return {"year": int(def.get("epoch_year", 1)) + year_offset, "month": month, "month_name": String((months[month - 1] as Dictionary).get("name", "")) if not months.is_empty() else "",
		"day": day, "weekday": wd, "weekday_name": String(weekdays[wd]) if not weekdays.is_empty() else "",
		"hour": in_day / MINUTES_PER_HOUR, "minute": in_day % MINUTES_PER_HOUR, "day_index": day_index, "day_of_year": doy + 1}


## "Emberday, 12 Seedtime 1247 CR, 08:00" (or without the time).
static func format(def: Dictionary, minutes: int, with_time: bool = true) -> String:
	var d := date(def, minutes)
	var suffix := String(def.get("year_suffix", ""))
	var text := "%s, %d %s %d%s" % [d["weekday_name"], d["day"], d["month_name"], d["year"], (" " + suffix) if not suffix.is_empty() else ""]
	if with_time:
		text += ", %02d:%02d" % [d["hour"], d["minute"]]
	return text


## "12 Seedtime" style short date.
static func short_date(def: Dictionary, minutes: int) -> String:
	var d := date(def, minutes)
	return "%d %s" % [d["day"], d["month_name"]]


static func time_of_day(minutes_in_day: int) -> String:
	var h := minutes_in_day / MINUTES_PER_HOUR
	if h < 5:
		return "Night"
	if h < 7:
		return "Dawn"
	if h < 12:
		return "Morning"
	if h < 17:
		return "Afternoon"
	if h < 20:
		return "Evening"
	return "Night"


## {"name", "phase": 0..7, "phase_name", "fraction": 0..1 through the cycle}
static func moon_phase(moon: Dictionary, day_index: int) -> Dictionary:
	var cycle := maxf(float(moon.get("cycle", 29.5)), 1.0)
	var pos := fposmod(float(day_index) + float(moon.get("offset", 0)), cycle) / cycle
	var phase := int(floorf(pos * 8.0 + 0.5)) % 8
	return {"name": String(moon.get("name", "Moon")), "phase": phase, "phase_name": PHASES[phase], "fraction": pos}


static func moons_on(def: Dictionary, minutes: int) -> Array:
	var day_index := int(date(def, minutes)["day_index"])
	var out: Array = []
	for m: Variant in def.get("moons", []):
		out.append(moon_phase(m, day_index))
	return out


static func holidays_on(def: Dictionary, month: int, day: int) -> PackedStringArray:
	var out := PackedStringArray()
	for h: Variant in def.get("holidays", []):
		var hd: Dictionary = h
		if int(hd.get("month", 0)) == month and int(hd.get("day", 0)) == day:
			out.append(String(hd.get("name", "")))
	return out


## "2 days, 3 hours and 10 minutes"; "45 minutes"; "no time".
static func describe_duration(minutes: int, def: Dictionary = {}) -> String:
	var per_day := minutes_per_day(def) if not def.is_empty() else 24 * MINUTES_PER_HOUR
	var m := absi(minutes)
	var days := m / per_day
	var hours := (m % per_day) / MINUTES_PER_HOUR
	var mins := m % MINUTES_PER_HOUR
	var parts := PackedStringArray()
	if days > 0:
		parts.append("%d day%s" % [days, "" if days == 1 else "s"])
	if hours > 0:
		parts.append("%d hour%s" % [hours, "" if hours == 1 else "s"])
	if mins > 0:
		parts.append("%d minute%s" % [mins, "" if mins == 1 else "s"])
	if parts.is_empty():
		return "no time"
	if parts.size() == 1:
		return parts[0]
	return ", ".join(parts.slice(0, parts.size() - 1)) + " and " + parts[parts.size() - 1]


## Overland travel: `miles` at a pace (slow / normal / fast). {"pace", "miles", "miles_per_day", "mph",
## "travel_hours", "days", "hours", "minutes", "world_minutes", "text"}: `days` full days of travel (8 hours
## each) plus `hours` and `minutes` on the next. `world_minutes` is the time that passes on the world clock
## from setting out at the start of a travel day to arriving, nights included.
static func travel(miles: float, pace: String = "normal") -> Dictionary:
	var per_day := int(PACES.get(pace, PACES["normal"]))
	var mph := float(per_day) / TRAVEL_HOURS_PER_DAY
	var total := int(roundf(maxf(miles, 0.0) / mph * 60.0))
	var day_minutes := TRAVEL_HOURS_PER_DAY * 60
	var days := total / day_minutes
	var rest := total % day_minutes
	var world := days * 24 * 60 + rest
	if rest == 0 and days > 0:
		world = (days - 1) * 24 * 60 + day_minutes  # the last day of travel ends that evening
	var parts := PackedStringArray()
	if days > 0:
		parts.append("%d day%s" % [days, "" if days == 1 else "s"])
	if rest / 60 > 0:
		parts.append("%d hour%s" % [rest / 60, "" if rest / 60 == 1 else "s"])
	if rest % 60 > 0:
		parts.append("%d minute%s" % [rest % 60, "" if rest % 60 == 1 else "s"])
	var how_long := "no time" if parts.is_empty() else (parts[0] if parts.size() == 1 else ", ".join(parts.slice(0, parts.size() - 1)) + " and " + parts[parts.size() - 1])
	return {"pace": pace, "miles": miles, "miles_per_day": per_day, "mph": mph, "travel_hours": float(total) / 60.0,
		"days": days, "hours": rest / 60, "minutes": rest % 60, "world_minutes": world,
		"text": "%s miles at a %s pace: %s of travel" % [_num(miles), pace, how_long]}


static func _num(x: float) -> String:
	return str(int(x)) if is_equal_approx(x, roundf(x)) else "%.1f" % x


## When a scheduled event next happens at or after `from` (yearly events repeat), or -1.
static func next_time(def: Dictionary, event: Dictionary, from: int) -> int:
	var at := int(event.get("at", 0))
	if String(event.get("repeat", "")) != "yearly":
		return at if at >= from else -1
	var year_minutes := days_in_year(def) * minutes_per_day(def)
	if at >= from:
		return at
	var years := ceili(float(from - at) / float(year_minutes))
	return at + years * year_minutes


## Scheduled events happening after `from` and up to `to` (inclusive), soonest first: [{"id", "at", ...}].
static func due_between(def: Dictionary, events: Dictionary, from: int, to: int) -> Array:
	var out: Array = []
	for id: Variant in events:
		var e: Dictionary = events[id]
		var at := next_time(def, e, from + 1)
		if at >= 0 and at <= to:
			var copy := e.duplicate()
			copy["at"] = at
			out.append(copy)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["at"]) < int(b["at"]))
	return out


## The next `count` events from `now`, soonest first.
static func upcoming(def: Dictionary, events: Dictionary, now: int, count: int = 10) -> Array:
	var out: Array = []
	for id: Variant in events:
		var e: Dictionary = events[id]
		if bool(e.get("done", false)):
			continue
		var at := next_time(def, e, now)
		if at >= 0:
			var copy := e.duplicate()
			copy["at"] = at
			out.append(copy)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["at"]) < int(b["at"]))
	return out.slice(0, count)
