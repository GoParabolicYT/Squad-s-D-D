class_name DungeonPainter
extends Node
## Paints the sample dungeon's battle-map image on the GPU (shaders/dungeon_paint.gdshader) and saves it as
## a PNG (SampleDungeon.IMAGE), so the sample uses the same "map image on the board" path as an imported
## battle map. Every PC paints its own copy, so the sample works at a networked table with no file sharing.

const PAINT := preload("res://game/table/shaders/dungeon_paint.gdshader")
const PX_PER_CELL := 64

signal painted(path: String, texture: Texture2D)


## Floor cells per room (x0, y0, x1, y1 exclusive) and rubble, matching SampleDungeon; the rug (in cells).
const FLOORS := [[2, 3, 10, 11], [10, 6, 14, 7], [14, 2, 23, 9], [15, 9, 22, 14]]
const RUBBLE := [[2, 9, 5, 11]]
const RUG := Vector4(3.7, 5.15, 8.3, 8.85)


func paint(path: String) -> void:
	var cols := SampleDungeon.COLS
	var rows := SampleDungeon.ROWS
	var mask := Image.create(cols, rows, false, Image.FORMAT_RGB8)
	mask.fill(Color.BLACK)
	for r: Array in FLOORS:
		for y in range(int(r[1]), int(r[3])):
			for x in range(int(r[0]), int(r[2])):
				mask.set_pixel(x, y, Color(1, 0, 0))
	for r: Array in RUBBLE:
		for y in range(int(r[1]), int(r[3])):
			for x in range(int(r[0]), int(r[2])):
				var c := mask.get_pixel(x, y)
				mask.set_pixel(x, y, Color(c.r, 1, c.b))
	var vp := SubViewport.new()
	vp.size = Vector2i(cols * PX_PER_CELL, rows * PX_PER_CELL)
	vp.disable_3d = true
	vp.set_meta(&"gfx_ignore", true)
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(vp)
	var rect := ColorRect.new()
	rect.size = Vector2(vp.size)
	var mat := ShaderMaterial.new()
	mat.shader = PAINT
	mat.set_shader_parameter("rooms", ImageTexture.create_from_image(mask))
	mat.set_shader_parameter("cells", Vector2(cols, rows))
	mat.set_shader_parameter("rug_rect", RUG)
	rect.material = mat
	vp.add_child(rect)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := vp.get_texture().get_image()
	img.convert(Image.FORMAT_RGB8)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	img.save_png(path)
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	vp.queue_free()
	painted.emit(path, tex)
