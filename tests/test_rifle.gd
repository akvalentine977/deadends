extends TestCase
## Checks the assault rifle's gun feel: its cut model (Frame, Magazine, the Muzzle
## and Ejection markers, 0.85 m long, barrel along -Z), the magazine reload (the
## old magazine slides out and leaves as a DroppedMagazine that lies flat, the new
## one comes in from outside the camera's view along the HandTarget's path, seats,
## and everything ends at rest even when interrupted), the bolt-release jolt that
## only a reload from EMPTY ends with, and automatic fire (the camera kick and the
## gun's kick are scaled per shot, a 30-round burst leaves the camera kicked by
## only a few degrees at most and it springs back, and the shells in flight stay
## under the cap). Headless: these are the numbers behind the pictures.

const RIFLE_SCENE: String = "res://scenes/models/rifle_model.tscn"
const RIFLE_DATA: String = "res://data/weapons/assault_rifle.tres"
const PISTOL_SCENE: String = "res://scenes/models/pistol_model.tscn"
const PISTOL_DATA: String = "res://data/weapons/pistol.tres"
## How close to rest "back at rest" means, in the model's own units.
const REST_TOLERANCE: float = 1e-3
## The rifle's real length, metres, and how far off the wrapper may be.
const RIFLE_LENGTH: float = 0.85
const LENGTH_TOLERANCE: float = 0.02
## The most the camera may be kicked at the peak of a held burst, degrees ("a few").
const BURST_CAMERA_PEAK_MAX_DEGREES: float = 3.0
## A single shot's camera kick must be within this share of recoil_scale times
## GunView.CAMERA_KICK_PITCH_DEGREES (the first frame after the shot has already
## sprung back a little, so the measured peak sits a little under 1.0).
const SINGLE_KICK_MIN: float = 0.85
const SINGLE_KICK_MAX: float = 1.05
## A rifle shot's kick of the gun must stay under this share of the pistol's.
const GUN_KICK_SHARE_MAX: float = 0.85
## The shortest the bolt-release jolt may be, metres of back kick over the frame
## before it, and how long (frames) it is looked for after the signal.
const JOLT_MIN: float = 0.01
const JOLT_FRAMES: int = 3
## Where in a reload (share of its time) the magazine is seated and the bolt is released.
const SEATED_AT: float = 0.78


func run() -> void:
	_test_data()
	await _test_model()
	await _test_reload_parts()
	await _test_reload_view()
	await _test_bolt_jolt()
	await _test_interrupted()
	await _test_auto_fire()
	await _test_shell_cap()


## A gun with its own copy of the data at `path` (the shared file is never changed).
func _data(path: String) -> WeaponData:
	var data: WeaponData = (load(path) as WeaponData).duplicate()
	data.spread_degrees = 0.0
	return data


## The player's view of the rifle (or `scene`), built by hand as the game does
## with a window: [player, view, gun, weapon].
func _make_view(at: Vector3, data_path: String = RIFLE_DATA, scene: String = RIFLE_SCENE, held: Vector3 = Player.RIFLE_HELD_AT) -> Array:
	var player: Player = add_player(at)
	await physics_frames(30)
	var weapon: Weapon = player.weapon
	weapon.data = _data(data_path)
	weapon.refill()
	var gun: GunModel = (load(scene) as PackedScene).instantiate() as GunModel
	var view := GunView.new()
	player.camera.add_child(view)
	view.setup(player, weapon, gun, held)
	await physics_frames(40)
	return [player, view, gun, weapon]


## The distance of a node's transform from its rest: origin plus basis, in model units.
func _off(node: Node3D, rest: Transform3D) -> float:
	var t: Transform3D = node.transform
	return t.origin.distance_to(rest.origin) + (t.basis.x - rest.basis.x).length() \
			+ (t.basis.y - rest.basis.y).length() + (t.basis.z - rest.basis.z).length()


func _frames(seconds: float) -> int:
	return int(seconds * 60.0) + 4


## Starts a reload on a gun with rounds missing; true when it started.
func _reload(weapon: Weapon, rounds: int = 5) -> bool:
	weapon.in_magazine = rounds
	return weapon.start_reload()


func _test_data() -> void:
	var rifle: WeaponData = load(RIFLE_DATA) as WeaponData
	check(rifle.damage == 26.0 and rifle.automatic and rifle.fire_interval == 0.1 and rifle.magazine_size == 30 \
			and rifle.starting_reserve == 150 and rifle.max_range == 120.0 and rifle.spread_degrees == 1.2 and rifle.reload_time == 2.0,
		"the rifle's game numbers are as the coding agent set them")
	check(rifle.recoil_scale >= 0.6 and rifle.recoil_scale <= 0.8, "its recoil_scale is 0.6 to 0.8, %.2f" % rifle.recoil_scale)
	check(rifle.flash_scale > 1.2 and rifle.flash_scale < 1.4, "its flash is about 1.3 times the pistol's, %.2f" % rifle.flash_scale)
	check(rifle.casing == 2 and EjectedShell.kind_for_casing(rifle.casing) == EjectedShell.Kind.BRASS_556, "its casing is the 5.56 case")
	check(EjectedShell.kind_for_casing(0) == EjectedShell.Kind.BRASS_9MM and EjectedShell.kind_for_casing(1) == EjectedShell.Kind.SHOTSHELL_12GA,
		"the other casings are still the 9 mm and the 12 gauge")
	check(load(rifle.model_path) is PackedScene and rifle.model_path == RIFLE_SCENE, "its model path is the rifle wrapper")
	var pistol: WeaponData = load(PISTOL_DATA) as WeaponData
	check(pistol.reload_offset == GunView.RELOAD_OFFSET and pistol.reload_turn_degrees == GunView.RELOAD_TURN_DEGREES,
		"the pistol's reload pose is still the one it always had")
	check(rifle.reload_turn_degrees != pistol.reload_turn_degrees and rifle.reload_turn_degrees.z < 0.0 and rifle.reload_turn_degrees.x > 0.0 \
			and rifle.reload_turn_degrees.y > 0.0,
		"the rifle's own reload pose: muzzle up and to the left, rolled so the magwell faces in, %s" % rifle.reload_turn_degrees)


## The cut model on its own: parts, size, markers, the hand target at rest.
func _test_model() -> void:
	var gun: GunModel = (load(RIFLE_SCENE) as PackedScene).instantiate() as GunModel
	root.add_child(gun)
	await physics_frames(2)
	var frame: MeshInstance3D = gun.find_child("Frame", true, false) as MeshInstance3D
	var magazine: MeshInstance3D = gun.find_child("Magazine", true, false) as MeshInstance3D
	check(frame != null and magazine != null and gun.has_parts(), "the rifle has a Frame and a Magazine")
	check(gun.find_child("Slide", true, false) == null and gun.find_child("Pump", true, false) == null, "and no slide or pump")
	var inverse: Transform3D = gun.global_transform.affine_inverse()
	var box: AABB = (inverse * frame.global_transform * frame.get_aabb()).merge(inverse * magazine.global_transform * magazine.get_aabb())
	check(absf(box.size.z - RIFLE_LENGTH) < LENGTH_TOLERANCE, "the rifle is 0.85 m long along Z, %.3f" % box.size.z)
	var muzzle: Transform3D = gun.get_muzzle_transform()
	check(muzzle.origin.z < -0.55 and muzzle.origin.z > -0.7 and absf(muzzle.origin.x) < 0.02 and muzzle.origin.y > 0.0,
		"the muzzle marker ends up at the front, -Z, above the grip: %s" % muzzle.origin)
	check(muzzle.origin.distance_to((gun.find_child("Muzzle", true, false) as Node3D).global_position) < 1e-5,
		"and it is the marker, not the fallback estimate")
	check(is_equal_approx(muzzle.basis.z.length(), 1.0) and muzzle.basis.z.is_equal_approx(Vector3.BACK), "its basis is level and unscaled")
	var port: Transform3D = gun.get_ejection_transform()
	check(port.origin.x > 0.01 and port.origin.z < 0.0 and port.origin.z > muzzle.origin.z,
		"the ejection port is on the right side of the receiver, behind the muzzle: %s" % port.origin)
	var grip: Vector3 = Vector3.ZERO
	check(box.position.y < grip.y and box.end.y > grip.y and box.position.z < grip.z and box.end.z > grip.z - 0.0,
		"the grip (the origin) is inside the rifle's box")
	check(magazine.global_position.z < grip.z - 0.1 and magazine.global_position.z > muzzle.origin.z,
		"the magwell is well ahead of the grip, z=%.3f" % magazine.global_position.z)
	var hand: Node3D = gun.get_hand_target()
	var base_local := Vector3(magazine.get_aabb().get_center().x, magazine.get_aabb().position.y, magazine.get_aabb().get_center().z)
	check(hand != null and hand.get_parent() == gun and (hand.global_position - magazine.global_transform * base_local).length() < 1e-4,
		"the HandTarget sits on the magazine's base at rest")
	check(not gun.has_signal("slide_released") and gun.has_signal("bolt_released"), "(setup) the model has the bolt signal")
	gun.queue_free()


## The model's own reload: the magazine slides out along -Y and is let go, comes
## back, ends at rest; the timing scales with the reload time.
func _test_reload_parts() -> void:
	var gun: GunModel = (load(RIFLE_SCENE) as PackedScene).instantiate() as GunModel
	root.add_child(gun)
	await physics_frames(2)
	var magazine: MeshInstance3D = gun.find_child("Magazine", true, false) as MeshInstance3D
	var rest: Transform3D = magazine.transform
	var rest_world: Vector3 = magazine.global_position
	var released: Array = []
	gun.magazine_dropped.connect(func(node: Node3D, speed: Vector3) -> void: released.append([node.global_position, speed]))
	var bolts: Array[int] = [0]
	gun.bolt_released.connect(func() -> void: bolts[0] += 1)
	var seated: Array[int] = [-1]
	var frame: Array[int] = [0]
	gun.magazine_seated.connect(func() -> void: seated[0] = frame[0])
	for total: float in [2.0, 1.0]:
		released.clear()
		seated[0] = -1
		frame[0] = 0
		check(gun.play_reload(total), "play_reload returns true with a magazine")
		var farthest: float = 0.0
		var along_axis: bool = true
		var hidden: bool = false
		for i in _frames(total):
			await physics_frames(1)
			frame[0] += 1
			if magazine.visible:
				var step: Vector3 = magazine.position - rest.origin
				if step.length() > 0.05 and not gun.is_magazine_in_hand():
					farthest = maxf(farthest, step.length())
					along_axis = along_axis and step.normalized().dot(rest.basis.y.normalized() * -1.0) > 0.99
			else:
				hidden = true
		var moved: float = (released[0][0] as Vector3).distance_to(rest_world) if released.size() == 1 else 0.0
		check(released.size() == 1 and moved > 0.16 and moved < 0.4,
			"(%.1f s) the old magazine is let go once, clear of the magwell (0.16 m long) at %.3f m" % [total, moved])
		check(released.size() == 1 and (released[0][1] as Vector3).y < -0.1, "it is let go moving downward")
		check(along_axis and farthest > 0.05 * 0.85, "it slides out along its own -Y")
		check(hidden, "it is out of sight between the drop and the new one")
		check(absf(float(seated[0]) / 60.0 - total * SEATED_AT) < 0.1, "the seat comes at %.0f %% of the reload: frame %d of %.1f s" % [SEATED_AT * 100.0, seated[0], total])
		check(_off(magazine, rest) < REST_TOLERANCE and magazine.visible, "(%.1f s) the magazine ends at rest, visible" % total)
	check(bolts[0] == 0, "a reload not from empty never releases a bolt")
	gun.play_reload(1.0, true)
	await physics_frames(_frames(1.0))
	check(bolts[0] == 1, "a reload from empty releases the bolt once")
	check(not gun.is_slide_locked() and _off(magazine, rest) < REST_TOLERANCE, "and nothing is locked or moved afterwards")
	# Interrupted: reset in the middle at three moments.
	for at: int in [8, 30, 48]:
		gun.play_reload(1.0, true)
		await physics_frames(at)
		gun.reset()
		check(_off(magazine, rest) < REST_TOLERANCE and magazine.visible and not gun.is_magazine_in_hand(),
			"reset %d frames into a reload restores the magazine" % at)
		await physics_frames(_frames(1.0))
		check(_off(magazine, rest) < REST_TOLERANCE and bolts[0] == 1, "and the killed reload moves nothing later and releases no bolt")
	# A pistol reload from empty releases no bolt: its slide does it.
	var pistol: GunModel = (load(PISTOL_SCENE) as PackedScene).instantiate() as GunModel
	root.add_child(pistol)
	await physics_frames(2)
	var pistol_bolts: Array[int] = [0]
	pistol.bolt_released.connect(func() -> void: pistol_bolts[0] += 1)
	pistol.play_fire(true)
	await physics_frames(10)
	pistol.play_reload(1.0, true)
	await physics_frames(_frames(1.0))
	check(pistol_bolts[0] == 0 and not pistol.is_slide_locked(), "the pistol's slide snaps forward and no bolt signal is sent")
	pistol.queue_free()
	gun.queue_free()


## The reload in the owner's view: the dropped magazine, the hand's path, the pose.
func _test_reload_view() -> void:
	add_floor()
	var made: Array = await _make_view(Vector3(0.0, 0.2, 0.0))
	var player: Player = made[0]
	var view: GunView = made[1]
	var gun: GunModel = made[2]
	var weapon: Weapon = made[3]
	var tree: SceneTree = root.get_tree()
	var camera: Camera3D = player.camera
	DroppedMagazine.clear_all(tree)
	var magazine: MeshInstance3D = gun.find_child("Magazine", true, false) as MeshInstance3D
	var hand: Node3D = gun.get_hand_target()
	var rest: Transform3D = magazine.transform
	var box: AABB = magazine.get_aabb()
	var base_local := Vector3(box.get_center().x, box.position.y, box.get_center().z)
	check(camera.is_position_in_frustum(magazine.global_position), "(setup) the held magazine is in the camera's view")
	check(camera.is_position_in_frustum(gun.get_muzzle_transform().origin), "(setup) the muzzle is in view at rest")

	var total: float = weapon.data.reload_time
	check(_reload(weapon), "(setup) a reload starts")
	var first_in_hand: int = -1
	var start_outside: bool = false
	var start_hand_outside: bool = false
	var entered_view: bool = false
	var follow_error: float = 0.0
	var carried: int = 0
	var lined_up: Transform3D = Transform3D.IDENTITY
	var lined_at: int = -1
	var hand_in_view_seated: bool = false
	var gun_turned: float = 0.0
	for frame in int(total * 60.0) + 12:
		await physics_frames(1)
		var t: float = float(frame + 1) / 60.0 / total
		gun_turned = maxf(gun_turned, absf(view.rotation.y))
		if gun.is_magazine_in_hand():
			carried += 1
			follow_error = maxf(follow_error, (hand.global_position - magazine.global_transform * base_local).length())
			if first_in_hand < 0:
				first_in_hand = frame
				start_outside = magazine.visible and not camera.is_position_in_frustum(magazine.global_position)
				start_hand_outside = not camera.is_position_in_frustum(hand.global_position)
			elif camera.is_position_in_frustum(magazine.global_position):
				entered_view = true
			if t >= 0.65 and lined_at < 0:
				lined_at = frame
				lined_up = magazine.transform
			if t >= 0.75:
				hand_in_view_seated = camera.is_position_in_frustum(hand.global_position)
	check(DroppedMagazine.count(tree) == 1, "one reload makes one DroppedMagazine, %d" % DroppedMagazine.count(tree))
	check(first_in_hand >= 0 and start_outside, "the incoming magazine starts outside the camera's view")
	check(start_hand_outside, "and so does the HandTarget at that moment")
	check(entered_view and hand_in_view_seated, "it comes into view during the carry, and the HandTarget is in view when it seats")
	check(carried > 20, "a hand is needed for a good part of the reload, %d frames" % carried)
	check(follow_error < 1e-4, "HandTarget stays on the magazine's base throughout the carry and insert, worst %.6f m" % follow_error)
	var axis: Vector3 = rest.basis.y.normalized()
	var shift: Vector3 = lined_up.origin - rest.origin
	var across: float = (shift - axis * shift.dot(axis)).length()
	var angle: float = rad_to_deg(lined_up.basis.orthonormalized().get_rotation_quaternion().angle_to(rest.basis.orthonormalized().get_rotation_quaternion()))
	check(across < 1e-4 and angle < 0.5 and shift.dot(axis) < -0.03,
		"lined up it is shifted below the magwell along its axis only: across %.5f, turn %.2f deg, along %.3f" % [across, angle, shift.dot(axis)])
	check(gun_turned > deg_to_rad(15.0) and _off(magazine, rest) < REST_TOLERANCE, "the gun was tilted for the reload and the magazine ends at rest")
	await physics_frames(60)
	check(view.pose_offset().length() < 2e-3 and view.rotation.length() < 2e-3, "the gun is back at its held position after the reload, %s" % view.pose_offset())
	check(weapon.in_magazine == weapon.data.magazine_size, "(setup) the reload filled the magazine")

	# It lies flat once settled, on the floor.
	await physics_frames(240)
	if tree.get_nodes_in_group(DroppedMagazine.GROUP).is_empty():
		return
	var dropped: Node = tree.get_nodes_in_group(DroppedMagazine.GROUP)[0]
	check((dropped as DroppedMagazine).is_resting(), "the dropped magazine comes to rest")
	var mesh: MeshInstance3D = dropped.get_child(0) as MeshInstance3D
	var size: Vector3 = mesh.get_aabb().size
	var long_axis_index: int = size.max_axis_index()
	var thin_axis_index: int = size.min_axis_index()
	var basis: Basis = mesh.global_transform.basis
	var long_axis: Vector3 = basis[long_axis_index].normalized()
	var thin_axis: Vector3 = basis[thin_axis_index].normalized()
	check(rad_to_deg(asin(clampf(absf(long_axis.y), 0.0, 1.0))) < 10.0 and absf(thin_axis.y) > 0.98,
		"it lies flat on its side: long axis %.1f deg from horizontal, thin axis y %.3f" % [rad_to_deg(asin(clampf(absf(long_axis.y), 0.0, 1.0))), thin_axis.y])
	var low: float = (mesh.global_transform * mesh.get_aabb()).position.y
	check(absf(low - 0.0) < 0.03, "and on the floor, lowest point %.3f" % low)

	# A second reload makes a second one; the clearing hook frees them all.
	_reload(weapon)
	await physics_frames(int(total * 60.0) + 12)
	check(DroppedMagazine.count(tree) == 2, "a second reload makes a second DroppedMagazine, %d" % DroppedMagazine.count(tree))
	# A reload that cannot start (full magazine) makes none.
	weapon.refill()
	check(not weapon.start_reload(), "(setup) a full magazine does not reload")
	await physics_frames(10)
	check(DroppedMagazine.count(tree) == 2, "so no magazine is dropped for it")
	DroppedMagazine.clear_all(tree)
	await physics_frames(2)
	check(DroppedMagazine.count(tree) == 0, "clear_all leaves none on the floor")
	view.queue_free()
	player.queue_free()
	await physics_frames(2)


## Samples the whole gun's back kick for `frames` frames after the bolt signal.
func _test_bolt_jolt() -> void:
	var made: Array = await _make_view(Vector3(0.0, 0.2, 0.0))
	var player: Player = made[0]
	var view: GunView = made[1]
	var gun: GunModel = made[2]
	var weapon: Weapon = made[3]
	var total: float = weapon.data.reload_time
	var bolts: Array[int] = [0]
	gun.bolt_released.connect(func() -> void: bolts[0] += 1)
	var tree: SceneTree = root.get_tree()
	# Wait out the equip raise first.
	await physics_frames(40)
	for from_empty: bool in [true, false]:
		bolts[0] = 0
		if from_empty:
			weapon.in_magazine = 0
			weapon.in_reserve = 100
			weapon.start_reload()
		else:
			_reload(weapon)
		var biggest_jump: float = 0.0
		var last_z: float = 0.0
		for frame in int(total * 60.0) + 12:
			var before: int = bolts[0]
			await physics_frames(1)
			var z: float = view.pose_offset().z
			if frame > int(total * 60.0 * 0.85) and frame < int(total * 60.0 * 0.92):
				biggest_jump = maxf(biggest_jump, z - last_z)
			last_z = z
		check(bolts[0] == (1 if from_empty else 0),
			"a reload from %s %s the bolt: %d" % ["empty" if from_empty else "a part-full magazine", "releases" if from_empty else "does not release", bolts[0]])
		check((biggest_jump > JOLT_MIN) == from_empty,
			"the whole gun %s at the end of a reload from %s: largest back step %.4f m" % ["jolts" if from_empty else "does not jolt", "empty" if from_empty else "part-full", biggest_jump])
		await physics_frames(60)
		weapon.refill()
		await physics_frames(5)
	DroppedMagazine.clear_all(tree)
	view.queue_free()
	player.queue_free()
	await physics_frames(2)


## Interrupted reloads (a refill, a respawn): the magazine is at rest at once and nothing moves later.
func _test_interrupted() -> void:
	var made: Array = await _make_view(Vector3(0.0, 0.2, 0.0))
	var player: Player = made[0]
	var view: GunView = made[1]
	var gun: GunModel = made[2]
	var weapon: Weapon = made[3]
	var magazine: Node3D = gun.find_child("Magazine", true, false) as Node3D
	var rest: Transform3D = magazine.transform
	var tree: SceneTree = root.get_tree()
	var bolts: Array[int] = [0]
	gun.bolt_released.connect(func() -> void: bolts[0] += 1)
	for at: int in [10, 40, 100]:
		weapon.in_magazine = 0
		weapon.in_reserve = 100
		weapon.start_reload()
		await physics_frames(at)
		weapon.refill()
		view.equip()
		check(_off(magazine, rest) < REST_TOLERANCE and magazine.visible and not gun.is_magazine_in_hand(),
			"a refill %d frames into a reload leaves the magazine at rest and visible" % at)
		await physics_frames(int(weapon.data.reload_time * 60.0) + 40)
		check(_off(magazine, rest) < REST_TOLERANCE and bolts[0] == 0 and view.pose_offset().length() < 2e-3,
			"and the killed reload moves nothing later, no bolt jolt, the gun is home: %s" % view.pose_offset())
	DroppedMagazine.clear_all(tree)
	view.queue_free()
	player.queue_free()
	await physics_frames(2)


## Holds the trigger through a full 30-round magazine.
func _test_auto_fire() -> void:
	var made: Array = await _make_view(Vector3(0.0, 0.2, 0.0))
	var player: Player = made[0]
	var view: GunView = made[1]
	var weapon: Weapon = made[3]
	var data: WeaponData = weapon.data
	var camera: Camera3D = player.camera
	var aim_before: Basis = weapon.global_transform.basis

	# One shot: the camera and the gun are kicked by the data's scale, not the pistol's.
	var expected_cam: float = GunView.CAMERA_KICK_PITCH_DEGREES * data.recoil_scale
	check(weapon.try_fire(), "(setup) the rifle fires")
	var single_cam: float = 0.0
	var single_pitch: float = 0.0
	var single_back: float = 0.0
	for i in 6:
		await physics_frames(1)
		single_cam = maxf(single_cam, rad_to_deg(camera.rotation.x))
		single_pitch = maxf(single_pitch, rad_to_deg(view.rotation.x))
		single_back = maxf(single_back, view.pose_offset().z)
	check(single_cam > expected_cam * SINGLE_KICK_MIN and single_cam < expected_cam * SINGLE_KICK_MAX,
		"one shot kicks the camera by recoil_scale times the base: %.2f deg, expected about %.2f" % [single_cam, expected_cam])
	check(single_pitch < GunView.RECOIL_PITCH_DEGREES * GUN_KICK_SHARE_MAX and single_back < GunView.RECOIL_BACK * GUN_KICK_SHARE_MAX,
		"and the gun's own kick is not pistol-sized: %.2f deg of %.1f, %.3f m of %.3f" % [single_pitch, GunView.RECOIL_PITCH_DEGREES, single_back, GunView.RECOIL_BACK])
	await physics_frames(60)

	# The burst: hold the trigger until the magazine is empty.
	weapon.refill()
	var rounds: int = data.magazine_size
	var shots: Array[int] = [0]
	weapon.shot_fired.connect(func(_from: Vector3, _to: Vector3, _hit: Object) -> void: shots[0] += 1)
	var flashes: int = 0
	var flash: MuzzleFlash = view.get_node("MuzzleFlash") as MuzzleFlash
	var flash_lights: Array[Node] = flash.find_children("*", "OmniLight3D", false, false)
	check(flash_lights.size() == 1 and (flash_lights[0] as OmniLight3D).light_specular == 0.0,
		"the flash light puts no shine on the metallic gun (it streaked the whole rifle)")
	var was_active: bool = false

	var cam_peak: float = 0.0
	var cam_yaw_peak: float = 0.0
	var pitch_peak: float = 0.0
	var aim_moved: float = 0.0
	var shells_seen: int = 0
	var most_shells: int = 0
	var made_shells: Array[int] = [0]
	var counter := func(node: Node) -> void:
		if node is EjectedShell:
			made_shells[0] += 1
	view.child_entered_tree.connect(counter)
	var frames: int = 0
	while shots[0] < rounds and frames < 600:
		weapon.try_fire()
		await physics_frames(1)
		frames += 1
		cam_peak = maxf(cam_peak, rad_to_deg(camera.rotation.x))
		cam_yaw_peak = maxf(cam_yaw_peak, absf(rad_to_deg(camera.rotation.y)))
		pitch_peak = maxf(pitch_peak, rad_to_deg(view.rotation.x))
		aim_moved = maxf(aim_moved, (weapon.global_transform.basis.z - aim_before.z).length())
		most_shells = maxi(most_shells, view.find_children("*", "EjectedShell", false, false).size())
		if flash.is_active() and not was_active:
			flashes += 1
		was_active = flash.is_active()
	view.child_entered_tree.disconnect(counter)
	var climb_end: float = view.climb_degrees()
	check(shots[0] == rounds and weapon.in_magazine == 0 and not weapon.is_reloading, "(setup) the burst fired the whole magazine, %d rounds in %d frames" % [shots[0], frames])
	check(frames > rounds * 5 and frames < rounds * 8, "at about ten shots a second, %d frames for %d rounds" % [frames, rounds])
	check(cam_peak > expected_cam * 0.9 and cam_peak < BURST_CAMERA_PEAK_MAX_DEGREES,
		"a held burst kicks the camera by %.2f deg at its peak (a few degrees at most, under %.1f)" % [cam_peak, BURST_CAMERA_PEAK_MAX_DEGREES])
	check(cam_yaw_peak < BURST_CAMERA_PEAK_MAX_DEGREES, "and its sideways wander stays small, %.2f deg" % cam_yaw_peak)
	check(pitch_peak < GunView.RECOIL_PITCH_DEGREES, "the muzzle's peak in the burst stays under one pistol shot's, %.2f deg" % pitch_peak)
	check(climb_end > 0.5 and climb_end <= GunView.AUTO_CLIMB_MAX_DEGREES * data.recoil_scale + 1e-6 and pitch_peak > single_pitch,
		"and it climbs a little as the burst goes on: climb %.2f deg, peak %.2f against %.2f for one shot" % [climb_end, pitch_peak, single_pitch])
	check(aim_moved < 1e-6, "the aim never moves in the burst, %.6f" % aim_moved)
	check(flashes >= rounds - 3, "the flash shows for the shots of the burst, %d of %d" % [flashes, rounds])
	check(made_shells[0] == rounds, "each shot throws one case: %d for %d rounds" % [made_shells[0], rounds])
	check(most_shells <= GunView.MAX_SHELLS, "shells in flight stay at or under the cap, most %d of %d" % [most_shells, GunView.MAX_SHELLS])
	await physics_frames(60)
	check(camera.rotation.length() < 1e-3, "the camera has sprung back a second after the burst, %s" % camera.rotation)
	check(view.climb_degrees() < 0.5 * climb_end, "the climb is sinking back a second after it, %.2f deg" % view.climb_degrees())
	await physics_frames(120)
	check(view.pose_offset().length() < 2e-3 and view.rotation.length() < 2e-3, "and so has the gun, %s" % view.pose_offset())
	check(view.find_children("*", "EjectedShell", false, false).is_empty(), "every case is gone")

	# The case itself: 5.56, brass, 45 mm by 9.6 mm.
	weapon.refill()
	weapon.try_fire()
	var cases: Array[Node] = view.find_children("*", "EjectedShell", false, false)
	check(cases.size() == 1 and (cases[0] as EjectedShell).kind == EjectedShell.Kind.BRASS_556, "the rifle throws the 5.56 case")
	var shell: EjectedShell = cases[0] as EjectedShell
	var merged := AABB()
	var first: bool = true
	var brass: bool = true
	for child: Node in shell.get_children():
		var part := child as MeshInstance3D
		var part_box: AABB = AABB(part.position + part.mesh.get_aabb().position, part.mesh.get_aabb().size)
		merged = part_box if first else merged.merge(part_box)
		first = false
		var material := part.mesh.surface_get_material(0) as StandardMaterial3D
		brass = brass and material != null and material.metallic > 0.5 and material.albedo_color.r > material.albedo_color.b
	check(absf(merged.size.y - 0.045) < 1e-4 and absf(merged.size.x - 0.0096) < 1e-4 and absf(merged.size.z - 0.0096) < 1e-4,
		"it is 45 mm long and 9.6 mm across, %s" % merged.size)
	check(brass and shell.case_diameter() == EjectedShell.RIFLE_CASE_DIAMETER, "and brass")
	await physics_frames(80)
	view.queue_free()
	player.queue_free()
	await physics_frames(2)


## Full-auto faster than the rifle's own rate (the cap is what bounds the shells,
## not the case's lifetime): the cap holds and the oldest goes first.
func _test_shell_cap() -> void:
	var made: Array = await _make_view(Vector3(0.0, 0.2, 0.0))
	var player: Player = made[0]
	var view: GunView = made[1]
	var weapon: Weapon = made[3]
	weapon.data.fire_interval = 0.02
	weapon.data.magazine_size = 100
	weapon.refill()
	var most: int = 0
	var first_shell: Array[EjectedShell] = []
	for i in 90:
		weapon.try_fire()
		await physics_frames(1)
		var alive: Array[Node] = view.find_children("*", "EjectedShell", false, false)
		most = maxi(most, alive.size())
		if first_shell.is_empty() and not alive.is_empty():
			first_shell.append(alive[0] as EjectedShell)
	check(most == GunView.MAX_SHELLS, "at 50 shots a second the cases in flight sit at the cap, most %d of %d" % [most, GunView.MAX_SHELLS])
	check(first_shell.size() == 1 and (not is_instance_valid(first_shell[0]) or first_shell[0].is_queued_for_deletion()), "the oldest case was freed first")
	view.queue_free()
	player.queue_free()
	await physics_frames(2)
