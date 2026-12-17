extends TestCase
## End-to-end check of the milestone-1 level: the room loads, zombies spawn and
## reach the player, the HUD follows, the player can kill a zombie, and an idle
## player eventually dies and gets the restart message. Before that: the AI-made
## model wrappers load with the right collision, and the asset bench exists only
## when asked for.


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
	check(hud.ammo_label.text == "12 / ∞", "HUD shows starting ammunition: '%s'" % hud.ammo_label.text)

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

	# Kill the nearest one with the pistol while it walks in.
	var zombie: Zombie = null
	for node: Node in main.get_tree().get_nodes_in_group("zombies"):
		var candidate := node as Zombie
		if zombie == null or candidate.global_position.distance_to(player.global_position) \
				< zombie.global_position.distance_to(player.global_position):
			zombie = candidate
	check(zombie != null, "there is a zombie to shoot")
	if zombie == null:
		return
	var data: WeaponData = player.weapon.data
	var saved_spread: float = data.spread_degrees
	data.spread_degrees = 0.0
	var shots: int = 0
	while is_instance_valid(zombie) and zombie.is_alive() and shots < 12:
		player.aim_at(zombie.global_position + Vector3(0.0, 1.0, 0.0))
		player.wants_fire = true
		await physics_frames(1)
		player.wants_fire = false
		await physics_frames(int(data.fire_interval * 60.0) + 3)
		shots += 1
	data.spread_degrees = saved_spread
	check(spawner.kills == 1, "shooting kills a zombie, kills=%d after %d shots" % [spawner.kills, shots])
	check(hud.kills_label.text == "Kills 1", "HUD counts the kill: '%s'" % hud.kills_label.text)
	check(hud.ammo_label.text.begins_with("%d / " % (data.magazine_size - shots)),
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
	check(rifle_shapes.is_empty(), "the rifle has no collision shape, found %d" % rifle_shapes.size())
	check(couch_shapes.size() == 1, "the couch has exactly one collision shape, found %d" % couch_shapes.size())
	if couch_shapes.size() == 1:
		var body := couch_shapes[0].get_parent() as StaticBody3D
		check(body != null and body.collision_layer == 1, "the couch's box is a static body on the world layer")
		var box := (couch_shapes[0] as CollisionShape3D).shape as BoxShape3D
		check(box != null and absf(box.size.x - 2.3) < 0.1, "the couch's box is about 2.3 m wide")
	rifle.free()
	couch.free()

	# Without --bench nothing of the bench exists.
	var main: Node3D = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	await physics_frames(5)
	check(main.get_node_or_null("AssetBench") == null and main.get_tree().get_nodes_in_group("asset_bench").is_empty(),
		"the normal room contains no bench nodes")
	check(main.get_tree().root.get_node_or_null("DevBench") == null, "no DevBench node without --bench")
	check(main.spawner.max_alive > 0, "zombie spawning stays on without --bench")

	# Asked for, the bench stands one thing per wrapper scene plus the 1.8 m box.
	var bench: Node = (load("res://scripts/dev_bench.gd") as GDScript).new() as Node
	root.add_child(bench)
	bench.build(main)
	var files: Array[String] = bench.scene_files()
	check(files.has("rifle_model.tscn") and files.has("couch_model.tscn"), "the bench finds the new wrappers: %s" % [files])
	var holders: int = 0
	for child: Node in bench.bench.get_children():
		if child is Node3D and not (child is Label3D) and child.name != &"Reference":
			holders += 1
	check(holders == files.size(), "the bench holds one thing per wrapper scene, %d of %d" % [holders, files.size()])
	var reference: MeshInstance3D = bench.bench.get_node_or_null("Reference") as MeshInstance3D
	check(reference != null and absf(reference.get_aabb().size.y - 1.8) < 0.001, "the bench has a 1.8 m reference box")
	check(main.spawner.max_alive == 0, "the bench turns zombie spawning off")
	check(absf(main.player.position.z - 6.0) < 0.001, "the bench puts the player 6 m back, z=%.2f" % main.player.position.z)
	bench.free()
	main.queue_free()
	await physics_frames(2)


func _load_scene(path: String) -> Node3D:
	var scene: PackedScene = load(path) as PackedScene
	return scene.instantiate() as Node3D if scene != null else null
