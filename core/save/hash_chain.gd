class_name HashChain
extends RefCounted
## SHA-256 (through HashingContext) for the journal's hash chain and for file checksums (Phase 2.3).
##
## Each journal line stores the hash of the line before it (`prev`) and its own `hash`, so one changed
## byte anywhere is caught, and pinned to the exact line, when the chain is checked.

## The `prev` of a campaign's very first action.
const GENESIS := "0000000000000000000000000000000000000000000000000000000000000000"


static func sha256_text(text: String) -> String:
	return sha256_bytes(text.to_utf8_buffer())


static func sha256_bytes(bytes: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	if not bytes.is_empty():  # HashingContext refuses an empty chunk
		ctx.update(bytes)
	return ctx.finish().hex_encode()


static func is_hash(text: String) -> bool:
	if text.length() != 64:
		return false
	for ch: String in text:
		if not "0123456789abcdef".contains(ch):
			return false
	return true
