class_name DiceGlyphs
extends RefCounted
## The number atlas for procedural dice: every label a die can show ("0"-"20", "00"-"90"), one per square cell,
## white on transparent, drawn from the font's own glyph bitmaps (TextServer), so it's built synchronously,
## even headless. 6 and 9 are underlined. One atlas per dice font (dice_skins.json "fonts"), cached until the
## scene tree closes.
##
## Glyphs are rasterised large (cells of 256 px) and smoothed into a distance-like field (the 0.5 level is the
## glyph's edge), so the shader can draw razor-sharp edges at any size, the way an SDF font does. The dice shader samples the cell named by UV2.x at the glyph coordinates in UV.

const COLUMNS := 6
const CELL := 256
const LABELS: PackedStringArray = ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "10", "11", "12", "13", "14", "15", "16", "17", "18", "19", "20", "00", "30", "40", "50", "60", "70", "80", "90"]
const UNDERLINED: PackedStringArray = ["6", "9"]
const FONT_PX := 210

static var _atlases: Dictionary = {}  # font id -> ImageTexture
static var _hooked := false


## The atlas cell of a label, or -1 if there's none.
static func cell_of(label: String) -> int:
	return LABELS.find(label)


static func rows() -> int:
	return ceili(float(LABELS.size()) / COLUMNS)


## The atlas texture for a dice font id ("classic", "modern"...). Unknown ids use "classic".
static func atlas(font_id: String) -> Texture2D:
	if _atlases.has(font_id):
		return _atlases[font_id]
	var tex := ImageTexture.create_from_image(build_image(font_id))
	_atlases[font_id] = tex
	_hook_exit()
	return tex


## The atlas image (LA8): the glyph field in alpha, 0.5 at the edge (the shader reads .a), mipmapped.
static func build_image(font_id: String) -> Image:
	var fonts: Dictionary = DiceSet.skins().get("fonts", {})
	var spec: Dictionary = fonts.get(font_id, fonts.get("classic", {}))
	var font := SystemFont.new()
	var names := PackedStringArray()
	for n: Variant in spec.get("names", ["serif"]):
		names.append(String(n))
	font.font_names = names
	font.font_weight = int(spec.get("weight", 700))
	font.font_italic = bool(spec.get("italic", false))
	font.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
	font.hinting = TextServer.HINTING_NONE
	var ts := TextServerManager.get_primary_interface()
	var rid := _font_with_digits(font, ts)
	var img := Image.create_empty(COLUMNS * CELL, rows() * CELL, false, Image.FORMAT_RGBA8)
	img.fill(Color(1, 1, 1, 0))
	if not rid.is_valid():
		return img
	# One size for every label, so "1" and "20" share a height; the widest label decides it.
	var px := FONT_PX
	var widest := 0.0
	for label: String in LABELS:
		widest = maxf(widest, _width(ts, rid, label, px))
	var fit := CELL * 0.8
	if widest > fit:
		px = int(floor(px * fit / widest))
	var ascent := ts.font_get_ascent(rid, px)
	var size := Vector2i(px, 0)
	for i in range(LABELS.size()):
		var label := LABELS[i]
		var cell_origin := Vector2i((i % COLUMNS) * CELL, (i / COLUMNS) * CELL)
		var w := _width(ts, rid, label, px)
		var x := cell_origin.x + (CELL - w) * 0.5
		# Centre the digits' cap height: digits sit on the baseline and rise about 0.72 em.
		var cap := ascent * 0.74
		var baseline := cell_origin.y + CELL * 0.5 + cap * 0.5
		if UNDERLINED.has(label):
			baseline -= px * 0.06
		for ch: String in label:
			var g := ts.font_get_glyph_index(rid, px, ch.unicode_at(0), 0)
			ts.font_render_glyph(rid, size, g)
			var tex_idx := ts.font_get_glyph_texture_idx(rid, size, g)
			var uv := ts.font_get_glyph_uv_rect(rid, size, g)
			var off := ts.font_get_glyph_offset(rid, size, g)
			if tex_idx >= 0 and uv.size.x > 0 and uv.size.y > 0:
				var page := ts.font_get_texture_image(rid, size, tex_idx)
				if page != null:
					var glyph := page.get_region(Rect2i(uv.position, uv.size))
					glyph.convert(Image.FORMAT_RGBA8)
					img.blend_rect(glyph, Rect2i(Vector2i.ZERO, glyph.get_size()), Vector2i(roundi(x + off.x), roundi(baseline + off.y)))
			x += ts.font_get_glyph_advance(rid, px, g).x
		if UNDERLINED.has(label):
			var bar_w := int(w * 0.8)
			var bar_h := maxi(4, int(px * 0.075))
			img.fill_rect(Rect2i(int(cell_origin.x + (CELL - bar_w) * 0.5), int(baseline + px * 0.1), bar_w, bar_h), Color(1, 1, 1, 1))
	# A smooth ramp across every glyph edge (shrink, then grow back): the shader thresholds it at 0.5 with
	# screen-space derivatives, so numbers stay razor sharp from close up to across the table, like an SDF.
	var full := img.get_size()
	img.resize(full.x / 4, full.y / 4, Image.INTERPOLATE_TRILINEAR)
	img.resize(full.x, full.y, Image.INTERPOLATE_CUBIC)
	img.convert(Image.FORMAT_LA8)
	img.generate_mipmaps()
	return img


static func clear_cache() -> void:
	_atlases.clear()


static func _font_with_digits(font: Font, ts: TextServer) -> RID:
	for rid: RID in font.get_rids():
		if ts.font_get_glyph_index(rid, FONT_PX, "8".unicode_at(0), 0) != 0:
			return rid
	var fallback := SystemFont.new()
	for rid: RID in fallback.get_rids():
		if ts.font_get_glyph_index(rid, FONT_PX, "8".unicode_at(0), 0) != 0:
			return rid
	return RID()


static func _width(ts: TextServer, rid: RID, label: String, px: int) -> float:
	var w := 0.0
	for ch: String in label:
		var g := ts.font_get_glyph_index(rid, px, ch.unicode_at(0), 0)
		w += ts.font_get_glyph_advance(rid, px, g).x
	return w


static func _hook_exit() -> void:
	if _hooked:
		return
	_hooked = true
	# A worker thread (warming dice up off the main thread) may not touch the scene tree: hook up later.
	if OS.get_thread_caller_id() != OS.get_main_thread_id():
		_connect_exit.call_deferred()
		return
	_connect_exit()


static func _connect_exit() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		_hooked = false
		return
	if not tree.root.tree_exiting.is_connected(_release_caches):
		tree.root.tree_exiting.connect(_release_caches)


static func _release_caches() -> void:
	_atlases.clear()
	_hooked = false
