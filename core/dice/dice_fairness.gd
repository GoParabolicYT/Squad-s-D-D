class_name DiceFairness
extends RefCounted
## Fairness receipts (Phase 6.2): commit-reveal, so anyone can check that no roll was changed after the fact.
##
## 1. Before a roll the host draws a fresh 32-byte secret seed (Crypto.generate_random_bytes) and publishes only
##    commitment = SHA-256("lantern-dice-v1|commit|<seed hex>|<nonce>").
## 2. The roller may add a client seed (any text), so the host couldn't have picked a lucky seed in advance.
## 3. The host rolls with FairDiceSource(seed, nonce, client seed) and publishes the result with the seed revealed.
## 4. verify() recomputes the commitment and every die from the seed; any change shows up.
##
## A receipt is a plain Dictionary (schema: core/dice/schemas/dice_receipt.schema.json):
##   {"v": 1, "scheme": "lantern-dice-v1", "nonce": 7, "commitment": "<64 hex>", "client_seed": "",
##    "seed": "<64 hex, empty until revealed>", "notation": "2d20kh1 + 5[Dex]", "draws": [[20, 17], [20, 4]], "total": 22}

const VERSION := 1
const SCHEME := "lantern-dice-v1"
const SEED_BYTES := 32


static func new_seed() -> PackedByteArray:
	return Crypto.new().generate_random_bytes(SEED_BYTES)


## The SHA-256 commitment for a seed (hex) and nonce, as 64 lowercase hex characters.
static func commitment(seed_hex: String, nonce: int) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(("%s|commit|%s|%d" % [SCHEME, seed_hex.to_lower(), nonce]).to_utf8_buffer())
	return ctx.finish().hex_encode()


## A full receipt for a finished roll.
static func make_receipt(seed: PackedByteArray, nonce: int, client_seed: String, notation: String, draws: Array, total: int) -> Dictionary:
	var seed_hex := seed.hex_encode()
	return {
		"v": VERSION, "scheme": SCHEME, "nonce": nonce, "commitment": commitment(seed_hex, nonce),
		"client_seed": client_seed, "seed": seed_hex, "notation": notation, "draws": draws.duplicate(true), "total": total,
	}


## Checks a revealed receipt. Success value: {"dice": number of dice checked, "total": int}. Failures say what
## doesn't match, in plain English.
static func verify(receipt: Dictionary) -> Result:
	var r: Dictionary = JsonUtil.restore_ints(receipt)
	for key: String in ["nonce", "commitment", "seed", "draws"]:
		if not r.has(key):
			return Result.fail(&"incomplete", "This receipt is missing its \"%s\", so it can't be checked." % key)
	if int(r.get("v", VERSION)) != VERSION or String(r.get("scheme", SCHEME)) != SCHEME:
		return Result.fail(&"unknown_scheme", "This receipt was made by a different version of Lantern's dice and can't be checked here.")
	var seed_hex := String(r["seed"]).to_lower()
	if seed_hex.is_empty():
		return Result.fail(&"not_revealed", "This roll's secret hasn't been revealed yet, so it can't be checked.")
	if seed_hex.length() != SEED_BYTES * 2 or not seed_hex.is_valid_hex_number():
		return Result.fail(&"bad_seed", "The revealed secret isn't in the right format.")
	if typeof(r["nonce"]) != TYPE_INT:
		return Result.fail(&"bad_nonce", "The receipt's roll number isn't a whole number.")
	var nonce: int = r["nonce"]
	if commitment(seed_hex, nonce) != String(r["commitment"]).to_lower():
		return Result.fail(&"commitment_mismatch", "The revealed secret doesn't match the promise the host published before the roll. This roll may have been changed.")
	var client_seed := String(r.get("client_seed", ""))
	var source := FairDiceSource.new(seed_hex.hex_decode(), nonce, client_seed)
	var draws: Array = r["draws"]
	for i in range(draws.size()):
		var pair: Variant = draws[i]
		if not (pair is Array) or (pair as Array).size() != 2:
			return Result.fail(&"bad_draw", "Die %d in the receipt isn't in the right format." % (i + 1))
		var sides := int((pair as Array)[0])
		var claimed := int((pair as Array)[1])
		if sides < 1 or sides > DiceNotation.MAX_SIDES:
			return Result.fail(&"bad_draw", "Die %d in the receipt has an impossible number of sides." % (i + 1))
		var actual := source.roll(sides)
		if actual != claimed:
			return Result.fail(&"die_mismatch", "Die %d (a d%d) should show %d, but the receipt says %d. This roll was changed." % [i + 1, sides, actual, claimed], {"index": i, "expected": actual, "claimed": claimed})
	var notation := String(r.get("notation", ""))
	var total := 0
	if not notation.is_empty():
		var replay := DiceRoller.new(FairDiceSource.new(seed_hex.hex_decode(), nonce, client_seed))
		var rolled := replay.roll(notation)
		if not rolled.ok:
			return Result.fail(&"bad_notation", "The receipt's dice (%s) can't be rolled: %s" % [notation, rolled.message])
		if replay.source.draws.size() != draws.size():
			return Result.fail(&"draw_count_mismatch", "Rolling %s takes %d dice, but the receipt lists %d. This roll was changed." % [notation, replay.source.draws.size(), draws.size()])
		total = int((rolled.value as Dictionary)["total"])
		if r.has("total") and int(r["total"]) != total:
			return Result.fail(&"total_mismatch", "The dice add up to %d, but the receipt says %d. This roll was changed." % [total, int(r["total"])], {"expected": total, "claimed": int(r["total"])})
	return Result.success({"dice": draws.size(), "total": total})


## The public half of a receipt (no seed): what the host sends before the roll.
static func redact(receipt: Dictionary) -> Dictionary:
	var out := receipt.duplicate(true)
	out["seed"] = ""
	return out
