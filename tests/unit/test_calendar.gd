extends TestCase
## The calendar and world clock (Phase 9.7): custom calendars, weekdays, moons, holidays, scheduled
## events, durations and travel time.

const DM := CommandContext.DM

var store: StateStore
var def: Dictionary


func before_each() -> void:
	store = StorySample.store(1000, false)
	def = CalendarModule.definition(store.state)


func run(type: StringName, payload: Dictionary) -> Result:
	return store.dispatch(Command.create(type, payload), CommandContext.new("dm", DM, 1000))


func test_dates_round_trip_through_minutes() -> void:
	var m := CalendarMath.to_minutes(def, 1247, 3, 12, 8, 30)
	var d := CalendarMath.date(def, m)
	assert_eq([d["year"], d["month"], d["day"], d["hour"], d["minute"]], [1247, 3, 12, 8, 30])
	assert_eq(d["month_name"], "Seedtime")
	assert_eq(d["day_of_year"], 72)
	var next_day := CalendarMath.date(def, m + 24 * 60)
	assert_eq(next_day["weekday"], (int(d["weekday"]) + 1) % 7, "weekdays follow each other")
	var new_year := CalendarMath.date(def, CalendarMath.to_minutes(def, 1247, 12, 30, 23, 59) + 1)
	assert_eq([new_year["year"], new_year["month"], new_year["day"]], [1248, 1, 1])
	assert_eq(CalendarModule.now_text(store.state), CalendarMath.format(def, CalendarMath.start_minutes(def)))
	assert_has(CalendarModule.now_text(store.state), "12 Seedtime 1247 CR, 08:00")


func test_custom_calendars_with_uneven_months() -> void:
	var custom := {"name": "Odd", "months": [{"name": "Short", "days": 10}, {"name": "Long", "days": 40}], "weekdays": ["A", "B", "C"], "epoch_year": 0,
		"holidays": [{"name": "Feast", "month": 2, "day": 40}, {"name": "Nonsense", "month": 9, "day": 1}]}
	var checked := CalendarMath.validate(custom)
	assert_ok(checked)
	var odd: Dictionary = checked.value
	assert_eq((odd["holidays"] as Array).size(), 1, "a holiday in a month that doesn't exist is dropped")
	assert_eq(CalendarMath.days_in_year(odd), 50)
	var d := CalendarMath.date(odd, CalendarMath.to_minutes(odd, 3, 2, 40))
	assert_eq([d["year"], d["month"], d["day"]], [3, 2, 40])
	assert_eq(CalendarMath.holidays_on(odd, 2, 40), PackedStringArray(["Feast"]))
	assert_err(CalendarMath.validate({"months": [], "weekdays": ["A"]}), &"bad_calendar")
	assert_ok(run(CalendarModule.DEFINE, {"def": custom}))
	assert_eq(CalendarModule.definition(store.state)["name"], "Odd")
	assert_ok(run(StateStore.UNDO, {}))
	assert_eq(CalendarModule.definition(store.state)["name"], "The Common Reckoning")


func test_moons_cycle_through_eight_phases() -> void:
	var moon := {"name": "Test Moon", "cycle": 8, "offset": 0}
	var names: Array = []
	for day in range(8):
		names.append(CalendarMath.moon_phase(moon, day)["phase_name"])
	assert_eq(names, ["New", "Waxing Crescent", "First Quarter", "Waxing Gibbous", "Full", "Waning Gibbous", "Last Quarter", "Waning Crescent"])
	assert_eq(CalendarMath.moon_phase(moon, 8)["phase"], 0, "and around again")
	assert_eq(CalendarMath.moons_on(def, 0).size(), 2)


func test_the_clock_moves_by_events_and_undoes() -> void:
	var start := CalendarModule.now(store.state)
	assert_ok(run(CalendarModule.ADVANCE, {"days": 2, "hours": 3, "why": "Travel"}))
	assert_eq(CalendarModule.now(store.state), start + 2 * 1440 + 180)
	assert_eq(store.registry.describe(store.history.back()), "2 days and 3 hours passed (Travel)")
	assert_ok(run(StateStore.UNDO, {}))
	assert_eq(CalendarModule.now(store.state), start)
	assert_ok(run(CalendarModule.SET_TIME, {"year": 1247, "month": 8, "day": 30, "hour": 18}))
	assert_has(CalendarModule.now_text(store.state), "30 Harvest 1247")
	assert_err(run(CalendarModule.ADVANCE, {"minutes": 0}), &"no_change")
	assert_err(run(CalendarModule.SET_TIME, {"year": 1247, "month": 13}), &"out_of_range")


func test_scheduled_events_secret_and_shared() -> void:
	assert_ok(run(CalendarModule.SCHEDULE, {"id": "fest", "title": "Harvest Home", "date": {"month": 8, "day": 30}, "repeat": "yearly", "vis": Vis.everyone()}))
	assert_ok(run(CalendarModule.SCHEDULE, {"id": "boat", "title": "The smugglers' boat arrives", "in_minutes": 120, "notes": "From the south"}))
	var now := CalendarModule.now(store.state)
	var soon := CalendarMath.upcoming(def, CalendarModule.events(store.state), now)
	assert_eq(soon[0]["id"], "boat")
	assert_eq(CalendarMath.due_between(def, CalendarModule.events(store.state), now, now + 119), [])
	assert_eq(CalendarMath.due_between(def, CalendarModule.events(store.state), now, now + 120)[0]["id"], "boat")
	var seen: Dictionary = CalendarModule.project(store.state, {"id": "ana", "role": "player"})["events"]
	assert_eq(seen.keys(), ["fest"], "secret events stay with the DM")
	assert_ok(run(CalendarModule.SET_TIME, {"year": 1247, "month": 9, "day": 1}))
	var next_fest := CalendarMath.next_time(def, CalendarModule.events(store.state)["fest"], CalendarModule.now(store.state))
	assert_eq(CalendarMath.date(def, next_fest)["year"], 1248, "yearly events come round again")


func test_durations_in_plain_words() -> void:
	assert_eq(CalendarMath.describe_duration(45), "45 minutes")
	assert_eq(CalendarMath.describe_duration(60), "1 hour")
	assert_eq(CalendarMath.describe_duration(1440 + 61), "1 day, 1 hour and 1 minute")
	assert_eq(CalendarMath.describe_duration(0), "no time")


func test_travel_time_by_pace() -> void:
	var t := CalendarMath.travel(24, "normal")
	assert_eq([t["days"], t["hours"], t["minutes"]], [1, 0, 0], "24 miles is one normal day")
	assert_eq(t["world_minutes"], 480, "a single day of travel ends that evening")
	t = CalendarMath.travel(50, "normal")
	assert_eq([t["days"], t["hours"], t["minutes"]], [2, 0, 40])
	assert_eq(t["world_minutes"], 2 * 1440 + 40)
	assert_has(t["text"], "50 miles at a normal pace: 2 days and 40 minutes")
	t = CalendarMath.travel(30, "fast")
	assert_eq(t["days"], 1)
	t = CalendarMath.travel(9, "slow")
	assert_eq([t["days"], t["hours"]], [0, 4], "slow is 2 miles an hour")
	assert_eq(CalendarMath.travel(18, "slow")["miles_per_day"], 18)
