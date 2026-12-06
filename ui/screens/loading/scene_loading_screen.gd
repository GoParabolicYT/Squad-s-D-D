class_name SceneLoadingScreen
extends Control
## The travelling screen, shown while the view moves to another place (the overland world, a tavern, a
## dungeon level...), for example when the turn passes to a hero who is somewhere else. It covers the swap
## with something worth looking at: a picture of the game's own scenery drifting slowly, where you're going,
## a tip with a concrete example, and how far the loading has got. Presentation only: it never reads or
## changes game state.
##
##   var screen := SceneLoadingScreen.new()
##   screen.open_in(get_tree())      # the app's loading layer (LAYER_GROUP), under dialogs and toasts
##   screen.show_destination({"title": "The Sunken Cellar", "mode": "enter", "art_tags": ["dungeon"],
##       "tips_tags": ["dungeon"], "seed": turn_number})
##   await screen.covered            # fully on screen: swap the place underneath now
##   screen.set_progress(0.5, "")    # "" picks a stage line for you ("Raising the walls")
##   screen.finish()                 # fills the bar, fades out, emits `finished`, then frees itself
##
## Settings: Reduce motion holds the picture still, stops the shimmer and the painted grid, and makes every
## fade instant. High contrast darkens the shade under the text and brightens the bar. Post-processing Low
## or Off softens or drops the vignette and the dithering. Interface size scales it like every screen.
## Data: data/loading_tips.json and data/loading_art.json (see README.md beside this file).

## Fully on screen, and drawn at least once: safe to swap the place underneath.
signal covered
## Faded out after finish(). With `free_when_finished` (the default) the screen frees itself next.
signal finished

enum Phase { IDLE, FADING_IN, SHOWN, FINISHING, DONE }

## The app puts its overlay layer in this group (one line in App._ready); open_in() adds screens there.
const LAYER_GROUP := &"lantern_loading_layer"
const TIPS_PATH := "res://ui/screens/loading/data/loading_tips.json"
const ART_PATH := "res://ui/screens/loading/data/loading_art.json"
const TIP_TAGS: Array[String] = ["general", "travel", "interior", "tavern", "dungeon", "cave", "combat", "dm", "dice", "declare", "social"]
const MODES: Array[String] = ["travel", "enter", "turn", "focus"]
## With fewer tips than this for the destination's tags, general tips are mixed in.
const MIN_POOL := 4
const ORDER_LENGTH := 160  ## tips planned per screen: over 18 minutes at one every 7 seconds
const FADE_IN := 0.35
const FADE_OUT := 0.5
const PICTURE_FADE := 0.7
const TIP_SECONDS := 7.0
const TIP_FADE := 0.28      ## each half of the crossfade between tips
const DRIFT_SECONDS := 28.0 ## one slow pass of the picture; it then drifts back
const DRIFT_ZOOM := 0.08
const STAGE_SECONDS := 2.6  ## how long each stage line shows while progress is unknown
## The topic shown on a tip's header ("TIP · COMBAT"), from its first tag that has one.
const TOPICS := {"travel": "TRAVEL", "interior": "INDOORS", "tavern": "TAVERNS", "dungeon": "DUNGEONS", "cave": "CAVES",
	"combat": "COMBAT", "dm": "FOR THE DM", "dice": "DICE", "declare": "DECLARING", "social": "TALKING", "place": "HERE"}
const PLACE_TIPS_MAX := 6  ## a place's own tips shown first (see place_tips)
const STAGES := {
	"travel": ["Unrolling the map", "Charting the road", "Raising the walls", "Lighting the hearths", "Placing the miniatures", "Almost there"],
	"place": ["Raising the walls", "Lighting the hearths", "Hanging the lanterns", "Placing the miniatures", "Dusting off the dice", "Almost there"],
}

## The tips and pictures to choose from (loaded from the data files; tests may replace them before
## show_destination).
var tips: Array[Dictionary] = []
var art: Array[Dictionary] = []
## Stays at least this long once fully shown, so a fast load doesn't flash.
var min_visible_seconds := 1.0
var free_when_finished := true
## When a picture has a "hires" version, it's decoded on a worker thread and swapped in once ready:
## "auto" when the window has more pixels than the normal picture can fill, "always", or "never".
var hires_mode := "auto"
var phase := Phase.IDLE

static var _last_tip_id := ""  # the tip the previous screen ended on, so the next one starts elsewhere

var _mode := "travel"
var _seed := 0
var _elapsed := 0.0
var _in_t := 0.0
var _out_t := 0.0
var _shown_at := 0.0
var _covered_frames := 0
var _covered_sent := false
var _still := false
var _order: Array[Dictionary] = []
var _tip_at := 0
var _tip_clock := 0.0
var _tip_fade := 0.0
var _tip_swapped := false
var _art_entry: Dictionary = {}
var _drift_t := 0.0
var _drift_dir := 1.0
var _target := -1.0
var _shown_value := 0.0
var _stage_given := ""
var _travel := 0.0
var _hires_task := -1
var _hires_job: Dictionary = {}

# Fonts are set here rather than taken from the theme, so the screen looks the same wherever it's attached.
var _body_font := UiTokens.body_font()
var _heading_font := UiTokens.heading_font()
var _paint: ColorRect
var _paint_material := ShaderMaterial.new()
var _picture: LoadingPicture
var _scrim: ColorRect
var _scrim_material := ShaderMaterial.new()
var _margin: MarginContainer
var _top: MarginContainer
var _wordmark: Label
var _credit: Label
var _left: VBoxContainer
var _caps: Label
var _title: Label
var _subtitle: Label
var _rule: OrnateDivider
var _bar: LoadingBar
var _stage: Label
var _card: PanelContainer
var _card_style := StyleBoxFlat.new()
var _card_body: VBoxContainer
var _tip_word: Label
var _tip_title: Label
var _tip_text: Label
var _example: RichTextLabel
var _keys: HFlowContainer


func _init() -> void:
	name = "SceneLoading"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP  # the place underneath is changing: clicks mustn't reach it
	clip_contents = true
	visible = false
	modulate.a = 0.0
	set_process(false)

	# 1. The painted backdrop (shown when there's no picture, and under a picture while it fades in).
	_paint = _full_rect(ColorRect.new())
	_paint.name = "Painting"
	var paint_shader := Shader.new()
	paint_shader.code = PAINT_SHADER
	_paint_material.shader = paint_shader
	_paint.material = _paint_material
	add_child(_paint)
	# 2. The picture, cover-fitted, drifting.
	_picture = LoadingPicture.new()
	_picture.name = "Picture"
	_picture.visible = false
	add_child(_picture)
	# 3. The shade: darker toward the bottom so the text always reads, plus a soft vignette.
	_scrim = _full_rect(ColorRect.new())
	_scrim.name = "Shade"
	var scrim_shader := Shader.new()
	scrim_shader.code = SCRIM_SHADER
	_scrim_material.shader = scrim_shader
	_scrim.material = _scrim_material
	add_child(_scrim)
	# 4. The words.
	_build_top()
	_build_bottom()
	resized.connect(_layout)
	tips = load_tips()
	art = load_art()


func _enter_tree() -> void:
	if not Settings.changed.is_connected(_on_setting_changed):
		Settings.changed.connect(_on_setting_changed)
	_apply_settings()
	_layout()


func _exit_tree() -> void:
	if Settings.changed.is_connected(_on_setting_changed):
		Settings.changed.disconnect(_on_setting_changed)


# --- The API -------------------------------------------------------------------------------------------

## Adds the screen to the app's loading layer (the node in LAYER_GROUP), below its dialogs and toasts so
## those stay readable. Without that layer it goes on top of everything in the window.
func open_in(tree: SceneTree) -> void:
	var host := tree.get_first_node_in_group(LAYER_GROUP)
	if host == null:
		tree.root.add_child(self)
		return
	host.add_child(self)
	host.move_child(self, 0)


## Shows (or updates) the screen for a destination:
## {"title", "subtitle", "mode": "travel" | "enter" | "turn" | "focus", "who": hero name or "", "caps": small capitals
##  over the title (default: from the mode),
##  "art_tags": [...], "tips_tags": [...], "seed": int, "tips": [{"text", "example"}]}. Everything is optional.
## "tips" are the place's own (written for it, player-safe): they show first, before the general ones.
func show_destination(dest: Dictionary) -> void:
	_mode = str(dest.get("mode", "travel")).strip_edges().to_lower()
	if not MODES.has(_mode):
		_mode = "travel"
	var title := str(dest.get("title", "")).strip_edges()
	var who := str(dest.get("who", "")).strip_edges()
	var subtitle := str(dest.get("subtitle", "")).strip_edges()
	var given_seed: Variant = dest.get("seed")
	_seed = int(given_seed) if (given_seed is int or given_seed is float) else hash("%s|%s|%s" % [title, _mode, who])
	var caps := str(dest.get("caps", "")).strip_edges().to_upper()  # screen changes (ScreenTransition) name their own
	_caps.text = caps if caps != "" else destination_label(_mode, who)
	_title.text = title if title != "" else "Somewhere new"
	_subtitle.text = subtitle
	_subtitle.visible = subtitle != ""
	var was_showing := phase == Phase.FADING_IN or phase == Phase.SHOWN or phase == Phase.FINISHING
	_pick_art(_strings(dest.get("art_tags", PackedStringArray())), was_showing)
	_order = tip_order(tips, _strings(dest.get("tips_tags", PackedStringArray())), _seed, ORDER_LENGTH, _last_tip_id)
	var own := place_tips(dest.get("tips"), title)
	if not own.is_empty():
		own.append_array(_order)
		_order = own
	_tip_at = 0
	_tip_clock = 0.0
	_tip_fade = 0.0
	_card_body.modulate.a = 1.0
	_show_tip()
	_update_stage()
	_apply_settings()
	visible = true
	if not was_showing:
		_in_t = 0.0
		_out_t = 0.0
		modulate.a = 0.0
		_covered_sent = false
	elif phase == Phase.FINISHING:
		_out_t = 0.0
		modulate.a = smoothstep(0.0, 1.0, _in_t)
	phase = Phase.FADING_IN if _in_t < 1.0 else Phase.SHOWN
	if UiTokens.dur(FADE_IN) <= 0.0 and phase == Phase.FADING_IN:
		_reach_full()
	set_process(true)


## How far the loading has got: `fraction` 0 to 1, or below 0 when it isn't known (a shimmer runs along
## the bar instead). `what` is the line under the bar; "" picks a stage line for you.
func set_progress(fraction: float, what: String) -> void:
	_target = -1.0 if (is_nan(fraction) or fraction < 0.0) else minf(fraction, 1.0)
	_stage_given = what.strip_edges()
	_bar.indeterminate = _target < 0.0
	if _target >= 0.0 and (_still or _target < _shown_value):
		_shown_value = _target
	_update_stage()
	_bar.queue_redraw()


## Fills the bar, waits until the screen has been up for `min_visible_seconds`, fades out, then emits
## `finished` (and frees the screen when `free_when_finished`).
func finish() -> void:
	if phase == Phase.FINISHING or phase == Phase.DONE:
		return
	if phase == Phase.IDLE:
		phase = Phase.FINISHING
		_done.call_deferred()
		return
	phase = Phase.FINISHING
	_target = 1.0
	_bar.indeterminate = false
	if _still:
		_shown_value = 1.0
	_update_stage()
	set_process(true)


## The small capitals over the title: "TRAVELLING TO", "ENTERING", "FOLLOWING TAMSIN'S TURN" or
## "THE DM IS SHOWING YOU".
static func destination_label(mode: String, who: String) -> String:
	match mode:
		"enter":
			return "ENTERING"
		"turn":
			return "FOLLOWING %s'S TURN" % who.to_upper() if who != "" else "FOLLOWING THE NEXT TURN"
		"focus":
			return "THE DM IS SHOWING YOU"
	return "TRAVELLING TO"


func headline() -> String:
	return _caps.text


func title_text() -> String:
	return _title.text


func stage_text() -> String:
	return _stage.text


func progress_unknown() -> bool:
	return _bar.indeterminate


## The tip on the card now ({} when there are none).
func current_tip() -> Dictionary:
	return _order[_tip_at % _order.size()] if not _order.is_empty() else {}


## "loading" while a sharper picture is being decoded, "sharp" once it's in, else "normal".
func hires_state() -> String:
	if _hires_task >= 0:
		return "loading"
	return "sharp" if _picture.texture_filter == CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS else "normal"


## The picture entry being shown ({} when the painted backdrop shows instead).
func current_art() -> Dictionary:
	return _art_entry


func picture() -> LoadingPicture:
	return _picture


## The blocks and words laid out over the picture, for layout checks.
func layout_parts() -> Array[Control]:
	return [_left, _card, _wordmark, _caps, _title, _subtitle, _stage, _tip_title, _tip_text, _example]


## Shows the next tip now (a click on the tip card does this too).
func next_tip() -> void:
	if _order.size() < 2:
		return
	if _still or not is_inside_tree():
		_advance_tip()
		return
	if _tip_fade <= 0.0:
		_tip_fade = 0.0001
		_tip_swapped = false


# --- Tips and pictures (pure, so tests can check them) ---------------------------------------------------

static func load_tips(path: String = TIPS_PATH) -> Array[Dictionary]:
	return _load_list(path, "tips")


static func load_art(path: String = ART_PATH) -> Array[Dictionary]:
	return _load_list(path, "art")


## The tips worth showing for `tags`: those sharing a tag, topped up with general tips when there are
## fewer than MIN_POOL, and every tip when nothing fits. No tags means every tip.
static func tip_pool(all_tips: Array[Dictionary], tags: PackedStringArray) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var seen := {}
	if tags.is_empty():
		_add_unique(out, seen, all_tips, PackedStringArray())
		return out
	_add_unique(out, seen, all_tips, tags)
	if out.size() < MIN_POOL:
		_add_unique(out, seen, all_tips, PackedStringArray(["general"]))
	if out.size() < 2:
		_add_unique(out, seen, all_tips, PackedStringArray())
	return out


## A place's own tips ([{"text", "example"}], e.g. from the DM's interiors pack) as tip entries titled with
## the place's name and tagged "place" (the card says "TIP · HERE"). Entries without text are skipped.
static func place_tips(raw: Variant, place: String = "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not (raw is Array):
		return out
	for v: Variant in raw:
		if out.size() >= PLACE_TIPS_MAX:
			break
		if not (v is Dictionary):
			continue
		var t: Dictionary = v
		var text := str(t.get("text", "")).strip_edges()
		if text == "":
			continue
		out.append({"id": "place-%s-%d" % [place.to_lower().md5_text().left(8), out.size()], "tags": ["place"],
			"title": str(t.get("title", place)).strip_edges(), "text": text, "example": str(t.get("example", "")).strip_edges(), "keys": []})
	return out


## The order tips are shown in: the ones matching `tags` first, shuffled, then the general ones that were
## mixed in; after that the whole pool is reshuffled for each new round. The same tip never shows twice in
## a row (unless there is only one), and never first when it's `avoid_first`. The same seed always gives
## the same order.
static func tip_order(all_tips: Array[Dictionary], tags: PackedStringArray, order_seed: int, count: int, avoid_first: String = "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var pool := tip_pool(all_tips, tags)
	if pool.is_empty() or count <= 0:
		return out
	var rng := RandomNumberGenerator.new()
	rng.seed = order_seed
	var matched: Array[Dictionary] = []
	var extra: Array[Dictionary] = []
	for t: Dictionary in pool:
		if not tags.is_empty() and _shared(_strings(t.get("tags")), tags) > 0:
			matched.append(t)
		else:
			extra.append(t)
	var round_list: Array[Dictionary] = _shuffled(matched, rng)
	round_list.append_array(_shuffled(extra, rng))
	var last := avoid_first
	while out.size() < count:
		if round_list.size() > 1 and str(round_list[0].get("id", "")) == last:
			var j := rng.randi_range(1, round_list.size() - 1)
			var first := round_list[0]
			round_list[0] = round_list[j]
			round_list[j] = first
		for t: Dictionary in round_list:
			if out.size() >= count:
				break
			out.append(t)
			last = str(t.get("id", ""))
		round_list = _shuffled(pool, rng)
	return out


## "COMBAT" for a tip tagged combat, "FOR THE DM" for a DM tip, "" for a general one.
static func tip_topic(tip: Dictionary) -> String:
	for tag: String in _strings(tip.get("tags")):
		if TOPICS.has(tag):
			return str(TOPICS[tag])
	return ""


## Picture entries, best first: the most tags shared with `tags`, ties broken by the seed.
static func art_order(entries: Array[Dictionary], tags: PackedStringArray, order_seed: int) -> Array[Dictionary]:
	var rng := RandomNumberGenerator.new()
	rng.seed = order_seed
	var scored: Array[Dictionary] = []
	for i: int in entries.size():
		scored.append({"i": i, "score": _shared(_strings(entries[i].get("tags")), tags), "tie": rng.randf()})
	scored.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return _ranks_before(a, b))
	var out: Array[Dictionary] = []
	for s: Dictionary in scored:
		out.append(entries[int(s["i"])])
	return out


## A picture as a texture: an imported one through the resource loader, otherwise read from disk (the
## showcase renders sit in a folder Godot doesn't import). Null when it isn't there.
static func load_picture(path: String) -> Texture2D:
	if path.is_empty():
		return null
	if ResourceLoader.exists(path, "Texture2D"):
		var res: Resource = ResourceLoader.load(path, "Texture2D")
		return res as Texture2D
	if FileAccess.file_exists(path):
		var img := Image.load_from_file(path)
		if img != null and not img.is_empty():
			return ImageTexture.create_from_image(img)
	return null


## Whether a picture path points at a file in this copy of the project.
static func picture_exists(path: String) -> bool:
	return ResourceLoader.exists(path, "Texture2D") or FileAccess.file_exists(path)


## Tags as a lower-case list, from an Array, a PackedStringArray or a single String.
static func _strings(v: Variant) -> PackedStringArray:
	var out := PackedStringArray()
	var items: Array = []
	if v is Array:
		items = v
	elif v is PackedStringArray:
		var packed: PackedStringArray = v
		for s: String in packed:
			items.append(s)
	if not items.is_empty():
		for item: Variant in items:
			var s := str(item).strip_edges().to_lower()
			if s != "":
				out.append(s)
	elif v is String or v is StringName:
		var one := str(v).strip_edges().to_lower()
		if one != "":
			out.append(one)
	return out


static func _shared(a: PackedStringArray, b: PackedStringArray) -> int:
	var n := 0
	for s: String in a:
		if b.has(s):
			n += 1
	return n


static func _ranks_before(a: Dictionary, b: Dictionary) -> bool:
	var sa := int(a["score"])
	var sb := int(b["score"])
	if sa != sb:
		return sa > sb
	return float(a["tie"]) < float(b["tie"])


static func _add_unique(out: Array[Dictionary], seen: Dictionary, from: Array[Dictionary], tags: PackedStringArray) -> void:
	for t: Dictionary in from:
		var id := str(t.get("id", ""))
		if seen.has(id):
			continue
		if not tags.is_empty() and _shared(_strings(t.get("tags")), tags) == 0:
			continue
		seen[id] = true
		out.append(t)


static func _shuffled(items: Array[Dictionary], rng: RandomNumberGenerator) -> Array[Dictionary]:
	var out: Array[Dictionary] = items.duplicate()
	for i: int in range(out.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var keep := out[i]
		out[i] = out[j]
		out[j] = keep
	return out


static func _load_list(path: String, key: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var read := JsonUtil.read_file(path)
	if not read.ok or not (read.value is Dictionary):
		push_warning("Loading screen: %s couldn't be read (%s)." % [path.get_file(), read.message])
		return out
	var data: Dictionary = read.value
	var items: Variant = data.get(key)
	if not (items is Array):
		return out
	for item: Variant in (items as Array):
		if item is Dictionary:
			out.append(item as Dictionary)
	return out


# --- Every frame ------------------------------------------------------------------------------------------

func _process(delta: float) -> void:
	if phase == Phase.IDLE or phase == Phase.DONE:
		set_process(false)
		return
	# A long frame (the place underneath being built) mustn't make the fade or the drift jump.
	delta = minf(delta, 0.05)
	_elapsed += delta
	_step_fade(delta)
	if phase == Phase.DONE:
		return
	_step_picture(delta)
	_step_hires()
	_step_progress(delta)
	_step_tips(delta)
	if _covered_frames > 0:
		_covered_frames -= 1
		if _covered_frames == 0:
			covered.emit()


func _step_fade(delta: float) -> void:
	if _in_t < 1.0:
		var d := UiTokens.dur(FADE_IN)
		_in_t = 1.0 if d <= 0.0 else minf(_in_t + delta / d, 1.0)
		modulate.a = smoothstep(0.0, 1.0, _in_t)
		if _in_t >= 1.0:
			_reach_full()
		return
	if phase != Phase.FINISHING:
		return
	if _covered_frames > 0 or _elapsed - _shown_at < min_visible_seconds:
		return
	var out := UiTokens.dur(FADE_OUT)
	_out_t = 1.0 if out <= 0.0 else minf(_out_t + delta / out, 1.0)
	modulate.a = 1.0 - smoothstep(0.0, 1.0, _out_t)
	if _out_t >= 1.0:
		_done()


## Fully opaque: `covered` goes out two frames later, so at least one fully drawn frame is on screen
## before the caller starts heavy work.
func _reach_full() -> void:
	_in_t = 1.0
	modulate.a = 1.0
	_shown_at = _elapsed
	if phase == Phase.FADING_IN:
		phase = Phase.SHOWN
	if not _covered_sent:
		_covered_sent = true
		_covered_frames = 2


func _done() -> void:
	phase = Phase.DONE
	visible = false
	set_process(false)
	finished.emit()
	if free_when_finished:
		queue_free()


func _step_picture(delta: float) -> void:
	if _picture.texture == null:
		_paint.visible = true
		if not _still:
			_travel += delta * 0.35
			_paint_material.set_shader_parameter("travel", _travel)
		return
	if _picture.opacity < 1.0:
		var d := UiTokens.dur(PICTURE_FADE)
		_picture.opacity = 1.0 if d <= 0.0 else minf(_picture.opacity + delta / d, 1.0)
		_picture.queue_redraw()
	_paint.visible = _picture.opacity < 1.0
	if _still:
		return
	_drift_t += _drift_dir * delta / DRIFT_SECONDS
	if _drift_t >= 1.0:
		_drift_t = 1.0
		_drift_dir = -1.0
	elif _drift_t <= 0.0:
		_drift_t = 0.0
		_drift_dir = 1.0
	_picture.progress = _drift_t
	_picture.queue_redraw()


func _step_progress(delta: float) -> void:
	if _target >= 0.0 and not is_equal_approx(_shown_value, _target):
		_shown_value = _target if _still else lerpf(_shown_value, _target, 1.0 - exp(-delta * 7.0))
		if absf(_shown_value - _target) < 0.002:
			_shown_value = _target
	_bar.value = _shown_value
	if not _still:
		_bar.phase = fmod(_elapsed * 0.42, 1.0)
	_bar.queue_redraw()
	if _target < 0.0 and _stage_given == "":
		_update_stage()


func _step_tips(delta: float) -> void:
	if _order.size() < 2:
		return
	if _tip_fade > 0.0:
		_tip_fade += delta / TIP_FADE
		if _tip_fade >= 1.0 and not _tip_swapped:
			_tip_swapped = true
			_advance_tip()
		if _tip_fade >= 2.0:
			_tip_fade = 0.0
			_card_body.modulate.a = 1.0
		else:
			_card_body.modulate.a = absf(1.0 - _tip_fade)
		return
	if not _hovering_card():
		_tip_clock += delta
	if _tip_clock >= TIP_SECONDS:
		next_tip()


func _advance_tip() -> void:
	_tip_at += 1
	_tip_clock = 0.0
	_show_tip()


func _hovering_card() -> bool:
	return _card.visible and _card.get_global_rect().has_point(_card.get_global_mouse_position())


# --- Building and filling -------------------------------------------------------------------------------

func _build_top() -> void:
	_top = MarginContainer.new()
	_top.name = "Top"
	_top.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	_top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_top)
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_top.add_child(row)
	_wordmark = _text(_spaced(_heading_font, 6), UiTokens.SIZE_CAPTION, false)
	_wordmark.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING  # it sizes to its word, not to the row
	_wordmark.text = "LANTERN"
	_wordmark.modulate.a = 0.85
	_wordmark.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_shadow(_wordmark, 4)
	row.add_child(_wordmark)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(gap)
	_credit = _text(_body_font, UiTokens.SIZE_CAPTION, false)
	_credit.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	_credit.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_credit.size_flags_horizontal = Control.SIZE_SHRINK_END
	_credit.visible = false
	_shadow(_credit, 4)
	row.add_child(_credit)


func _build_bottom() -> void:
	_margin = MarginContainer.new()
	_margin.name = "Words"
	_margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_margin)
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", UiTokens.SPACE_6)
	_margin.add_child(row)

	# Left: where you're going, and the progress.
	_left = VBoxContainer.new()
	_left.name = "Destination"
	_left.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_left.size_flags_vertical = Control.SIZE_SHRINK_END
	_left.add_theme_constant_override("separation", UiTokens.SPACE_1)
	row.add_child(_left)
	_caps = _text(_spaced(_heading_font, 4), UiTokens.SIZE_SMALL, false)
	_caps.name = "Headline"
	_shadow(_caps, 4)
	_left.add_child(_caps)
	_title = _text(_heading_font, 54, true)
	_title.name = "Title"
	_title.max_lines_visible = 2
	_title.add_theme_constant_override("line_spacing", -2)
	_shadow(_title, 10)
	_left.add_child(_title)
	_subtitle = _text(_body_font, UiTokens.SIZE_LARGE, true)
	_subtitle.name = "Subtitle"
	_subtitle.max_lines_visible = 2
	_shadow(_subtitle, 6)
	_left.add_child(_subtitle)
	_rule = OrnateDivider.new(true, UiTokens.GOLD)
	_rule.custom_minimum_size = Vector2(240.0, 18.0)
	_rule.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_left.add_child(_rule)
	var bar_gap := Control.new()
	bar_gap.custom_minimum_size.y = UiTokens.SPACE_2
	bar_gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_left.add_child(bar_gap)
	_bar = LoadingBar.new()
	_bar.name = "Progress"
	_bar.size_flags_horizontal = Control.SIZE_FILL
	_left.add_child(_bar)
	_stage = _text(_body_font, UiTokens.SIZE_SMALL, false)
	_stage.name = "Stage"
	_shadow(_stage, 4)
	_left.add_child(_stage)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(spacer)

	# Right: the tip card.
	_card = PanelContainer.new()
	_card.name = "Tip"
	_card.size_flags_vertical = Control.SIZE_SHRINK_END
	_card.mouse_filter = Control.MOUSE_FILTER_STOP
	_card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_card.tooltip_text = "Click for another tip. Hover over a tip to keep it."
	_card_style.set_corner_radius_all(UiTokens.RADIUS_M)
	_card_style.set_border_width_all(1)
	_card_style.content_margin_left = UiTokens.SPACE_5 + 2
	_card_style.content_margin_right = UiTokens.SPACE_5 + 2
	_card_style.content_margin_top = UiTokens.SPACE_5
	_card_style.content_margin_bottom = UiTokens.SPACE_5
	_card_style.shadow_color = Color(0.0, 0.0, 0.0, 0.5)
	_card_style.shadow_size = 28
	_card_style.shadow_offset = Vector2(0.0, 8.0)
	_card_style.anti_aliasing = true
	_card.add_theme_stylebox_override("panel", _card_style)
	_card.gui_input.connect(_on_card_input)
	row.add_child(_card)
	_card_body = VBoxContainer.new()
	_card_body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_card_body.add_theme_constant_override("separation", UiTokens.SPACE_2)
	_card.add_child(_card_body)
	var head := HBoxContainer.new()
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_theme_constant_override("separation", UiTokens.SPACE_2)
	_card_body.add_child(head)
	var glyph := Control.new()
	glyph.custom_minimum_size = Vector2(18.0, 18.0)
	glyph.mouse_filter = Control.MOUSE_FILTER_IGNORE
	glyph.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	glyph.draw.connect(func() -> void: Ornaments.d20(glyph, glyph.size * 0.5, 8.0, UiTokens.GOLD, 1.3, UiTokens.LEATHER))
	head.add_child(glyph)
	_tip_word = _text(_spaced(_heading_font, 4), UiTokens.SIZE_CAPTION, false)
	_tip_word.name = "TipTopic"
	head.add_child(_tip_word)
	_tip_title = _text(_heading_font, UiTokens.SIZE_H3, true)
	_tip_title.name = "TipTitle"
	_tip_title.max_lines_visible = 2
	_card_body.add_child(_tip_title)
	_tip_text = _text(_body_font, UiTokens.SIZE_BODY, true)
	_tip_text.name = "TipText"
	_tip_text.max_lines_visible = 7
	_tip_text.add_theme_constant_override("line_spacing", 3)
	_card_body.add_child(_tip_text)
	_example = RichTextLabel.new()
	_example.name = "Example"
	_example.bbcode_enabled = true
	_example.fit_content = true
	_example.scroll_active = false
	_example.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_example.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_example.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_example.add_theme_font_override("normal_font", _body_font)
	_example.add_theme_font_override("italics_font", _italic())
	_example.add_theme_font_size_override("normal_font_size", UiTokens.SIZE_SMALL)
	_example.add_theme_font_size_override("italics_font_size", UiTokens.SIZE_BODY)
	_card_body.add_child(_example)
	_keys = HFlowContainer.new()
	_keys.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_keys.add_theme_constant_override("h_separation", UiTokens.SPACE_4)
	_keys.add_theme_constant_override("v_separation", UiTokens.SPACE_1)
	_card_body.add_child(_keys)
	_card.add_child(OrnateFrame.new(false, UiTokens.GOLD))


func _pick_art(tags: PackedStringArray, crossfade: bool) -> void:
	_drop_hires()
	_art_entry = {}
	var tex: Texture2D = null
	for e: Dictionary in art_order(art, tags, _seed):
		tex = load_picture(str(e.get("path", "")))
		if tex != null:
			_art_entry = e
			break
	_picture.texture = tex
	_picture.visible = tex != null
	_paint.visible = tex == null or crossfade
	_picture.opacity = 0.0 if crossfade else 1.0
	var credit := str(_art_entry.get("credit", "")).strip_edges()
	_credit.text = "Picture: " + credit if credit != "" else ""
	_credit.visible = credit != ""
	if tex == null:
		return
	_picture.crop = _rect_from(_art_entry.get("crop"), Rect2(0.0, 0.0, 1.0, 1.0))
	_picture.focus = _vec_from(_art_entry.get("focus"), Vector2(0.5, 0.5))
	var rng := RandomNumberGenerator.new()
	rng.seed = _seed
	var way := Vector2.from_angle(rng.randf() * TAU)
	_picture.drift_from = -way * 0.7
	_picture.drift_to = way * 0.7
	var zoom_in := rng.randf() < 0.6
	_picture.zoom_from = 1.0 if zoom_in else 1.0 + DRIFT_ZOOM
	_picture.zoom_to = 1.0 + DRIFT_ZOOM if zoom_in else 1.0
	_drift_t = 0.0
	_drift_dir = 1.0
	_picture.progress = 0.5 if _still else 0.0
	_picture.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_picture.queue_redraw()
	_start_hires(str(_art_entry.get("hires", "")), tex)


## Decodes the entry's "hires" picture on a worker thread when the window has more pixels than the normal
## picture can fill (or always, or never: `hires_mode`). _step_hires swaps it in once it's ready: the same
## framing, just sharper, so nobody waits for it.
func _start_hires(path: String, base: Texture2D) -> void:
	if path.is_empty() or hires_mode == "never" or not FileAccess.file_exists(path):
		return
	if hires_mode == "auto":
		var window := Vector2(DisplayServer.window_get_size())
		if is_inside_tree():
			window = Vector2(get_window().size)
		var shown := LoadingPicture.cover_source(base.get_size(), _picture.crop, window, _picture.focus, 1.0 + DRIFT_ZOOM, Vector2.ZERO).size
		if window.x <= shown.x * 1.1:
			return
	_hires_job = {"path": path, "image": null}
	_hires_task = WorkerThreadPool.add_task(_decode_hires.bind(_hires_job), false, "Loading screen picture")


## On a worker thread: reads the picture and builds its mipmaps, since it's often drawn smaller than it is.
## It touches nothing but `job`.
func _decode_hires(job: Dictionary) -> void:
	var img := Image.load_from_file(str(job["path"]))
	if img != null and not img.is_empty():
		img.generate_mipmaps()
		job["image"] = img


func _step_hires() -> void:
	if _hires_task < 0 or not WorkerThreadPool.is_task_completed(_hires_task):
		return
	WorkerThreadPool.wait_for_task_completion(_hires_task)
	_hires_task = -1
	var img: Image = _hires_job.get("image")
	_hires_job = {}
	if img == null or _picture.texture == null:
		return
	_picture.texture = ImageTexture.create_from_image(img)
	_picture.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_picture.queue_redraw()


## Waits for a decode still running (a worker thread must never outlive the screen) and forgets it.
func _drop_hires() -> void:
	if _hires_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_hires_task)
	_hires_task = -1
	_hires_job = {}


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_drop_hires()


func _show_tip() -> void:
	_card.visible = not _order.is_empty()
	if _order.is_empty():
		return
	var t := current_tip()
	_last_tip_id = str(t.get("id", ""))
	var topic := tip_topic(t)
	_tip_word.text = "TIP" if topic == "" else "TIP  ·  " + topic
	_tip_title.text = str(t.get("title", ""))
	_tip_text.text = str(t.get("text", ""))
	var example := _unquote(str(t.get("example", "")))
	var gold: Color = UiTokens.palette(_high_contrast())["gold"]
	_example.text = "[color=#%s]Example:[/color]  [i]“%s”[/i]" % [gold.to_html(false), example.replace("[", "[lb]")] if example != "" else ""
	_example.visible = example != ""
	for old: Node in _keys.get_children():
		_keys.remove_child(old)
		old.queue_free()
	var keys: Array = t.get("keys", []) if t.get("keys") is Array else []
	for combo: Variant in keys:
		var parts := str(combo).split("+", false)
		if parts.is_empty():
			continue
		var group := HBoxContainer.new()
		group.mouse_filter = Control.MOUSE_FILTER_IGNORE
		group.add_theme_constant_override("separation", UiTokens.SPACE_1)
		for i: int in parts.size():
			if i > 0:
				var plus := _text(_body_font, UiTokens.SIZE_SMALL, false)
				plus.text = "+"
				plus.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
				plus.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
				plus.add_theme_color_override("font_color", UiTokens.TEXT_MUTED)
				group.add_child(plus)
			group.add_child(_key_chip(parts[i].strip_edges(), _body_font))
		_keys.add_child(group)
	_keys.visible = _keys.get_child_count() > 0


func _update_stage() -> void:
	var text := _stage_given
	if text == "":
		var lines: Array = STAGES["travel"] if _mode == "travel" else STAGES["place"]
		if _target >= 1.0:
			text = "Ready"
		elif _target >= 0.0:
			text = str(lines[clampi(int(_target * lines.size()), 0, lines.size() - 1)]) + "…"
		else:
			text = str(lines[int(_elapsed / STAGE_SECONDS) % (lines.size() - 1)]) + "…"
	if _stage.text != text:
		_stage.text = text


func _apply_settings() -> void:
	_still = UiTokens.reduce_motion()
	var hc := _high_contrast()
	var p := UiTokens.palette(hc)
	var post := str(Settings.get_value("graphics/post"))
	_scrim_material.set_shader_parameter("bottom", 0.95 if hc else 0.86)
	_scrim_material.set_shader_parameter("vignette", 0.0 if post == "off" else (0.3 if post == "low" else 0.5))
	_scrim_material.set_shader_parameter("dither", 0.0 if post == "off" else 1.0)
	_paint_material.set_shader_parameter("grain", 0.0 if post == "off" else 1.0)
	_paint_material.set_shader_parameter("sky_top", UiTokens.NIGHT)
	_paint_material.set_shader_parameter("glow", UiTokens.ACCENT)
	_paint_material.set_shader_parameter("line", UiTokens.GOLD)
	var gilt: Color = p["gold_deep"]
	_card_style.bg_color = Color(UiTokens.LEATHER, 0.97 if hc else 0.86)
	_card_style.border_color = Color(gilt, 1.0 if hc else 0.85)
	_bar.still = _still
	_bar.high_contrast = hc
	_caps.add_theme_color_override("font_color", _mode_color(p))
	for l: Label in [_title, _tip_title, _tip_text]:
		l.add_theme_color_override("font_color", p["text"])
	for l: Label in [_subtitle, _stage]:
		l.add_theme_color_override("font_color", p["text_muted"])
	for l: Label in [_wordmark, _tip_word]:
		l.add_theme_color_override("font_color", p["gold"])
	_credit.add_theme_color_override("font_color", p["text_faint"])
	_example.add_theme_color_override("default_color", p["text_muted"])
	if _still and _picture.texture != null:
		_picture.progress = 0.5
		_picture.queue_redraw()
	if not _order.is_empty():
		_show_tip()


func _layout() -> void:
	var w := size.x
	var h := size.y
	if w <= 0.0 or h <= 0.0:
		return
	var mx := int(clampf(w * 0.045, 24.0, 112.0))
	var my := int(clampf(h * 0.065, 20.0, 96.0))
	for side: String in ["margin_left", "margin_right"]:
		_margin.add_theme_constant_override(side, mx)
		_top.add_theme_constant_override(side, mx)
	_margin.add_theme_constant_override("margin_top", my)
	_margin.add_theme_constant_override("margin_bottom", my)
	_top.add_theme_constant_override("margin_top", int(clampf(h * 0.04, 16.0, 56.0)))
	_left.custom_minimum_size.x = clampf(w * 0.4, 300.0, 820.0)
	_card.custom_minimum_size.x = clampf(w * 0.33, 320.0, 600.0)
	_title.add_theme_font_size_override("font_size", 56 if h >= 900.0 else (50 if h >= 740.0 else 42))
	_scrim_material.set_shader_parameter("rect_size", size)
	_paint_material.set_shader_parameter("rect_size", size)


func _on_card_input(event: InputEvent) -> void:
	var click := event as InputEventMouseButton
	if click != null and click.pressed and click.button_index == MOUSE_BUTTON_LEFT:
		next_tip()
		_card.accept_event()


func _on_setting_changed(key: String, _value: Variant) -> void:
	if key in ["access/reduce_motion", "access/high_contrast", "graphics/post"]:
		_apply_settings()


func _mode_color(p: Dictionary[String, Color]) -> Color:
	var key := "gold_bright"
	match _mode:
		"turn":
			key = "player"
		"focus":
			key = "dm"
	var c: Color = p[key]
	return c.lightened(0.18) if _mode == "focus" else c


static func _high_contrast() -> bool:
	return bool(Settings.get_value("access/high_contrast"))


static func _text(font: Font, font_size: int, wrap: bool) -> Label:
	var l := Label.new()
	l.add_theme_font_override("font", font)
	l.add_theme_font_size_override("font_size", font_size)
	# Wrapped text is held to a few lines by max_lines_visible. (Clipping or trimming a wrapped label would
	# drop its minimum height to one pixel, and it would vanish.) A single line that doesn't fit ends in "…".
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	else:
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


## A soft dark halo behind text that sits on the picture, so it reads on any scenery.
static func _shadow(l: Label, outline: int) -> void:
	l.add_theme_color_override("font_shadow_color", Color(0.02, 0.016, 0.03, 0.8))
	l.add_theme_constant_override("shadow_offset_x", 0)
	l.add_theme_constant_override("shadow_offset_y", 2)
	l.add_theme_constant_override("shadow_outline_size", outline)


static func _spaced(base: Font, spacing: int) -> Font:
	var v := FontVariation.new()
	v.base_font = base
	v.spacing_glyph = spacing
	return v


static func _italic() -> Font:
	var f := SystemFont.new()
	f.font_names = PackedStringArray(["Georgia", "Palatino Linotype", "Book Antiqua", "Cambria", "Times New Roman", "serif"])
	f.font_italic = true
	f.hinting = TextServer.HINTING_LIGHT
	return f


## A key drawn as a little keycap: "Ctrl", "Alt", "D", "Right-click".
static func _key_chip(text: String, font: Font) -> PanelContainer:
	var chip := PanelContainer.new()
	chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = UiTokens.SURFACE_RAISED
	sb.border_color = UiTokens.BORDER_STRONG
	sb.set_border_width_all(1)
	sb.border_width_bottom = 3
	sb.set_corner_radius_all(5)
	sb.content_margin_left = 9
	sb.content_margin_right = 9
	sb.content_margin_top = 2
	sb.content_margin_bottom = 3
	sb.anti_aliasing = true
	chip.add_theme_stylebox_override("panel", sb)
	var l := Label.new()
	l.text = text
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_override("font", font)
	l.add_theme_font_size_override("font_size", UiTokens.SIZE_SMALL)
	l.add_theme_color_override("font_color", UiTokens.TEXT)
	chip.add_child(l)
	return chip


static func _full_rect(c: ColorRect) -> ColorRect:
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.color = UiTokens.NIGHT
	return c


static func _unquote(s: String) -> String:
	var t := s.strip_edges()
	var quotes := "\"'“”‘’"
	while t.length() >= 2 and quotes.contains(t[0]) and quotes.contains(t[t.length() - 1]):
		t = t.substr(1, t.length() - 2).strip_edges()
	return t


static func _rect_from(v: Variant, fallback: Rect2) -> Rect2:
	if not (v is Array) or (v as Array).size() != 4:
		return fallback
	var a: Array = v
	var r := Rect2(float(a[0]), float(a[1]), float(a[2]), float(a[3]))
	if r.size.x <= 0.0 or r.size.y <= 0.0:
		return fallback
	return r.intersection(Rect2(0.0, 0.0, 1.0, 1.0))


static func _vec_from(v: Variant, fallback: Vector2) -> Vector2:
	if not (v is Array) or (v as Array).size() != 2:
		return fallback
	var a: Array = v
	return Vector2(clampf(float(a[0]), 0.0, 1.0), clampf(float(a[1]), 0.0, 1.0))


# --- Shaders --------------------------------------------------------------------------------------------

## The painted backdrop when there's no picture: night sky with faint stars over a lamp-lit game table whose
## 5-foot grid recedes to the horizon (and rolls slowly toward you while travelling), with dithering so the
## dark gradients never band.
const PAINT_SHADER := """
shader_type canvas_item;

uniform vec2 rect_size = vec2(1920.0, 1080.0);
uniform vec4 sky_top : source_color = vec4(0.043, 0.039, 0.063, 1.0);
uniform vec4 sky_low : source_color = vec4(0.137, 0.11, 0.2, 1.0);
uniform vec4 table : source_color = vec4(0.07, 0.055, 0.09, 1.0);
uniform vec4 glow : source_color = vec4(0.89, 0.675, 0.36, 1.0);
uniform vec4 line : source_color = vec4(0.79, 0.635, 0.37, 1.0);
uniform float horizon = 0.44;
uniform float travel = 0.0;
uniform float grain = 1.0;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

void fragment() {
	vec2 uv = UV;
	float aspect = rect_size.x / max(rect_size.y, 1.0);
	vec3 col = mix(sky_top.rgb, sky_low.rgb, smoothstep(0.0, horizon, uv.y));
	float star = smoothstep(0.9968, 1.0, hash12(floor(uv * rect_size / 2.0)));
	col += vec3(0.85, 0.83, 1.0) * star * 0.75 * (1.0 - smoothstep(0.05, horizon, uv.y));
	float below = max(uv.y - horizon, 0.0008);
	float depth = 2.2 / below;
	vec2 ground = vec2((uv.x - 0.5) * aspect * depth, depth + travel);
	vec2 fw = max(fwidth(ground), vec2(0.0001));
	vec2 grid = abs(fract(ground - 0.5) - 0.5) / fw;
	float lit_line = 1.0 - min(min(grid.x, grid.y), 1.0);
	float detail = 1.0 - smoothstep(0.12, 0.4, max(fw.x, fw.y));
	float on_table = step(horizon, uv.y);
	vec3 table_col = mix(sky_low.rgb * 0.8, table.rgb, smoothstep(0.0, 0.45, uv.y - horizon));
	col = mix(col, table_col, on_table);
	vec2 d = (uv - vec2(0.5, horizon)) * vec2(aspect, 1.0);
	float g = exp(-dot(d, d) * 4.0);
	float core = exp(-dot(d, d) * 36.0);
	col += glow.rgb * (g * 0.16 + core * 0.1);
	col += line.rgb * lit_line * detail * on_table * (0.08 + g * 0.5);
	col += glow.rgb * exp(-abs(uv.y - horizon) * 140.0) * 0.07;
	col += (hash12(FRAGCOORD.xy) - 0.5) / 255.0 * 1.5 * grain;
	COLOR = vec4(col, 1.0);
}
"""

## The shade over the picture: dark toward the bottom (under the text), a little at the top (under the
## wordmark), and a vignette; dithered so it never bands.
const SCRIM_SHADER := """
shader_type canvas_item;

uniform vec2 rect_size = vec2(1920.0, 1080.0);
uniform vec4 shade : source_color = vec4(0.027, 0.024, 0.04, 1.0);
uniform float bottom = 0.86;
uniform float bottom_from = 0.36;
uniform float top = 0.45;
uniform float vignette = 0.5;
uniform float dither = 1.0;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

void fragment() {
	float y = UV.y;
	float b = smoothstep(bottom_from, 1.0, y);
	float a = bottom * b * (2.0 - b);
	a = max(a, top * (1.0 - smoothstep(0.0, 0.18, y)));
	vec2 d = (UV - 0.5) * vec2(rect_size.x / max(rect_size.y, 1.0), 1.0);
	float v = smoothstep(0.35, 1.05, length(d));
	a = 1.0 - (1.0 - a) * (1.0 - vignette * v);
	a += (hash12(FRAGCOORD.xy) - 0.5) / 255.0 * 2.0 * dither;
	COLOR = vec4(shade.rgb, clamp(a, 0.0, 1.0));
}
"""
