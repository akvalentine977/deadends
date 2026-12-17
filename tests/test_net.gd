extends TestCase
## The map seed: a solo or hosted game picks one, --seed (Net.forced_seed)
## fixes it, and the level copies it. The handshake that carries it to a
## client is covered by the two-process test, tests/net/host_driver.gd.


func run() -> void:
	var saved_forced: int = Net.forced_seed
	var saved_next: Net.Level = Net.next_level
	Net.forced_seed = 0
	Net.next_level = Net.Level.ROOM

	Net.start_solo()
	var first: int = Net.map_seed
	check(first != 0, "a solo game picks a seed, got %d" % first)
	Net.start_solo()
	var second: int = Net.map_seed
	check(second != 0 and second != first, "another solo game picks another seed, %d then %d" % [first, second])

	Net.forced_seed = 777
	Net.start_solo()
	check(Net.map_seed == 777, "a forced seed is used, got %d" % Net.map_seed)

	var main: Node3D = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	main.spawner.max_alive = 0
	check(main.map_seed == 777, "the level holds the session's seed, got %d" % main.map_seed)
	check(main.city == null and Net.level == Net.Level.ROOM, "a session told to use the room gets the room")
	main.queue_free()
	await physics_frames(1)

	var error: Error = Net.host(24621)
	check(error == OK and Net.map_seed == 777, "hosting uses the forced seed too, got %d" % Net.map_seed)
	Net.forced_seed = 0
	Net.host(24622)
	check(Net.map_seed != 0 and Net.map_seed != 777, "hosting without one picks a random seed, got %d" % Net.map_seed)

	Net._close_peer()
	Net.forced_seed = saved_forced
	Net.next_level = saved_next
	Net.level = Net.Level.ROOM
