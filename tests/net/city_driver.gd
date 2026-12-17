extends NetDriver
## Network test of the generated city: two machines build the same map.
##
## Run from the project directory (real time, about 25 s; exit status 0 = pass):
##     godot --headless --path . -- --host --port=24641 --driver=res://tests/net/city_driver.gd
## What it does: this one file plays both halves. Started with --host it hosts
## a city game with a fixed seed on UDP port 24641 and starts a second
## headless copy of the game, with this same file, that joins over 127.0.0.1.
## The client tells the host the signature of the map it built (CityPlan's
## short text that is equal only for equal plans) and the two must match. Then
## the host puts a zombie three squares up the route; it must walk the streets
## to the players and hurt one, and the client must see its copy move.
## Side effects: starts that one child process and kills it if the test
## overruns; opens the port for the length of the test; prints results.
## Writes no files.

const PORT: int = 24641
const SEED: int = 424242
const OVERALL_LIMIT: float = 80.0

var _is_host: bool = false
var _client_pid: int = -1
## Host: the signature the client reported, "" until it has.
var _client_signature: String = ""


func _ready() -> void:
	_is_host = OS.get_cmdline_user_args().has("--host")
	label = "city-host" if _is_host else "city-client"
	if _is_host:
		# This runs before boot.gd acts on --host, so the game is hosted with these.
		Net.forced_seed = SEED
		Net.next_level = Net.Level.CITY
	_watchdog()
	if _is_host:
		await _run_host()
	else:
		await _run_client()
	finish()


func _watchdog() -> void:
	await wait_seconds(OVERALL_LIMIT)
	check(false, "test finished inside %.0f s" % OVERALL_LIMIT)
	_stop_client()
	finish()


func _stop_client() -> void:
	if _client_pid > 0 and OS.is_process_running(_client_pid):
		OS.kill(_client_pid)


## Runs on the host: the client's driver says which map it built.
@rpc("any_peer", "call_remote", "reliable")
func report_signature(text: String) -> void:
	_client_signature = text


func _run_host() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, 10.0)
	check(loaded, "host loads the level and gets its own player")
	if not loaded:
		return
	var main: Node = level()
	main.spawner.max_alive = 0
	var expected: String = CityPlan.generate(SEED).signature()
	check(main.city != null and Net.level == Net.Level.CITY, "host's level is a city")
	if main.city == null:
		return
	var plan: CityPlan = main.city.plan
	check(plan.signature() == expected, "host built the plan for seed %d" % SEED)
	check(main.city.cell_at(main.player.position) == plan.start, "host's player is in the start square")

	_client_pid = OS.create_process(OS.get_executable_path(), PackedStringArray([
		"--headless", "--path", ProjectSettings.globalize_path("res://"), "--",
		"--join=127.0.0.1", "--port=%d" % PORT, "--driver=res://tests/net/city_driver.gd"]))
	check(_client_pid > 0, "client process started, pid %d" % _client_pid)
	if _client_pid <= 0:
		return
	var joined: bool = await wait_until(func() -> bool: return main.all_players().size() == 2, 20.0)
	check(joined, "host sees two players after the client joins, sees %d" % main.all_players().size())
	if not joined:
		_stop_client()
		return
	var remote: Player = main.all_players()[1]
	check(main.city.cell_at(remote.position) == plan.start, "the client's player is in the start square too")
	var reported: bool = await wait_until(func() -> bool: return _client_signature != "", 10.0)
	check(reported and _client_signature == expected,
		"the client built the same map: %s against %s" % [_client_signature.left(12), expected.left(12)])

	# A zombie three squares up the route walks the streets to the players.
	var zombie: Zombie = main.spawner.spawn_at(main.city.cell_center(plan.route[3]))
	check(zombie != null, "host spawns a zombie three squares up the route")
	var hurt: bool = await wait_until(func() -> bool:
		return main.player.health.health < 100.0 or remote.health.health < 100.0, 40.0)
	check(hurt, "the zombie reaches the players and hurts one")

	var gone: bool = await wait_until(func() -> bool: return not OS.is_process_running(_client_pid), 30.0)
	check(gone, "client process exits by itself")
	if not gone:
		_stop_client()
		return
	var code: int = OS.get_process_exit_code(_client_pid)
	check(code == 0, "client half passed, exit status %d" % code)


func _run_client() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, 15.0)
	check(loaded, "client joins, loads the level and is given its own player")
	if not loaded:
		return
	var main: Node = level()
	check(Net.level == Net.Level.CITY and main.city != null, "the host's welcome said city, and the client built one")
	check(Net.map_seed == SEED, "the client was sent the seed, got %d" % Net.map_seed)
	if main.city == null:
		return
	var plan: CityPlan = main.city.plan
	report_signature.rpc_id(1, plan.signature())
	await wait_seconds(0.5)
	check(main.player.is_on_floor() and main.city.cell_at(main.player.position) == plan.start,
		"client's player stands on the ground in the start square")
	check(main.all_players().size() == 2, "client sees two players, sees %d" % main.all_players().size())

	var spawner: ZombieSpawner = main.spawner
	var appeared: bool = await wait_until(func() -> bool: return spawner.get_node_or_null("Z1") != null, 15.0)
	check(appeared, "the host's zombie appears on the client")
	if not appeared:
		return
	var zombie: Zombie = spawner.get_node("Z1")
	var from: Vector3 = zombie.position
	check(main.city.cell_at(from) == plan.route[3], "it appears on the square the host chose")
	var moved: bool = await wait_until(func() -> bool:
		return not is_instance_valid(zombie) or zombie.position.distance_to(from) > 10.0, 20.0)
	check(moved and is_instance_valid(zombie), "the client sees it walk more than 10 m")
	var hurt: bool = await wait_until(func() -> bool:
		for one: Player in main.all_players():
			if one.health.health < 100.0:
				return true
		return false, 40.0)
	check(hurt, "the client sees a player get hurt")
