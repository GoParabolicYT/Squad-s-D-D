class_name Ids
extends RefCounted
## Sortable unique ids: 48 bits of Unix milliseconds + 80 random bits, in Crockford base32 (the ULID layout).
##
## Sorting ids as plain strings sorts them by creation time, so journals, history and logs line up without a
## separate counter. Ids made within the same millisecond still sort in creation order: the random part counts
## up instead of being redrawn. An optional prefix keeps logs readable: "evt_01JEX3Q...".

const ALPHABET := "0123456789ABCDEFGHJKMNPQRSTVWXYZ"
const BODY_LENGTH := 26
const RANDOM_BYTES := 10

static var _crypto: Crypto = Crypto.new()
static var _last_ms: int = -1
static var _last_rand: PackedByteArray = PackedByteArray()


## A new id, e.g. Ids.make("evt_").
static func make(prefix: String = "") -> String:
	var ms := int(Time.get_unix_time_from_system() * 1000.0)
	var rand: PackedByteArray
	if ms <= _last_ms and _last_rand.size() == RANDOM_BYTES:
		ms = _last_ms  # same millisecond, or the clock stepped back: count up to keep the order
		rand = _increment(_last_rand)
		if rand.is_empty():  # 2^80 ids in one millisecond: move to the next one
			ms += 1
			rand = _crypto.generate_random_bytes(RANDOM_BYTES)
	else:
		rand = _crypto.generate_random_bytes(RANDOM_BYTES)
	_last_ms = ms
	_last_rand = rand
	return prefix + encode(ms, rand)


## The id for a given time and random part. Pure: tests use it to pin ids.
static func encode(ms: int, rand: PackedByteArray) -> String:
	assert(rand.size() == RANDOM_BYTES)
	var out := ""
	for i in range(10):  # 48-bit time in 10 characters (50 bits)
		out += ALPHABET[(ms >> (5 * (9 - i))) & 31]
	for half in range(2):  # 80 random bits as two 40-bit groups of 8 characters
		var v := 0
		for b in range(5):
			v = (v << 8) | rand[half * 5 + b]
		for i in range(8):
			out += ALPHABET[(v >> (5 * (7 - i))) & 31]
	return out


## When the id was made, in Unix milliseconds (-1 if it isn't one of ours).
static func time_of(id: String) -> int:
	if id.length() < BODY_LENGTH:
		return -1
	var body := id.substr(id.length() - BODY_LENGTH, 10)
	var ms := 0
	for i in range(10):
		var d := ALPHABET.find(body[i])
		if d < 0:
			return -1
		ms = (ms << 5) | d
	return ms


static func is_valid(id: String, prefix: String = "") -> bool:
	if not id.begins_with(prefix) or id.length() != prefix.length() + BODY_LENGTH:
		return false
	for ch: String in id.substr(prefix.length()):
		if ALPHABET.find(ch) < 0:
			return false
	return true


## Adds one to a big-endian byte string; empty when it overflows.
static func _increment(bytes: PackedByteArray) -> PackedByteArray:
	var out := bytes.duplicate()
	for i in range(out.size() - 1, -1, -1):
		if out[i] < 255:
			out[i] += 1
			return out
		out[i] = 0
	return PackedByteArray()
