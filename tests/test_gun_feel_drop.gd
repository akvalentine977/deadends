extends TestCase
## Checks the reload's magazine swap: the old magazine falls out of the gun onto
## the real surface below and stays (DroppedMagazine), the new one comes in from
## off-screen along the path a support hand would follow (GunModel.HandTarget),
## and the dropped magazines go when a map section ends or a round restarts.
## Headless: the numbers behind the pictures (positions, heights, angles).

const PISTOL_SCENE: String = "res://scenes/models/pistol_model.tscn"
## The raised box's top, metres (the floor's top is 0).
const BOX_TOP: float = 1.0
const BOX_CENTER_X: float = 8.0
## Half the raised box's width, and how far inside its edge the player stands
## for the "falls past the edge" case (the gun hangs about 0.2 m to the right).
const BOX_HALF_WIDTH: float = 3.0
const EDGE_INSET: float = 0.1
## How near the surface the lowest point of a resting magazine must be, metres.
const REST_HEIGHT_TOLERANCE: float = 0.02
## The most a lying magazine's long axis may be from horizontal, degrees.
const LYING_TOLERANCE_DEGREES: float = 10.0
## Frames to wait for a dropped magazine to come to rest (4 s).
const SETTLE_FRAMES: int = 240
## Seed of the map used in the section-change check.
const SECTION_SEED: int = 7


func run() -> void:
	await _test_drop_per_reload()
	await _test_rests_on_surfaces()
	await _test_fallback_height()
	await _test_incoming_magazine()
	await _test_cleared_by_game_hooks()


## A player standing at `at` with the owner's view of a pistol, as the game builds it.
func _make_view(at: Vector3) -> Array:
	var player: Player = add_player(at)
	await physics_frames(30)
	var gun: GunModel = (load(PISTOL_SCENE) as PackedScene).instantiate() as GunModel
	var view := GunView.new()
	player.camera.add_child(view)
	view.setup(player, player.weapon, gun, Player.PISTOL_HELD_AT)
	await physics_frames(40)
	return [player, view, gun]


func _reload_frames(weapon: Weapon) -> int:
	return int(weapon.data.reload_time * 60.0) + 12


## Starts a reload on a gun with rounds missing; true when it started.
func _reload(weapon: Weapon) -> bool:
	weapon.in_magazine = 5
	return weapon.start_reload()


func _dropped(node_root: Node) -> Array[Node]:
	return node_root.get_tree().get_nodes_in_group(DroppedMagazine.GROUP)


## The lowest world height of the dropped magazine's box.
func _lowest(dropped: Node) -> float:
	var mesh: MeshInstance3D = dropped.get_child(0) as MeshInstance3D
	return (mesh.global_transform * mesh.get_aabb()).position.y


func _test_drop_per_reload() -> void:
	add_floor()
	var made: Array = await _make_view(Vector3(0.0, 0.2, 0.0))
	var player: Player = made[0]
	var weapon: Weapon = player.weapon
	var tree: SceneTree = root.get_tree()
	DroppedMagazine.clear_all(tree)

	# Shots drop nothing.
	for i in 3:
		weapon.try_fire()
		await physics_frames(12)
	check(DroppedMagazine.count(tree) == 0, "shots drop no magazine, count %d" % DroppedMagazine.count(tree))
	# A reload that cannot start (full magazine) drops nothing.
	weapon.refill()
	check(not weapon.start_reload(), "(setup) a full gun cannot reload")
	await physics_frames(_reload_frames(weapon))
	check(DroppedMagazine.count(tree) == 0, "a reload that cannot start drops nothing, count %d" % DroppedMagazine.count(tree))
	# One reload, one magazine: made early in the reload, not again.
	check(_reload(weapon), "(setup) a reload starts")
	await physics_frames(int(weapon.data.reload_time * 60.0 * 0.15))
	check(DroppedMagazine.count(tree) == 0, "no magazine falls before the old one is out of the grip, count %d" % DroppedMagazine.count(tree))
	await physics_frames(int(weapon.data.reload_time * 60.0 * 0.15))
	check(DroppedMagazine.count(tree) == 1, "the old magazine is let go early in the reload, count %d" % DroppedMagazine.count(tree))
	await physics_frames(_reload_frames(weapon))
	check(DroppedMagazine.count(tree) == 1, "one reload makes one magazine, count %d" % DroppedMagazine.count(tree))
	var first: Node3D = _dropped(root)[0] as Node3D
	check(first.top_level and first.get_parent() != player.camera, "it flies in the world, not under the camera")
	var shadows: bool = true
	for mesh: Node in first.find_children("*", "MeshInstance3D", true, false):
		shadows = shadows and (mesh as MeshInstance3D).cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	check(shadows, "the dropped magazine casts a shadow")
	weapon.try_fire()
	await physics_frames(20)
	check(DroppedMagazine.count(tree) == 1, "a shot after the reload adds none, count %d" % DroppedMagazine.count(tree))
	check(_reload(weapon), "(setup) a second reload starts")
	await physics_frames(_reload_frames(weapon))
	check(DroppedMagazine.count(tree) == 2, "a second reload makes a second magazine, count %d" % DroppedMagazine.count(tree))
	# A reload cut off before the magazine is out leaves nothing behind.
	DroppedMagazine.clear_all(tree)
	check(_reload(weapon), "(setup) a third reload starts")
	await physics_frames(5)
	weapon.refill()
	(made[1] as GunView).equip()
	await physics_frames(_reload_frames(weapon))
	check(DroppedMagazine.count(tree) == 0, "a reload cut off at once drops nothing, count %d" % DroppedMagazine.count(tree))
	DroppedMagazine.clear_all(tree)
	player.queue_free()


func _test_rests_on_surfaces() -> void:
	var box := StaticBody3D.new()
	box.collision_layer = 1
	box.collision_mask = 0
	var shape := CollisionShape3D.new()
	var shape_box := BoxShape3D.new()
	shape_box.size = Vector3(6.0, BOX_TOP, 6.0)
	shape.shape = shape_box
	box.add_child(shape)
	box.position = Vector3(BOX_CENTER_X, BOX_TOP * 0.5, 0.0)
	root.add_child(box)
	var tree: SceneTree = root.get_tree()
	var cases: Array[Array] = [
		["the floor", Vector3(0.0, 0.2, 0.0), 0.0],
		["the raised box", Vector3(BOX_CENTER_X, BOX_TOP + 0.2, 0.0), BOX_TOP],
		# The player stands near the box's edge, the gun hangs past it: the magazine
		# falls to the floor, a metre below the player's own feet.
		["the floor beside the raised box", Vector3(BOX_CENTER_X + BOX_HALF_WIDTH - EDGE_INSET, BOX_TOP + 0.2, 0.0), 0.0],
	]
	for case: Array in cases:
		var name: String = case[0]
		var surface: float = case[2]
		var made: Array = await _make_view(case[1])
		var player: Player = made[0]
		DroppedMagazine.clear_all(tree)
		_reload(player.weapon)
		await physics_frames(int(player.weapon.data.reload_time * 60.0 * 0.3))
		var list: Array[Node] = _dropped(root)
		check(list.size() == 1, "(setup) one magazine falls onto %s" % name)
		if list.is_empty():
			player.queue_free()
			continue
		var dropped: DroppedMagazine = list[0] as DroppedMagazine
		var start_y: float = dropped.global_position.y
		var lowest: float = INF
		var settled_at: int = -1
		for frame in SETTLE_FRAMES:
			lowest = minf(lowest, _lowest(dropped))
			if dropped.is_resting() and settled_at < 0:
				settled_at = frame
				break
			await physics_frames(1)
		lowest = minf(lowest, _lowest(dropped))
		check(start_y > surface + 0.3, "(setup) it starts well above %s, y=%.2f" % [name, start_y])
		check(settled_at >= 0, "it comes to rest on %s within %d frames, at %s, found surface %.2f, player at %s" % [name, SETTLE_FRAMES, dropped.global_position, dropped.surface_y, player.global_position])
		check(lowest >= surface - 0.001, "it is never below %s, lowest %.4f over %.2f" % [name, lowest, surface])
		var rest_low: float = _lowest(dropped)
		check(absf(rest_low - surface) < REST_HEIGHT_TOLERANCE, "it rests on %s, lowest point %.4f vs %.2f, at %s" % [name, rest_low, surface, dropped.global_position])
		var mesh: MeshInstance3D = dropped.get_child(0) as MeshInstance3D
		var long_axis: Vector3 = mesh.global_transform.basis.y.normalized()
		var tilt: float = rad_to_deg(asin(clampf(absf(long_axis.y), 0.0, 1.0)))
		check(tilt < LYING_TOLERANCE_DEGREES, "it lies on its side on %s, long axis %.1f deg from horizontal" % [name, tilt])
		var thin_axis: Vector3 = mesh.global_transform.basis.z.normalized()
		check(absf(thin_axis.y) > 0.98, "its thin side is up or down on %s, %.3f" % [name, thin_axis.y])
		# It stays: later frames change nothing.
		var where: Vector3 = dropped.global_position
		await physics_frames(30)
		check(dropped.global_position.distance_to(where) < 1e-6, "it stays where it lies on %s" % name)
		DroppedMagazine.clear_all(tree)
		player.queue_free()
		await physics_frames(2)
	box.queue_free()


## Nothing below: it lies at the height it was given.
func _test_fallback_height() -> void:
	var gun: GunModel = (load(PISTOL_SCENE) as PackedScene).instantiate() as GunModel
	root.add_child(gun)
	gun.global_position = Vector3(200.0, 5.0, 200.0)
	await physics_frames(2)
	var source: MeshInstance3D = gun.find_child("Magazine", true, false) as MeshInstance3D
	var dropped := DroppedMagazine.new()
	root.add_child(dropped)
	check(dropped.build_from(source), "(setup) a copy of the magazine mesh is made")
	dropped.launch(Vector3(0.5, 0.0, 0.0), 3.0)
	await physics_frames(SETTLE_FRAMES)
	check(dropped.is_resting() and absf(_lowest(dropped) - 3.0) < REST_HEIGHT_TOLERANCE,
		"with no surface below it lies at the given height, lowest %.3f" % _lowest(dropped))
	DroppedMagazine.clear_all(root.get_tree())
	gun.queue_free()


func _test_incoming_magazine() -> void:
	var made: Array = await _make_view(Vector3(0.0, 0.2, 0.0))
	var player: Player = made[0]
	var gun: GunModel = made[2]
	var weapon: Weapon = player.weapon
	var camera: Camera3D = player.camera
	var magazine: MeshInstance3D = gun.find_child("Magazine", true, false) as MeshInstance3D
	var hand: Node3D = gun.get_hand_target()
	check(hand != null and hand.name == &"HandTarget" and hand.get_parent() == gun, "the gun has a HandTarget marker")
	var box: AABB = magazine.get_aabb()
	var base_local := Vector3(box.get_center().x, box.position.y, box.get_center().z)
	var rest: Transform3D = magazine.transform
	check((hand.global_position - magazine.global_transform * base_local).length() < 1e-4 and not gun.is_magazine_in_hand(),
		"at rest the HandTarget sits on the magazine's base and no hand is needed")
	check(camera.is_position_in_frustum(magazine.global_position), "(setup) the held magazine is in the camera's view")
	var total: float = weapon.data.reload_time
	_reload(weapon)
	var frames: int = int(total * 60.0) + 12
	var first_in_hand: int = -1
	var hidden_seen: bool = false
	var entered_view: bool = false
	var follow_error: float = 0.0
	var carried: int = 0
	var lined_up: Transform3D = Transform3D.IDENTITY
	var lined_at: int = -1
	var seated_hand: Vector3 = Vector3.ZERO
	var hand_at_lineup: Vector3 = Vector3.ZERO
	var start_outside: bool = false
	var start_hand_outside: bool = false
	var after_end_ok: bool = false
	for frame in frames:
		await physics_frames(1)
		var t: float = float(frame + 1) / 60.0 / total
		var base_now: Vector3 = magazine.global_transform * base_local
		if not magazine.visible and t > 0.22 and t < 0.30:
			hidden_seen = true
		if gun.is_magazine_in_hand():
			carried += 1
			follow_error = maxf(follow_error, (hand.global_position - base_now).length())
			if first_in_hand < 0:
				first_in_hand = frame
				start_outside = magazine.visible and not camera.is_position_in_frustum(magazine.global_position)
				start_hand_outside = not camera.is_position_in_frustum(hand.global_position)
			elif camera.is_position_in_frustum(magazine.global_position):
				entered_view = true
			if t >= 0.65 and lined_at < 0:
				lined_at = frame
				lined_up = magazine.transform
				hand_at_lineup = hand.global_position
			if t >= 0.80:
				seated_hand = hand.global_position
	await physics_frames(_reload_frames(weapon))
	check(hidden_seen, "the magazine is out of sight between the drop and the new one coming")
	check(first_in_hand >= 0 and start_outside, "the incoming magazine starts outside the camera's view")
	check(start_hand_outside, "and so does the HandTarget at that moment")
	check(entered_view, "it comes into view during the carry")
	check(carried > 10, "a hand is needed for a good part of the reload, %d frames" % carried)
	check(follow_error < 1e-4, "HandTarget stays on the magazine's base throughout the carry and insert, worst %.6f m" % follow_error)
	# Lined up just below the grip: the same orientation as at rest, shifted along the grip's axis only.
	var axis: Vector3 = rest.basis.y.normalized()
	var shift: Vector3 = lined_up.origin - rest.origin
	var across: float = (shift - axis * shift.dot(axis)).length()
	var angle: float = rad_to_deg(lined_up.basis.orthonormalized().get_rotation_quaternion().angle_to(rest.basis.orthonormalized().get_rotation_quaternion()))
	check(lined_at >= 0 and angle < 2.0 and across < 0.02 and shift.dot(axis) < -0.1,
		"lined up below the grip on its axis: turned %.1f deg, off axis %.4f, below %.3f (model units)" % [angle, across, -shift.dot(axis)])
	var pushed: Vector3 = seated_hand - hand_at_lineup
	var up_axis: Vector3 = magazine.global_transform.basis.y.normalized()
	check(pushed.length() > 0.03 and pushed.normalized().dot(up_axis) > 0.9,
		"the HandTarget pushes in along the grip's axis, %.3f m, alignment %.2f" % [pushed.length(), pushed.normalized().dot(up_axis)])
	check(not gun.is_magazine_in_hand() and magazine.visible and magazine.transform.is_equal_approx(rest),
		"at the end the magazine is visible at exact rest and no hand is needed")
	check((hand.global_position - magazine.global_transform * base_local).length() < 1e-4, "and HandTarget is on the seated magazine's base")
	# The seat jolts the gun.
	var jolts: Array[int] = [0]
	gun.magazine_seated.connect(func() -> void: jolts[0] += 1)
	var view: GunView = made[1]
	var best: float = 0.0
	_reload(weapon)
	for frame in frames:
		await physics_frames(1)
		best = maxf(best, view.pose_offset().y)
	check(jolts[0] == 1, "magazine_seated is emitted once per reload, %d" % jolts[0])
	check(best > 0.005 or view.pose_offset().y != 0.0, "the gun lifts a little as the magazine seats, y reached %.4f" % best)
	DroppedMagazine.clear_all(root.get_tree())
	player.queue_free()


## The hooks the game uses: a round restart and a section change.
func _test_cleared_by_game_hooks() -> void:
	var saved_level: Net.Level = Net.level
	var saved_forced: int = Net.forced_seed
	Net.level = Net.Level.CITY
	Net.forced_seed = SECTION_SEED
	Net.begin_section(SECTION_SEED, 0, 2)
	var main: Node3D = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	main.spawner.max_alive = 0
	await physics_frames(int(main.SECTION_SETTLE * 60.0) + 30)
	var player: Player = main.player
	var tree: SceneTree = root.get_tree()
	DroppedMagazine.clear_all(tree)
	var view := GunView.new()
	player.camera.add_child(view)
	view.setup(player, player.weapon, (load(PISTOL_SCENE) as PackedScene).instantiate(), Player.PISTOL_HELD_AT)
	await physics_frames(40)
	_reload(player.weapon)
	await physics_frames(_reload_frames(player.weapon))
	check(DroppedMagazine.count(tree) == 1, "(setup) a reload in the game's level drops a magazine, count %d" % DroppedMagazine.count(tree))
	var holder: Node = _dropped(root)[0].get_parent()
	check(holder != player.camera and holder != main.players_root and not _dropped(root)[0].is_ancestor_of(main),
		"it lies in the level, not under the camera or among the players, parent %s" % holder.name)

	# A round restart (everyone dead, Enter): the same function the game calls.
	var lying: Array[Node] = _dropped(root).duplicate()
	player.health.apply_damage(1000.0)
	check(main.can_restart(), "(setup) the host may restart")
	main.restart_round()
	check(DroppedMagazine.count(tree) == 0, "a round restart removes the dropped magazines at once, count %d" % DroppedMagazine.count(tree))
	await physics_frames(3)
	check(lying.size() == 1 and not is_instance_valid(lying[0]), "and frees the nodes")

	# A section change: the map torn down and the next built.
	_reload(player.weapon)
	await physics_frames(_reload_frames(player.weapon))
	_reload(player.weapon)
	await physics_frames(_reload_frames(player.weapon))
	check(DroppedMagazine.count(tree) == 2, "(setup) two magazines lie in section 1, count %d" % DroppedMagazine.count(tree))
	lying = _dropped(root).duplicate()
	main.load_section(1)
	check(DroppedMagazine.count(tree) == 0, "a section change removes the dropped magazines, count %d" % DroppedMagazine.count(tree))
	await physics_frames(3)
	check(Net.section == 1 and lying.size() == 2 and not is_instance_valid(lying[0]) and not is_instance_valid(lying[1]),
		"section 2 is loaded and no magazine is left over, section %d" % Net.section)
	# A magazine dropped in the new section stays until the next change.
	await physics_frames(int(main.SECTION_SETTLE * 60.0) + 30)
	_reload(player.weapon)
	await physics_frames(_reload_frames(player.weapon))
	check(DroppedMagazine.count(tree) == 1, "a magazine dropped in the new section is kept, count %d" % DroppedMagazine.count(tree))

	main.queue_free()
	await physics_frames(2)
	DroppedMagazine.clear_all(tree)
	Net.level = saved_level
	Net.forced_seed = saved_forced
	Net.begin_section(0, 0, Sections.DEFAULT_COUNT)
