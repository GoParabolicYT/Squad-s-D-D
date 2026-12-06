class_name ModelSeal
extends RefCounted
## A campaign model sealed for the network (ModelShare): the DM's .glb encrypted with AES-256-CBC, wrapped
## in a small, valid glTF file, so the existing asset transfer (core/net/assets) carries and caches it like
## any other model while it means nothing to whoever holds it without the key.
##
##   var s := ModelSeal.seal(glb_bytes, secret)   # {"bytes": the sealed .glb, "key": "<64 hex>"}
##   var glb := ModelSeal.open(s["bytes"], s["key"])   # the DM's .glb again, or empty on any problem
##
## The key and the IV come from the DM's secret and the model's own sha256 (HMAC-SHA256), so the same model
## seals to the same bytes every session: a player's cache, kept by the sealed file's sha256, is reused next
## time. Without the key (it only travels inside a visible token, through the spoiler firewall) the file is
## an empty glTF scene: opened in the game or in a 3D program it shows nothing.
##
## Sealed .glb layout: the 12-byte glTF header, a JSON chunk ({"asset", "buffers", "extras":
## {"lantern_sealed": 1}}) and a BIN chunk holding MAGIC, the model's size (u64), the IV (16), a tag (32:
## HMAC-SHA256 of IV + ciphertext, so a wrong key or a damaged file is refused, never half-read) and the
## ciphertext (PKCS#7 padded).

const MAGIC := "LNTSEAL1"
const KEY_BYTES := 32
const _GLTF := 0x46546C67
const _JSON := 0x4E4F534A
const _BIN := 0x004E4942
const _HEAD := 8 + 8 + 16 + 32


## Seals `glb` (a binary glTF) with a key derived from `secret`. Value: {"bytes", "key"} ({} when `glb`
## isn't a binary glTF or `secret` is too short).
static func seal(glb: PackedByteArray, secret: PackedByteArray) -> Dictionary:
	if not is_glb(glb) or secret.size() < 16:
		return {}
	var plain_sha := sha256_hex(glb)
	var key := Crypto.new().hmac_digest(HashingContext.HASH_SHA256, secret, ("lantern-model-key:" + plain_sha).to_utf8_buffer())
	var iv := Crypto.new().hmac_digest(HashingContext.HASH_SHA256, secret, ("lantern-model-iv:" + plain_sha).to_utf8_buffer()).slice(0, 16)
	var padded := glb.duplicate()
	var pad := 16 - (padded.size() % 16)
	for _i in range(pad):
		padded.append(pad)
	var aes := AESContext.new()
	if aes.start(AESContext.MODE_CBC_ENCRYPT, key, iv) != OK:
		return {}
	var cipher := aes.update(padded)
	aes.finish()
	var payload := PackedByteArray()
	payload.append_array(MAGIC.to_ascii_buffer())
	var size := PackedByteArray()
	size.resize(8)
	size.encode_u64(0, glb.size())
	payload.append_array(size)
	payload.append_array(iv)
	payload.append_array(_tag(key, iv, cipher))
	payload.append_array(cipher)
	return {"bytes": _wrap(payload), "key": key.hex_encode()}


## The model inside `sealed`, or an empty array when it isn't a sealed model, the key is wrong, or anything
## doesn't add up.
static func open(sealed: PackedByteArray, key_hex: String) -> PackedByteArray:
	var payload := payload_of(sealed)
	if payload.size() < _HEAD + 16 or key_hex.length() != KEY_BYTES * 2:
		return PackedByteArray()
	var key := key_hex.hex_decode()
	var size := payload.decode_u64(8)
	var iv := payload.slice(16, 32)
	var cipher := payload.slice(_HEAD)
	if key.size() != KEY_BYTES or cipher.size() % 16 != 0 or size <= 0 or size > cipher.size():
		return PackedByteArray()
	if payload.slice(32, _HEAD) != _tag(key, iv, cipher):
		return PackedByteArray()
	var aes := AESContext.new()
	if aes.start(AESContext.MODE_CBC_DECRYPT, key, iv) != OK:
		return PackedByteArray()
	var plain := aes.update(cipher)
	aes.finish()
	var pad := plain[plain.size() - 1] if not plain.is_empty() else 0
	if pad < 1 or pad > 16 or plain.size() - pad != size:
		return PackedByteArray()
	plain.resize(size)
	return plain if is_glb(plain) else PackedByteArray()


## Is `bytes` a model sealed by seal()?
static func is_sealed(bytes: PackedByteArray) -> bool:
	return not payload_of(bytes).is_empty()


## The sealed payload in the BIN chunk of a sealed .glb, or empty.
static func payload_of(bytes: PackedByteArray) -> PackedByteArray:
	if not is_glb(bytes) or bytes.size() < 28:
		return PackedByteArray()
	var json_len := bytes.decode_u32(12)
	if bytes.decode_u32(16) != _JSON or 20 + json_len + 8 > bytes.size():
		return PackedByteArray()
	var json: Variant = JSON.parse_string(bytes.slice(20, 20 + json_len).get_string_from_utf8())
	if not (json is Dictionary) or int(((json as Dictionary).get("extras", {}) as Dictionary).get("lantern_sealed", 0)) != 1:
		return PackedByteArray()
	var at := 20 + json_len
	var bin_len := bytes.decode_u32(at)
	if bytes.decode_u32(at + 4) != _BIN or at + 8 + bin_len > bytes.size():
		return PackedByteArray()
	var payload := bytes.slice(at + 8, at + 8 + bin_len)
	return payload if payload.slice(0, 8).get_string_from_ascii() == MAGIC else PackedByteArray()


## Does `bytes` start like a binary glTF (version 2)?
static func is_glb(bytes: PackedByteArray) -> bool:
	return bytes.size() >= 12 and bytes.decode_u32(0) == _GLTF and bytes.decode_u32(4) == 2


static func sha256_hex(bytes: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	return ctx.finish().hex_encode()


# ------------------------------------------------------------------------------------------------ inside

## Encrypt-then-MAC, with a MAC key of its own derived from the key.
static func _tag(key: PackedByteArray, iv: PackedByteArray, cipher: PackedByteArray) -> PackedByteArray:
	var crypto := Crypto.new()
	var mac_key := crypto.hmac_digest(HashingContext.HASH_SHA256, key, "lantern-model-mac".to_utf8_buffer())
	var ctx := HMACContext.new()
	ctx.start(HashingContext.HASH_SHA256, mac_key)
	ctx.update(iv)
	ctx.update(cipher)
	return ctx.finish()


## A valid glTF 2.0 binary file: an empty asset whose one buffer is `payload`.
static func _wrap(payload: PackedByteArray) -> PackedByteArray:
	var bin := payload.duplicate()
	while bin.size() % 4 != 0:
		bin.append(0)
	var doc := {"asset": {"version": "2.0", "generator": "Lantern"}, "buffers": [{"byteLength": payload.size()}],
		"extras": {"lantern_sealed": 1}}
	var json := JSON.stringify(doc).to_utf8_buffer()
	while json.size() % 4 != 0:
		json.append(0x20)
	var out := PackedByteArray()
	out.resize(20)
	out.encode_u32(0, _GLTF)
	out.encode_u32(4, 2)
	out.encode_u32(8, 12 + 8 + json.size() + 8 + bin.size())
	out.encode_u32(12, json.size())
	out.encode_u32(16, _JSON)
	out.append_array(json)
	var bin_head := PackedByteArray()
	bin_head.resize(8)
	bin_head.encode_u32(0, bin.size())
	bin_head.encode_u32(4, _BIN)
	out.append_array(bin_head)
	out.append_array(bin)
	return out
