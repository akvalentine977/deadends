extends TestCase
## Checks pathfinding: a zombie gets round a wall that stands between it and
## the player, in a bare test world and in the real room.


func _add_wall(size: Vector3, at: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	body.position = at
	root.add_child(body)
	return body


func _flat_distance(a: Node3D, b: Node3D) -> float:
	var d: Vector3 = a.global_position - b.global_position
	d.y = 0.0
	return d.length()


func run() -> void:
	await _test_round_a_wall()
	await _test_real_room()


func _test_round_a_wall() -> void:
	add_floor()
	# An 8 m wall across the straight line from the zombie to the player.
	_add_wall(Vector3(8.0, 2.0, 0.5), Vector3(0.0, 1.0, -4.0))
	var player: Player = add_player(Vector3.ZERO)
	var zombie: Zombie = (load("res://scenes/zombie.tscn") as PackedScene).instantiate()
	zombie.position = Vector3(0.0, 0.0, -8.0)
	root.add_child(zombie)

	# Without a navmesh it walks straight into the wall and stays there. This
	# is the known-bad case: it shows the wall really is in the way.
	check(LevelNav.path(zombie, zombie.global_position, player.global_position).is_empty(),
		"no path is offered before a navmesh exists")
	await physics_frames(60 * 5)
	check(zombie.global_position.z < -4.5 and is_equal_approx(player.health.health, player.health.max_health),
		"without a navmesh the zombie is stuck behind the wall, z=%.2f" % zombie.global_position.z)

	# With one it goes round: about 12 m of walking at 3.2 m/s, so under 5 s.
	var region: NavigationRegion3D = LevelNav.bake(root)
	check(region.navigation_mesh.get_polygon_count() > 0,
		"the bake produces walkable polygons, got %d" % region.navigation_mesh.get_polygon_count())
	# The engine takes the new navmesh into use on a background thread, so it
	# is a few steps before the first path can be had.
	var path := PackedVector3Array()
	var waited: int = 0
	while path.is_empty() and waited < 300:
		await physics_frames(1)
		waited += 1
		path = LevelNav.path(zombie, zombie.global_position, player.global_position)
	var widest: float = 0.0
	for point: Vector3 in path:
		widest = maxf(widest, absf(point.x))
	check(path.size() >= 3 and widest > 4.0,
		"the path goes round the end of the wall: %d points, widest x=%.2f, after %d steps" % [path.size(), widest, waited])
	var frames: int = 0
	while _flat_distance(zombie, player) > zombie.attack_range and frames < 60 * 8:
		await physics_frames(10)
		frames += 10
	check(_flat_distance(zombie, player) <= zombie.attack_range,
		"with a navmesh the zombie reaches the player, after %.1f s at %.2f m" % [frames / 60.0, _flat_distance(zombie, player)])
	await physics_frames(60)
	check(player.health.health < player.health.max_health, "and hits it, health=%.0f" % player.health.health)

	# A target that cannot be reached still gets a path, to the nearest point.
	var outside: PackedVector3Array = LevelNav.path(zombie, zombie.global_position, Vector3(0.0, 0.0, 500.0))
	check(outside.size() >= 2 and outside[outside.size() - 1].z < 40.0,
		"an unreachable target gives a path to the nearest reachable point, %d points" % outside.size())
	for child: Node in root.get_children():
		child.queue_free()
	await physics_frames(2)


func _test_real_room() -> void:
	var main: Node3D = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	await physics_frames(10)
	var spawner: ZombieSpawner = main.spawner
	var player: Player = main.player
	# None on the timer: this test places its one zombie by hand.
	spawner.max_alive = 0
	check(main.has_node("Navigation"), "the room has a navmesh")
	# The north crate (3 m long, at x = 0) is exactly between this zombie and
	# the player at the centre of the room.
	var zombie: Zombie = spawner.spawn_at(Vector3(0.0, 0.0, -13.0))
	var frames: int = 0
	while _flat_distance(zombie, player) > zombie.attack_range and frames < 60 * 10:
		await physics_frames(10)
		frames += 10
	check(_flat_distance(zombie, player) <= zombie.attack_range,
		"a zombie behind the north crate reaches the player, after %.1f s at %.2f m" % [frames / 60.0, _flat_distance(zombie, player)])
