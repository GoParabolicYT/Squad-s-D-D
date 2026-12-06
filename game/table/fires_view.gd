class_name FiresView
extends Node3D
## Draws the map's fires (FireModule) with the effects library: VfxPlayer.fire_at for each burning prop or
## square (flames, embers, smoke, flickering light, heat haze), a burst when an explosive catches, and a
## scorch mark where a fire went out or a prop burnt. Everything is rebuilt from the state, so a PC that
## joins or reloads mid-fire sees the same fires. With effects off (or no VfxPlayer) each fire still gets a
## warm light, so the room's look matches what vision says.

var vfx: VfxPlayer
## func(prop_id: String) -> float: how high a prop stands, so a burning crate burns on top (PropsView.top_of).
var top_of: Callable = Callable()
var mpc := 1.524
var handles: Dictionary = {}     # fire id -> VfxPlayer handle (0 = drawn by the fallback light)
var _sizes: Dictionary = {}      # fire id -> size_ft last drawn
var _fallback: Dictionary = {}   # fire id -> OmniLight3D
var _map_id := ""
var _marked: Dictionary = {}     # prop ids whose scorch mark is down
var _t := 0.0


## Matches the fires on `map` (id `map_id`). `live` is false on a fresh build (a map change, a join): fires
## then simply burn, with no burst for kegs that went up long ago.
func sync(map: Dictionary, map_id: String, metres_per_cell: float, live: bool) -> void:
	mpc = metres_per_cell
	if map_id != _map_id:
		clear()
		_map_id = map_id
		live = false
	var fires := TableData.items(map, FireModule.COLL)
	for fid: String in handles.keys():
		if not fires.has(fid):
			_stop(fid, true)
	var ids := fires.keys()
	ids.sort()
	for idv: Variant in ids:
		var fid := String(idv)
		var f: Dictionary = fires[fid]
		var size := float(f.get("size_ft", 2.5))
		var at := at_of(f)
		var pid := String(f.get("prop", ""))
		if not pid.is_empty() and top_of.is_valid():
			at.y = maxf(float(top_of.call(pid)) - 0.02, 0.0)
		if not handles.has(fid):
			if live and bool(f.get("burst", false)) and _vfx_ok():
				vfx.fire_burst(at, &"powder_keg")
			_start(fid, at, size)
		elif not is_equal_approx(float(_sizes.get(fid, size)), size):
			_sizes[fid] = size
			var h := int(handles[fid])
			if h != 0 and _vfx_ok():
				vfx.fire_set_size(h, size)
	# burnt props keep their scorch mark (restored after a reload)
	var props := TableData.items(map, PropModule.COLL)
	for pid: Variant in props:
		var pr: Dictionary = props[pid]
		if bool(pr.get("charred", false)) and not _marked.has(String(pid)) and _vfx_ok():
			_marked[String(pid)] = true
			vfx.burn_mark(Vector3(float(pr.get("x", 0.0)) * mpc, 0.0, float(pr.get("y", 0.0)) * mpc), FireModule.prop_size_ft(pr))


## Puts every fire out at once with no marks (a map change).
func clear() -> void:
	for fid: String in handles.keys():
		_stop(fid, false)
	handles.clear()
	_marked.clear()
	if _vfx_ok():
		vfx.clear_burn_marks()


func at_of(f: Dictionary) -> Vector3:
	return Vector3(float(f.get("x", 0.0)) * mpc, 0.0, float(f.get("y", 0.0)) * mpc)


func _vfx_ok() -> bool:
	return vfx != null and is_instance_valid(vfx) and vfx.is_inside_tree()


func _start(fid: String, at: Vector3, size: float) -> void:
	var h := vfx.fire_at(at, size) if _vfx_ok() else 0
	handles[fid] = h
	_sizes[fid] = size
	if h == 0:
		var omni := OmniLight3D.new()
		omni.name = "Fire_" + fid.validate_node_name()
		omni.light_color = Color.from_string(String(FireModule.rules().get("light_color", "ff9a4a")), Color(1.0, 0.6, 0.3))
		omni.omni_range = maxf(size * 4.0, 20.0) * TableGrid.FEET_TO_M
		omni.light_energy = 1.6
		omni.position = at + Vector3(0, 0.6, 0)
		add_child(omni)
		omni.add_child(VfxHeatShimmer.new(&"campfire" if size >= 5.0 else &"torch", clampf(size * TableGrid.FEET_TO_M * 0.7, 0.3, 4.0)))
		_fallback[fid] = omni


func _stop(fid: String, mark: bool) -> void:
	var h := int(handles.get(fid, 0))
	if h != 0 and _vfx_ok():
		vfx.fire_stop(h, mark)
	if _fallback.has(fid):
		(_fallback[fid] as Node).queue_free()
		_fallback.erase(fid)
	handles.erase(fid)
	_sizes.erase(fid)


func _process(delta: float) -> void:
	if _fallback.is_empty():
		return
	_t += delta
	for omni: Variant in _fallback.values():
		(omni as OmniLight3D).light_energy = 1.6 * (1.0 + sin(_t * 13.0) * 0.08 + sin(_t * 31.0) * 0.05)
