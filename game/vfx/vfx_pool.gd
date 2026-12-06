class_name VfxPool
extends RefCounted
## Reusable nodes for VfxPlayer, so a 10-target fireball takes emitters, meshes and lights off the shelf
## instead of building fresh scenes. Every node lives under the player (freed with it) and is hidden while
## it waits. Particle emitters are kept in size buckets (8, 16 ... 1024): `amount` never changes on a pooled
## emitter (that would reallocate its GPU buffers); a use asks for the smallest bucket that fits and sets
## amount_ratio. Meshes are kept per family ("add", "mix", "distort", "ribbon_add", "ribbon_mix").

const BUCKETS: Array[int] = [8, 16, 32, 64, 128, 256, 512, 1024]

var root: Node3D
var assets: VfxAssets
var created := 0            # nodes ever made (tests check reuse with this)
var _particles: Dictionary = {}   # bucket -> {signature -> Array of free GPUParticles3D}
var _meshes: Dictionary = {}      # family -> Array of free MeshInstance3D
var _lights: Array[OmniLight3D] = []
var _in_use := 0


func _init(parent: Node3D, shared: VfxAssets) -> void:
	root = parent
	assets = shared


static func bucket_for(count: int) -> int:
	for b: int in BUCKETS:
		if count <= b:
			return b
	return BUCKETS[BUCKETS.size() - 1]


## A free emitter that holds at least `count` particles. `sig` names the look it is for (its material key):
## an emitter last used for the same look is preferred, so most of its process parameters are already set
## (VfxPlayer only sends the ones that changed).
func particles(count: int, sig: String = "") -> GPUParticles3D:
	var b := bucket_for(maxi(count, 1))
	var by_sig: Dictionary = _particles.get(b, {})
	var p: GPUParticles3D = null
	var same: Array = by_sig.get(sig, [])
	if not same.is_empty():
		p = same.pop_back()
	else:
		for other: Variant in by_sig.values():
			if not (other as Array).is_empty():
				p = (other as Array).pop_back()
				break
	if p == null:
		p = GPUParticles3D.new()
		p.name = "VfxParticles%d_%d" % [b, created]
		p.amount = b
		p.one_shot = true
		p.emitting = false
		p.local_coords = false
		p.fixed_fps = 0
		p.interpolate = false
		p.process_material = assets.new_process_material()
		p.draw_pass_1 = assets.quad
		p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		p.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		p.set_meta("gfx_ignore", true)
		p.set_meta("vfx_bucket", b)
		p.visible = false
		root.add_child(p)
		created += 1
	p.set_meta("vfx_sig", sig)
	_in_use += 1
	return p


func release_particles(p: GPUParticles3D) -> void:
	if not is_instance_valid(p):
		return
	p.emitting = false
	p.visible = false
	p.preprocess = 0.0
	p.one_shot = true
	var b := int(p.get_meta("vfx_bucket", 8))
	var sig := String(p.get_meta("vfx_sig", ""))
	if not _particles.has(b):
		_particles[b] = {}
	var by_sig: Dictionary = _particles[b]
	if not by_sig.has(sig):
		by_sig[sig] = []
	(by_sig[sig] as Array).append(p)
	_in_use -= 1


func mesh(family: String) -> MeshInstance3D:
	var free: Array = _meshes.get(family, [])
	var m: MeshInstance3D = null
	if not free.is_empty():
		m = free.pop_back()
	else:
		m = MeshInstance3D.new()
		m.name = "VfxMesh_%s_%d" % [family, created]
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		m.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		m.set_meta("vfx_family", family)
		if family.begins_with("ribbon"):
			m.mesh = ArrayMesh.new()  # VfxBolt.ribbons fills it in one call
		m.visible = false
		root.add_child(m)
		created += 1
	_in_use += 1
	return m


func release_mesh(m: MeshInstance3D) -> void:
	if not is_instance_valid(m):
		return
	m.visible = false
	var family := String(m.get_meta("vfx_family", "add"))
	if family.begins_with("ribbon"):
		var am := m.mesh as ArrayMesh
		if am != null:
			am.clear_surfaces()
	if not _meshes.has(family):
		_meshes[family] = []
	(_meshes[family] as Array).append(m)
	_in_use -= 1


func light() -> OmniLight3D:
	var l: OmniLight3D = null
	if not _lights.is_empty():
		l = _lights.pop_back()
	else:
		l = OmniLight3D.new()
		l.name = "VfxLight%d" % created
		l.shadow_enabled = false
		l.light_specular = 0.6
		l.omni_attenuation = 1.4
		l.light_volumetric_fog_energy = 1.5
		l.set_meta("no_haze", true)  # the Graphics heat-haze card is for lamps; effects make their own
		l.set_meta("gfx_ignore", true)
		l.visible = false
		root.add_child(l)
		created += 1
	_in_use += 1
	return l


func release_light(l: OmniLight3D) -> void:
	if not is_instance_valid(l):
		return
	l.visible = false
	l.light_energy = 0.0
	l.light_negative = false
	_lights.append(l)
	_in_use -= 1


## Makes nodes ahead of time (during warm-up), so the first effects don't create any.
func prewarm(particle_buckets: Dictionary, families: Dictionary, light_count: int) -> void:
	var taken: Array[Node] = []
	for b: int in particle_buckets:
		for i in int(particle_buckets[b]):
			taken.append(particles(b))
	for f: String in families:
		for i in int(families[f]):
			taken.append(mesh(f))
	for i in light_count:
		taken.append(light())
	for n: Node in taken:
		var p := n as GPUParticles3D
		if p != null:
			release_particles(p)
			continue
		var m := n as MeshInstance3D
		if m != null:
			release_mesh(m)
			continue
		var l := n as OmniLight3D
		if l != null:
			release_light(l)


func in_use() -> int:
	return _in_use


func free_count() -> int:
	var n := _lights.size()
	for b: Variant in _particles.values():
		for l: Variant in (b as Dictionary).values():
			n += (l as Array).size()
	for m: Variant in _meshes.values():
		n += (m as Array).size()
	return n
