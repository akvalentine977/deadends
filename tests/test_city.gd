extends TestCase
## The generated city as a level: CityBuilder turns a plan into the same
## solid boxes every time, the walkable-area map joins the start to the
## finish and to every street square, rubble really closes a street, and the
## game's level scene builds a city, stands the player in it and lets a
## zombie walk the streets to them. A barricade is solid to players and
## bullets, invisible to zombies and the walkable-area map, takes exactly 18
## pistol shots, and is gone and back again on destroy and restore().
## tests/test_city_plan.gd checks the plan itself; this checks what is built.

const SEED: int = 424242
## Physics steps per second the tests wait in.
const PHYSICS_FPS: int = 60
## Seconds a zombie is given to walk round and hurt the player.
const ZOMBIE_WALK_SECONDS: int = 25
## Seconds the player walks into a standing barricade.
const PLAYER_WALK_SECONDS: int = 3
## Seconds the player walks through a gone or restored barricade.
const WALK_THROUGH_SECONDS: int = 2
## Physics frames a shot is given to land and settle.
const SHOT_SETTLE_FRAMES: int = 9
## Physics frames the trigger is held for one shot.
const TRIGGER_HOLD_FRAMES: int = 1
## Pistol shots that hit the barricade and leave it standing (the 18th, one
## more, destroys it).
const SHOTS_TO_STAND: int = 17
## A zombie's collision mask: the first three physics layers (1 + 2 + 4).
## Barricades sit on the fourth (bit 8), so they are not in it.
const ZOMBIE_LAYER_MASK: int = 7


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

	# A barricade: not on the world layer, so no path goes round it.
	var barricades: Array[Array] = plan.barricade_edges()
	check(barricades.size() >= 1 and plan.route.size() >= 6, "seed %d has a barricade and a long route, %d barricades, %d squares" % [SEED, barricades.size(), plan.route.size()])
	var bc: Vector2i = barricades[0][0]
	var bd: int = barricades[0][1]
	var bn: Vector2i = bc + CityPlan.DIRS[bd]
	query = PhysicsRayQueryParameters3D.create(builder.cell_center(bc) + up, builder.cell_center(bn) + up, 1)
	check(first.get_world_3d().direct_space_state.intersect_ray(query).is_empty(), "a line across the barricade on the world layer alone hits nothing, got %s" % str(first.get_world_3d().direct_space_state.intersect_ray(query).is_empty()))
	var straight: PackedVector3Array = LevelNav.path(first, builder.cell_center(bc), builder.cell_center(bn))
	var straight_length: float = 0.0
	for i in range(1, straight.size()):
		straight_length += straight[i - 1].distance_to(straight[i])
	check(straight.size() >= 2 and straight[straight.size() - 1].distance_to(builder.cell_center(bn)) < 1.0 and straight_length < CityBuilder.CELL_SIZE * 1.3,
		"the walk between the two sides of the barricade is straight through, %.1f m against %.0f m" % [straight_length, CityBuilder.CELL_SIZE])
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
	await _test_barricade(plan)
	Net.level = saved_level
	Net.map_seed = saved_seed


## One street step of barricade `plan.barricade_edges()[0]`, played in a fresh
## copy of the game's level: seen by rays, walked through by a zombie, a wall
## to the player, shot down by the pistol in 18 shots, walkable then, and back
## on restore().
func _test_barricade(plan: CityPlan) -> void:
	Net.level = Net.Level.CITY
	Net.map_seed = SEED
	var main: Node3D = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	main.spawner.max_alive = 0
	await physics_frames(30)
	var city: CityBuilder = main.city
	var pair: Array = plan.barricade_edges()[0]
	var near: Vector2i = pair[0]
	var far: Vector2i = near + CityPlan.DIRS[pair[1]]
	var step := Vector3(CityPlan.DIRS[pair[1]].x, 0.0, CityPlan.DIRS[pair[1]].y)
	var up := Vector3(0.0, 1.0, 0.0)
	var barricade: Barricade = main.get_node_or_null("City/Barricade0") as Barricade
	check(barricade != null, "City/Barricade0 exists, got %s" % str(barricade != null))
	if barricade == null:
		main.queue_free()
		return
	var expected: Vector3 = city.cell_center(near) + step * (CityBuilder.CELL_SIZE / 2.0)
	check(barricade.global_position.distance_to(expected) < 0.01, "Barricade0 stands on the street edge between its two squares, %.3f m from its middle" % barricade.global_position.distance_to(expected))
	check(main.get_node_or_null("City/Barricade%d" % (plan.barricade_edges().size() - 1)) != null
			and main.get_node_or_null("City/Barricade%d" % plan.barricade_edges().size()) == null,
		"there is one Barricade<n> for each barricade of the plan, %d" % plan.barricade_edges().size())
	check(barricade.collision_layer == 8 and barricade.collision_mask == 0 and not barricade.is_destroyed(),
		"it is on physics layer 4 only and starts whole, layer=%d, mask=%d, destroyed=%s" % [barricade.collision_layer, barricade.collision_mask, str(barricade.is_destroyed())])
	var hit_damage: float = (load("res://data/weapons/pistol.tres") as WeaponData).damage
	var health: Health = Health.find_on(barricade)
	check(health != null and is_equal_approx(health.max_health, hit_damage * 18.0), "its Health holds 18 pistol hits, %.0f" % health.max_health)
	var player: Player = main.player
	player.reads_input = false
	var ready: bool = false
	for i in 240:
		await physics_frames(1)
		if LevelNav.path(main, city.cell_center(near), city.cell_center(far)).size() >= 2:
			ready = true
			break
	check(ready, "the walkable-area map is ready in the barricade level, got %s" % str(ready))
	var space: PhysicsDirectSpaceState3D = main.get_world_3d().direct_space_state

	# Rays: the player's layers hit it, the navmesh and a zombie's layers do not.
	var along: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(city.cell_center(near) + up, city.cell_center(far) + up, player.collision_mask)
	check(space.intersect_ray(along).get("collider") == barricade, "a ray along the street on the player's layers hits the barricade, got %s" % str(space.intersect_ray(along).get("collider") == barricade))
	along.collision_mask = ZOMBIE_LAYER_MASK
	check(space.intersect_ray(along).is_empty(), "a ray on the zombies' layers does not, got %s" % str(space.intersect_ray(along).is_empty()))
	var walk: PackedVector3Array = LevelNav.path(main, city.cell_center(near), city.cell_center(far))
	var length: float = 0.0
	for i in range(1, walk.size()):
		length += walk[i - 1].distance_to(walk[i])
	check(not walk.is_empty() and walk[walk.size() - 1].distance_to(city.cell_center(far)) < 1.0 and length < CityBuilder.CELL_SIZE * 1.3, "the zombies' path through the barricade is about one square, %.1f m" % length)

	# A zombie walks through it to a player on the far side.
	_stand(player, city.cell_center(far))
	var zombie: Zombie = main.spawner.spawn_at(city.cell_center(near))
	var frames: int = 0
	while frames < int(ZOMBIE_WALK_SECONDS * PHYSICS_FPS) and is_equal_approx(player.health.health, 100.0):
		await physics_frames(10)
		frames += 10
	check(zombie != null and player.health.health < 100.0, "a zombie on one side reaches and hurts a player on the other side, after %.1f s" % (frames / float(PHYSICS_FPS)))
	check(is_instance_valid(zombie) and (zombie.global_position - barricade.global_position).dot(step) > 0.0,
		"the zombie is on the far side of the barricade, got %s" % str(is_instance_valid(zombie) and (zombie.global_position - barricade.global_position).dot(step) > 0.0))
	if is_instance_valid(zombie):
		Health.find_on(zombie).apply_damage(1000.0)
	player.health.reset()

	# The player is stopped by it.
	_stand(player, barricade.global_position - step * 4.0)
	player.aim_at(barricade.global_position + up)
	await physics_frames(10)
	player.move_intent = Vector2(0.0, 1.0)
	await physics_frames(int(PLAYER_WALK_SECONDS * PHYSICS_FPS))
	player.move_intent = Vector2.ZERO
	var depth: float = (player.global_position - barricade.global_position).dot(step)
	check(depth < -0.5 and depth > -1.5, "a player walking at the barricade for 3 s stands against it, %.2f m before its middle" % depth)

	# The pistol: 17 shots leave it standing, the 18th destroys it.
	var shots: Array[int] = [0]
	var fell: Array[int] = [0]
	player.weapon.shot_fired.connect(func(_from: Vector3, _to: Vector3, hit: Object) -> void:
		if hit == barricade:
			shots[0] += 1)
	barricade.destroyed.connect(func() -> void: fell[0] += 1)
	player.aim_at(barricade.global_position + up * 1.2)
	for i in SHOTS_TO_STAND:
		await _fire(player)
	check(shots[0] == SHOTS_TO_STAND and not barricade.is_destroyed() and fell[0] == 0 and is_equal_approx(health.health, health.max_health - float(SHOTS_TO_STAND) * hit_damage),
		"%d pistol shots hit it and leave it standing with %.0f health" % [SHOTS_TO_STAND, health.health])
	await _fire(player)
	check(shots[0] == SHOTS_TO_STAND + 1 and barricade.is_destroyed() and fell[0] == 1 and health.health == 0.0,
		"the %dth shot destroys it, and `destroyed` came once: shots=%d, destroyed=%s, fell=%d, health=%.0f" % [SHOTS_TO_STAND + 1, shots[0], str(barricade.is_destroyed()), fell[0], health.health])

	# Gone: a ray passes, the player walks through.
	along.collision_mask = player.collision_mask
	check(barricade.collision_layer == 0, "once destroyed it is on no layer, layer=%d" % barricade.collision_layer)
	check(space.intersect_ray(along).is_empty(), "a ray along the street passes, got %s" % str(space.intersect_ray(along).is_empty()))
	_stand(player, barricade.global_position - step * 3.0)
	player.aim_at(barricade.global_position + up)
	await physics_frames(10)
	player.move_intent = Vector2(0.0, 1.0)
	await physics_frames(int(WALK_THROUGH_SECONDS * PHYSICS_FPS))
	player.move_intent = Vector2.ZERO
	depth = (player.global_position - barricade.global_position).dot(step)
	check(depth > 1.0, "after it is destroyed the player walks through, %.2f m beyond its middle" % depth)

	# Back again.
	barricade.restore()
	await physics_frames(2)
	check(not barricade.is_destroyed() and health.health == health.max_health and barricade.collision_layer == 8
			and space.intersect_ray(along).get("collider") == barricade,
		"restore() makes it whole and solid again, health=%.0f of %.0f, layer=%d, ray hits it=%s" % [health.health, health.max_health, barricade.collision_layer, str(space.intersect_ray(along).get("collider") == barricade)])
	_stand(player, barricade.global_position - step * 3.0)
	player.aim_at(barricade.global_position + up)
	await physics_frames(10)
	player.move_intent = Vector2(0.0, 1.0)
	await physics_frames(int(WALK_THROUGH_SECONDS * PHYSICS_FPS))
	player.move_intent = Vector2.ZERO
	depth = (player.global_position - barricade.global_position).dot(step)
	check(depth < -0.5, "and it stops the player again, %.2f m" % depth)
	main.queue_free()
	await physics_frames(2)


## Puts `player` at `at` standing still.
func _stand(player: Player, at: Vector3) -> void:
	player.position = at + Vector3(0.0, 0.05, 0.0)
	player.velocity = Vector3.ZERO


## One pistol shot through the player's own trigger, with a full magazine.
func _fire(player: Player) -> void:
	if player.weapon.in_magazine == 0:
		player.weapon.refill()
	player.wants_fire = true
	await physics_frames(TRIGGER_HOLD_FRAMES)
	player.wants_fire = false
	await physics_frames(SHOT_SETTLE_FRAMES)


## Every solid box under `node` as text: where it is and how big.
func _shapes_text(node: Node) -> String:
	var parts := PackedStringArray()
	for body: Node in node.find_children("*", "StaticBody3D", true, false):
		var shape := (body as StaticBody3D).get_child(0) as CollisionShape3D
		parts.append("%s %s" % [(body as StaticBody3D).global_position, (shape.shape as BoxShape3D).size])
	return "\n".join(parts)
