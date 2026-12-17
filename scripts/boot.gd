extends Control
## Boot -- the first scene: shows the start menu and starts a session.
##
## Purpose: connects the menu's buttons to Net (play alone, host, join), loads
## the level when Net says the session is ready, and shows why the last session
## ended. It also reads the start-up arguments, once per run:
##     --solo                 start alone without showing the menu
##     --host                 host a game without showing the menu
##     --join=ADDRESS         join a host without showing the menu
##     --port=NUMBER          port for --host / --join (default 24565)
##     --seed=NUMBER          map seed for --solo / --host (default random)
##     --level=room           play in the old single room, not a generated city
##     --screenshot-overview  with --screenshot: look straight down on the map
##     --driver=res://x.gd    add that script as a node under the scene root;
##                            the headless network test uses this to play
##     --bench                with --solo: the asset bench (scripts/dev_bench.gd), every
##                            model wrapper in a row in the old room; development aid
##     --gun-model=rifle      show the rifle in the player's hand (looks only; default pistol)
##     --screenshot=FILE.png  save one picture and quit (scripts/dev_screenshot.gd);
##     --screenshot-seconds=N how long to run first (default 4)
## They go after a bare `--`, e.g. `godot --path . -- --host --port=24600`.
## Side effects: changes scene to the level; through Net, opens a network port
## or connection; loads and runs the --driver script if one is named; with
## --screenshot, writes that one picture file; quits the program when Quit is
## pressed.
## Scope: no settings screen, no player name.

const LEVEL_SCENE_PATH: String = "res://scenes/main.tscn"

var menu: Menu


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

	var background := ColorRect.new()
	background.color = Color(0.1, 0.11, 0.12)
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(background)

	menu = Menu.new()
	add_child(menu)
	menu.solo_pressed.connect(_on_solo_pressed)
	menu.host_pressed.connect(_on_host_pressed)
	menu.join_pressed.connect(_on_join_pressed)
	menu.quit_pressed.connect(func() -> void: get_tree().quit())
	menu.set_status(Net.last_end_reason)

	Net.session_started.connect(_on_session_started)
	Net.session_ended.connect(_on_session_ended)

	if not Net.launch_arguments_used:
		Net.launch_arguments_used = true
		# Deferred: a scene cannot be changed while this one is still loading.
		_apply_launch_arguments.call_deferred()


func _on_solo_pressed() -> void:
	Net.start_solo()


func _on_host_pressed(port: int) -> void:
	var error: Error = Net.host(port)
	if error != OK:
		menu.set_status("Could not host on port %d (%s)" % [port, error_string(error)])


func _on_join_pressed(address: String, port: int) -> void:
	var error: Error = Net.join(address, port)
	if error != OK:
		menu.set_status("Could not start connecting (%s)" % error_string(error))
		return
	menu.set_busy(true)
	menu.set_status("Connecting to %s ..." % address)


func _on_session_started() -> void:
	get_tree().change_scene_to_file(LEVEL_SCENE_PATH)


func _on_session_ended(reason: String) -> void:
	menu.set_busy(false)
	menu.set_status(reason)


func _apply_launch_arguments() -> void:
	var port: int = Net.DEFAULT_PORT
	var action: String = ""
	var address: String = ""
	var screenshot_path: String = ""
	var screenshot_seconds: float = 4.0
	var screenshot_overview: bool = false
	var bench: bool = false
	for argument: String in OS.get_cmdline_user_args():
		if argument == "--solo":
			action = "solo"
		elif argument == "--host":
			action = "host"
		elif argument.begins_with("--join="):
			action = "join"
			address = argument.trim_prefix("--join=")
		elif argument.begins_with("--port="):
			port = argument.trim_prefix("--port=").to_int()
		elif argument.begins_with("--seed="):
			Net.forced_seed = argument.trim_prefix("--seed=").to_int()
		elif argument == "--level=room":
			Net.next_level = Net.Level.ROOM
		elif argument == "--level=city":
			Net.next_level = Net.Level.CITY
		elif argument == "--bench":
			bench = true
		elif argument == "--gun-model=rifle":
			Player.gun_model_path = Player.RIFLE_MODEL_PATH
		elif argument == "--screenshot-overview":
			screenshot_overview = true
		elif argument.begins_with("--driver="):
			_add_driver(argument.trim_prefix("--driver="))
		elif argument.begins_with("--screenshot="):
			screenshot_path = argument.trim_prefix("--screenshot=")
		elif argument.begins_with("--screenshot-seconds="):
			screenshot_seconds = argument.trim_prefix("--screenshot-seconds=").to_float()
	if screenshot_path != "":
		var shooter: Node = (load("res://scripts/dev_screenshot.gd") as GDScript).new()
		shooter.name = "DevScreenshot"
		shooter.path = screenshot_path
		shooter.seconds = screenshot_seconds
		shooter.overview = screenshot_overview
		get_tree().root.add_child(shooter)
	if bench and action == "solo":
		# The bench is the old room; Net.level reads this when the session starts.
		Net.next_level = Net.Level.ROOM
		var bench_node: Node = (load("res://scripts/dev_bench.gd") as GDScript).new() as Node
		bench_node.name = "DevBench"
		get_tree().root.add_child(bench_node)
	elif bench:
		push_warning("--bench needs --solo; ignored")
	match action:
		"solo":
			_on_solo_pressed()
		"host":
			_on_host_pressed(port)
		"join":
			_on_join_pressed(address, port)


## Loads a script and adds an instance of it under the scene root, where it
## survives scene changes.
func _add_driver(path: String) -> void:
	var script: GDScript = load(path) as GDScript
	if script == null:
		push_error("--driver: could not load %s" % path)
		return
	var driver: Node = script.new() as Node
	if driver == null:
		push_error("--driver: %s is not a Node script" % path)
		return
	driver.name = "Driver"
	get_tree().root.add_child(driver)
