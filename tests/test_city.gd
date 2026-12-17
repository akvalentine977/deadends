extends TestCase
## The generated city as a level: CityBuilder turns a plan into the same
## solid boxes every time, the walkable-area map joins the start to the
## finish and to every street square, rubble really closes a street, and the
## game's level scene builds a city, stands the player in it and lets a
## zombie walk the streets to them.
## tests/test_city_plan.gd checks the plan itself; this checks what is built.

const SEED: int = 424242


func run() -> void:
	var plan := CityPlan.generate(SEED)
	check(plan.rubble_edges().size() >= 1, "seed %d has rubble to test with, has %d" % [SEED, plan.rubble_edges().size()])

	# The same plan built twice gives the same solid shapes.
	var first := Node3D.new()
	root.add_child(first)
	var builder := CityBuilder.build(first, plan)
	var first_shapes: String = _shapes_text(first)
	var second := Node3D.new()
	root.add_child(second)
	CityBuilder.build(second, CityPlan.generate(SEED))
	check(first_shapes == _shapes_text(second) and first_shapes.length() > 100,
		"two builds of one seed give identical solid boxes (%d characters of them)" % first_shapes.length())
	second.free()
	var other := Node3D.new()
	root.add_child(other)
	CityBuilder.build(other, CityPlan.generate(SEED + 1))
	check(first_shapes != _shapes_text(other), "another seed gives different boxes")
	other.free()

	check(builder.cell_at(builder.cell_center(plan.finish)) == plan.finish, "cell_at() undoes cell_center()")
	check(builder.player_spawns().size() == 4 and builder.cell_at(builder.player_spawns()[3]) == plan.start,
		"four start places, all in the start square")
	check(builder.zombie_spawn_points().size() == plan.road_cells().size() - 1,
		"zombies may appear on every street square but the start, %d places" % builder.zombie_spawn_points().size())

	# The walkable-area map: how long it takes, and that it joins everything.
	var started: int = Time.get_ticks_usec()
	LevelNav.bake(first, builder.walkable_bounds())
	var bake_ms: float = (Time.get_ticks_usec() - started) / 1000.0
	print("    city navmesh bake: %.0f ms for %d x %d squares" % [bake_ms, plan.width, plan.height])
	check(bake_ms < 1000.0, "the walkable-area map is made in under a second, took %.0f ms" % bake_ms)
	var from: Vector3 = builder.cell_center(plan.start)
	var ready: bool = false
	for i in 240:
		await physics_frames(1)
		if LevelNav.path(first, from, builder.cell_center(plan.finish)).size() >= 2:
			ready = true
			break
	check(ready, "the walkable-area map comes into use")
	var unreached: int = 0
	for c: Vector2i in plan.road_cells():
		var to: Vector3 = builder.cell_center(c)
		var path: PackedVector3Array = LevelNav.path(first, from, to)
		if path.is_empty() or path[path.size() - 1].distance_to(to) > 1.0:
			unreached += 1
	check(unreached == 0, "a path leads from the start to every street square, %d not reached" % unreached)

	# Rubble: a straight line across it is blocked, and the path goes round.
	var pair: Array = plan.rubble_edges()[0]
	var a: Vector2i = pair[0]
	var dir: int = pair[1]
	var b: Vector2i = a + CityPlan.DIRS[dir]
	var up := Vector3(0.0, 1.0, 0.0)
	var query := PhysicsRayQueryParameters3D.create(builder.cell_center(a) + up, builder.cell_center(b) + up, 1)
	var hit: Dictionary = first.get_world_3d().direct_space_state.intersect_ray(query)
	check(not hit.is_empty(), "a line along the street across the rubble hits something solid")
	var round_path: PackedVector3Array = LevelNav.path(first, builder.cell_center(a), builder.cell_center(b))
	var length: float = 0.0
	for i in range(1, round_path.size()):
		length += round_path[i - 1].distance_to(round_path[i])
	check(length > CityBuilder.CELL_SIZE * 2.0,
		"the walk between the two sides of the rubble goes round, %.0f m against %.0f m straight" % [length, CityBuilder.CELL_SIZE])
	first.free()
	await physics_frames(3)

	# The game's own level scene, as a city.
	var saved_level: Net.Level = Net.level
	var saved_seed: int = Net.map_seed
	Net.level = Net.Level.CITY
	Net.map_seed = SEED
	var main: Node3D = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	main.spawner.max_alive = 0
	await physics_frames(30)
	check(main.city != null and main.city.plan.signature() == plan.signature(), "the level builds the city for the session's seed")
	var player: Player = main.player
	check(player != null and player.is_on_floor() and main.city.cell_at(player.position) == plan.start,
		"the player stands on the ground in the start square")
	var ahead: Vector3 = main.city.cell_center(plan.route[1]) - main.city.cell_center(plan.route[0])
	check(player != null and (-player.global_transform.basis.z).dot(ahead.normalized()) > 0.99,
		"the player starts facing up the route")
	if player != null:
		player.reads_input = false
		# Zombies appear neither on top of the players nor a whole map away.
		var outside: int = 0
		var spots: Dictionary[Vector3, bool] = {}
		for i in 200:
			var spot: Vector3 = main.spawner._pick_spawn_point()
			spots[spot] = true
			var away: float = spot.distance_to(player.global_position)
			if away < main.CITY_SPAWN_DISTANCE or away > main.CITY_SPAWN_REACH:
				outside += 1
		check(outside == 0 and spots.size() >= 3,
			"200 spawn places are all %.0f to %.0f m from the player, %d outside, %d different places" % [
				main.CITY_SPAWN_DISTANCE, main.CITY_SPAWN_REACH, outside, spots.size()])
		# A zombie three squares along the route must walk the streets to the player.
		var zombie_at: Vector3 = main.city.cell_center(plan.route[3])
		var zombie: Zombie = main.spawner.spawn_at(zombie_at)
		var walk: float = LevelNav.path(main, zombie_at, player.position).size()
		var frames: int = 0
		while frames < 60 * 40 and is_equal_approx(player.health.health, 100.0):
			await physics_frames(10)
			frames += 10
		check(zombie != null and player.health.health < 100.0,
			"a zombie from three squares away reaches and hurts the player, after %.1f s (path of %d corners)" % [frames / 60.0, int(walk)])
	main.queue_free()
	await physics_frames(2)
	Net.level = saved_level
	Net.map_seed = saved_seed


## Every solid box under `node` as text: where it is and how big.
func _shapes_text(node: Node) -> String:
	var parts := PackedStringArray()
	for body: Node in node.find_children("*", "StaticBody3D", true, false):
		var shape := (body as StaticBody3D).get_child(0) as CollisionShape3D
		parts.append("%s %s" % [(body as StaticBody3D).global_position, (shape.shape as BoxShape3D).size])
	return "\n".join(parts)
