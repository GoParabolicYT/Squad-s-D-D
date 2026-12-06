class_name InviteCode
extends RefCounted
## The DM's join code, such as "235G-0W87-9H0M-WN10" (docs/adr/0007-self-hosted-no-third-party.md).
##
## A friend pastes it into Join to reach the DM's PC directly, with no server in between. The code
## packs, in Crockford base32 in groups of four:
## - a version and flags byte;
## - the DM's address (IPv4 or IPv6);
## - the port, only when it isn't the default;
## - a 4-byte join secret;
## - a CRC-8 check byte.
##
## Reading is forgiving: any case, spaces and dashes ignored, O read as 0 and I/L as 1. The check
## byte catches every single mistyped character before anything tries to connect.
##
## A code holds the DM's public address, as in any direct-connect game, so share it only with the
## table. A new secret makes the old code stop working.

const DEFAULT_PORT := 24850
const VERSION := 1
const SECRET_SIZE := 4
const ALPHABET := "0123456789ABCDEFGHJKMNPQRSTVWXYZ"
const GROUP := 4
const EXAMPLE := "235G-0W87-9H0M-WN10"
## Characters in the shortest code (IPv4, default port): 10 bytes = 80 bits = 16 characters.
const MIN_LENGTH := 16

const _FLAG_IPV6 := 1
const _FLAG_PORT := 2

var host: String = ""  # "203.0.113.7", or IPv6 such as "2001:db8::7"
var port: int = DEFAULT_PORT
var secret := PackedByteArray()


## A code for the DM's address. Leave `join_secret` empty for a fresh random one.
static func create(address: String, at_port: int = DEFAULT_PORT, join_secret: PackedByteArray = PackedByteArray()) -> Result:
	var addr := _clean_address(address)
	if not addr.is_valid_ip_address():
		return Result.fail(&"bad_address", "\"%s\" isn't an IP address." % address)
	if at_port < 1 or at_port > 65535:
		return Result.fail(&"bad_port", "The port must be between 1 and 65535.")
	var key := join_secret if not join_secret.is_empty() else new_secret()
	if key.size() != SECRET_SIZE:
		return Result.fail(&"bad_secret", "A join secret is %d bytes." % SECRET_SIZE)
	var c := InviteCode.new()
	c.host = _format_ipv6(_ipv6_bytes(addr)) if addr.contains(":") else addr
	c.port = at_port
	c.secret = key
	return Result.success(c)


static func new_secret() -> PackedByteArray:
	return Crypto.new().generate_random_bytes(SECRET_SIZE)


## Reads a code typed or pasted on its own. See `read` for text that may contain more than the code.
static func parse(text: String) -> Result:
	var clean := _normalize(text)
	if clean.is_empty():
		return Result.fail(&"empty", "Paste the join code your DM sent you.")
	for i in range(clean.length()):
		if ALPHABET.find(clean[i]) < 0:
			return Result.fail(&"bad_character", "Join codes only use letters and numbers, so \"%s\" can't be part of one. Copy the code again from the DM's message." % clean[i])
	if clean.length() < MIN_LENGTH:
		return Result.fail(&"too_short", "That code is too short. A join code has at least %d letters and numbers, like %s." % [MIN_LENGTH, EXAMPLE])
	var decoded := _from_base32(clean)
	if not decoded.ok:
		return decoded
	var bytes: PackedByteArray = decoded.value
	var body := bytes.slice(0, bytes.size() - 1)
	if crc8(body) != bytes[bytes.size() - 1]:
		return Result.fail(&"typo", "That code doesn't check out: a character is missing or mistyped. Copy it again from the DM's message.")
	var version := bytes[0] >> 4
	if version > VERSION:
		return Result.fail(&"newer_version", "That code comes from a newer version of Lantern. Ask the DM for the installer they're using.")
	var flags := bytes[0] & 0x0F
	var v6 := flags & _FLAG_IPV6 != 0
	var custom_port := flags & _FLAG_PORT != 0
	var expected := 1 + (16 if v6 else 4) + (2 if custom_port else 0) + SECRET_SIZE + 1
	if version != VERSION or bytes.size() != expected or flags & ~(_FLAG_IPV6 | _FLAG_PORT) != 0:
		return Result.fail(&"not_a_code", "That isn't a Lantern join code. Copy the code again from the DM's message.")
	var at := 1
	var address_size := 16 if v6 else 4
	var address := bytes.slice(at, at + address_size)
	at += address_size
	var p := DEFAULT_PORT
	if custom_port:
		p = (bytes[at] << 8) | bytes[at + 1]
		at += 2
	if p == 0:
		return Result.fail(&"not_a_code", "That isn't a Lantern join code. Copy the code again from the DM's message.")
	var c := InviteCode.new()
	c.host = _format_ipv6(address) if v6 else "%d.%d.%d.%d" % [address[0], address[1], address[2], address[3]]
	c.port = p
	c.secret = bytes.slice(at, at + SECRET_SIZE)
	return Result.success(c)


## Finds and reads a code in pasted text: the code alone, or the DM's whole invite message.
static func read(text: String) -> Result:
	var direct := parse(text)
	if direct.ok:
		return direct
	var candidates := RegEx.create_from_string("[0-9A-Za-z]{4}(?:-[0-9A-Za-z]{1,4}){3,}|[0-9A-Za-z]{%d,}" % MIN_LENGTH)
	var first_error: Result = null
	for m in candidates.search_all(text):
		var r := parse(m.get_string())
		if r.ok:
			return r
		if first_error == null:
			first_error = r
	if first_error != null:
		return first_error
	if text.strip_edges().length() > 48:
		return Result.fail(&"not_found", "There's no join code in that text. Paste just the code the DM sent, like %s." % EXAMPLE)
	return direct


## The code as people see and share it: "235G-0W87-9H0M-WN10".
func text() -> String:
	var bytes := _payload()
	bytes.append(crc8(bytes))
	var plain := _to_base32(bytes)
	var groups := PackedStringArray()
	for i in range(0, plain.length(), GROUP):
		groups.append(plain.substr(i, GROUP))
	return "-".join(groups)


## What "Copy invite" puts on the clipboard, ready to paste into Discord or anywhere.
func invite_message() -> String:
	return "\n".join(PackedStringArray([
		"Join my Lantern game!",
		"1. Install Lantern (ask me for the installer if you don't have it).",
		"2. Open Lantern and click \"Join a game\".",
		"3. Paste this code: %s" % text(),
	]))


func is_ipv6() -> bool:
	return host.contains(":")


## CRC-8 (polynomial 0x07). It catches any error burst up to 8 bits long, so every single wrong
## character (5 bits) is caught.
static func crc8(bytes: PackedByteArray) -> int:
	var crc := 0
	for b: int in bytes:
		crc ^= b
		for i in range(8):
			crc = ((crc << 1) ^ 0x07) & 0xFF if crc & 0x80 else (crc << 1) & 0xFF
	return crc


func _payload() -> PackedByteArray:
	var v6 := is_ipv6()
	var flags := (_FLAG_IPV6 if v6 else 0) | (_FLAG_PORT if port != DEFAULT_PORT else 0)
	var out := PackedByteArray([(VERSION << 4) | flags])
	if v6:
		out.append_array(_ipv6_bytes(host))
	else:
		for part in host.split("."):
			out.append(int(part))
	if port != DEFAULT_PORT:
		out.append(port >> 8)
		out.append(port & 0xFF)
	out.append_array(secret)
	return out


static func _normalize(text: String) -> String:
	var s := text.strip_edges().to_upper()
	for junk: String in [" ", "-", "\t", "\n", "\r", "_", "."]:
		s = s.replace(junk, "")
	return s.replace("O", "0").replace("I", "1").replace("L", "1")


static func _to_base32(bytes: PackedByteArray) -> String:
	var out := ""
	var buffer := 0
	var bits := 0
	for b: int in bytes:
		buffer = (buffer << 8) | b
		bits += 8
		while bits >= 5:
			bits -= 5
			out += ALPHABET[(buffer >> bits) & 31]
		buffer &= (1 << bits) - 1
	if bits > 0:
		out += ALPHABET[(buffer << (5 - bits)) & 31]
	return out


static func _from_base32(clean: String) -> Result:
	var out := PackedByteArray()
	var buffer := 0
	var bits := 0
	for i in range(clean.length()):
		buffer = (buffer << 5) | ALPHABET.find(clean[i])
		bits += 5
		if bits >= 8:
			bits -= 8
			out.append((buffer >> bits) & 0xFF)
			buffer &= (1 << bits) - 1
	# A whole code leaves fewer than 5 spare bits, all zero. Anything else means a character is missing,
	# extra, or mistyped at the very end.
	if bits >= 5 or buffer != 0:
		return Result.fail(&"typo", "That code doesn't check out: a character is missing or mistyped. Copy it again from the DM's message.")
	return Result.success(out)


static func _clean_address(address: String) -> String:
	var a := address.strip_edges().trim_prefix("[").trim_suffix("]")
	a = a.get_slice("%", 0)  # drop an IPv6 zone such as %eth0
	# An IPv4-mapped IPv6 address ("::ffff:203.0.113.7") is really IPv4.
	if a.contains(":") and a.contains("."):
		a = a.get_slice(":", a.count(":"))
	return a


static func _ipv6_bytes(address: String) -> PackedByteArray:
	var halves := address.split("::")
	var head := halves[0].split(":", false)
	var tail := halves[1].split(":", false) if halves.size() > 1 else PackedStringArray()
	var groups := PackedStringArray(head)
	for i in range(8 - head.size() - tail.size()):
		groups.append("0")
	groups.append_array(tail)
	var out := PackedByteArray()
	for g in groups:
		var v := g.hex_to_int()
		out.append(v >> 8)
		out.append(v & 0xFF)
	return out


## Shortest standard form: lowercase, leading zeros dropped, the longest run of zero groups as "::".
static func _format_ipv6(bytes: PackedByteArray) -> String:
	var groups: Array[int] = []
	for k in range(0, 16, 2):
		groups.append((bytes[k] << 8) | bytes[k + 1])
	var best_start := -1
	var best_len := 1
	var i := 0
	while i < 8:
		if groups[i] == 0:
			var j := i
			while j < 8 and groups[j] == 0:
				j += 1
			if j - i > best_len:
				best_start = i
				best_len = j - i
			i = j
		else:
			i += 1
	var parts := PackedStringArray()
	for g in groups:
		parts.append("%x" % g)
	if best_start < 0:
		return ":".join(parts)
	var left := ":".join(parts.slice(0, best_start))
	var right := ":".join(parts.slice(best_start + best_len))
	return left + "::" + right
