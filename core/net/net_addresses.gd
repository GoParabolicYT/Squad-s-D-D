class_name NetAddresses
extends RefCounted
## What kind of address something is, in the words the DM needs: this PC, the home network, the internet,
## or an address the internet provider shares between many homes (carrier-grade NAT), where friends can't
## reach the DM directly whatever the router says.

const LOOPBACK := &"loopback"
const PRIVATE := &"private"        # 10/8, 172.16/12, 192.168/16, fc00::/7: the home network
const CGNAT := &"cgnat"            # 100.64/10: shared by the internet provider
const LINK_LOCAL := &"link_local"  # 169.254/16, fe80::/10: no network set up
const PUBLIC := &"public"
const INVALID := &"invalid"


static func classify(address: String) -> StringName:
	var a := address.strip_edges()
	if a.contains(":"):
		return _classify_v6(a)
	var parts := a.split(".")
	if parts.size() != 4:
		return INVALID
	var n := PackedInt32Array()
	for p in parts:
		if not p.is_valid_int() or p.to_int() < 0 or p.to_int() > 255:
			return INVALID
		n.append(p.to_int())
	if n[0] == 127:
		return LOOPBACK
	if n[0] == 10 or (n[0] == 172 and n[1] >= 16 and n[1] <= 31) or (n[0] == 192 and n[1] == 168):
		return PRIVATE
	if n[0] == 100 and n[1] >= 64 and n[1] <= 127:
		return CGNAT
	if n[0] == 169 and n[1] == 254:
		return LINK_LOCAL
	if n[0] == 0 or n[0] >= 224:
		return INVALID
	return PUBLIC


static func is_valid(address: String) -> bool:
	return classify(address) != INVALID


## This PC's address on the home network (IPv4), or "" when it has none.
static func home_address() -> String:
	var best := ""
	for a in IP.get_local_addresses():
		if classify(a) == PRIVATE and not a.contains(":"):
			if best.is_empty() or a.begins_with("192.168."):
				best = a  # prefer the usual home-router range over VPN adapters' 10.x
	return best


## Public IPv6 addresses this PC has (friends with IPv6 can reach these without any port forwarding on
## many home networks).
static func public_ipv6() -> PackedStringArray:
	var out := PackedStringArray()
	for a in IP.get_local_addresses():
		if a.contains(":") and classify(a) == PUBLIC:
			out.append(a)
	return out


static func _classify_v6(a: String) -> StringName:
	var lower := a.to_lower().get_slice("%", 0)
	if lower == "::1":
		return LOOPBACK
	if lower.begins_with("fe8") or lower.begins_with("fe9") or lower.begins_with("fea") or lower.begins_with("feb"):
		return LINK_LOCAL
	if lower.begins_with("fc") or lower.begins_with("fd"):
		return PRIVATE
	if lower.begins_with("::ffff:"):
		return classify(lower.substr(7))
	if lower.begins_with("2") or lower.begins_with("3"):
		return PUBLIC
	return INVALID
