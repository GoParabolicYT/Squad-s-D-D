class_name SampleDungeon
extends RefCounted
## A small sample dungeon for demos, tests and first-time DMs: three rooms, doors, a secret door, a dark
## room lit by one torch, difficult terrain and the four party tokens. Built only from ordinary table
## commands, so it also shows how a DM's map is made. Generic content only (no campaign material).
##
## Layout (cells, 5 ft each, map 26 x 17):
##   Hall (2,3)-(10,11): two braziers, rubble in a corner. A door east into a corridor (10,6)-(14,7).
##   Crypt (14,2)-(23,9): dark, one wall torch; a door from the corridor; a skeleton waits inside.
##   Vault (15,9)-(22,14): behind a secret door in the crypt's south wall.

const MAP_ID := "sample_dungeon"
## Where each PC paints the sample's map image (game/table/dungeon_painter.gd); never an absolute path.
const IMAGE := "user://table/sample_dungeon.png"
const COLS := 26
const ROWS := 17
const PX := 128.0

## The party (player-known facts only): roster id, owner seat, ring colour, start square and senses.
const PARTY := [
	{"id": "avander", "name": "Avander", "owner": "p_avander", "color": "b86bff", "at": [5.5, 5.5], "size": "medium", "anim_set": "sword_shield"},
	{"id": "itachi", "name": "Itachi", "owner": "p_itachi", "color": "4cbfff", "at": [6.5, 7.5], "size": "medium", "anim_set": "caster"},
	{"id": "greythorn", "name": "Greythorn", "owner": "p_greythorn", "color": "ffc752", "at": [4.5, 7.5], "size": "medium", "anim_set": "sword_shield", "light": "torch"},
	{"id": "brisky", "name": "Brisky", "owner": "p_brisky", "color": "73eb6b", "at": [7.5, 6.5], "size": "small", "anim_set": "adventure", "vision": {"darkvision": 60}},
	{"id": "vax", "name": "Vax", "owner": "p_vax", "color": "ff8fd0", "at": [5.5, 6.5], "size": "medium", "anim_set": "adventure"},
]


## Every command (DM) that builds the dungeon, in order: [{"type", "payload"}].
static func commands(image_path: String = IMAGE) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	out.append({"type": TableModule.MAP_CREATE, "payload": {"id": MAP_ID, "name": "Sample dungeon", "image": image_path,
		"image_size": [COLS * PX, ROWS * PX], "grid": {"type": "square", "cell_px": PX, "offset_px": [0, 0], "feet": 5, "diagonal": "5e"},
		"ambient": "dark", "environment": "dungeon_torchlight", "activate": true}})
	out.append({"type": WallModule.CREATE, "payload": {"map": MAP_ID, "walls": walls()}})
	for l: Dictionary in lights():
		out.append({"type": WallModule.LIGHT_CREATE, "payload": {"map": MAP_ID, "light": l}})
	out.append({"type": PropModule.CREATE, "payload": {"map": MAP_ID, "props": props()}})
	out.append({"type": WallModule.TERRAIN_CREATE, "payload": {"map": MAP_ID, "id": "rubble", "poly": [[2, 9], [5, 9], [5, 11], [2, 11]], "cost": 2, "label": "Rubble"}})
	for p: Dictionary in PARTY:
		var tok := {"id": p["id"], "name": p["name"], "owner": p["owner"], "model": p["id"], "color": p["color"], "at": p["at"],
			"size": p["size"], "anim_set": p["anim_set"], "hp_visible": "party", "hp": {"cur": 24, "max": 30, "temp": 0}}
		if p.has("light"):
			tok["light"] = p["light"]
		if p.has("vision"):
			tok["vision"] = p["vision"]
		out.append({"type": TokenModule.CREATE, "payload": {"map": MAP_ID, "token": tok}})
	out.append({"type": TokenModule.CREATE, "payload": {"map": MAP_ID, "token": {"id": "skeleton", "name": "Skeleton", "at": [20.5, 4.5],
		"size": "medium", "facing": 180.0, "color": "c94f3c", "hp": {"cur": 13, "max": 13}, "hp_visible": "dm", "vision": {"darkvision": 60}}}})
	out.append({"type": TokenModule.CREATE, "payload": {"map": MAP_ID, "token": {"id": "ogre", "name": "Vault guardian", "at": [19.0, 12.0],
		"size": "large", "facing": 270.0, "color": "c94f3c", "hp": {"cur": 59, "max": 59}, "hp_visible": "dm", "vision": {"darkvision": 60}}}})
	return out


## Some low scenery (none of it blocks sight or gives light, so the rooms' vision stays as designed). The
## defs are from game/table/data/props.json; the records carry their own footprint and blocking.
static func props() -> Array:
	return [
		{"id": "hall_barrels", "def": "barrels", "label": "Barrels", "x": 8.9, "y": 3.75, "rot": 0, "size": [1.0, 0.6], "blocks_move": true},
		{"id": "hall_crate", "def": "crate", "label": "Crate", "x": 2.6, "y": 6.3, "rot": 20, "size": [0.6, 0.6], "blocks_move": true},
		{"id": "hall_sacks", "def": "sack", "label": "Sacks", "x": 2.7, "y": 7.1, "rot": 0, "size": [0.6, 0.5]},
		{"id": "crypt_sarcophagus", "def": "sarcophagus", "label": "Sarcophagus", "x": 17.5, "y": 3.2, "rot": 0, "size": [1.6, 0.8], "blocks_move": true},
		{"id": "crypt_bones", "def": "bones", "label": "Bones", "x": 21.6, "y": 7.6, "rot": 0, "size": [1.0, 1.0]},
		{"id": "vault_urn", "def": "urn", "label": "Urn", "x": 21.4, "y": 13.4, "rot": 0, "size": [0.4, 0.4], "blocks_move": true},
		{"id": "vault_crates", "def": "crate_stack", "label": "Stack of crates", "x": 16.2, "y": 13.4, "rot": 0, "size": [1.2, 0.7], "blocks_move": true},
	]


static func walls() -> Array:
	var w: Array = []
	# Hall
	_seg(w, "hall_n1", [2, 3], [5, 3])
	_seg(w, "hall_window", [5, 3], [7, 3], "window")
	_seg(w, "hall_n2", [7, 3], [10, 3])
	_seg(w, "hall_w", [2, 3], [2, 11])
	_seg(w, "hall_s", [2, 11], [10, 11])
	_seg(w, "hall_e1", [10, 3], [10, 6])
	_seg(w, "hall_door", [10, 6], [10, 7], "door")
	_seg(w, "hall_e2", [10, 7], [10, 11])
	# Corridor
	_seg(w, "corr_n", [10, 6], [14, 6])
	_seg(w, "corr_s", [10, 7], [14, 7])
	# Crypt
	_seg(w, "crypt_n", [14, 2], [23, 2])
	_seg(w, "crypt_e", [23, 2], [23, 9])
	_seg(w, "crypt_w1", [14, 2], [14, 6])
	_seg(w, "crypt_door", [14, 6], [14, 7], "door", {"door": {"open": false, "locked": true}})
	_seg(w, "crypt_w2", [14, 7], [14, 9])
	_seg(w, "crypt_s1", [14, 9], [18, 9])
	_seg(w, "crypt_secret", [18, 9], [19, 9], "secret")
	_seg(w, "crypt_s2", [19, 9], [23, 9])
	# Vault
	_seg(w, "vault_w", [15, 9], [15, 14])
	_seg(w, "vault_s", [15, 14], [22, 14])
	_seg(w, "vault_e", [22, 9], [22, 14])
	# A pillar in the crypt
	_seg(w, "pillar_n", [18, 4], [19, 4])
	_seg(w, "pillar_e", [19, 4], [19, 5])
	_seg(w, "pillar_s", [19, 5], [18, 5])
	_seg(w, "pillar_w", [18, 5], [18, 4])
	return w


static func _seg(w: Array, id: String, a: Array, b: Array, kind: String = "wall", extra: Dictionary = {}) -> void:
	var d := {"id": id, "a": a, "b": b, "kind": kind}
	d.merge(extra, true)
	w.append(d)


static func lights() -> Array[Dictionary]:
	return [
		{"id": "brazier_w", "x": 3.0, "y": 4.0, "bright": 15, "dim": 30, "color": "ff9a4a", "label": "Brazier"},
		{"id": "brazier_e", "x": 9.0, "y": 10.0, "bright": 15, "dim": 30, "color": "ff9a4a", "label": "Brazier"},
		{"id": "crypt_torch", "x": 22.7, "y": 8.6, "bright": 10, "dim": 20, "color": "ffb15c", "label": "Wall torch"},
		{"id": "vault_glow", "x": 18.5, "y": 13.3, "bright": 5, "dim": 15, "color": "8ab4ff", "label": "Glowing chest"},
	]
