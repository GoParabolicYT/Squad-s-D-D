class_name DiceHost
extends RefCounted
## The host's dice (Phase 6.2): only the DM's machine rolls. Clients never see a seed before the roll.
##
##   var c := host.commit()                    # publish c ({"nonce", "commitment"}) with the roll prompt
##   var r := host.roll(request, c["nonce"])    # later, when the player clicks ROLL: a RollResult whose receipt
##                                              # reveals the seed; anyone can DiceFairness.verify() it
## roll_now() does both at once, for solo prep and quick rolls.
##
## `rolled` fires for every finished RollResult (the 3D dice tray and the roll log on the DM's PC listen).

signal rolled(result: RollResult)

var next_nonce := 1
var _secrets: Dictionary[int, PackedByteArray] = {}


## Commits to a fresh secret for one roll. Returns {"nonce": int, "commitment": String}.
func commit() -> Dictionary:
	var nonce := next_nonce
	next_nonce += 1
	var seed := DiceFairness.new_seed()
	_secrets[nonce] = seed
	return {"nonce": nonce, "commitment": DiceFairness.commitment(seed.hex_encode(), nonce)}


func is_pending(nonce: int) -> bool:
	return _secrets.has(nonce)


## Rolls a request with a committed secret (each secret is used once). Value: RollResult.
func roll(request: RollRequest, nonce: int, client_seed: String = "") -> Result:
	if not _secrets.has(nonce):
		return Result.fail(&"unknown_commitment", "That roll was already made or never prepared. Ask for the roll again.")
	var seed: PackedByteArray = _secrets[nonce]
	_secrets.erase(nonce)
	var source := FairDiceSource.new(seed, nonce, client_seed)
	var r := RollResult.resolve(request, source)
	if not r.ok:
		return r
	var result: RollResult = r.value
	result.receipt = DiceFairness.make_receipt(seed, nonce, client_seed, result.notation, source.draws, result.total)
	rolled.emit(result)
	return r


## Plain notation with a committed secret. Value: the DiceRoller outcome plus "receipt".
func roll_notation(text: String, nonce: int, client_seed: String = "") -> Result:
	if not _secrets.has(nonce):
		return Result.fail(&"unknown_commitment", "That roll was already made or never prepared. Ask for the roll again.")
	var seed: PackedByteArray = _secrets[nonce]
	var source := FairDiceSource.new(seed, nonce, client_seed)
	var r := DiceRoller.new(source).roll(text)
	if not r.ok:
		return r  # the secret stays unused, so the player can fix the text and roll again
	_secrets.erase(nonce)
	var outcome: Dictionary = r.value
	outcome["receipt"] = DiceFairness.make_receipt(seed, nonce, client_seed, String(outcome["notation"]), source.draws, int(outcome["total"]))
	return r


## Commit and roll in one step. Value: RollResult.
func roll_now(request: RollRequest, client_seed: String = "") -> Result:
	var c := commit()
	return roll(request, int(c["nonce"]), client_seed)


## Forgets an unused commitment (a prompt was cancelled).
func cancel(nonce: int) -> void:
	_secrets.erase(nonce)
