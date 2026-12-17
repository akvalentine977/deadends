extends TestCase
## Checks the zombie (chasing, attacking, being shot, dying) and its spawner.

const ZOMBIE_SCENE: PackedScene = preload("res://scenes/zombie.tscn")


func _add_zombie(at: Vector3) -> Zombie:
	var zombie: Zombie = ZOMBIE_SCENE.instantiate()
	zombie.position = at
	root.add_child(zombie)
	return zombie


func _add_spawner(points: Array[Vector3], interval: float, max_alive: int) -> ZombieSpawner:
	var spawner := ZombieSpawner.new()
	spawner.zombie_scene = ZOMBIE_SCENE
	spawner.spawn_points = points
	spawner.spawn_interval = interval
	spawner.max_alive = max_alive
	root.add_child(spawner)
	return spawner


func _flat_distance(a: Node3D, b: Node3D) -> float:
	var d: Vector3 = a.global_position - b.global_position
	d.y = 0.0
	return d.length()


func _body_color(zombie: Zombie) -> Color:
	var body: MeshInstance3D = zombie.get_node("Body")
	return (body.material_override as StandardMaterial3D).albedo_color


func run() -> void:
	await _test_chase_and_attack()
	await _test_wind_up()
	await _test_no_players()
	await _test_shooting_and_death()
	await _test_dies_during_wind_up()
	_test_model_scenes()
	await _test_spawn_at()
	await _test_spawner_timer()
	await _test_spawner_fallbacks()


func _test_chase_and_attack() -> void:
	var floor_body: StaticBody3D = add_floor()
	var player: Player = add_player(Vector3.ZERO)
	var zombie: Zombie = _add_zombie(Vector3(0.0, 0.0, -8.0))
	await physics_frames(20)
	check(zombie.is_on_floor(), "zombie stands on the floor")
	check(zombie.target == player, "zombie picks the player as target")
	check(is_equal_approx(player.health.health, player.health.max_health),
		"no damage at 8 m, player health=%.1f" % player.health.health)

	# 8 m at 3.2 m/s: reaches 1.3 m after about 2.1 s.
	var start: float = _flat_distance(zombie, player)
	await physics_frames(60)
	var after: float = _flat_distance(zombie, player)
	check(absf((start - after) - zombie.move_speed) < 0.4,
		"zombie closes about move_speed %.1f m in 1 s: %.2f -> %.2f m" % [zombie.move_speed, start, after])

	# Record the physics frame of every hit from here on.
	var frame: Array[int] = [0]
	var hit_frames: Array[int] = []
	player.health.damaged.connect(func(_amount: float, _source: Node) -> void: hit_frames.append(frame[0]))
	var health_before: float = player.health.health
	for i in 240:
		frame[0] += 1
		await physics_frames(1)
	var d: float = _flat_distance(zombie, player)
	check(absf(d - zombie.attack_range) < 0.2,
		"zombie stops at about attack_range %.2f, distance=%.2f" % [zombie.attack_range, d])
	check(zombie.velocity.x == 0.0 and zombie.velocity.z == 0.0, "zombie stands still while attacking")
	var facing: Vector3 = -zombie.global_transform.basis.z
	var to_player: Vector3 = (player.global_position - zombie.global_position).normalized()
	check(facing.dot(to_player) > 0.99, "zombie faces the player, dot=%.3f" % facing.dot(to_player))
	check(absf(zombie.rotation.x) < 0.001 and absf(zombie.rotation.z) < 0.001,
		"zombie turns about the vertical axis only, x=%.3f z=%.3f" % [zombie.rotation.x, zombie.rotation.z])

	var lost: float = health_before - player.health.health
	check(hit_frames.size() >= 3, "zombie hits repeatedly: %d hits in 4 s" % hit_frames.size())
	check(absf(lost - hit_frames.size() * zombie.attack_damage) < 0.01,
		"each hit removes attack_damage %.1f: lost %.1f over %d hits" % [zombie.attack_damage, lost, hit_frames.size()])
	if hit_frames.size() >= 3:
		var gap: float = float(hit_frames[2] - hit_frames[1]) / 60.0
		check(absf(gap - zombie.attack_interval) < 0.1, "hits are attack_interval apart: gap=%.2f s" % gap)
	zombie.queue_free()
	player.queue_free()
	floor_body.queue_free()
	await physics_frames(3)


func _test_wind_up() -> void:
	var floor_body: StaticBody3D = add_floor()
	var player: Player = add_player(Vector3.ZERO)
	var zombie: Zombie = _add_zombie(Vector3(0.0, 0.0, -1.0))
	await physics_frames(15)
	check(is_equal_approx(player.health.health, player.health.max_health),
		"no hit during the 0.4 s wind-up (0.25 s in), health=%.1f" % player.health.health)
	await physics_frames(30)
	check(is_equal_approx(player.health.health, player.health.max_health - zombie.attack_damage),
		"first hit has landed after the wind-up (0.75 s in), health=%.1f" % player.health.health)
	zombie.queue_free()
	player.queue_free()
	floor_body.queue_free()
	await physics_frames(3)


func _test_no_players() -> void:
	var floor_body: StaticBody3D = add_floor()
	var zombie: Zombie = _add_zombie(Vector3(3.0, 0.0, 3.0))
	await physics_frames(30)
	var start: Vector3 = zombie.global_position
	await physics_frames(60)
	var moved: float = zombie.global_position.distance_to(start)
	check(zombie.target == null, "zombie has no target without players")
	check(moved < 0.01, "zombie stands still without players, moved %.3f m" % moved)
	zombie.queue_free()
	floor_body.queue_free()
	await physics_frames(3)


func _test_shooting_and_death() -> void:
	var floor_body: StaticBody3D = add_floor()
	var player: Player = add_player(Vector3.ZERO)
	var zombie: Zombie = _add_zombie(Vector3(0.0, 0.0, -6.0))
	zombie.move_speed = 0.0
	var health: Health = Health.find_on(zombie)
	var data: WeaponData = player.weapon.data
	var saved_spread: float = data.spread_degrees
	data.spread_degrees = 0.0
	await physics_frames(10)

	var killed_count: Array[int] = [0]
	zombie.killed.connect(func(_z: Zombie) -> void: killed_count[0] += 1)
	var color_before: Color = _body_color(zombie)
	var gap_frames: int = int(data.fire_interval * 60.0) + 3

	player.aim_at(zombie.global_position + Vector3(0.0, 0.9, 0.0))
	player.wants_fire = true
	await physics_frames(1)
	player.wants_fire = false
	check(absf(health.health - (health.max_health - data.damage)) < 0.01,
		"one shot removes weapon damage %.0f, zombie health=%.1f" % [data.damage, health.health])
	var color_flash: Color = _body_color(zombie)
	check(color_flash.get_luminance() > color_before.get_luminance(),
		"hit tints the body lighter: luminance %.3f -> %.3f" % [color_before.get_luminance(), color_flash.get_luminance()])

	var other: Zombie = _add_zombie(Vector3(5.0, 0.0, 5.0))
	other.move_speed = 0.0
	await physics_frames(1)
	check(_body_color(other).is_equal_approx(color_before),
		"another zombie is not tinted, luminance=%.3f" % _body_color(other).get_luminance())
	other.queue_free()

	await physics_frames(gap_frames)
	check(_body_color(zombie).is_equal_approx(color_before),
		"tint wears off, luminance=%.3f" % _body_color(zombie).get_luminance())

	var shots: int = 1
	while not health.is_dead and shots < 10:
		player.wants_fire = true
		await physics_frames(1)
		player.wants_fire = false
		shots += 1
		if not health.is_dead:
			await physics_frames(gap_frames)
	check(health.is_dead and shots == 3,
		"three pistol hits kill 100 hp, shots=%d health=%.1f" % [shots, health.health])
	check(killed_count[0] == 1, "killed fires exactly once, got %d" % killed_count[0])
	check(not zombie.is_in_group("zombies") and not zombie.is_alive(), "dead zombie leaves group zombies")
	check(zombie.collision_layer == 0 and zombie.collision_mask == 0, "dead zombie has no collision")

	health.apply_damage(50.0, player)
	check(killed_count[0] == 1, "killed still fired once after extra damage, got %d" % killed_count[0])
	await physics_frames(20)
	check(zombie.rotation.x > 0.5, "corpse is tipping over, rotation.x=%.2f rad" % zombie.rotation.x)
	check(is_instance_valid(zombie), "corpse still exists 0.33 s after death (corpse_time 0.6 s)")
	await physics_frames(50)
	check(not is_instance_valid(zombie), "corpse is freed once corpse_time 0.6 s has passed (1.2 s after death)")
	data.spread_degrees = saved_spread
	player.queue_free()
	floor_body.queue_free()
	await physics_frames(3)


func _test_dies_during_wind_up() -> void:
	var floor_body: StaticBody3D = add_floor()
	var player: Player = add_player(Vector3.ZERO)
	var striker: Zombie = _add_zombie(Vector3(0.0, 0.0, -1.0))
	await physics_frames(10)
	Health.find_on(striker).apply_damage(1000.0, player)
	await physics_frames(50)
	check(is_equal_approx(player.health.health, player.health.max_health),
		"zombie killed during its wind-up deals no damage, player health=%.1f" % player.health.health)
	player.queue_free()
	floor_body.queue_free()
	await physics_frames(3)


func _test_spawn_at() -> void:
	var floor_body: StaticBody3D = add_floor()
	var spawner: ZombieSpawner = _add_spawner([], 2.0, 12)
	spawner.enabled = false
	var spawned: Array[Zombie] = []
	var killed_signals: Array[int] = [0]
	spawner.zombie_spawned.connect(func(z: Zombie) -> void: spawned.append(z))
	spawner.zombie_killed.connect(func(_z: Zombie) -> void: killed_signals[0] += 1)
	var zombie: Zombie = spawner.spawn_at(Vector3(4.0, 0.0, 5.0))
	check(zombie != null and zombie.get_parent() == spawner, "spawn_at adds a zombie child to the spawner")
	check(spawned.size() == 1 and spawned[0] == zombie, "zombie_spawned fires once, got %d" % spawned.size())
	check(zombie.global_position.distance_to(Vector3(4.0, 0.0, 5.0)) < 0.01,
		"zombie placed at the point, at %s" % str(zombie.global_position))
	check(spawner.alive_count() == 1, "alive_count is 1, got %d" % spawner.alive_count())
	Health.find_on(zombie).apply_damage(1000.0)
	check(spawner.kills == 1 and killed_signals[0] == 1,
		"kills=%d, zombie_killed fired %d times" % [spawner.kills, killed_signals[0]])
	check(spawner.alive_count() == 0, "a dead zombie is not counted, alive_count=%d" % spawner.alive_count())
	# The null-scene path (push_error, returns null) is not exercised: the
	# expected ERROR line would break the "no ERROR: lines" rule for the run.
	await physics_frames(60)
	spawner.queue_free()
	floor_body.queue_free()
	await physics_frames(3)


func _test_spawner_timer() -> void:
	var floor_body: StaticBody3D = add_floor(120.0)
	var player: Player = add_player(Vector3.ZERO)
	# Points at 3 m (too close), 40 m and 45 m from the player.
	var points: Array[Vector3] = [Vector3(3.0, 0.0, 0.0), Vector3(40.0, 0.0, 0.0), Vector3(0.0, 0.0, 45.0)]
	var spawner: ZombieSpawner = _add_spawner(points, 0.1, 3)
	var positions: Array[Vector3] = []
	var peak: Array[int] = [0]
	spawner.zombie_spawned.connect(func(z: Zombie) -> void:
		positions.append(z.global_position)
		peak[0] = maxi(peak[0], spawner.alive_count()))
	await physics_frames(90)
	check(spawner.alive_count() == 3, "spawner fills up to max_alive 3, alive=%d" % spawner.alive_count())
	check(peak[0] == 3 and positions.size() == 3, "never exceeds max_alive: peak=%d, spawned=%d" % [peak[0], positions.size()])
	var near: int = 0
	for p: Vector3 in positions:
		if p.distance_to(points[0]) < 0.01:
			near += 1
	check(near == 0, "no zombie spawned within min_player_distance 8 m, %d of %d at the 3 m point" % [near, positions.size()])

	var victim: Zombie = null
	for child: Node in spawner.get_children():
		if child is Zombie:
			victim = child as Zombie
			break
	Health.find_on(victim).apply_damage(1000.0)
	await physics_frames(30)
	check(spawner.kills == 1 and positions.size() == 4,
		"a kill makes room for one more: kills=%d spawned=%d" % [spawner.kills, positions.size()])

	spawner.enabled = false
	for child: Node in spawner.get_children():
		if child is Zombie and (child as Zombie).is_alive():
			Health.find_on(child).apply_damage(1000.0)
	var count_before: int = positions.size()
	await physics_frames(60)
	check(positions.size() == count_before, "disabled spawner spawns nothing: %d -> %d" % [count_before, positions.size()])
	spawner.queue_free()
	player.queue_free()
	floor_body.queue_free()
	await physics_frames(3)


func _test_spawner_fallbacks() -> void:
	var floor_body: StaticBody3D = add_floor()
	var player: Player = add_player(Vector3.ZERO)
	var near_points: Array[Vector3] = [Vector3(2.0, 0.0, 0.0), Vector3(6.0, 0.0, 0.0), Vector3(0.0, 0.0, 4.0)]
	var fallback: ZombieSpawner = _add_spawner(near_points, 0.05, 1)
	var first: Array[Vector3] = []
	fallback.zombie_spawned.connect(func(z: Zombie) -> void: first.append(z.global_position))
	await physics_frames(10)
	check(first.size() == 1 and first[0].distance_to(Vector3(6.0, 0.0, 0.0)) < 0.01,
		"with every point too close the farthest is used, spawned at %s" % (str(first[0]) if first.size() > 0 else "nothing"))
	fallback.queue_free()

	var empty: ZombieSpawner = _add_spawner([], 0.05, 5)
	await physics_frames(20)
	check(empty.get_child_count() == 0, "no spawn points means no zombies, children=%d" % empty.get_child_count())
	empty.queue_free()
	player.queue_free()
	floor_body.queue_free()
	await physics_frames(3)


## The three model wrappers load, and the zombie one offers the four calls
## game code uses (and nothing breaks when asked for them with no AnimationPlayer
## to hand).
func _test_model_scenes() -> void:
	for path: String in [Zombie.MODEL_SCENE_PATH, Player.PISTOL_MODEL_PATH, CityBuilder.DOOR_MODEL_PATH]:
		var scene: PackedScene = load(path) as PackedScene
		check(scene != null, "model wrapper scene loads: %s" % path)
		if scene != null:
			var instance: Node = scene.instantiate()
			check(instance is Node3D, "model wrapper %s is a Node3D" % path)
			instance.free()
	var zombie_model: Node = (load(Zombie.MODEL_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(zombie_model)
	for method: String in ["play_walk", "play_attack", "play_idle", "play_death"]:
		check(zombie_model.has_method(method), "zombie_model has %s()" % method)
		check(zombie_model.call(method) is bool, "zombie_model.%s() answers true or false" % method)
	zombie_model.queue_free()
