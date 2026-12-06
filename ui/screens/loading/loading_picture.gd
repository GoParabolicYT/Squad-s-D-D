class_name LoadingPicture
extends Control
## The picture behind the travelling loading screen (SceneLoadingScreen): cover-fitted to the screen, so it
## fills every window shape and is never stretched, with an optional slow drift and zoom ("Ken Burns").
## The screen owns the timing; this only draws. Purely decorative: it never takes the mouse.

var texture: Texture2D
## The part of the picture to use, 0 to 1 (e.g. to leave out a caption baked into a render).
var crop := Rect2(0.0, 0.0, 1.0, 1.0)
## The point the view centres on, 0 to 1 of the whole picture.
var focus := Vector2(0.5, 0.5)
## Where the drift starts and ends, as a share of the spare room around the view (-1 to 1 on each axis).
var drift_from := Vector2.ZERO
var drift_to := Vector2.ZERO
var zoom_from := 1.0
var zoom_to := 1.0
## How far along the drift we are, 0 to 1 (eased when drawn).
var progress := 0.0
var opacity := 1.0


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	resized.connect(queue_redraw)


func _draw() -> void:
	if texture == null or opacity <= 0.0 or size.x <= 0.0 or size.y <= 0.0:
		return
	var e := smoothstep(0.0, 1.0, progress)
	var src := cover_source(texture.get_size(), crop, size, focus, lerpf(zoom_from, zoom_to, e), drift_from.lerp(drift_to, e))
	draw_texture_rect_region(texture, Rect2(Vector2.ZERO, size), src, Color(1.0, 1.0, 1.0, opacity))


## The part of the picture (in its pixels) to draw so that it covers a `view`-sized rectangle without
## stretching: the largest rectangle of the view's shape inside `crop`, made `zoom` times smaller, centred
## on `focus` and moved by `drift` (a share of the room left around it), and always kept inside `crop`.
static func cover_source(tex_size: Vector2, crop_rect: Rect2, view: Vector2, focus_point: Vector2, zoom: float, drift: Vector2) -> Rect2:
	var region := Rect2(crop_rect.position * tex_size, crop_rect.size * tex_size)
	if region.size.x <= 0.0 or region.size.y <= 0.0 or view.x <= 0.0 or view.y <= 0.0:
		return Rect2(Vector2.ZERO, tex_size)
	var aspect := view.x / view.y
	var fit := region.size
	if fit.x / fit.y > aspect:
		fit.x = fit.y * aspect
	else:
		fit.y = fit.x / aspect
	var shown := fit / maxf(zoom, 1.0)
	var room := region.size - shown
	var centre := tex_size * focus_point + drift * room * 0.5
	var corner := (centre - shown * 0.5).clamp(region.position, region.position + room)
	return Rect2(corner, shown)
