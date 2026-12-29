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
##     --players=N            survivors in the game, 1 to 4, for --solo / --host:
##                            the places no person plays are bots. Not given: four
##                            places and no bots
##     --name=NAME            who to play (Anthony, Jeff, Lynette or Jessica). With
##                            --join: taken if the host offers it, else the first
##                            name it does offer
##     --weapon=NAME          the weapon in hand at the start: pistol, shotgun,
##                            rifle (the assault rifle), sniper or machete.
##                            Launch argument only
##     --primary=NAME         the primary carried: rifle (default), shotgun or sniper
##     --secondary=NAME       the secondary carried: pistol (default) or machete
##                            With no --weapon the primary is in hand; a run
##                            with a --driver keeps the secondary in hand,
##                            which the network tests are written for.
##     --level=room           play in the old single room, not a generated city
##     --room-pickups         with --level=room on the host or solo: a med kit and
##                            an ammunition pile lie in front of the start (the
##                            room has none otherwise); for tests and for looking
##     --difficulty=NAME      the difficulty level for --solo / --host: easy,
##                            normal, hard, expert or legendary (scripts/difficulties.gd).
##                            Not given: the baseline, the game exactly as it was
##                            before levels existed, which every test plays
##                            (play.sh passes normal instead). A joiner plays the
##                            host's level whatever it was given. An unknown
##                            name, or none after the = sign, is refused: the
##                            names are printed and the game quits with exit
##                            status 2. Not on the menu.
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
## or connection; loads and runs the --driver script if one is named; reads
## the player's settings file (scripts/settings.gd) when the menu is shown,
## and writes it after a join that succeeded from the menu button and when a
## name is picked in the menu; with
## --screenshot, writes that one picture file; quits the program when Quit is
## pressed.
## From the menu, a game has the player count and the name chosen there, and
## a joiner is asked which of the host's free names to play.
## The name played from the menu is remembered (scripts/settings.gd) and
## offered first next time.
## Scope: no settings screen; the player count is not remembered.

const LEVEL_SCENE_PATH: String = "res://scenes/main.tscn"
## The exit status of a game refused for a bad launch argument (--difficulty).
const EXIT_BAD_ARGUMENT: int = 2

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
	# And "Play as" shows who the player last was.
	menu.set_player_default(Settings.load_player_slot())
	menu.solo_pressed.connect(func() -> void:
		_use_menu_party()
		_on_solo_pressed())
	menu.host_pressed.connect(func(port: int) -> void:
		_use_menu_party()
		_on_host_pressed(port))
	menu.join_pressed.connect(_on_menu_join_pressed)
	menu.slot_chosen.connect(func(slot: int) -> void:
		menu.set_status("Joining as %s ..." % Net.slot_name(slot))
		# Remembered, and shown in "Play as" from now on.
		Settings.save_player_slot(slot)
		menu.set_player_default(slot)
		Net.choose_slot(slot))
	menu.choice_cancelled.connect(func() -> void: Net.leave())
	Net.slot_choice_needed.connect(_on_slot_choice_needed)
	menu.quit_pressed.connect(func() -> void: get_tree().quit())
	menu.set_status(Net.last_end_reason)

	Net.session_started.connect(_on_session_started)
	Net.session_ended.connect(_on_session_ended)

	if not Net.launch_arguments_used:
		Net.launch_arguments_used = true
		# Deferred: a scene cannot be changed while this one is still loading.
		_apply_launch_arguments.call_deferred()


## The menu's player count and name become the next game's, and the name is
## remembered.
func _use_menu_party() -> void:
	Net.next_party_size = menu.player_count()
	Net.wanted_slot = menu.chosen_slot()
	Settings.save_player_slot(menu.chosen_slot())


## The host offers these names: let the player pick.
func _on_slot_choice_needed(offered: PackedInt32Array) -> void:
	menu.set_busy(false)
	menu.set_status("")
	menu.show_slot_choice(offered)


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
	# The player is asked who to play.
	Net.auto_slot = false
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
	menu.hide_slot_choice()
	menu.set_busy(false)
	menu.set_status(reason)


## Reads the start-up arguments (what OS.get_cmdline_user_args() returns) into
## plain options, touching nothing: "action" ("solo", "host", "join" or ""),
## "address", "port", "seed" (0 = none given), "sections" (0 = none given or
## not a whole number, else clamped to 1..9 by Sections.parse_count),
## "sections_text" (what followed --sections=, for the warning), "players" (0 =
## none given, else clamped to 1..4), "name" (what followed --name=), "weapon"
## (what followed --weapon=), "difficulty" (what followed --difficulty=, "":
## none or empty), "difficulty_given" (true when --difficulty= was given at
## all, even with nothing after it), "level" (-1 =
## none given, else a Net.Level), "room_pickups", "bench", "rifle", "overview", "drivers"
## (paths, in order), "screenshot_path" and "screenshot_seconds". A later
## argument wins.
static func parse_launch_arguments(arguments: PackedStringArray) -> Dictionary:
	var options: Dictionary = {
		"action": "", "address": "", "port": Net.DEFAULT_PORT, "seed": 0, "sections": 0, "sections_text": "", "players": 0, "name": "", "weapon": "", "primary": "", "secondary": "", "level": -1,
		"difficulty": "", "difficulty_given": false, "room_pickups": false,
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
		elif argument.begins_with("--players="):
			var players_text: String = argument.trim_prefix("--players=").strip_edges()
			options["players"] = clampi(players_text.to_int(), 1, Net.MAX_PLAYERS) if players_text.is_valid_int() else 0
		elif argument.begins_with("--name="):
			options["name"] = argument.trim_prefix("--name=")
		elif argument.begins_with("--weapon="):
			options["weapon"] = argument.trim_prefix("--weapon=")
		elif argument.begins_with("--primary="):
			options["primary"] = argument.trim_prefix("--primary=")
		elif argument.begins_with("--secondary="):
			options["secondary"] = argument.trim_prefix("--secondary=")
		elif argument.begins_with("--difficulty="):
			options["difficulty"] = argument.trim_prefix("--difficulty=")
			options["difficulty_given"] = true
		elif argument == "--level=room":
			options["level"] = Net.Level.ROOM
		elif argument == "--level=city":
			options["level"] = Net.Level.CITY
		elif argument == "--room-pickups":
			options["room_pickups"] = true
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
	# An unknown level is refused before anything starts: the game says which
	# names there are and quits. Given with nothing after it is unknown too:
	# only no --difficulty at all is the baseline.
	var difficulty_text: String = options["difficulty"]
	if options["difficulty_given"]:
		var named: int = Difficulties.named(difficulty_text)
		if named < 0:
			printerr("--difficulty=%s is not a difficulty level; choose one of: %s" % [difficulty_text, Difficulties.names_text()])
			get_tree().quit(EXIT_BAD_ARGUMENT)
			return
		Net.next_difficulty = named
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
	if options["room_pickups"]:
		Net.room_pickups = true
	Net.wanted_primary = _carried(options["primary"], Weapons.Carry.PRIMARY, "--primary")
	Net.wanted_secondary = _carried(options["secondary"], Weapons.Carry.SECONDARY, "--secondary")
	if options["weapon"] != "":
		var kind: int = Weapons.named(options["weapon"])
		if kind < 0:
			push_warning("--weapon=%s is not one of %s; using the pistol" % [options["weapon"], ", ".join(Weapons.NAMES)])
		Net.wanted_weapon = Weapons.valid(kind)
	else:
		# The primary in hand; a driven run (the network tests) keeps the secondary.
		Net.wanted_weapon = Net.wanted_primary if (options["drivers"] as Array).is_empty() else Net.wanted_secondary
	if action != "":
		# A game started by arguments: its own count and name, and no asking.
		Net.next_party_size = options["players"]
		Net.auto_slot = true
		var wanted: int = Net.slot_named(options["name"])
		if options["name"] != "" and wanted < 0:
			push_warning("--name=%s is not one of %s; using the first free name" % [options["name"], ", ".join(Net.SLOT_NAMES)])
		Net.wanted_slot = maxi(wanted, 0)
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
## The kind named `text` if it is carried in `carry`, else that place's
## default (with a warning when `text` was given and is not one of them).
func _carried(text: String, carry: int, argument: String) -> int:
	var kind: int = Weapons.named(text)
	if kind >= 0 and Weapons.carry_of(kind) == carry:
		return kind
	if text != "":
		push_warning("%s=%s is not carried there; using the %s" % [argument, text, Weapons.NAMES[Weapons.DEFAULT_KINDS[carry]]])
	return Weapons.DEFAULT_KINDS[carry]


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
