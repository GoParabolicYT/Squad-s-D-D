class_name CombatRewind
extends RefCounted
## Rewinding the fight to a log line (Phase 8): the store's own undo, run once for every step since that line,
## newest first. There is no second history: a rewind is plain undos, so redo brings the steps back.
##
##   var plan := CombatRewind.plan(store, entry["tx"])   # what would be undone, for the confirm dialog
##   CombatRewind.run(plan.value, undo_callable)          # undo_callable: func() -> Result (Store.undo)

## The steps that undoing back to (and including) transaction `tx` would undo, newest first.
## Value: {"count": int, "labels": PackedStringArray}. Fails when that step is already undone or unknown.
static func plan(store: StateStore, tx: String) -> Result:
	var txs := store.transactions()
	var at := -1
	for i in txs.size():
		if String(txs[i]["tx"]) == tx:
			at = i
			break
	if at < 0:
		return Result.fail(&"unknown", "That step isn't in this table's history any more.")
	if bool(txs[at]["undone"]):
		return Result.fail(&"undone", "That step has already been undone.")
	var labels := PackedStringArray()
	for i in range(txs.size() - 1, at - 1, -1):
		if not bool(txs[i]["undone"]):
			labels.append(store.describe_tx(txs[i]))
	return Result.success({"count": labels.size(), "labels": labels})


## The confirm dialog's message: "This undoes 3 steps, newest first: ...".
static func message(p: Dictionary) -> String:
	var labels: PackedStringArray = p.get("labels", PackedStringArray())
	var shown := PackedStringArray()
	for i in mini(labels.size(), 12):
		shown.append("• " + labels[i])
	if labels.size() > 12:
		shown.append("• …and %d more" % (labels.size() - 12))
	return "This undoes %d step%s, newest first:\n%s\n\nRedo brings them back." % [labels.size(), "" if labels.size() == 1 else "s", "\n".join(shown)]


## Runs the undos. Stops at the first refusal and returns it (the steps undone so far stay undone; Redo
## brings them back). Value: how many were undone.
static func run(p: Dictionary, undo: Callable) -> Result:
	var n := int(p.get("count", 0))
	for i in n:
		var r: Variant = undo.call()
		if r is Result and not (r as Result).ok:
			return Result.fail((r as Result).code, "Rewound %d of %d steps, then: %s" % [i, n, (r as Result).message], {"done": i})
	return Result.success(n)
