extends TestCase
## Host RNG and fairness receipts (Phase 6.2), plus statistical sanity of the dice.

const SEED_HEX := "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f"


func test_commitment_is_sha256_of_seed_and_nonce() -> void:
	var c := DiceFairness.commitment(SEED_HEX, 7)
	assert_eq(c.length(), 64)
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(("lantern-dice-v1|commit|%s|7" % SEED_HEX).to_utf8_buffer())
	assert_eq(c, ctx.finish().hex_encode())
	assert_ne(DiceFairness.commitment(SEED_HEX, 8), c, "the nonce changes the commitment")


func test_fair_source_is_repeatable_from_the_seed() -> void:
	var a := FairDiceSource.new(SEED_HEX.hex_decode(), 1, "")
	var b := FairDiceSource.new(SEED_HEX.hex_decode(), 1, "")
	var c := FairDiceSource.new(SEED_HEX.hex_decode(), 1, "player-salt")
	var same := true
	var differs := false
	for i in range(50):
		var va := a.roll(20)
		same = same and va == b.roll(20)
		differs = differs or va != c.roll(20)
	assert_true(same, "same seed, nonce and client seed give the same dice")
	assert_true(differs, "a client seed changes the dice")


func test_host_receipts_verify() -> void:
	var host := DiceHost.new()
	var c := host.commit()
	assert_eq(String(c["commitment"]).length(), 64)
	assert_true(host.is_pending(int(c["nonce"])))
	var req := RollRequest.new(&"attack", "Longsword").add_modifier("Str", 3).add_modifier("prof", 2).add_advantage("Reckless Attack")
	var r := host.roll(req, int(c["nonce"]), "click-1234")
	assert_ok(r)
	var res: RollResult = r.value
	assert_eq(String(res.receipt["commitment"]), String(c["commitment"]), "the receipt keeps the published commitment")
	assert_eq(String(res.receipt["seed"]).length(), 64, "the seed is revealed")
	var v := DiceFairness.verify(res.receipt)
	assert_ok(v)
	assert_eq(int((v.value as Dictionary)["total"]), res.total)
	assert_eq(int((v.value as Dictionary)["dice"]), 2, "advantage draws two d20s")
	assert_false(host.is_pending(int(c["nonce"])))
	assert_err(host.roll(req, int(c["nonce"])), &"unknown_commitment", "a secret is used once")


func test_receipts_survive_json() -> void:
	var host := DiceHost.new()
	var r := host.roll_now(RollRequest.new(&"damage", "Fireball", "8d6[fire]"))
	assert_ok(r)
	var res: RollResult = r.value
	var wire: Dictionary = JsonUtil.parse(JsonUtil.stringify(res.receipt)).value
	assert_ok(DiceFairness.verify(wire))
	var schema: Dictionary = DiceSchema.load_schema("res://core/dice/schemas/dice_receipt.schema.json").value
	assert_eq(DiceSchema.check(wire, schema), PackedStringArray())


func test_tampering_is_caught() -> void:
	var host := DiceHost.new()
	var res: RollResult = host.roll_now(RollRequest.new(&"skill", "Stealth").add_modifier("Dex", 4)).value
	var good := res.receipt
	assert_ok(DiceFairness.verify(good))

	var changed_die := good.duplicate(true)
	var draws: Array = changed_die["draws"]
	var first: Array = draws[0]
	first[1] = 20 if int(first[1]) != 20 else 19
	assert_err(DiceFairness.verify(changed_die), &"die_mismatch")

	var changed_total := good.duplicate(true)
	changed_total["total"] = int(good["total"]) + 1
	assert_err(DiceFairness.verify(changed_total), &"total_mismatch")

	var other_seed := good.duplicate(true)
	other_seed["seed"] = DiceFairness.new_seed().hex_encode()
	assert_err(DiceFairness.verify(other_seed), &"commitment_mismatch", "a different secret breaks the promise")

	var other_salt := good.duplicate(true)
	other_salt["client_seed"] = "not what the player sent"
	var salted := DiceFairness.verify(other_salt)
	assert_true(not salted.ok, "changing the client seed changes the dice")

	var hidden := DiceFairness.redact(good)
	assert_err(DiceFairness.verify(hidden), &"not_revealed")

	var bigger := good.duplicate(true)
	bigger["notation"] = "1d20 + 5[Dex]"
	assert_err(DiceFairness.verify(bigger), &"total_mismatch")

	var missing := good.duplicate(true)
	missing.erase("draws")
	assert_err(DiceFairness.verify(missing), &"incomplete")


func test_notation_rolls_through_the_host() -> void:
	var host := DiceHost.new()
	var c := host.commit()
	assert_err(host.roll_notation("4d6x", int(c["nonce"])), &"bad_option")
	assert_true(host.is_pending(int(c["nonce"])), "a typo doesn't burn the secret")
	var r := host.roll_notation("4d6kh3", int(c["nonce"]))
	assert_ok(r)
	var receipt: Dictionary = (r.value as Dictionary)["receipt"]
	assert_eq((receipt["draws"] as Array).size(), 4)
	assert_ok(DiceFairness.verify(receipt))


func test_d20_distribution_is_flat() -> void:
	# Chi-square over 20 000 rolls; 19 degrees of freedom, p = 0.001 critical value is 43.82. Fixed seeds keep it stable.
	for source: DiceSource in [SeededDiceSource.new(12345), FairDiceSource.new(SEED_HEX.hex_decode(), 99, "")]:
		var counts: Array[int] = []
		counts.resize(21)
		var n := 20000
		for i in range(n):
			counts[source.roll(20)] += 1
		var expected := n / 20.0
		var chi := 0.0
		for face in range(1, 21):
			chi += pow(counts[face] - expected, 2) / expected
		assert_true(chi < 43.82, "%s: chi-square %.1f is under 43.82" % [source.get_script().resource_path.get_file(), chi])
		assert_eq(counts[0], 0, "never 0")


func test_rejection_sampling_handles_awkward_sizes() -> void:
	var source := FairDiceSource.new(SEED_HEX.hex_decode(), 5, "")
	var seen := {}
	for i in range(3000):
		var v := source.roll(7)
		seen[v] = true
		if v < 1 or v > 7:
			fail("d7 rolled %d" % v)
			break
	assert_eq(seen.size(), 7, "every face of a d7 turns up")
	var d3 := 0
	for i in range(300):
		d3 = maxi(d3, source.roll(3))
	assert_eq(d3, 3)


func test_four_d6_keep_three_averages_about_12_24() -> void:
	var roller := DiceRoller.new(SeededDiceSource.new(777))
	var tree: Dictionary = DiceNotation.parse("4d6kh3").value
	var sum := 0
	var n := 12000
	for i in range(n):
		sum += int((roller.evaluate(tree).value as Dictionary)["total"])
	var mean := float(sum) / n
	assert_almost(mean, 12.2446, 0.1, "mean of 4d6kh3")


func test_advantage_shifts_the_mean() -> void:
	var roller := DiceRoller.new(SeededDiceSource.new(31))
	var sum := 0
	var n := 6000
	for i in range(n):
		sum += int((roller.roll("adv").value as Dictionary)["total"])
	assert_almost(float(sum) / n, 13.825, 0.25, "2d20kh1 averages 13.825")
