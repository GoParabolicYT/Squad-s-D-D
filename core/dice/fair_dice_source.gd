class_name FairDiceSource
extends DiceSource
## The host's dice (Phase 6.2): a stream of HMAC-SHA256 blocks keyed by a secret server seed, turned into die
## values with rejection sampling so every face is exactly equally likely.
##
## Block k = HMAC-SHA256(key = seed, message = "lantern-dice-v1|<client seed>|<nonce>|<k>"). Each block gives
## eight 32-bit numbers (big-endian). For a die with `s` sides, a number x is used only when
## x < floor(2^32 / s) * s, and then the die shows (x mod s) + 1; otherwise the next number is taken. Anyone who
## learns the seed afterwards can recompute every die (DiceFairness.verify).

const DOMAIN := "lantern-dice-v1"
const TWO_32 := 4294967296

var _key: PackedByteArray
var _prefix: String
var _block := 0
var _buffer := PackedByteArray()
var _offset := 0
var _crypto := Crypto.new()


func _init(seed_bytes: PackedByteArray, nonce: int, client_seed: String = "") -> void:
	_key = seed_bytes
	_prefix = "%s|%s|%d|" % [DOMAIN, client_seed, nonce]


func _draw(sides: int) -> int:
	var limit := (TWO_32 / sides) * sides
	while true:
		var x := _next_u32()
		if x < limit:
			return (x % sides) + 1
	return 1


func _next_u32() -> int:
	if _offset + 4 > _buffer.size():
		_buffer = _crypto.hmac_digest(HashingContext.HASH_SHA256, _key, (_prefix + str(_block)).to_utf8_buffer())
		_block += 1
		_offset = 0
	var x := (_buffer[_offset] << 24) | (_buffer[_offset + 1] << 16) | (_buffer[_offset + 2] << 8) | _buffer[_offset + 3]
	_offset += 4
	return x
