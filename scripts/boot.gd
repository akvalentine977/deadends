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
##     --seed=NUMBER          first map seed of the run for --solo / --host
##                            (default random); later sections follow from it
##     --sections=N           sections in a run, 1 to 9 (default 5), for --solo /
##                            --host; clients are told by the host
##     --level=room           play in the old single room, not a generated city
##     --screenshot-overview  with --screenshot: look straight down on the map
##     --driver=res://x.gd    add that script as a node under the scene root;
##                            the headless network test uses this to play
##     --bench                with --solo: the asset bench (scripts/dev_bench.gd), every
##                            model wrapper in a row in the old room; development aid
##     --weapon=shotgun       every player carries the shotgun (default pistol); the host's
##                            choice, sent to joiners in the welcome, so a client needs no flag
##     --gun-model=rifle      show the rifle in the player's hand (looks only; default pistol)
##     --screenshot=FILE.png  save one picture and quit (scripts/dev_screenshot.gd);
##     --screenshot-seconds=N how long to run first (default 4)
## They go after a bare `--`, e.g. `godot --path . -- --host --port=24600`.
## Side effects: changes scene to the level; through Net, opens a network port
## or connection; loads and runs the --driver script if one is named; reads
## the player's settings file (scripts/settings.gd) when the menu is shown,
## and writes it after a join that succeeded from the menu button; with
## --screenshot, writes that one picture file; quits the program when Quit is
## pressed.
## Scope: no settings screen, no player name.

const LEVEL_SCENE_PATH: String = "res://scenes/main.tscn"

var menu: Menu

## True while a join started from the menu button is in flight, so a session
## that starts can save the address and port it used. A join from a launch
## argument (--join=) never sets this, so it saves nothing.
var _join_from_menu: bool = false
var _menu_join_address: String = ""
var _menu_join_port: int = 0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

	var background := ColorRect.new()
	background.color = Color(0.1, 0.11, 0.12)
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(background)

	menu = Menu.new()
	add_child(menu)
	# The boxes show the last address and port joined from the menu, or the
	# defaults when nothing usable was saved.
	var saved_join: Dictionary = Settings.load_join()
	menu.set_join_defaults(str(saved_join["address"]), int(saved_join["port"]))
	menu.solo_pressed.connect(_on_solo_pressed)
	menu.host_pressed.connect(_on_host_pressed)
	menu.join_pressed.connect(_on_menu_join_pressed)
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


## The menu's Join button: remembers what it was given, then starts the join.
## Only this path saves the address and port after a successful join; the
## launch-argument path calls _on_join_pressed directly and saves nothing.
func _on_menu_join_pressed(address: String, port: int) -> void:
	_join_from_menu = true
	_menu_join_address = address
	_menu_join_port = port
	_on_join_pressed(address, port)


func _on_join_pressed(address: String, port: int) -> void:
	var error: Error = Net.join(address, port)
	if error != OK:
		menu.set_status("Could not start connecting (%s)" % error_string(error))
		return
	menu.set_busy(true)
	menu.set_status("Connecting to %s ..." % address)


func _on_session_started() -> void:
	# A join that succeeded from the menu button: remember where it was.
	if _join_from_menu and Net.mode == Net.Mode.CLIENT:
		Settings.save_join(_menu_join_address, _menu_join_port)
	_join_from_menu = false
	get_tree().change_scene_to_file(LEVEL_SCENE_PATH)


func _on_session_ended(reason: String) -> void:
	# The join failed (or the session ended): nothing is saved, and the next
	# join starts fresh.
	_join_from_menu = false
	menu.set_busy(false)
	menu.set_status(reason)


## Reads the start-up arguments (what OS.get_cmdline_user_args() returns) into
## plain options, touching nothing: "action" ("solo", "host", "join" or ""),
## "address", "port", "seed" (0 = none given), "sections" (0 = none given or
## not a whole number, else clamped to 1..9 by Sections.parse_count),
## "sections_text" (what followed --sections=, for the warning), "level" (-1 =
## none given, else a Net.Level), "weapon" (-1 = none given, else a
## Net.WeaponKind), "bench", "rifle", "overview", "drivers"
## (paths, in order), "screenshot_path" and "screenshot_seconds". A later
## argument wins.
static func parse_launch_arguments(arguments: PackedStringArray) -> Dictionary:
	var options: Dictionary = {
		"action": "", "address": "", "port": Net.DEFAULT_PORT, "seed": 0, "sections": 0, "sections_text": "", "level": -1, "weapon": -1,
		"bench": false, "rifle": false, "overview": false, "drivers": [] as Array[String],
		"screenshot_path": "", "screenshot_seconds": 4.0,
	}
	for argument: String in arguments:
		if argument == "--solo":
			options["action"] = "solo"
		elif argument == "--host":
			options["action"] = "host"
		elif argument.begins_with("--join="):
			options["action"] = "join"
			options["address"] = argument.trim_prefix("--join=")
		elif argument.begins_with("--port="):
			options["port"] = argument.trim_prefix("--port=").to_int()
		elif argument.begins_with("--seed="):
			options["seed"] = argument.trim_prefix("--seed=").to_int()
		elif argument.begins_with("--sections="):
			options["sections_text"] = argument.trim_prefix("--sections=")
			options["sections"] = Sections.parse_count(options["sections_text"])
		elif argument == "--level=room":
			options["level"] = Net.Level.ROOM
		elif argument == "--level=city":
			options["level"] = Net.Level.CITY
		elif argument == "--weapon=pistol":
			options["weapon"] = Net.WeaponKind.PISTOL
		elif argument == "--weapon=shotgun":
			options["weapon"] = Net.WeaponKind.SHOTGUN
		elif argument.begins_with("--weapon="):
			push_warning("%s is not a weapon (pistol, shotgun); using the pistol" % argument)
		elif argument == "--bench":
			options["bench"] = true
		elif argument == "--gun-model=rifle":
			options["rifle"] = true
		elif argument == "--screenshot-overview":
			options["overview"] = true
		elif argument.begins_with("--driver="):
			(options["drivers"] as Array[String]).append(argument.trim_prefix("--driver="))
		elif argument.begins_with("--screenshot="):
			options["screenshot_path"] = argument.trim_prefix("--screenshot=")
		elif argument.begins_with("--screenshot-seconds="):
			options["screenshot_seconds"] = argument.trim_prefix("--screenshot-seconds=").to_float()
	return options


## True when the options ask for the asset bench and may have it: --bench is
## honoured only together with --solo.
static func bench_wanted(options: Dictionary) -> bool:
	return options["bench"] == true and options["action"] == "solo"


func _apply_launch_arguments() -> void:
	var options: Dictionary = parse_launch_arguments(OS.get_cmdline_user_args())
	var action: String = options["action"]
	var address: String = options["address"]
	var port: int = options["port"]
	if options["seed"] != 0:
		Net.forced_seed = options["seed"]
	var sections_text: String = options["sections_text"]
	if options["sections"] != 0:
		Net.forced_sections = options["sections"]
		if str(options["sections"]) != sections_text.strip_edges():
			push_warning("--sections=%s is outside %d to %d; using %d" % [sections_text, Sections.MIN_COUNT, Sections.MAX_COUNT, options["sections"]])
	elif sections_text != "":
		push_warning("--sections=%s is not a whole number; using %d" % [sections_text, Sections.DEFAULT_COUNT])
	if options["level"] != -1:
		Net.next_level = options["level"]
	if options["weapon"] != -1:
		Net.next_weapon_kind = options["weapon"]
	if options["rifle"]:
		Player.gun_model_path = Player.RIFLE_MODEL_PATH
	for driver_path: String in options["drivers"]:
		_add_driver(driver_path)
	var screenshot_path: String = options["screenshot_path"]
	if screenshot_path != "":
		var shooter: Node = (load("res://scripts/dev_screenshot.gd") as GDScript).new()
		shooter.name = "DevScreenshot"
		shooter.path = screenshot_path
		shooter.seconds = options["screenshot_seconds"]
		shooter.overview = options["overview"]
		get_tree().root.add_child(shooter)
	if bench_wanted(options):
		# The bench is the old room; Net.level reads this when the session starts.
		Net.next_level = Net.Level.ROOM
		var bench_node: Node = (load("res://scripts/dev_bench.gd") as GDScript).new() as Node
		bench_node.name = "DevBench"
		get_tree().root.add_child(bench_node)
	elif options["bench"]:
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
