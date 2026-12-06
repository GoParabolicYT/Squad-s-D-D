class_name VaultUi
extends RefCounted
## Shared bits for the Vault's screens: finding the Vault service, and showing times and sizes the way
## people say them ("Today at 21:40", "2.4 MB").


## The `Vault` autoload. Screens look it up (instead of naming the autoload) so they also run in previews
## and tests before it's registered; then a private one is made.
static func vault(tree: SceneTree) -> VaultService:
	var found := tree.root.get_node_or_null("Vault")
	if found is VaultService:
		return found
	var v := VaultService.new()
	v.name = "Vault"
	tree.root.add_child(v)
	return v


static func local_dict(ms: int) -> Dictionary:
	var bias := int(Time.get_time_zone_from_system().get("bias", 0)) * 60
	return Time.get_datetime_dict_from_unix_time(int(ms / 1000.0) + bias)


static func clock_time(ms: int) -> String:
	var t := local_dict(ms)
	return "%02d:%02d" % [int(t["hour"]), int(t["minute"])]


## "Today at 21:40", "Yesterday at 19:05", "Tue 2 Dec at 20:00", "14 Mar 2025".
static func when(ms: int, now_ms: int = -1) -> String:
	if ms <= 0:
		return "never"
	var now := now_ms if now_ms >= 0 else int(Time.get_unix_time_from_system() * 1000.0)
	var t := local_dict(ms)
	var n := local_dict(now)
	var day := _day_number(t)
	var today := _day_number(n)
	if day == today:
		return "today at %s" % clock_time(ms)
	if day == today - 1:
		return "yesterday at %s" % clock_time(ms)
	var months := ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
	var days := ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
	var month := String(months[int(t["month"]) - 1])
	if today - day < 7 and day < today:
		return "%s %d %s at %s" % [days[int(t["weekday"])], int(t["day"]), month, clock_time(ms)]
	if int(t["year"]) == int(n["year"]):
		return "%d %s at %s" % [int(t["day"]), month, clock_time(ms)]
	return "%d %s %d" % [int(t["day"]), month, int(t["year"])]


static func _day_number(t: Dictionary) -> int:
	return int(Time.get_unix_time_from_datetime_dict({"year": t["year"], "month": t["month"], "day": t["day"], "hour": 0, "minute": 0, "second": 0}) / 86400)


## "820 bytes", "30 KB", "2.4 MB", "1.2 GB".
static func size(bytes: int) -> String:
	if bytes < 1000:
		return "%d bytes" % bytes
	if bytes < 1_000_000:
		return "%d KB" % roundi(bytes / 1000.0)
	if bytes < 1_000_000_000:
		return "%.1f MB" % (bytes / 1_000_000.0)
	return "%.1f GB" % (bytes / 1_000_000_000.0)


static func plural(n: int, one: String, many: String = "") -> String:
	return "%d %s" % [n, one if n == 1 else (many if not many.is_empty() else one + "s")]


## Leaf values of a state, flattened to "path: value" pairs, sorted: for previews and comparisons.
static func flatten(v: Variant, path: String = "", out: Dictionary = {}) -> Dictionary:
	if v is Dictionary:
		var d: Dictionary = v
		if d.is_empty() and not path.is_empty():
			out[path] = "(empty)"
		for k: Variant in d:
			flatten(d[k], ("%s / %s" % [path, k]) if not path.is_empty() else String(k), out)
	elif v is Array and (v as Array).size() > 8:
		out[path] = "%d items" % (v as Array).size()
	elif v is Array:
		var a: Array = v
		if a.is_empty():
			out[path] = "(none)"
		for i in range(a.size()):
			flatten(a[i], "%s / %d" % [path, i + 1], out)
	else:
		out[path] = JSON.stringify(v) if v is String else str(v)
	return out
