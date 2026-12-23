extends TestCase
## Checks the bolt-action sniper rifle's gun feel: its data and model (the split
## wrapper scene, used for Kind SNIPER), the bolt cycle after every shot (handle up,
## bolt back, one .308 case thrown at full back, bolt forward, handle down, all
## before the next shot is allowed; none on a dry fire), the reload one round at a
## time through the open action (the bolt opens at the start and stays open, a round
## is brought in from outside the view for each, the bolt closes at the end, after
## an interruption by a shot, and for the chamber step of an empty start), no
## magazine and no dropped magazine, the heavy recoil, and that the shotgun's pump
## and the other guns are untouched by the generalisation.
## Visuals have no pixels to check headless: these are the numbers behind them.

const SNIPER_DATA: String = "res://data/weapons/sniper_rifle.tres"
const SHOTGUN_DATA: String = "res://data/weapons/shotgun.tres"
const SNIPER_SCENE: String = "res://scenes/models/sniper_model.tscn"
const SHOTGUN_SCENE: String = "res://scenes/models/shotgun_model.tscn"
## How close to rest "back at rest" means, in the model's own units.
const REST_TOLERANCE: float = 1e-3


func run() -> void:
	_test_data()
	_test_case_kind()
	await _test_gun_model()
	await _test_gun_view()
	await _test_reload_views()
	await _test_other_guns_unchanged()


func _frames(seconds: float) -> int:
	return int(seconds * 60.0)


## The distance of a node's transform from its rest.
func _off(node: Node3D, rest: Transform3D) -> float:
	var t: Transform3D = node.transform
	return t.origin.distance_to(rest.origin) + (t.basis.x - rest.basis.x).length() \
			+ (t.basis.y - rest.basis.y).length() + (t.basis.z - rest.basis.z).length()


## The world position of the middle of the Round's mesh.
func _round_middle(round_node: Node3D) -> Vector3:
	var mesh := round_node as MeshInstance3D
	return round_node.global_transform * mesh.get_aabb().get_center()


## How far the handle is turned from rest, in degrees (the angle between the
## bolt's own X axis now and at rest).
func _turn_degrees(bolt: Node3D, rest: Transform3D) -> float:
	return rad_to_deg(bolt.transform.basis.x.angle_to(rest.basis.x))


func _test_data() -> void:
	var sniper: WeaponData = load(SNIPER_DATA) as WeaponData
	check(sniper != null and sniper == Weapons.data(Weapons.Kind.SNIPER), "the sniper's data is the one Weapons gives for Kind SNIPER")
	check(sniper.damage == 150.0 and sniper.fire_interval == 1.2 and sniper.magazine_size == 5 and sniper.starting_reserve == 30 \
			and sniper.max_range == 300.0 and sniper.spread_degrees == 0.0 and sniper.recoil_scale == 2.5,
		"its coding-side numbers are as they were: 150 damage, 1.2 s, 5 + 30, 300 m, no spread, recoil 2.5")
	check(sniper.reload_one_at_a_time and is_equal_approx(sniper.reload_time, 0.55) and is_equal_approx(sniper.chamber_time, 0.5) \
			and sniper.bolt_action and not sniper.pump_action,
		"it loads one round per 0.55 s, chambers in 0.5 s and is a bolt gun, not a pump gun")
	check(is_equal_approx(sniper.flash_scale, 1.5) and sniper.casing == 3, "its flash is 1.5 times the pistol's and its casing is the .308 (3)")
	check(sniper.model_path == SNIPER_SCENE and Player.SNIPER_MODEL_PATH == SNIPER_SCENE and load(sniper.model_path) is PackedScene,
		"its model path is the sniper wrapper, which the player holds for it, and it loads")
	check(sniper.model_path != Weapons.data(Weapons.Kind.RIFLE).model_path, "and it is no longer the assault rifle's model")
	var shotgun: WeaponData = load(SHOTGUN_DATA) as WeaponData
	check(shotgun.pump_action and not shotgun.bolt_action and shotgun.reload_offset == Vector3(-0.12, 0.06, 0.02) \
			and shotgun.reload_turn_degrees == Vector3(20.0, 50.0, -80.0),
		"the shotgun is still a pump gun and its data now carries the rolled pose it used to have in code")
	check(not (load("res://data/weapons/pistol.tres") as WeaponData).bolt_action and not Weapons.data(Weapons.Kind.RIFLE).bolt_action,
		"the pistol and the assault rifle are not bolt guns")


func _test_case_kind() -> void:
	check(EjectedShell.kind_for_casing(3) == EjectedShell.Kind.BRASS_308, "casing 3 is the .308 case")
	check(EjectedShell.kind_for_casing(0) == EjectedShell.Kind.BRASS_9MM and EjectedShell.kind_for_casing(1) == EjectedShell.Kind.SHOTSHELL_12GA \
			and EjectedShell.kind_for_casing(2) == EjectedShell.Kind.BRASS_556, "the other casings are as they were")
	var shell := EjectedShell.new()
	shell.kind = EjectedShell.Kind.BRASS_308
	root.add_child(shell)
	var length: float = 0.0
	var widest: float = 0.0
	for child: Node in shell.get_children():
		var mesh := (child as MeshInstance3D).mesh as CylinderMesh
		length += mesh.height
		widest = maxf(widest, maxf(mesh.top_radius, mesh.bottom_radius) * 2.0)
	check(absf(length - 0.051) < 1e-4 and absf(widest - 0.012) < 1e-4 and shell.get_child_count() == 3,
		".308 case: three parts (body, shoulder, neck) 51 mm long in all, 12 mm across at the base, %.4f and %.4f" % [length, widest])
	check(is_equal_approx(shell.case_diameter(), 0.012), "and it lies 12 mm above the floor")
	shell.queue_free()


func _test_gun_model() -> void:
	var gun: GunModel = (load(SNIPER_SCENE) as PackedScene).instantiate() as GunModel
	check(gun != null, "the sniper wrapper's root is a GunModel")
	root.add_child(gun)
	await physics_frames(2)
	var bolt: Node3D = gun.find_child("Bolt", true, false) as Node3D
	var round_node: Node3D = gun.find_child("Round", true, false) as Node3D
	var port: Node3D = gun.find_child("LoadingPort", true, false) as Node3D
	check(gun.find_child("Frame", true, false) != null and bolt != null and round_node != null and port != null and gun.has_parts(),
		"the sniper has a Frame, a Bolt, a Round and a LoadingPort")
	check(gun.find_child("Magazine", true, false) == null and gun.find_child("Slide", true, false) == null and gun.find_child("Pump", true, false) == null,
		"and no Magazine, Slide or Pump: nothing to swap or rack")
	check(not round_node.visible and not gun.is_shell_in_hand() and not gun.is_bolt_open() and gun.get_bolt_open_amount() == 0.0,
		"at rest the round is hidden and the bolt is closed")
	var bolt_rest: Transform3D = bolt.transform
	var round_rest: Transform3D = round_node.transform

	# The wrapper's contract: grip at the origin, barrel along -Z, 1.1 m long, right side +X.
	var muzzle: Transform3D = gun.get_muzzle_transform()
	check(muzzle.origin.z < -0.7 and muzzle.origin.z > -0.85 and absf(muzzle.origin.x) < 0.01,
		"the muzzle is about 0.78 m ahead of the grip, on the axis: %s" % muzzle.origin)
	var eject: Transform3D = gun.get_ejection_transform()
	check(eject.origin.x > 0.01 and eject.origin.z < 0.0 and eject.origin.z > muzzle.origin.z,
		"the ejection port is on the gun's right (+X), ahead of the grip: %s" % eject.origin)
	var frame := gun.find_child("Frame", true, false) as MeshInstance3D
	var length: float = frame.get_aabb().size.z * (frame.global_transform.basis.get_scale().z)
	check(absf(length - 1.1) < 0.03, "the gun is 1.1 m long, %.3f" % length)
	var stock_end: float = (frame.global_transform * frame.get_aabb().end).z
	check(stock_end > 0.2 and stock_end < 0.4, "the stock ends 0.3 m behind the grip, %.3f" % stock_end)
	var port_at: Vector3 = gun.to_local(port.global_position)
	check(port_at.z < 0.0 and port_at.z > muzzle.origin.z and port_at.y > 0.0 and port_at.x > -0.02, "the loading port is on top of the action, ahead of the grip: %s" % port_at)
	var hand: Node3D = gun.get_hand_target()
	check(hand != null and hand.name == "HandTarget", "there is a HandTarget")
	check(gun.to_local(bolt.global_position).z < 0.0 and gun.to_local(bolt.global_position).z > muzzle.origin.z, "the bolt sits in the action, ahead of the grip")

	# One bolt cycle: handle up, then back, the case at full back, forward, handle down.
	var ejected: Array[int] = [0]
	var at_eject: Array[float] = []
	gun.shell_ejected.connect(func() -> void:
		ejected[0] += 1
		at_eject.append(gun.get_bolt_open_amount()))
	check(gun.play_bolt_cycle(0.95, 0.2), "play_bolt_cycle returns true with a bolt")
	var max_turn: float = 0.0
	var max_back: float = 0.0
	var turned_before_slide: bool = true
	var toward_stock: bool = true
	var moved_frames: int = 0
	var last_moving: int = 0
	for i in _frames(1.3):
		await physics_frames(1)
		var turn: float = _turn_degrees(bolt, bolt_rest)
		var slid: Vector3 = bolt.position - bolt_rest.origin
		max_turn = maxf(max_turn, turn)
		max_back = maxf(max_back, slid.length())
		if slid.length() > 0.005:
			turned_before_slide = turned_before_slide and turn > 59.0
			toward_stock = toward_stock and slid.z > 0.0
		if turn > 0.1 or slid.length() > 1e-4:
			moved_frames += 1
			last_moving = i
	check(absf(max_turn - 60.0) < 1.0, "the handle turns up by 60 degrees, %.1f" % max_turn)
	check(absf(max_back - 0.09) < 0.002, "the bolt slides back 0.09 model units, %.4f" % max_back)
	check(turned_before_slide and toward_stock, "the handle is up before the bolt slides, and it slides toward the stock (+Z)")
	check(ejected[0] == 1 and at_eject[0] > 0.97, "one case is thrown, with the bolt full back: %d, at %.2f" % [ejected[0], at_eject[0] if at_eject.size() > 0 else -1.0])
	check(_off(bolt, bolt_rest) < REST_TOLERANCE and gun.get_bolt_open_amount() == 0.0, "the bolt is back at rest, handle down, after its stroke")
	check(last_moving < _frames(0.2 + 0.95 + 0.06) and moved_frames > _frames(0.6), "it moved for most of the 0.95 s and finished within it, last motion at frame %d" % last_moving)

	# A cycle without a case, and the delay holds the start back.
	check(gun.play_bolt_cycle(0.5, 0.0, false), "a cycle without ejection")
	await physics_frames(_frames(0.7))
	check(ejected[0] == 1 and _off(bolt, bolt_rest) < REST_TOLERANCE, "it throws no case and ends at rest")
	gun.play_bolt_cycle(0.5, 0.3, true)
	await physics_frames(_frames(0.2))
	check(_off(bolt, bolt_rest) < REST_TOLERANCE, "with a 0.3 s delay the bolt has not moved at 0.2 s")
	gun.reset()
	check(_off(bolt, bolt_rest) < REST_TOLERANCE, "reset() puts the bolt home at once")
	await physics_frames(_frames(0.8))
	check(ejected[0] == 1, "and a cancelled cycle throws no case")

	# Held open: opens (handle up, back), stays open, closes.
	check(gun.play_bolt_open(0.3), "play_bolt_open returns true")
	await physics_frames(_frames(0.45))
	check(gun.is_bolt_open() and gun.get_bolt_open_amount() > 0.999 and absf(_turn_degrees(bolt, bolt_rest) - 60.0) < 1.0 \
			and (bolt.position - bolt_rest.origin).z > 0.089,
		"the bolt is open: handle up 60 degrees and 9 cm back")
	await physics_frames(_frames(1.0))
	check(gun.is_bolt_open() and gun.get_bolt_open_amount() > 0.999, "and it stays open as long as nothing closes it")
	check(gun.play_bolt_close(0.2), "play_bolt_close returns true")
	await physics_frames(_frames(0.1))
	check(gun.get_bolt_open_amount() < 1.0 and gun.get_bolt_open_amount() > 0.0 and not gun.is_bolt_open(), "it is closing at 0.1 s")
	await physics_frames(_frames(0.2))
	check(_off(bolt, bolt_rest) < REST_TOLERANCE and not gun.is_bolt_open(), "and is closed at rest after 0.3 s")
	gun.play_bolt_open(0.3)
	await physics_frames(_frames(0.4))
	gun.reset()
	check(_off(bolt, bolt_rest) < REST_TOLERANCE and not gun.is_bolt_open(), "reset() closes a held-open bolt at once")

	# Loading one round: the bolt open, the round comes in from outside the view.
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.look_at_from_position(Vector3(0.0, 1.0, 1.0), Vector3(0.0, 1.0, 0.0))
	camera.make_current()
	# Held as the player holds it: 0.3 m right, 0.3 m down, 0.55 m ahead of the camera.
	gun.global_position = Vector3(0.3, 0.7, 0.45)
	gun.play_bolt_open(0.3)
	check(gun.play_shell_insert(0.55), "play_shell_insert returns true")
	await physics_frames(2)
	check(round_node.visible and gun.is_shell_in_hand(), "the round is shown and in the hand")
	check(not camera.is_position_in_frustum(_round_middle(round_node)), "it starts outside the camera's view")
	check(hand.global_position.distance_to(_round_middle(round_node)) < 0.01, "HandTarget sits on the round's middle")
	var start_local: Vector3 = gun.to_local(_round_middle(round_node))
	check(start_local.distance_to(port_at) > 0.5, "it starts far from the loading port, %.2f m" % start_local.distance_to(port_at))
	var nearest: float = INF
	var tracked: bool = true
	var bolt_open_throughout: bool = true
	for i in _frames(0.6):
		await physics_frames(1)
		if not round_node.visible:
			break
		var middle: Vector3 = _round_middle(round_node)
		nearest = minf(nearest, gun.to_local(middle).distance_to(port_at))
		tracked = tracked and hand.global_position.distance_to(middle) < 0.01
		if i > _frames(0.3):
			bolt_open_throughout = bolt_open_throughout and gun.get_bolt_open_amount() > 0.999
	check(nearest < 0.04, "it is pressed down to the loading port, nearest %.3f m" % nearest)
	check(tracked, "HandTarget followed it all the way")
	check(bolt_open_throughout, "and the bolt stayed open while it went in")
	await physics_frames(_frames(0.2))
	check(not round_node.visible and not gun.is_shell_in_hand() and _off(round_node, round_rest) < REST_TOLERANCE, "after its time the round has vanished into the gun and is at rest")
	check(gun.is_bolt_open(), "the bolt is still open after the round (the loop goes on)")
	# Interrupted mid-way: the round at rest at once, the bolt as it was.
	gun.play_shell_insert(0.55)
	await physics_frames(_frames(0.2))
	check(round_node.visible, "(setup) a round is in flight")
	gun.reset()
	check(not round_node.visible and _off(round_node, round_rest) < REST_TOLERANCE and _off(bolt, bolt_rest) < REST_TOLERANCE,
		"reset() hides the round and closes the bolt at once")
	gun.queue_free()
	camera.queue_free()

	# The pistol and the shotgun have no bolt: the new calls return false.
	var pistol: GunModel = (load("res://scenes/models/pistol_model.tscn") as PackedScene).instantiate() as GunModel
	root.add_child(pistol)
	await physics_frames(2)
	check(not pistol.play_bolt_cycle(0.5) and not pistol.play_bolt_open(0.3) and not pistol.play_bolt_close(0.2) and not pistol.is_bolt_open(),
		"the pistol has no bolt: the bolt calls return false")
	pistol.queue_free()


## A Player carrying the sniper with the owner's view of its gun, built by hand as the game does with a window.
func _sniper_view(at: Vector3) -> Dictionary:
	add_floor()
	var player: Player = add_player(at)
	await physics_frames(30)
	var weapon: Weapon = player.weapon
	weapon.data = (load(SNIPER_DATA) as WeaponData).duplicate()
	weapon.data.spread_degrees = 0.0
	weapon.refill()
	var gun: GunModel = (load(SNIPER_SCENE) as PackedScene).instantiate() as GunModel
	var view := GunView.new()
	player.camera.add_child(view)
	view.setup(player, weapon, gun, Player.SNIPER_HELD_AT)
	await physics_frames(50)
	return {"player": player, "weapon": weapon, "gun": gun, "view": view}


func _test_gun_view() -> void:
	var rig: Dictionary = await _sniper_view(Vector3(0.0, 0.2, 0.0))
	var player: Player = rig["player"]
	var weapon: Weapon = rig["weapon"]
	var gun: GunModel = rig["gun"]
	var view: GunView = rig["view"]
	var bolt: Node3D = gun.find_child("Bolt", true, false) as Node3D
	var bolt_rest: Transform3D = bolt.transform
	var flash: MuzzleFlash = view.get_node("MuzzleFlash") as MuzzleFlash
	check(view.pose_offset().length() < 1e-3, "after the equip raise the sniper is at its held position")
	# The scope (the top of the gun) stays off the crosshair: nothing of the gun is within the middle of the view.
	var frame := gun.find_child("Frame", true, false) as MeshInstance3D
	var box: AABB = frame.get_aabb()
	var nearest_to_centre: float = INF
	for corner in 8:
		var local := Vector3(box.position.x + box.size.x * (corner & 1), box.position.y + box.size.y * ((corner >> 1) & 1), box.position.z + box.size.z * ((corner >> 2) & 1))
		var in_camera: Vector3 = player.camera.global_transform.affine_inverse() * (frame.global_transform * local)
		if in_camera.z < -0.1:
			nearest_to_centre = minf(nearest_to_centre, Vector2(in_camera.x, in_camera.y).length() / -in_camera.z)
	check(nearest_to_centre > 0.15, "no corner of the sniper's box comes within 0.15 of the crosshair's line of sight (tan), %.2f" % nearest_to_centre)

	# A shot: a heavy kick, a big flash, the bolt works after it, the case is thrown by the bolt.
	var shells_before: int = view.find_children("*", "EjectedShell", false, false).size()
	check(weapon.try_fire(), "(setup) the sniper fires")
	var kick: float = 0.0
	var cam_up: float = 0.0
	var pitch_peak: float = 0.0
	for i in 8:
		await physics_frames(1)
		kick = maxf(kick, view.pose_offset().z)
		cam_up = maxf(cam_up, player.camera.rotation.x)
		pitch_peak = maxf(pitch_peak, view.rotation.x)
	check(kick > GunView.RECOIL_BACK * 2.0, "the sniper kicks the gun back well over twice the pistol's distance, %.3f m (shotgun: 2.0 times)" % kick)
	check(cam_up > deg_to_rad(GunView.CAMERA_KICK_PITCH_DEGREES * 2.2), "and kicks the camera up %.2f degrees (pistol 1.4, shotgun 2.8)" % rad_to_deg(cam_up))
	check(is_equal_approx(flash.strength, 1.5), "the flash is 1.5 times the pistol's, strength %.2f" % flash.strength)
	check(view.find_children("*", "EjectedShell", false, false).size() == shells_before, "the shot itself throws no case")
	check(gun.get_bolt_open_amount() == 0.0, "and the bolt has not moved yet (the kick goes first)")
	var cam_at_half: float = 0.0
	var cam_at_one: float = 0.0
	var time: float = 8.0 / 60.0
	var thrown_kinds: Array[int] = []
	var cases_seen: int = 0
	var open_at_throw: float = -1.0
	var max_open: float = 0.0
	var can_fire_at: float = -1.0
	var bolt_rest_when_allowed: bool = false
	var last_moving_time: float = 0.0
	for i in _frames(1.4):
		await physics_frames(1)
		time += 1.0 / 60.0
		max_open = maxf(max_open, gun.get_bolt_open_amount())
		if absf(time - 0.5) < 0.009:
			cam_at_half = absf(player.camera.rotation.x)
		if absf(time - 1.0) < 0.009:
			cam_at_one = absf(player.camera.rotation.x)
		var cases: Array[Node] = view.find_children("*", "EjectedShell", false, false)
		if cases.size() > shells_before + cases_seen:
			cases_seen += 1
			thrown_kinds.append((cases[cases.size() - 1] as EjectedShell).kind)
			open_at_throw = gun.get_bolt_open_amount()
		if _off(bolt, bolt_rest) > REST_TOLERANCE:
			last_moving_time = time
		if can_fire_at < 0.0 and weapon.can_fire():
			can_fire_at = time
			bolt_rest_when_allowed = _off(bolt, bolt_rest) < REST_TOLERANCE and gun.get_bolt_open_amount() == 0.0
	check(max_open > 0.99, "the bolt goes fully open, %.2f" % max_open)
	check(thrown_kinds == [EjectedShell.Kind.BRASS_308] and open_at_throw > 0.9, "one .308 case is thrown, with the bolt at full back: kinds %s, bolt at %.2f" % [thrown_kinds, open_at_throw])
	check(can_fire_at > 1.1 and can_fire_at < 1.3 and bolt_rest_when_allowed, "the next shot is allowed at %.2f s, and the bolt is back at rest by then" % can_fire_at)
	check(last_moving_time < can_fire_at and last_moving_time > 0.9, "the bolt's last motion was at %.2f s, before that" % last_moving_time)
	check(cam_at_half < 0.15 * cam_up and cam_at_one < 0.03 * cam_up, "the camera kick springs back: %.0f %% left at 0.5 s, %.1f %% at 1 s" % [100.0 * cam_at_half / cam_up, 100.0 * cam_at_one / cam_up])
	check(view.pose_offset().length() < 3e-3, "the gun is back at its held position, %s" % view.pose_offset())
	check(weapon.in_magazine == 4, "(setup) one round gone")

	# The last round: the bolt still works, and the case is thrown.
	weapon.in_magazine = 1
	weapon.try_fire()
	await physics_frames(_frames(1.3))
	check(weapon.in_magazine == 0 and gun.get_bolt_open_amount() == 0.0 and view.find_children("*", "EjectedShell", false, false).size() >= 1,
		"the last round cycles the bolt too, which ends closed")

	# A reload may not start while the bolt is still working (the post-shot cooldown), but may soon after.
	weapon.refill()
	weapon.in_magazine = 3
	weapon.try_fire()
	check(not weapon.start_reload(), "a reload is refused while the action is cycling after a shot")
	await physics_frames(_frames(1.25))
	check(weapon.start_reload(), "and starts when the cooldown is over")
	await physics_frames(_frames(0.3))
	weapon.refill()
	await physics_frames(_frames(0.6))

	# A dry fire: no shot, so no cycle, no case.
	weapon.in_magazine = 0
	weapon.in_reserve = 0
	var cases_now: int = view.find_children("*", "EjectedShell", false, false).size()
	var dry: Array[int] = [0]
	weapon.dry_fired.connect(func() -> void: dry[0] += 1)
	check(not weapon.try_fire() and dry[0] == 1, "(setup) a pull on the empty sniper with no spare rounds only clicks")
	var moved: bool = false
	for i in _frames(1.2):
		await physics_frames(1)
		moved = moved or _off(bolt, bolt_rest) > REST_TOLERANCE or gun.get_bolt_open_amount() > 0.0
	check(not moved, "the bolt does not move on a dry fire")
	check(view.find_children("*", "EjectedShell", false, false).size() <= cases_now, "and no case is thrown")
	view.queue_free()


## The reload through the open action: counts, the bolt, the round's path, interruption, the chamber step.
func _test_reload_views() -> void:
	var rig: Dictionary = await _sniper_view(Vector3(40.0, 0.2, 0.0))
	var player: Player = rig["player"]
	var weapon: Weapon = rig["weapon"]
	var gun: GunModel = rig["gun"]
	var view: GunView = rig["view"]
	var bolt: Node3D = gun.find_child("Bolt", true, false) as Node3D
	var round_node: Node3D = gun.find_child("Round", true, false) as Node3D
	var bolt_rest: Transform3D = bolt.transform
	var round_rest: Transform3D = round_node.transform
	var hand: Node3D = gun.get_hand_target()
	var dropped: Array[int] = [0]
	gun.magazine_dropped.connect(func(_m: Node3D, _v: Vector3) -> void: dropped[0] += 1)
	var seated: Array[int] = [0]
	gun.magazine_seated.connect(func() -> void: seated[0] += 1)
	var released: Array[int] = [0]
	gun.bolt_released.connect(func() -> void: released[0] += 1)
	var log := Log.new(weapon)

	# Three rounds from two: the bolt opens, stays open, a round per 0.55 s, closes at the end.
	weapon.in_magazine = 2
	check(weapon.start_reload(), "the sniper starts a reload with room in the magazine")
	await physics_frames(2)
	check(gun.is_shell_in_hand() and round_node.visible and not player.camera.is_position_in_frustum(_round_middle(round_node)),
		"the first round starts outside the camera's view")
	check(is_equal_approx(log.durations[0], 0.55) and log.loading == 1, "reload_started carries 0.55 s, the time of one round")
	await physics_frames(_frames(0.45))
	check(gun.is_bolt_open() and gun.get_bolt_open_amount() > 0.99, "the bolt is open (handle up, back) by 0.45 s")
	var tracked: bool = true
	var open_throughout: bool = true
	var shown_frames: int = 0
	var rounds_seen: int = 0
	var was_shown: bool = false
	var lowest_open: float = 1.0
	for i in _frames(1.0):
		await physics_frames(1)
		var open: float = gun.get_bolt_open_amount()
		lowest_open = minf(lowest_open, open)
		if round_node.visible:
			shown_frames += 1
			tracked = tracked and hand.global_position.distance_to(_round_middle(round_node)) < 0.01
		if round_node.visible and not was_shown:
			rounds_seen += 1
		was_shown = round_node.visible
	open_throughout = lowest_open > 0.99
	check(open_throughout, "the bolt stays open for the whole loop, lowest %.3f" % lowest_open)
	check(tracked and shown_frames > 20 and rounds_seen == 1, "HandTarget follows each round (a new round for round 3: %d seen after the first)" % rounds_seen)
	await physics_frames(_frames(0.3))
	check(weapon.in_magazine == 5 and not weapon.is_reloading, "three rounds went in one by one, 5 in the magazine: %d" % weapon.in_magazine)
	check(log.started == 1 and log.finished == 1 and log.loading == 3 and log.loaded == 3 and log.chambering == 0,
		"one start, one finish, three loadings and three loaded, no chamber step (%d %d %d %d %d)" % [log.started, log.finished, log.loading, log.loaded, log.chambering])
	check(not gun.is_bolt_open(), "at the end the bolt is no longer held open")
	await physics_frames(_frames(0.3))
	check(_off(bolt, bolt_rest) < REST_TOLERANCE and not round_node.visible and _off(round_node, round_rest) < REST_TOLERANCE,
		"and is closed at rest 0.3 s later, the round hidden")
	check(view.rotation.length() < 0.01 and view.pose_offset().length() < 3e-3, "the gun is back in its held position (the loading pose is over)")
	check(dropped[0] == 0 and seated[0] == 0 and released[0] == 0 and DroppedMagazine.count(player.get_tree()) == 0,
		"no magazine was dropped or seated, no bolt jolt, no DroppedMagazine in the level")

	# Empty start: the first round, then the chamber step closes the bolt, the next round opens it again.
	weapon.in_magazine = 0
	weapon.in_reserve = 30
	log = Log.new(weapon)
	check(weapon.try_fire() == false and weapon.is_reloading, "(setup) a pull on the empty sniper starts a reload")
	var chamber_low: float = 1.0
	var reopened: float = 0.0
	var phase: int = 0
	for i in _frames(1.6):
		await physics_frames(1)
		var open: float = gun.get_bolt_open_amount()
		if log.chambering == 1 and phase == 0:
			phase = 1
		if phase == 1:
			chamber_low = minf(chamber_low, open)
			if open <= 0.001:
				phase = 2
		if phase == 2 and log.loading >= 2:
			reopened = maxf(reopened, open)
	check(log.chambering == 1 and is_equal_approx(log.durations[1], 0.5), "the chamber step of an empty start is announced once, 0.5 s")
	check(chamber_low < 0.001, "the chamber step closes the bolt (that chambers the first round), lowest %.3f" % chamber_low)
	check(reopened > 0.99, "and the next round's loading opens it again, %.2f" % reopened)
	await physics_frames(_frames(2.2))
	check(weapon.in_magazine == 5 and not weapon.is_reloading and log.loaded == 5 and log.chambering == 1,
		"five rounds go in, one chamber step: %d in, %d loaded" % [weapon.in_magazine, log.loaded])
	await physics_frames(_frames(0.3))
	check(_off(bolt, bolt_rest) < REST_TOLERANCE and not round_node.visible and not gun.is_bolt_open(), "the bolt ends closed after the whole empty reload")
	check(dropped[0] == 0 and seated[0] == 0 and released[0] == 0, "(still) no magazine events on an empty reload")

	# Interrupted by a shot (the 0.55 s round loading is in flight): every part at rest except the bolt closing quickly, then the shot's own cycle.
	weapon.in_magazine = 2
	weapon.in_reserve = 30
	log = Log.new(weapon)
	check(weapon.start_reload(), "(setup) a reload from two rounds")
	await physics_frames(_frames(0.3))
	check(gun.is_bolt_open() and round_node.visible, "(setup) the bolt is open and a round is on its way")
	check(weapon.try_fire() and not weapon.is_reloading, "a pull fires and cancels the reload")
	check(not gun.is_bolt_open() and not round_node.visible and _off(round_node, round_rest) < REST_TOLERANCE and not gun.is_shell_in_hand(),
		"the interrupted reload leaves no round and the bolt no longer held open")
	var open_now: float = gun.get_bolt_open_amount()
	check(open_now > 0.9, "the bolt is still (nearly) open at that instant, %.2f: it closes quickly, not by a jump" % open_now)
	await physics_frames(_frames(0.1))
	var mid: float = gun.get_bolt_open_amount()
	check(mid < open_now and mid > 0.0, "0.1 s later it is closing, %.2f" % mid)
	var low: float = 1.0
	for i in _frames(0.3):
		await physics_frames(1)
		low = minf(low, gun.get_bolt_open_amount())
	check(low < 0.001, "it is closed within 0.3 s of the pull, lowest %.3f" % low)
	var max_open: float = 0.0
	var allowed_at: float = -1.0
	var t: float = 0.4
	var closed_when_allowed: bool = false
	for i in _frames(1.2):
		await physics_frames(1)
		t += 1.0 / 60.0
		max_open = maxf(max_open, gun.get_bolt_open_amount())
		if allowed_at < 0.0 and weapon.can_fire():
			allowed_at = t
			closed_when_allowed = _off(bolt, bolt_rest) < REST_TOLERANCE
	check(max_open > 0.99 and closed_when_allowed, "then the shot's own bolt cycle runs and is over before the next shot is allowed (at %.2f s)" % allowed_at)
	check(log.finished == 1 and log.started == 1, "(setup) the weapon's pair: one start, one finish")
	check(dropped[0] == 0 and DroppedMagazine.count(player.get_tree()) == 0, "and still no magazine anywhere")

	# refill() (respawn) and equip() close everything.
	weapon.in_magazine = 2
	weapon.start_reload()
	await physics_frames(_frames(0.4))
	check(gun.is_bolt_open(), "(setup) open for a reload")
	weapon.refill()
	view.equip()
	check(_off(bolt, bolt_rest) < REST_TOLERANCE and not gun.is_bolt_open() and not round_node.visible, "refill and equip put the bolt at rest and hide the round")
	view.queue_free()


## The shotgun and the other guns are not changed by the bolt code.
func _test_other_guns_unchanged() -> void:
	var gun: GunModel = (load(SHOTGUN_SCENE) as PackedScene).instantiate() as GunModel
	root.add_child(gun)
	await physics_frames(2)
	check(gun.find_child("Bolt", true, false) == null and not gun.play_bolt_cycle(0.5) and not gun.play_bolt_open(0.3) and not gun.is_bolt_open(),
		"the shotgun has no bolt: the bolt calls return false")
	var pump: Node3D = gun.find_child("Pump", true, false) as Node3D
	var pump_rest: Transform3D = pump.transform
	check(gun.play_pump(0.5) and gun.shell_approach == Vector3.DOWN and gun.shell_fetch_start == Vector3(0.35, -0.40, 0.10),
		"its pump still plays, its shell still comes from below and to the right")
	await physics_frames(_frames(0.7))
	check(_off(pump, pump_rest) < REST_TOLERANCE, "and ends at rest")
	gun.queue_free()
	var sniper: GunModel = (load(SNIPER_SCENE) as PackedScene).instantiate() as GunModel
	root.add_child(sniper)
	await physics_frames(2)
	check(not sniper.play_pump(0.5) and not sniper.play_reload(1.0) and not sniper.play_fire(), "the sniper has no pump, no magazine reload and no slide to kick")
	sniper.queue_free()


## Counts the reload-related signals of `weapon`, in order.
class Log:
	var started: int = 0
	var finished: int = 0
	var loading: int = 0
	var loaded: int = 0
	var chambering: int = 0
	var durations: Array[float] = []

	func _init(weapon: Weapon) -> void:
		weapon.reload_started.connect(func(duration: float) -> void:
			started += 1
			durations.append(duration))
		weapon.reload_finished.connect(func() -> void: finished += 1)
		weapon.round_loading.connect(func(_duration: float) -> void: loading += 1)
		weapon.round_loaded.connect(func(_in_magazine: int) -> void: loaded += 1)
		weapon.chambering.connect(func(duration: float) -> void:
			chambering += 1
			durations.append(duration))
