extends TestCase
## Checks the machete's LOOK: its model's fit (handle at the origin, blade along
## -Z, edge down, 0.6 m, measured from the mesh through the wrapper), and the
## owner's view of the swing (GunView: a swing on Weapon.swung that crosses the
## view and is home before the fire interval, the backhand that follows, the
## hit-stop only when something was hit, no flash or shell, equip() mid-swing,
## the other weapon's view never moving, Player no longer turning the model itself).
## The rule of the machete (reach, damage, who is hit) is tests/test_loadout.gd's.
## Pixels are not checked (a headless run draws none); the pictures are taken by hand.
## Side effects: adds a floor, players, a level and views under `root`.

const MACHETE_DATA: String = "res://data/weapons/machete.tres"
const MACHETE_SCENE: String = "res://scenes/models/machete_model.tscn"
const PHYSICS_FPS: int = 60
## Metres a measured point may be off its place in the wrapper.
const FIT_TOLERANCE: float = 0.02
## The blade is 0.6 m end to end (the grip's middle is 0.1 m from the butt).
const LENGTH: float = 0.6
const BUTT_Z: float = 0.1
const TIP_Z: float = -0.5
## In the model the handle is the thick part (half thickness above this, metres
## in the wrapper) and the blade the thin one.
const HANDLE_HALF_THICKNESS: float = 0.009
## The tip's edge must rise this much above the belly's edge (metres) for the edge
## to count as down (the model's edge curves up to the tip, its spine is straight).
const TIP_UPSWEEP: float = 0.015
## Degrees of arc a slash must cover at least, the angle the blade points through.
const MIN_ARC_DEGREES: float = 100.0
## Frames a swing is followed for, and the metres/degrees "at rest" may be off.
const FOLLOW_FRAMES: int = 45
const REST_OFFSET: float = 0.002
const REST_DEGREES: float = 0.5
const EQUIP_FRAMES: int = 40
## The most the blade may turn on the frame the swing ends (degrees): no snap to rest.
const MAX_END_JUMP_DEGREES: float = 3.0


func run() -> void:
	_check_fit()
	await _check_swing()
	await _check_two_guns()


## All the mesh's vertices in the wrapper's space (through every node between).
func _vertices(wrapper: Node3D) -> PackedVector3Array:
	var all := PackedVector3Array()
	for node: Node in wrapper.find_children("*", "MeshInstance3D", true, false):
		var mesh_node := node as MeshInstance3D
		var to_wrapper: Transform3D = Transform3D.IDENTITY
		var walker: Node = mesh_node
		while walker != wrapper and walker != null:
			to_wrapper = (walker as Node3D).transform * to_wrapper
			walker = walker.get_parent()
		for surface in mesh_node.mesh.get_surface_count():
			var points: PackedVector3Array = mesh_node.mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]
			for point in points:
				all.append(to_wrapper * point)
	return all


## A wrapper scene measured: handle at the origin, blade along -Z, edge down.
func _fit_problems(scene: PackedScene) -> Array[String]:
	var problems: Array[String] = []
	var wrapper: Node3D = scene.instantiate() as Node3D
	root.add_child(wrapper)
	var points: PackedVector3Array = _vertices(wrapper)
	wrapper.queue_free()
	if points.is_empty():
		problems.append("no mesh found")
		return problems
	var min_z: float = INF
	var max_z: float = -INF
	var min_y: float = INF
	var max_y: float = -INF
	for point in points:
		min_z = minf(min_z, point.z)
		max_z = maxf(max_z, point.z)
		min_y = minf(min_y, point.y)
		max_y = maxf(max_y, point.y)
	# The handle: the thick vertices. Its middle must be at the origin and it must be
	# on the +Z side; the blade is the rest, out along -Z.
	var handle_min: float = INF
	var handle_max: float = -INF
	for point in points:
		if absf(point.x) > HANDLE_HALF_THICKNESS:
			handle_min = minf(handle_min, point.z)
			handle_max = maxf(handle_max, point.z)
	var handle_middle: float = (handle_min + handle_max) * 0.5
	if absf(handle_middle) > FIT_TOLERANCE or absf(handle_min) < FIT_TOLERANCE or handle_max < min_z + LENGTH * 0.2:
		problems.append("the handle (z %.3f .. %.3f) is not centred on the origin" % [handle_min, handle_max])
	if absf(max_z - BUTT_Z) > FIT_TOLERANCE or absf(min_z - TIP_Z) > FIT_TOLERANCE or absf((max_z - min_z) - LENGTH) > FIT_TOLERANCE:
		problems.append("the blade runs z %.3f .. %.3f, wanted %.2f .. %.2f (tip toward -Z)" % [min_z, max_z, TIP_Z, BUTT_Z])
	if handle_max < BUTT_Z - 0.05 or handle_min > 0.0:
		problems.append("the handle is not on the +Z end")
	# Edge down: the lowest point of the last tenth of the blade is clearly higher than
	# the lowest point of its middle (the edge curves up to the tip), and the straight
	# spine is on top there.
	var tip_low: float = INF
	var belly_low: float = INF
	for point in points:
		if point.z < TIP_Z + LENGTH * 0.08:
			tip_low = minf(tip_low, point.y)
		elif point.z > TIP_Z + LENGTH * 0.4 and point.z < TIP_Z + LENGTH * 0.55:
			belly_low = minf(belly_low, point.y)
	if tip_low - belly_low < TIP_UPSWEEP:
		problems.append("the edge is not down: the tip's lowest point is %.3f above the belly's (wanted at least %.3f)" % [tip_low - belly_low, TIP_UPSWEEP])
	return problems


func _check_fit() -> void:
	var problems: Array[String] = _fit_problems(load(MACHETE_SCENE) as PackedScene)
	check(problems.is_empty(), "the machete's fit: grip at the origin, blade along -Z, edge down, 0.6 m. Problems: %s" % [problems])
	var data: WeaponData = load(MACHETE_DATA) as WeaponData
	check(data.melee and data.magazine_size == 0 and data.held_turn_degrees != Vector3.ZERO and data.model_path == MACHETE_SCENE,
		"the machete is a melee weapon with no magazine, a held turn (%s) and the wrapper as its model" % [data.held_turn_degrees])
	var total: float = GunView.SWING_WINDUP_SECONDS + GunView.SWING_SLASH_SECONDS + GunView.SWING_FOLLOW_SECONDS + GunView.SWING_RECOVER_SECONDS
	check(total + GunView.HIT_STOP_SECONDS + GunView.SWING_REST_GAP <= data.fire_interval + 1e-4,
		"a swing (%.2f s) with its hit-stop (%.2f s) and rest gap fits inside the fire interval %.2f s" % [total, GunView.HIT_STOP_SECONDS, data.fire_interval])
	var methods: Array = (Player as Script).get_script_method_list().map(func(entry: Dictionary) -> String: return entry["name"])
	check(not methods.has("_on_swung") and not (Player as Script).get_script_constant_map().has("SWING_TURN_DEGREES"),
		"Player no longer has a swing of its own (_on_swung, SWING_*): the view has")


## A view with a machete on a headless player: [player, weapon, view, model].
func _machete_view(at: Vector3) -> Array:
	var player: Player = add_player(at)
	var weapon: Weapon = Weapon.new()
	weapon.data = (load(MACHETE_DATA) as WeaponData).duplicate()
	root.add_child(weapon)
	var gun: Node3D = (load(MACHETE_SCENE) as PackedScene).instantiate() as Node3D
	var view := GunView.new()
	player.camera.add_child(view)
	view.setup(player, weapon, gun, Player.MACHETE_HELD_AT)
	return [player, weapon, view, gun]


## The blade's direction in the camera's space, and its tip's.
func _blade_dir(player: Player, gun: Node3D) -> Vector3:
	return (player.camera.global_transform.basis.inverse() * gun.global_transform.basis * Vector3(0.0, 0.0, -1.0)).normalized()


func _tip(player: Player, gun: Node3D) -> Vector3:
	return player.camera.global_transform.affine_inverse() * gun.to_global(Vector3(0.0, 0.0, TIP_Z))


## Follows a swing frame by frame for `frames`: each sample is a dictionary of what
## the view did that frame.
func _follow(player: Player, view: GunView, gun: Node3D, frames: int) -> Array[Dictionary]:
	var samples: Array[Dictionary] = []
	for i in frames:
		await physics_frames(1)
		samples.append({
			"swinging": view.is_swinging(), "stopped": view.is_hit_stopped(), "dir": _blade_dir(player, gun), "tip": _tip(player, gun),
			"turn": view.rotation, "offset": view.pose_offset(), "cam_yaw": player.camera.rotation.y, "cam_pitch": player.camera.rotation.x,
			"flash": (view.get_node("MuzzleFlash") as MuzzleFlash).is_active(), "age": view.swing_age()})
	return samples


## Frames from the start to the first sample from which the view stays at rest.
func _frames_home(samples: Array[Dictionary], rest_turn: Vector3) -> int:
	var home: int = samples.size()
	for i in range(samples.size() - 1, -1, -1):
		var at_rest: bool = not samples[i]["swinging"] and (samples[i]["offset"] as Vector3).length() < REST_OFFSET \
				and rad_to_deg(((samples[i]["turn"] as Vector3) - rest_turn).length()) < REST_DEGREES
		if not at_rest:
			break
		home = i
	return home


## The widest angle (degrees) the blade points through between two samples.
func _arc_degrees(samples: Array[Dictionary]) -> float:
	var widest: float = 0.0
	for a in samples:
		for b in samples:
			widest = maxf(widest, rad_to_deg((a["dir"] as Vector3).angle_to(b["dir"] as Vector3)))
	return widest


## Index of the sample with the highest (sign 1) or lowest (-1) tip x.
func _extreme_x(samples: Array[Dictionary], sign_of: float) -> int:
	var best: int = 0
	for i in samples.size():
		if sign_of * (samples[i]["tip"] as Vector3).x > sign_of * (samples[best]["tip"] as Vector3).x:
			best = i
	return best


func _check_swing() -> void:
	add_floor()
	var made: Array = _machete_view(Vector3(0.0, 0.2, 0.0))
	var player: Player = made[0]
	var weapon: Weapon = made[1]
	var view: GunView = made[2]
	var gun: Node3D = made[3]
	await physics_frames(EQUIP_FRAMES)
	var rest_turn: Vector3 = Vector3(deg_to_rad(weapon.data.held_turn_degrees.x), deg_to_rad(weapon.data.held_turn_degrees.y), deg_to_rad(weapon.data.held_turn_degrees.z))
	var interval_frames: int = int(weapon.data.fire_interval * PHYSICS_FPS)
	check(not view.is_swinging() and view.pose_offset().length() < REST_OFFSET and rad_to_deg((view.rotation - rest_turn).length()) < REST_DEGREES,
		"held, the blade rests at the weapon's held turn: offset %.4f m, turn off by %.2f deg" % [view.pose_offset().length(), rad_to_deg((view.rotation - rest_turn).length())])
	var rest_tip: Vector3 = _tip(player, gun)
	check(absf(rest_tip.x) > 0.04 and rest_tip.y > 0.0 and rest_tip.z < -0.4,
		"held, the blade's tip is up and out of the crosshair's way: %s in the camera's space" % [rest_tip])

	# A real swing at nothing: shots never fire, no flash, no shell.
	var shots: Array[int] = [0]
	weapon.shot_fired.connect(func(_a: Vector3, _b: Vector3, _c: Object) -> void: shots[0] += 1)
	var swings: Array[int] = []
	weapon.swung.connect(func(hits: int) -> void: swings.append(hits))
	check(weapon.try_fire() and swings == [0], "(setup) a swing at nothing reaches nobody: %s" % [swings])
	var miss: Array[Dictionary] = await _follow(player, view, gun, FOLLOW_FRAMES)
	check(miss[0]["swinging"] and view.swing_direction() == 1, "the swing starts on the signal, the first going from the right")
	var left_most: int = _extreme_x(miss, -1)
	var right_most: int = _extreme_x(miss, 1)
	check(left_most > right_most and ((miss[right_most]["tip"] as Vector3).x - (miss[left_most]["tip"] as Vector3).x) > 0.4,
		"the first slash crosses the view from right to left: the tip is rightmost at frame %d (x %.2f) and leftmost at frame %d (x %.2f)" % [
			right_most, (miss[right_most]["tip"] as Vector3).x, left_most, (miss[left_most]["tip"] as Vector3).x])
	check(_arc_degrees(miss) >= MIN_ARC_DEGREES, "the blade points through at least %.0f degrees: %.0f" % [MIN_ARC_DEGREES, _arc_degrees(miss)])
	var home: int = _frames_home(miss, rest_turn)
	check(home < miss.size() and home <= interval_frames, "the blade is home within the fire interval: frame %d of %d (interval %d)" % [home, miss.size(), interval_frames])
	# It comes home smoothly: no jump on the frame the swing ends.
	var ended: int = 0
	while ended < miss.size() and miss[ended]["swinging"]:
		ended += 1
	var snap: float = 0.0
	if ended > 0 and ended < miss.size():
		snap = rad_to_deg((miss[ended]["dir"] as Vector3).angle_to(miss[ended - 1]["dir"] as Vector3))
	check(ended < miss.size() and snap < MAX_END_JUMP_DEGREES, "the blade eases home, with no jump when the swing ends: %.2f deg on that frame (ended at frame %d)" % [snap, ended])
	var fastest: float = 0.0
	var stopped_any: bool = false
	var flash_any: bool = false
	var camera_yaw: float = 0.0
	for index in range(1, miss.size()):
		fastest = maxf(fastest, rad_to_deg((miss[index]["dir"] as Vector3).angle_to(miss[index - 1]["dir"] as Vector3)))
		stopped_any = stopped_any or miss[index]["stopped"]
		flash_any = flash_any or miss[index]["flash"]
		camera_yaw = maxf(camera_yaw, miss[index]["cam_yaw"])
	check(fastest * PHYSICS_FPS >= MIN_ARC_DEGREES / 0.2, "the slash is fast: up to %.1f deg a frame (%.0f deg/s)" % [fastest, fastest * PHYSICS_FPS])
	check(not stopped_any, "a swing that hit nothing has no hit-stop")
	check(shots[0] == 0 and not flash_any and view.get_children().filter(func(child: Node) -> bool: return child is EjectedShell).is_empty(),
		"a swing fires no shot, shows no muzzle flash and throws no shell: shots %d, flash %s" % [shots[0], flash_any])
	check(camera_yaw > 0.0 and camera_yaw < deg_to_rad(1.0), "a miss nudges the camera a little toward the slash (left): %.2f deg" % rad_to_deg(camera_yaw))

	# The second swing is the backhand: left to right. (A real swing again, on a zombie.)
	await physics_frames(maxi(interval_frames - FOLLOW_FRAMES, 0) + 2)
	var zombie: Zombie = _zombie_ahead(player, 1.5)
	await physics_frames(2)
	var hit_swing: Array[int] = []
	weapon.swung.connect(func(hits: int) -> void: hit_swing.append(hits))
	check(weapon.try_fire() and not hit_swing.is_empty() and hit_swing[0] > 0, "(setup) the second swing reaches the zombie: %s" % [hit_swing])
	var hit: Array[Dictionary] = await _follow(player, view, gun, FOLLOW_FRAMES)
	check(view.swing_direction() == -1, "the second swing is the backhand")
	left_most = _extreme_x(hit, -1)
	right_most = _extreme_x(hit, 1)
	check(right_most > left_most and ((hit[right_most]["tip"] as Vector3).x - (hit[left_most]["tip"] as Vector3).x) > 0.4,
		"the backhand crosses from left to right: leftmost at frame %d, rightmost at frame %d" % [left_most, right_most])
	var stopped_frames: int = 0
	var stopped_at: Array[int] = []
	var slow_frames: float = 0.0
	var normal_frames: float = 0.0
	var camera_hit: float = 0.0
	for index in range(1, hit.size()):
		var moved: float = rad_to_deg((hit[index]["dir"] as Vector3).angle_to(hit[index - 1]["dir"] as Vector3))
		if hit[index]["stopped"]:
			stopped_frames += 1
			stopped_at.append(index)
			# The frame that began the stop still moved at full pace; the rest did not.
			if stopped_frames > 1:
				slow_frames = maxf(slow_frames, moved)
		camera_hit = minf(camera_hit, hit[index]["cam_yaw"])
	for index in range(1, hit.size()):
		normal_frames = maxf(normal_frames, rad_to_deg((hit[index]["dir"] as Vector3).angle_to(hit[index - 1]["dir"] as Vector3)))
	check(stopped_frames >= 2 and stopped_frames <= int(GunView.HIT_STOP_SECONDS * PHYSICS_FPS) + 2,
		"a swing that hit has a hit-stop of about %.2f s: %d frames, at %s" % [GunView.HIT_STOP_SECONDS, stopped_frames, stopped_at])
	check(slow_frames < normal_frames * 0.35, "the blade all but stops in it: %.1f deg a frame against %.1f at its quickest" % [slow_frames, normal_frames])
	check(camera_hit < -deg_to_rad(0.5), "a hit nudges the camera toward the backhand's direction (right) and by more than a miss: %.2f deg" % rad_to_deg(camera_hit))
	home = _frames_home(hit, rest_turn)
	check(home <= interval_frames + 12, "after a hit the blade is home soon after the fire interval (the jolt springs back): frame %d" % home)
	var hit_flash: bool = false
	for sample in hit:
		hit_flash = hit_flash or sample["flash"]
	check(not hit_flash and shots[0] == 0, "no flash and no shot on a hit either")
	if is_instance_valid(zombie):
		zombie.queue_free()

	# A held button's rhythm: a swing every fire interval, each home before the next.
	await physics_frames(interval_frames)
	var third: Array[int] = []
	weapon.swung.connect(func(_hits: int) -> void: third.append(1))
	check(weapon.try_fire(), "(setup) a third swing")
	await physics_frames(3)
	check(view.swing_direction() == 1, "the third swing is a first-kind swing again (the direction alternates)")

	# equip() in the middle of a swing: back to rest at once, the next swing starts over.
	await physics_frames(5)
	check(view.is_swinging(), "(setup) the third swing is on")
	view.equip()
	await physics_frames(1)
	check(not view.is_swinging() and not view.is_hit_stopped(), "equip() ends a swing in progress")
	await physics_frames(EQUIP_FRAMES)
	check(view.pose_offset().length() < REST_OFFSET and rad_to_deg((view.rotation - rest_turn).length()) < REST_DEGREES and absf(player.camera.rotation.y) < 0.002,
		"and the blade is at rest after it, camera straight: offset %.4f m, camera yaw %.3f deg" % [view.pose_offset().length(), rad_to_deg(player.camera.rotation.y)])
	view.equip()
	await physics_frames(2)
	weapon.ready_in(0.0)
	await physics_frames(interval_frames)
	check(weapon.try_fire(), "(setup) a swing after the equip")
	await physics_frames(2)
	check(view.swing_direction() == 1, "a blade taken out again starts with the first kind of swing")
	await physics_frames(interval_frames)


## A zombie that stays where it is, `ahead` metres in front of `player` (-Z).
func _zombie_ahead(player: Player, ahead: float) -> Zombie:
	var zombie: Zombie = (load("res://scenes/zombie.tscn") as PackedScene).instantiate() as Zombie
	zombie.position = player.global_position + Vector3(0.0, 0.0, -ahead)
	root.add_child(zombie)
	zombie.set_physics_process(false)
	return zombie


## A real player carrying the rifle and the machete: the swing of the machete's
## view never reaches the rifle's, changing weapons ends it, and the model itself is
## not turned by Player any more (the view does it).
func _check_two_guns() -> void:
	var saved_level: Net.Level = Net.level
	var saved: Array[int] = [Net.wanted_weapon, Net.wanted_primary, Net.wanted_secondary]
	Net.level = Net.Level.ROOM
	Net.wanted_weapon = Weapons.Kind.RIFLE
	Net.wanted_primary = Weapons.Kind.RIFLE
	Net.wanted_secondary = Weapons.Kind.MACHETE
	var main: Node3D = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	main.spawner.max_alive = 0
	await physics_frames(10)
	var me: Player = main.player
	me.reads_input = false
	if me._gun_view == null:
		me._add_gun_model()
	var blade_view: GunView = me._gun_views[Weapons.Carry.SECONDARY]
	var rifle_view: GunView = me._gun_views[Weapons.Carry.PRIMARY]
	if me.held != Weapons.Carry.PRIMARY:
		me.hold(Weapons.Carry.PRIMARY)
		await physics_frames(EQUIP_FRAMES)
	check(blade_view != null and rifle_view != null and me.weapon.data.model_path.ends_with("rifle_model.tscn") and me.guns[Weapons.Carry.SECONDARY].data.melee,
		"a player carrying the rifle in hand and the machete")
	if blade_view == null or rifle_view == null:
		main.queue_free()
		await physics_frames(5)
		return
	# Take the machete out and swing.
	me.hold(Weapons.Carry.SECONDARY)
	await physics_frames(EQUIP_FRAMES)
	var blade_model: Node3D = blade_view.get_node("GunModel") as Node3D
	check(blade_view.visible and not rifle_view.visible and me.weapon.data.melee, "(setup) the machete is in hand, its view shown and the rifle's hidden")
	me.weapon.ready_in(0.0)
	await physics_frames(2)
	check(me.weapon.try_fire(), "(setup) the player swings the machete")
	var turned: float = 0.0
	var rifle_moved: float = 0.0
	var swinging_frames: int = 0
	for i in 12:
		await physics_frames(1)
		turned = maxf(turned, blade_model.rotation.length())
		rifle_moved = maxf(rifle_moved, rifle_view.pose_offset().length() + rifle_view.rotation.length())
		swinging_frames += 1 if blade_view.is_swinging() else 0
	check(blade_view.is_swinging() and swinging_frames == 12 and blade_view.pose_offset().length() > 0.01,
		"the machete's own view swings (and moves the view, %.3f m from rest)" % blade_view.pose_offset().length())
	check(turned < 1e-4, "the model node under it is not turned by Player (turn %.5f rad): the view moves it" % turned)
	check(not rifle_view.is_swinging() and rifle_moved < 1e-3 and rifle_view.process_mode == Node.PROCESS_MODE_DISABLED,
		"the rifle's view does not move with it: %.5f" % rifle_moved)
	# Change to the rifle in the middle of the swing: the machete's view is put away at rest.
	me.hold(Weapons.Carry.PRIMARY)
	await physics_frames(2)
	check(not blade_view.is_swinging() and not blade_view.visible and not rifle_view.is_swinging() and rifle_view.visible,
		"changing to the rifle mid-swing ends the swing, hides the machete's view: swinging=%s, visible=%s" % [blade_view.is_swinging(), blade_view.visible])
	# The rifle fires: no swing anywhere. Back to the machete: it rises at rest.
	await physics_frames(EQUIP_FRAMES)
	me.weapon.ready_in(0.0)
	await physics_frames(2)
	check(me.weapon.try_fire(), "(setup) the rifle fires")
	await physics_frames(4)
	check(not blade_view.is_swinging() and not rifle_view.is_swinging(), "a rifle shot starts no swing in either view")
	me.hold(Weapons.Carry.SECONDARY)
	await physics_frames(EQUIP_FRAMES)
	check(blade_view.visible and not blade_view.is_swinging() and blade_view.pose_offset().length() < REST_OFFSET,
		"the machete taken out again is at rest, not mid-swing: %.4f m" % blade_view.pose_offset().length())
	main.queue_free()
	await physics_frames(5)
	Net.level = saved_level
	Net.wanted_weapon = saved[0]
	Net.wanted_primary = saved[1]
	Net.wanted_secondary = saved[2]
