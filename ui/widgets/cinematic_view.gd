class_name CinematicView
extends Control
## A 3D view with subtle cinematic bars (Settings ▸ Graphics ▸ Cinematic bars, on by default). On a screen
## narrower than 2:1 (16:9, 16:10, 4:3) the 3D world is drawn in a centred 2:1 band with pure black above
## and below; on 21:9 and wider there are no bars. Only the band is rendered, and the pixels saved go back
## into the render scale (Graphics multiplies the viewport's "render_gain" meta in, at most up to native):
## with FSR 2.2 Quality on 16:9 the band renders at about 0.707 instead of 0.667, as many pixels as the
## full view had, so the picture is sharper at the same cost.
##
## Use it where a screen would make its own SubViewportContainer:
##   var cine := CinematicView.new()
##   add_child(cine)
##   cine.viewport.add_child(my_3d_world)               # the SubViewport: set own_world_3d etc. as before
##   cine.container.gui_input.connect(_on_board_input)  # events arrive in the band's pixels, which are the
##                                                       # viewport's, so camera rays land on the right square
## The viewport renders at the screen's real pixels whatever the interface scale (Settings ▸ Display): the
## container is sized in pixels and drawn at 1 / scale, so its own size and its events are in pixels too.
## Cameras inside keep their horizontal framing: when a Camera3D joins, its keep_aspect becomes KEEP_WIDTH
## and its fov (or orthographic size) is converted once from the vertical framing it had at the full view's
## shape. The picture without bars is unchanged, and the bars crop the top and bottom instead of shrinking
## the scene; the band switching on never moves the picture. A camera whose code keeps setting its fov
## writes `cam.fov = CinematicView.lens_fov(cam, vertical_degrees)` (the same number outside a
## CinematicView), and code that turns the fov into pixels uses `CinematicView.fov_span(cam)` for the
## pixel span the fov covers (the width here, the height elsewhere).
## The bars never take the mouse, so a HUD may sit over them. They ease in over 0.6 s when the view opens
## (at once with Reduce motion); while they ease in, the full view keeps drawing under them, and only once
## they're in does the viewport shrink to the band, so the picture never jumps.
## A HUD that docks at the top or bottom follows `bands_changed` (or reads `current_fraction()`) to keep
## clear of the bars exactly: each bar's height as a share of the view's height, easing in with the bars.

## Each bar's height as a share of this view's height changed (0.0 = no bars): the setting was switched,
## the window resized, or the bars are easing in. 16:9 with the bars in: 60 / 1080 = 0.0556.
signal bands_changed(fraction: float)

const RATIO := 2.0
const EASE_SECONDS := 0.6
const SETTING := "graphics/cinematic_bars"
const ADOPTED_META := &"_cinematic_adopted"
const FULL_ASPECT_META := &"cinematic_full_aspect"  # on the SubViewport: the full view's width / height

var container: SubViewportContainer  # the 3D band; connect input here
var viewport: SubViewport            # put the 3D world in here

var _top: ColorRect
var _bottom: ColorRect
var _amount := 0.0  # 0 = no bars, 1 = bars fully in
var _tween: Tween
var _fraction := -1.0  # the last bands_changed value (-1 = none sent yet)

static var _current := 0.0     # current_fraction(): the open view's bars
static var _current_view := 0  # the instance id of the view _current belongs to


func _init() -> void:
	name = "CinematicView"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var black := ColorRect.new()
	black.name = "Black"
	black.color = Color.BLACK
	black.mouse_filter = Control.MOUSE_FILTER_IGNORE
	black.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(black)
	container = SubViewportContainer.new()
	container.name = "View"
	container.stretch = true
	container.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(container)
	viewport = SubViewport.new()
	viewport.name = "Viewport"
	container.add_child(viewport)
	_top = _bar("TopBar")
	_bottom = _bar("BottomBar")
	resized.connect(_layout)


func _enter_tree() -> void:
	get_tree().node_added.connect(_on_node_added)
	Settings.changed.connect(_on_setting_changed)
	viewport.set_meta(FULL_ASPECT_META, _full_aspect())
	_offer_action()


## The action tree's switch for the bars (any 3D view on screen offers it; adding it again replaces it).
static func _offer_action() -> void:
	Actions.add("Settings/Cinematic bars", "Black bars above and below the 3D view, on or off.",
		func() -> void: Settings.set_value(SETTING, not bool(Settings.get_value(SETTING))),
		{"keywords": ["cinematic", "bars", "letterbox", "widescreen", "black bars"]})


func _exit_tree() -> void:
	get_tree().node_added.disconnect(_on_node_added)
	Settings.changed.disconnect(_on_setting_changed)
	if _current_view == get_instance_id():
		_current = 0.0
		_current_view = 0


## Each bar's height as a share of the view's height, for the CinematicView laid out last (the table or the
## cabin on screen); 0.0 with the bars off, on 21:9 and wider, or with no CinematicView open.
static func current_fraction() -> float:
	return _current


## This view's bars as a share of its height (see bands_changed).
func fraction() -> float:
	return maxf(_fraction, 0.0)


func _ready() -> void:
	for cam in viewport.find_children("*", "Camera3D", true, false):
		adopt(cam as Camera3D)
	_ease_in()


## Whether the bars are on (the setting) and this view is narrower than 2:1.
func has_bars() -> bool:
	return _amount > 0.0 and band_rect(Vector2i(size)).size != Vector2i(size)


## Puts a camera on horizontal framing (done by itself for every Camera3D that joins the viewport).
func adopt(cam: Camera3D) -> void:
	if cam == null or cam.has_meta(ADOPTED_META):
		return
	cam.set_meta(ADOPTED_META, true)
	if cam.keep_aspect == Camera3D.KEEP_WIDTH:
		return
	var aspect := _full_aspect()
	if cam.projection == Camera3D.PROJECTION_ORTHOGONAL:
		cam.size *= aspect
	else:
		cam.fov = horizontal_fov(cam.fov, aspect)
	cam.keep_aspect = Camera3D.KEEP_WIDTH


# ------------------------------------------------------------------------------------------------ the maths

## The 3D band inside a view of `view` pixels: full width, `ratio`:1, centred; the whole view when it is
## already that wide or wider.
static func band_rect(view: Vector2i, ratio: float = RATIO) -> Rect2i:
	if view.x <= 0 or view.y <= 0 or float(view.x) / float(view.y) >= ratio - 0.001:
		return Rect2i(Vector2i.ZERO, view)
	var h := roundi(float(view.x) / ratio)
	return Rect2i(0, (view.y - h) / 2, view.x, h)


## How much finer the band can render for the pixel count the full view had: sqrt(full area / band area)
## per axis (16:9: 1.061). Graphics caps the result at native.
static func render_gain(full: Vector2i, band: Vector2i) -> float:
	if band.x <= 0 or band.y <= 0 or full.x <= 0 or full.y <= 0:
		return 1.0
	return sqrt(float(full.x * full.y) / float(band.x * band.y))


## A vertical field of view (degrees) as the horizontal one it covers at `aspect` (width / height).
static func horizontal_fov(vertical_deg: float, aspect: float) -> float:
	return rad_to_deg(2.0 * atan(tan(deg_to_rad(vertical_deg) * 0.5) * aspect))


## The fov to give `cam` for a framing designed as `vertical_deg` degrees top to bottom on the full view.
## Inside a CinematicView that is the matching horizontal angle (and the camera is put on KEEP_WIDTH, so
## it's never converted twice); anywhere else it's `vertical_deg` unchanged.
static func lens_fov(cam: Camera3D, vertical_deg: float) -> float:
	var vp: Viewport = null
	if cam != null and cam.is_inside_tree():
		vp = cam.get_viewport()
	if vp == null or not vp.has_meta(FULL_ASPECT_META):
		return vertical_deg
	cam.set_meta(ADOPTED_META, true)
	cam.keep_aspect = Camera3D.KEEP_WIDTH
	return horizontal_fov(vertical_deg, float(vp.get_meta(FULL_ASPECT_META)))


## The pixels `cam`'s fov spans across its viewport: the width on horizontal framing, else the height.
static func fov_span(cam: Camera3D) -> float:
	var s := cam.get_viewport().get_visible_rect().size
	return s.x if cam.keep_aspect == Camera3D.KEEP_WIDTH else s.y


# ------------------------------------------------------------------------------------------------ internals

func _bar(bar_name: String) -> ColorRect:
	var bar := ColorRect.new()
	bar.name = bar_name
	bar.color = Color.BLACK
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bar)
	return bar


func _wanted() -> bool:
	return bool(Settings.get_value(SETTING))


func _ease_in() -> void:
	if _tween != null:
		_tween.kill()
	if not _wanted() or UiTokens.reduce_motion() or not is_inside_tree():
		_set_amount(1.0 if _wanted() else 0.0)
		return
	_set_amount(0.0)
	_tween = create_tween()
	_tween.tween_method(_set_amount, 0.0, 1.0, EASE_SECONDS).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)


func _set_amount(amount: float) -> void:
	_amount = amount
	_layout()


func _layout() -> void:
	var view := Vector2i(size)
	if view.x > 0 and view.y > 0:
		viewport.set_meta(FULL_ASPECT_META, size.x / size.y)
	var band := band_rect(view)
	var top := float(band.position.y) * _amount
	var bottom := float(view.y - band.end.y) * _amount
	_top.position = Vector2.ZERO
	_top.size = Vector2(size.x, top)
	_bottom.position = Vector2(0.0, size.y - bottom)
	_bottom.size = Vector2(size.x, bottom)
	var f := top / float(view.y) if view.y > 0 else 0.0
	if absf(f - _fraction) > 0.0001:
		_fraction = f
		_current = f
		_current_view = get_instance_id()
		bands_changed.emit(f)
	# Render only the band once the bars are fully in; while they ease in, the full view draws under them.
	var shown := Rect2(band) if _amount >= 1.0 else Rect2(Vector2.ZERO, size)
	# Native means native: a stretched SubViewportContainer sizes its SubViewport in interface units, so at an
	# interface scale of 150 % the 3D would render at 1/1.5 per axis and be stretched up. The container is
	# laid out in real pixels and drawn at 1 / scale, which covers the same area at the screen's own pixels.
	var px := get_tree().root.content_scale_factor if is_inside_tree() else 1.0
	var want := shown.size * px
	if container.position != shown.position or container.size != want or not container.scale.is_equal_approx(Vector2.ONE / px):
		container.position = shown.position
		container.size = want
		container.scale = Vector2.ONE / px
	var gain := render_gain(view, Vector2i(shown.size))
	if not is_equal_approx(float(viewport.get_meta(GraphicsService.RENDER_GAIN_META, 1.0)), gain):
		viewport.set_meta(GraphicsService.RENDER_GAIN_META, gain)
		if is_inside_tree():
			Graphics.apply_to_viewport(viewport)


## The full view's shape; before the first layout, the window's.
func _full_aspect() -> float:
	var s := size
	if s.x <= 0.0 or s.y <= 0.0:
		s = get_tree().root.get_visible_rect().size if is_inside_tree() else Vector2(16.0, 9.0)
	return s.x / maxf(s.y, 1.0)


func _on_node_added(node: Node) -> void:
	var cam := node as Camera3D
	if cam != null and viewport.is_ancestor_of(cam):
		adopt(cam)


func _on_setting_changed(key: String, _value: Variant) -> void:
	if key == SETTING:
		_ease_in()
