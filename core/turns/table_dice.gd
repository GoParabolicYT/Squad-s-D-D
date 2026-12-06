class_name TableDice
extends RefCounted
## The hosted table's one dice host, for rolls made outside the battle and the turn desk (chat's /r, random
## tables): NetService sets it while the DM's table is open, so every such roll on the DM's PC comes from the
## same committed, receipted sequence as everything else (HostSession.dice). Without a table (tests, solo
## prep) callers keep their own fallback. Cleared when the table closes, so nothing outlives it.

static var _host: DiceHost = null


static func use(host: DiceHost) -> void:
	_host = host


static func clear() -> void:
	_host = null


static func active() -> bool:
	return _host != null


## One fair die, 1..sides, from the table's dice host (commit, then roll). 0 when no table is open.
static func die(sides: int) -> int:
	if _host == null or sides < 1:
		return 0
	var c := _host.commit()
	var r := _host.roll_notation("1d%d" % sides, int(c["nonce"]))
	return int((r.value as Dictionary).get("total", 0)) if r.ok else 0
