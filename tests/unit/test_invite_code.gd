extends TestCase
## Join codes (core/net/invite_code.gd, docs/adr/0007-self-hosted-no-third-party.md). The expected codes
## below were computed by a separate Python implementation of the same format.

const SECRET := [0x4c, 0x41, 0x4e, 0x54]


func _code(address: String, port: int = InviteCode.DEFAULT_PORT) -> InviteCode:
	var r := InviteCode.create(address, port, PackedByteArray(SECRET))
	assert_ok(r, "create %s" % address)
	return r.value


func test_the_documented_example_is_a_real_code() -> void:
	assert_eq(_code("203.0.113.7").text(), InviteCode.EXAMPLE)
	assert_eq(InviteCode.EXAMPLE, "235G-0W87-9H0M-WN10")


func test_codes_match_the_reference_implementation() -> void:
	assert_eq(_code("203.0.113.7", 24464).text(), "2B5G-0W87-BY84-RGAE-AG90", "custom port")
	assert_eq(_code("2001:db8::7").text(), "24G0-23DR-0000-0000-0000-0000-003M-RGAE-AKNG", "IPv6")


func test_a_code_reads_back_to_the_same_address_port_and_secret() -> void:
	for case: Array in [["203.0.113.7", InviteCode.DEFAULT_PORT], ["192.168.1.20", 24464], ["2001:db8::7", InviteCode.DEFAULT_PORT], ["::1", 1]]:
		var original := _code(case[0], case[1])
		var r := InviteCode.parse(original.text())
		assert_ok(r, "parse %s" % [case])
		if r.ok:
			var back: InviteCode = r.value
			assert_eq(back.host, original.host)
			assert_eq(back.port, original.port)
			assert_eq(back.secret, PackedByteArray(SECRET))


func test_the_shortest_code_is_four_groups_of_four() -> void:
	var t := _code("203.0.113.7").text()
	assert_eq(t.length(), 19)
	assert_eq(t.split("-").size(), 4)


func test_addresses_are_tidied() -> void:
	assert_eq(_code("[2001:DB8:0:0:0:0:0:7]").host, "2001:db8::7")
	assert_eq(_code("fe80::1%eth0").host, "fe80::1")
	assert_eq(_code("::ffff:203.0.113.7").host, "203.0.113.7", "an IPv4-mapped address is IPv4")
	assert_false(_code("203.0.113.7").is_ipv6())


func test_reading_is_forgiving() -> void:
	var expected := InviteCode.EXAMPLE
	for typed: String in ["235g-0w87-9h0m-wn10", "235G 0W87 9H0M WN10", "235G0W879H0MWN10", "  235G-0W87-9HOM-WNIO  ", "235G-0W87-9H0M-WNl0"]:
		var r := InviteCode.parse(typed)
		assert_ok(r, typed)
		if r.ok:
			var c: InviteCode = r.value
			assert_eq(c.text(), expected, typed)


func test_every_single_mistyped_character_is_caught() -> void:
	var plain := InviteCode.EXAMPLE.replace("-", "")
	var missed := PackedStringArray()
	for i in range(plain.length()):
		for ch in InviteCode.ALPHABET:
			if ch == plain[i]:
				continue
			var typo := plain.substr(0, i) + ch + plain.substr(i + 1)
			if InviteCode.parse(typo).ok:
				missed.append(typo)
	assert_eq(missed, PackedStringArray())


func test_missing_or_extra_characters_are_caught() -> void:
	var plain := InviteCode.EXAMPLE.replace("-", "")
	for i in range(plain.length()):
		assert_false(InviteCode.parse(plain.substr(0, i) + plain.substr(i + 1)).ok, "missing %d" % i)
		assert_false(InviteCode.parse(plain.substr(0, i) + "7" + plain.substr(i)).ok, "extra at %d" % i)


func test_bad_input_gets_a_plain_reason() -> void:
	assert_err(InviteCode.parse(""), &"empty")
	assert_err(InviteCode.parse("235G-0W87"), &"too_short")
	assert_err(InviteCode.parse("235G-0W87-9H0M-WN1!"), &"bad_character")
	assert_err(InviteCode.parse("235G-0W87-9H0M-WN11"), &"typo")
	var r := InviteCode.parse("235G-0W87-9H0M-WN11")
	assert_true(r.message.contains("Copy it again"), "says what to do next")


func test_a_code_from_a_newer_lantern_says_so() -> void:
	var bytes := PackedByteArray([0x20, 203, 0, 113, 7, 1, 2, 3, 4])
	bytes.append(InviteCode.crc8(bytes))
	assert_err(InviteCode.parse(InviteCode._to_base32(bytes)), &"newer_version")


func test_the_code_is_found_inside_a_pasted_invite() -> void:
	var c := _code("203.0.113.7")
	for pasted: String in [c.invite_message(), "code: %s" % c.text(), "here you go %s thanks!" % c.text().replace("-", "")]:
		var r := InviteCode.read(pasted)
		assert_ok(r, pasted)
		if r.ok:
			var back: InviteCode = r.value
			assert_eq(back.text(), c.text())


func test_text_without_a_code_is_explained() -> void:
	assert_err(InviteCode.read("hey are we playing tonight? bring snacks and your character sheet please"), &"not_found")
	assert_err(InviteCode.read("235G-0W87-9H0M-WN11"), &"typo", "a short paste keeps the precise reason")


func test_the_invite_tells_a_new_player_every_step() -> void:
	var msg := _code("203.0.113.7").invite_message()
	assert_true(msg.contains("Install Lantern"))
	assert_true(msg.contains("Join a game"))
	assert_true(msg.contains(InviteCode.EXAMPLE))


func test_creating_a_code_checks_its_input() -> void:
	assert_err(InviteCode.create("not an address"), &"bad_address")
	assert_err(InviteCode.create("203.0.113.7", 0), &"bad_port")
	assert_err(InviteCode.create("203.0.113.7", 70000), &"bad_port")
	assert_err(InviteCode.create("203.0.113.7", 24850, PackedByteArray([1, 2])), &"bad_secret")
	var fresh := InviteCode.create("203.0.113.7")
	assert_ok(fresh)
	if fresh.ok:
		var c: InviteCode = fresh.value
		assert_eq(c.secret.size(), InviteCode.SECRET_SIZE, "a fresh random secret")
