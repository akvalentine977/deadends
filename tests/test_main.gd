extends TestCase
## End-to-end check of the milestone-1 level: the room loads, zombies spawn and
## reach the player, the HUD follows, the player can kill a zombie, and an idle
## player eventually dies and gets the restart message. Before that: the AI-made
## model wrappers load with the right collision, and the asset bench exists only
## when asked for.

## Expected sizes and distances for the couch wrapper and the bench, in metres,
## written here on purpose and not read from the code under test.
const COUCH_WIDTH_M: float = 2.3
const WIDTH_TOLERANCE_M: float = 0.1
const REFERENCE_HEIGHT_M: float = 1.8
const REFERENCE_TOLERANCE_M: float = 0.001
const PLAYER_DISTANCE_M: float = 6.0
const DISTANCE_TOLERANCE_M: float = 0.001
## World collision layer (bit value) of a static prop.
const WORLD_LAYER: int = 1

## Physics steps the shooting check waits, in all, for a zombie to be in view.
const LINE_WAIT_FRAMES: int = 600
## Height above a zombie's feet the shooting check aims at, in metres.
const AIM_HEIGHT: float = 1.0

func run() -> void:
	await _check_models_and_bench()
	var main: Node3D = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	await physics_frames(30)

	var player: Player = main.player
	var spawner: ZombieSpawner = main.spawner
	var hud: Hud = main.hud
	check(player != null and spawner != null and hud != null, "main creates the player, spawner and HUD")
	if player == null or spawner == null or hud == null:
		return
	check(player.is_on_floor(), "player stands on the room floor, y=%.3f" % player.position.y)
	check(hud.health_label.text == "Health 100 / 100", "HUD shows starting health: '%s'" % hud.health_label.text)
	check(hud.ammo_label.text == "%s  %d / %d" % [player.weapon.data.display_name, player.weapon.data.magazine_size, player.weapon.data.starting_reserve] and player.weapon.data.starting_reserve > 0, "HUD shows starting ammunition: '%s'" % hud.ammo_label.text)

	# The walls hold: with spawning off, push the player east for 6 s (no crate
	# is in that line) and it must stop against the wall, 0.4 m short of x = 15.
	spawner.enabled = false
	player.reads_input = false
	player.move_intent = Vector2(1.0, 0.0)
	await physics_frames(360)
	player.move_intent = Vector2.ZERO
	check(player.position.x > 14.0 and player.position.x < 15.0,
		"east wall stops the player, x=%.2f" % player.position.x)
	check(spawner.alive_count() == 0, "nothing spawns while the spawner is off, alive=%d" % spawner.alive_count())

	# The first wave starts when its break runs out, and zombies come.
	var waves: Waves = main.waves
	check(waves.number == 0 and hud.wave_label.text.begins_with("Wave 1 in "),
		"before the first wave the HUD counts down: '%s'" % hud.wave_label.text)
	spawner.enabled = true
	waves.break_left = 0.5
	await physics_frames(30 + int(waves.spawn_gap * 60.0) + 10)
	check(waves.number == 1 and spawner.alive_count() >= 1,
		"wave 1 starts and a zombie spawns, wave=%d alive=%d" % [waves.number, spawner.alive_count()])
	check(hud.wave_label.text == "Wave 1  -  %d left" % waves.wave_size(1, 1),
		"HUD shows the wave and how many are left: '%s'" % hud.wave_label.text)
	check(player.is_alive() and is_equal_approx(player.health.health, 100.0),
		"player is unhurt before the shooting check, health=%.0f" % player.health.health)

	# Kill one with the pistol while they walk in. A zombie can appear anywhere
	# round the room, a crate may stand in the way, and another zombie may step
	# into the line. So: the target is the nearest zombie in view, it is kept
	# for as long as it stays alive and in view (three hits on one zombie kill
	# it; spreading them over several might kill none), and fire is held while
	# none is in view.
	check(spawner.alive_count() >= 1, "there is a zombie to shoot")
	var data: WeaponData = player.weapon.data
	var saved_spread: float = data.spread_degrees
	data.spread_degrees = 0.0
	var shots: int = 0
	var blocked: int = 0
	var zombie: Zombie = null
	while spawner.kills == 0 and shots < data.magazine_size and blocked < LINE_WAIT_FRAMES:
		if not _in_view(main, player, zombie):
			zombie = _nearest_in_view(main, player)
		if zombie == null:
			blocked += 1
			await physics_frames(1)
			continue
		player.aim_at(zombie.global_position + Vector3(0.0, AIM_HEIGHT, 0.0))
		player.wants_fire = true
		await physics_frames(1)
		player.wants_fire = false
		await physics_frames(int(data.fire_interval * 60.0) + 3)
		shots += 1
	data.spread_degrees = saved_spread
	check(spawner.kills == 1, "shooting kills a zombie, kills=%d after %d shots and %d steps waiting for a clear line" % [spawner.kills, shots, blocked])
	check(hud.kills_label.text == "Kills 1", "HUD counts the kill: '%s'" % hud.kills_label.text)
	check(hud.ammo_label.text.begins_with("%s  %d / " % [data.display_name, data.magazine_size - shots]),
		"HUD follows the ammunition: '%s'" % hud.ammo_label.text)
	check(hud.wave_label.text == "Wave 1  -  %d left" % (waves.wave_size(1, 1) - 1),
		"HUD counts the wave down: '%s'" % hud.wave_label.text)

	# Stand still: the rest of the wave must reach the player and kill it.
	await physics_frames(120)
	check(spawner.alive_count() >= 2, "zombies keep spawning, alive=%d" % spawner.alive_count())
	var frames: int = 0
	while player.is_alive() and frames < 60 * 90:
		await physics_frames(30)
		frames += 30
	check(not player.is_alive(), "an idle player is killed, after %.1f s" % (frames / 60.0))
	check(hud.health_label.text == "Health 0 / 100", "HUD shows zero health: '%s'" % hud.health_label.text)
	check(hud.message_label.visible and hud.message_label.text.contains("You died"),
		"HUD shows the death message: '%s'" % hud.message_label.text.replace("\n", " | "))
	check(not spawner.enabled, "spawning stops when the player dies")


## The rifle and couch wrapper scenes, and the bench (scripts/dev_bench.gd).
func _check_models_and_bench() -> void:
	var rifle: Node3D = _load_scene("res://scenes/models/rifle_model.tscn")
	var couch: Node3D = _load_scene("res://scenes/models/couch_model.tscn")
	check(rifle != null, "the rifle wrapper scene loads")
	check(couch != null, "the couch wrapper scene loads")
	if rifle == null or couch == null:
		return
	var rifle_shapes: Array[Node] = rifle.find_children("*", "CollisionShape3D", true, false)
	var couch_shapes: Array[Node] = couch.find_children("*", "CollisionShape3D", true, false)
	check(rifle_shapes.is_empty(), "the rifle has no collision shape, expected 0, found %d" % rifle_shapes.size())
	check(couch_shapes.size() == 1, "the couch has exactly one collision shape, expected 1, found %d" % couch_shapes.size())
	if couch_shapes.size() == 1:
		var body := couch_shapes[0].get_parent() as StaticBody3D
		var layer: int = body.collision_layer if body != null else -1
		check(layer == WORLD_LAYER, "the couch's box is a static body on the world layer, expected %d, found %d" % [WORLD_LAYER, layer])
		var box := (couch_shapes[0] as CollisionShape3D).shape as BoxShape3D
		var width_m: float = box.size.x if box != null else -1.0
		check(absf(width_m - COUCH_WIDTH_M) < WIDTH_TOLERANCE_M,
			"the couch's box is %.2f m wide within %.2f m, measured %.2f m" % [COUCH_WIDTH_M, WIDTH_TOLERANCE_M, width_m])
	rifle.free()
	couch.free()

	# The --bench gate in boot.gd: the options parser, with and without the flag.
	var boot: GDScript = load("res://scripts/boot.gd") as GDScript
	var plain: Dictionary = boot.parse_launch_arguments(PackedStringArray(["--solo"]))
	var wanted: Dictionary = boot.parse_launch_arguments(PackedStringArray(["--solo", "--bench"]))
	var no_solo: Dictionary = boot.parse_launch_arguments(PackedStringArray(["--bench"]))
	check(not boot.bench_wanted(plain), "no bench without --bench, measured bench_wanted=%s" % boot.bench_wanted(plain))
	check(boot.bench_wanted(wanted), "--solo --bench asks for the bench, measured bench_wanted=%s" % boot.bench_wanted(wanted))
	check(not boot.bench_wanted(no_solo), "--bench without --solo is refused, measured bench_wanted=%s, action='%s'" % [boot.bench_wanted(no_solo), no_solo["action"]])

	# Without --bench nothing of the bench exists.
	var main: Node3D = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	await physics_frames(5)
	check(main.get_node_or_null("AssetBench") == null and main.get_tree().get_nodes_in_group("asset_bench").is_empty(),
		"the normal room contains no bench nodes")
	check(main.get_tree().root.get_node_or_null("DevBench") == null, "no DevBench node without --bench")
	var normal_enabled: bool = main.spawner != null and main.spawner.enabled
	var normal_capacity: int = main.spawner.max_alive if main.spawner != null else -1
	check(normal_enabled and normal_capacity > 0,
		"zombie spawning stays on without --bench, expected enabled and capacity > 0, measured enabled=%s capacity=%d" % [normal_enabled, normal_capacity])

	# Asked for, the bench stands one thing per wrapper scene plus the 1.8 m box.
	# It builds only in a solo session; in any other it refuses and changes nothing.
	var saved_mode: Net.Mode = Net.mode
	var bench: Node = (load("res://scripts/dev_bench.gd") as GDScript).new() as Node
	root.add_child(bench)
	Net.mode = Net.Mode.HOST
	bench.build(main)
	check(bench.bench == null and main.get_node_or_null("AssetBench") == null and main.spawner.max_alive > 0,
		"the bench refuses to build in a hosted session, measured bench node %s" % bench.bench)
	Net.mode = Net.Mode.SOLO
	bench.build(main)
	Net.mode = saved_mode
	var files: Array[String] = bench.scene_files()
	check(files.has("rifle_model.tscn") and files.has("couch_model.tscn"), "the bench finds the new wrappers: %s" % [files])
	var holders: int = 0
	for child: Node in bench.bench.get_children():
		if child is Node3D and not (child is Label3D) and child.name != &"Reference":
			holders += 1
	check(holders == files.size(), "the bench holds one thing per wrapper scene, %d of %d" % [holders, files.size()])
	var reference: MeshInstance3D = bench.bench.get_node_or_null("Reference") as MeshInstance3D
	var reference_m: float = reference.get_aabb().size.y if reference != null else -1.0
	check(absf(reference_m - REFERENCE_HEIGHT_M) < REFERENCE_TOLERANCE_M,
		"the bench has a %.1f m reference box, measured %.3f m" % [REFERENCE_HEIGHT_M, reference_m])
	var capacity: int = main.spawner.max_alive if main.spawner != null else -1
	check(capacity == 0, "the bench turns zombie spawning off, expected capacity 0, measured %d" % capacity)
	var player_z_m: float = main.player.position.z if main.player != null else INF
	check(absf(player_z_m - PLAYER_DISTANCE_M) < DISTANCE_TOLERANCE_M,
		"the bench puts the player %.1f m back, measured z=%.2f m" % [PLAYER_DISTANCE_M, player_z_m])
	bench.free()
	main.queue_free()
	await physics_frames(2)


func _load_scene(path: String) -> Node3D:
	var scene: PackedScene = load(path) as PackedScene
	return scene.instantiate() as Node3D if scene != null else null


## The living zombie nearest `player` with nothing of the world between the
## player's gun and its chest, or null.
func _nearest_in_view(main: Node3D, player: Player) -> Zombie:
	var best: Zombie = null
	var from: Vector3 = player.weapon.global_position
	for node: Node in main.get_tree().get_nodes_in_group("zombies"):
		var one := node as Zombie
		if best != null and one != null and one.global_position.distance_to(from) >= best.global_position.distance_to(from):
			continue
		if _in_view(main, player, one):
			best = one
	return best


## True when `zombie` is alive and nothing of the world is between the
## player's gun and its chest.
func _in_view(main: Node3D, player: Player, zombie: Zombie) -> bool:
	if zombie == null or not is_instance_valid(zombie) or not zombie.is_alive() or zombie.is_queued_for_deletion():
		return false
	var query := PhysicsRayQueryParameters3D.create(player.weapon.global_position, zombie.global_position + Vector3(0.0, AIM_HEIGHT, 0.0), 1)
	return main.get_world_3d().direct_space_state.intersect_ray(query).is_empty()
