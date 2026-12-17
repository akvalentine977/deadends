extends NetDriver
## Network test: four players fill the game and a fifth is turned away.
##
## Run from the project directory (real time, about 15 s; exit status 0 = pass):
##     godot --headless --path . -- --host --port=24631 --driver=res://tests/net/full_driver.gd
## What it does: hosts a game on UDP port 24631, starts three headless copies
## of the game that join with no script of their own, and checks all four
## players exist. Then a fifth copy joins with tests/net/refused_driver.gd,
## which must be told "The game is full" without loading the level, while the
## host keeps its four players.
## Side effects: starts four child processes and kills the three that stay;
## opens the port for the length of the test; prints results. Writes no files.

const PORT: int = 24631
const OVERALL_LIMIT: float = 60.0

var _pids: Array[int] = []


func _ready() -> void:
	label = "full"
	# This runs before boot.gd acts on --host: the test is written for the room.
	Net.next_level = Net.Level.ROOM
	_watchdog()
	await _run()
	_stop_clients()
	finish()


func _watchdog() -> void:
	await wait_seconds(OVERALL_LIMIT)
	check(false, "test finished inside %.0f s" % OVERALL_LIMIT)
	_stop_clients()
	finish()


func _stop_clients() -> void:
	for pid: int in _pids:
		if OS.is_process_running(pid):
			OS.kill(pid)


func _start_client(driver: String = "") -> int:
	var arguments := PackedStringArray([
		"--headless", "--path", ProjectSettings.globalize_path("res://"), "--",
		"--join=127.0.0.1", "--port=%d" % PORT])
	if driver != "":
		arguments.append("--driver=" + driver)
	var pid: int = OS.create_process(OS.get_executable_path(), arguments)
	_pids.append(pid)
	return pid


func _run() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, 10.0)
	check(loaded, "host loads the level")
	if not loaded:
		return
	var main: Node = level()
	main.spawner.max_alive = 0

	for i in 3:
		_start_client()
	var four: bool = await wait_until(func() -> bool: return main.all_players().size() == 4, 25.0)
	check(four, "three clients join: four players, sees %d" % main.all_players().size())
	check(Net.ready_peers.size() == 4, "host lists four ready machines, lists %d" % Net.ready_peers.size())
	if not four:
		return
	var spots: Dictionary = {}
	for one: Player in main.all_players():
		spots[Vector3i(one.position.round())] = true
	check(spots.size() == 4, "each player has its own start point, %d distinct" % spots.size())

	var fifth: int = _start_client("res://tests/net/refused_driver.gd")
	var done: bool = await wait_until(func() -> bool: return not OS.is_process_running(fifth), 20.0)
	check(done, "the fifth client exits by itself")
	if done:
		var code: int = OS.get_process_exit_code(fifth)
		check(code == 0, "the fifth client's half passed, exit status %d" % code)
	await wait_seconds(0.5)
	check(main.all_players().size() == 4, "host still has four players, has %d" % main.all_players().size())
	check(Net.ready_peers.size() == 4, "host still lists four ready machines, lists %d" % Net.ready_peers.size())
	check(Net._refused.is_empty(), "the refused machine is forgotten once it has gone")
