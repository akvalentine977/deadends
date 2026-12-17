extends Node
## DevScreenshot -- development aid: saves one picture of the running game.
##
## Purpose: lets an agent (or anyone) check what the screen looks like without
## playing. scripts/boot.gd adds this node under the scene root when the game
## is started with `--screenshot=/abs/file.png` after a bare `--`:
##     godot --path . -- --solo --screenshot=/abs/out.png --screenshot-seconds=12
## Without --solo, --host or --join the picture is of the menu. With
## `--screenshot-overview` as well, the picture is taken looking straight down
## on the whole map (north at the top) instead of through the player's eyes.
## Side effects: after `seconds` (default 4) it writes that one PNG file and
## quits the program, exit status 0 if the file was saved and 1 if not. It
## needs a real display; it is not for headless runs.

var path: String = ""
var seconds: float = 4.0
var overview: bool = false


func _ready() -> void:
	await get_tree().create_timer(seconds).timeout
	if overview:
		_look_down()
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var error: Error = get_viewport().get_texture().get_image().save_png(path)
	print("screenshot ", path, " -> ", error_string(error))
	get_tree().quit(0 if error == OK else 1)


## Swaps the view for a camera high above the middle of the level, looking
## straight down, wide enough for the whole map, and hides the HUD.
func _look_down() -> void:
	var level: Node = get_tree().current_scene
	var wide: float = 40.0
	if level != null and level.get("city") != null:
		var size: Vector2 = level.city.map_size()
		wide = maxf(size.x, size.y) + 8.0
	if level != null and level.get("hud") != null:
		level.hud.visible = false
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = wide
	camera.far = 400.0
	camera.position = Vector3(0.0, 200.0, 0.0)
	camera.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	get_tree().root.add_child(camera)
	camera.make_current()
