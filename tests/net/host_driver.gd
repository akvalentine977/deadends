extends NetDriver
## Host half of the two-machine network test.
##
## Run the whole test with one command, from the project directory:
##     godot --headless --path . -- --host --port=24601 --driver=res://tests/net/host_driver.gd
## It runs in real time and takes about half a minute. Exit status 0 means
## both halves passed.
## What it does: hosts a game on UDP port 24601 of this machine, starts a
## second headless copy of the game as a client (tests/net/client_driver.gd)
## that joins over 127.0.0.1, and checks that the two agree: the client's
## player appears and moves on the host, a zombie the host spawns reaches the
## client and hurts it, the client's shots kill it, the kill count matches, a
## round restart revives everyone, and the client's player goes when it leaves.
## Side effects: starts that one child process and kills it if the test
## overruns; opens the port for the length of the test; prints results.
## Writes no files.

const PORT: int = 24601
## Seconds the whole test may take before it is called a failure.
const OVERALL_LIMIT: float = 90.0
## The map seed this test hosts with; tests/net/client_driver.gd expects it.
const SEED: int = 424242

var _client_pid: int = -1


func _ready() -> void:
	label = "host"
	# This runs before boot.gd acts on --host, so the game is hosted with it.
	Net.forced_seed = SEED
	Net.next_level = Net.Level.ROOM
	_watchdog()
	await _run()
	finish()


## Fails the test and stops the client if everything takes too long.
func _watchdog() -> void:
	await wait_seconds(OVERALL_LIMIT)
	check(false, "test finished inside %.0f s" % OVERALL_LIMIT)
	_stop_client()
	finish()


func _stop_client() -> void:
	if _client_pid > 0 and OS.is_process_running(_client_pid):
		OS.kill(_client_pid)


func _run() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, 10.0)
	check(loaded, "host loads the level and gets its own player")
	if not loaded:
		return
	var main: Node = level()
	var spawner: ZombieSpawner = main.spawner
	# No zombies on the timer: this test places its one zombie by hand.
	# (The level switches `enabled` itself as players join and die.)
	spawner.max_alive = 0
	check(Net.mode == Net.Mode.HOST and Net.is_host(), "this machine is the host")
	check(Net.map_seed == SEED and main.map_seed == SEED, "host's level is built from seed %d, got %d" % [SEED, main.map_seed])
	check(main.player.peer_id == 1 and main.player.is_local(), "host's player has id 1 and is local")

	_client_pid = OS.create_process(OS.get_executable_path(), PackedStringArray([
		"--headless", "--path", ProjectSettings.globalize_path("res://"), "--",
		"--join=127.0.0.1", "--port=%d" % PORT, "--driver=res://tests/net/client_driver.gd"]))
	check(_client_pid > 0, "client process started, pid %d" % _client_pid)
	if _client_pid <= 0:
		return

	var joined: bool = await wait_until(func() -> bool: return main.all_players().size() == 2, 20.0)
	check(joined, "host sees two players after the client joins, sees %d" % main.all_players().size())
	if not joined:
		_stop_client()
		return
	var remote: Player = main.all_players()[1]
	check(not remote.is_local() and remote.peer_id != 1, "the second player is a remote copy, id %d" % remote.peer_id)
	check(Net.ready_peers.size() == 2, "host lists two ready machines, lists %d" % Net.ready_peers.size())
	var start: Vector3 = remote.position

	# The client walks north for two seconds as soon as it is in.
	var moved: bool = await wait_until(func() -> bool: return remote.position.distance_to(start) > 5.0, 10.0)
	check(moved, "host sees the client's player walk, %.1f m from its start" % remote.position.distance_to(start))
	await wait_seconds(2.5)
	check(remote.position.z < -7.0, "client's player ended up north of the middle, z=%.1f" % remote.position.z)
	check(main.player.position.distance_to(Vector3.ZERO) < 0.5, "host's own player did not move")

	# One zombie, 3 m from the client's player. It must go for the client.
	var zombie: Zombie = spawner.spawn_at(remote.position + Vector3(3.0, 0.0, 0.0))
	check(zombie != null and zombie.name == "Z1", "host spawns zombie Z1")
	var hurt: bool = await wait_until(func() -> bool: return remote.health.health < 100.0, 10.0)
	check(hurt, "the zombie hurts the client's player on the host, health %.0f" % remote.health.health)
	check(is_equal_approx(main.player.health.health, 100.0), "host's own player is unhurt")

	# The client shoots it.
	var killed: bool = await wait_until(func() -> bool: return spawner.kills == 1, 20.0)
	check(killed, "client's shots kill the zombie on the host, kills=%d" % spawner.kills)

	# Cheat check: the client names 900 damage through Health, then sends 50
	# hits in one frame, at a second zombie that stands still next to it. The
	# host's rules let through the burst (two hits) and nothing else.
	var second: Zombie = spawner.spawn_at(remote.position + Vector3(3.0, 0.0, 0.0))
	check(second != null and second.name == "Z2", "host spawns zombie Z2 for the cheat check")
	if second != null:
		second.set_physics_process(false)
		var second_health: Health = Health.find_on(second)
		var one_hit: float = (load("res://data/weapons/pistol.tres") as WeaponData).damage
		# Summed from the signal, because a dead zombie is freed.
		var lost: Array[float] = [0.0]
		second_health.damaged.connect(func(amount: float, _source: Node) -> void: lost[0] += amount)
		await wait_seconds(4.0)
		check(lost[0] <= 2.0 * one_hit + 0.01 and is_instance_valid(second) and second.is_alive(),
			"900 damage by request and 50 hits in one frame cost Z2 %.0f hit points, at most the burst of %.0f" % [lost[0], 2.0 * one_hit])
		check(lost[0] >= one_hit - 0.01, "and the legitimate hits of the burst still land (%.0f lost)" % lost[0])

	# Everyone dies, then the host restarts the round.
	await wait_seconds(1.0)
	for one: Player in main.all_players():
		one.health.apply_damage(1000.0)
	check(not main.anyone_alive(), "host kills both players")
	await wait_seconds(1.5)
	main.restart_round()
	check(main.anyone_alive() and spawner.kills == 0 and spawner.enabled, "restart revives the players and zeroes the kills")
	check(is_equal_approx(remote.health.health, 100.0), "client's player is back to full health on the host")

	# The client checks its side of the restart, reports and exits.
	var gone: bool = await wait_until(func() -> bool: return not OS.is_process_running(_client_pid), 30.0)
	check(gone, "client process exits by itself")
	if not gone:
		_stop_client()
		return
	var code: int = OS.get_process_exit_code(_client_pid)
	check(code == 0, "client half passed, exit status %d" % code)
	var left: bool = await wait_until(func() -> bool: return main.all_players().size() == 1, 10.0)
	check(left, "client's player is removed when it leaves, players=%d" % main.all_players().size())
	check(Net.ready_peers.size() == 1, "host lists one ready machine again, lists %d" % Net.ready_peers.size())
