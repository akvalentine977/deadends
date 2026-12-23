extends TestCase
## Checks the gun's feel code: the empty-magazine click (Weapon.dry_fired), the
## pistol's moving parts (GunModel: kick, slide lock, reload, interruptions,
## missing parts) and the owner's view (GunView: recoil, sway, bob, sprint,
## equip, reload motion, shells). Visuals have no pixels to check headless, so
## these are the numbers and the states behind them; the pictures are taken by
## hand (see README, development aids).

const PISTOL_SCENE: String = "res://scenes/models/pistol_model.tscn"
const RIFLE_SCENE: String = "res://scenes/models/rifle_model.tscn"
## How close to rest "back at rest" means, in the model's own units.
const REST_TOLERANCE: float = 1e-3
## The slide's travel in the model's units (GunModel.SLIDE_TRAVEL).
const TRAVEL: float = 0.15


func run() -> void:
	await _test_dry_fire()
	await _test_gun_model()
	await _test_gun_model_missing_parts()
	await _test_gun_view()


## A gun with its own copy of the pistol's data (the shared file is never changed).
func _add_weapon() -> Weapon:
	var weapon := Weapon.new()
	weapon.data = (load("res://data/weapons/pistol.tres") as WeaponData).duplicate()
	root.add_child(weapon)
	return weapon


func _test_dry_fire() -> void:
	var weapon: Weapon = _add_weapon()
	var clicks: Array[int] = [0]
	weapon.dry_fired.connect(func() -> void: clicks[0] += 1)
	var interval_frames: int = int(weapon.data.fire_interval * 60.0) + 3

	check(weapon.try_fire() and clicks[0] == 0, "a loaded gun fires and does not click")
	await physics_frames(interval_frames)

	# Empty, but a reload is possible (the pistol's reserve never runs out).
	weapon.in_magazine = 0
	check(not weapon.try_fire(), "an empty magazine does not fire")
	check(weapon.is_reloading and clicks[0] == 0, "empty with reserve: a reload starts, no click")
	check(not weapon.try_fire() and clicks[0] == 0, "while reloading there is no click")
	await physics_frames(int(weapon.data.reload_time * 60.0) + 5)
	check(weapon.in_magazine == weapon.data.magazine_size and clicks[0] == 0, "the reload still works as before")

	# Empty and nothing in reserve: a click, no reload.
	weapon.in_magazine = 0
	weapon.in_reserve = 0
	check(not weapon.try_fire(), "empty with no reserve does not fire")
	check(clicks[0] == 1 and not weapon.is_reloading, "empty with no reserve: one click, no reload")
	check(not weapon.try_fire() and clicks[0] == 1, "a second pull in the same instant is not another click")
	await physics_frames(interval_frames)
	check(not weapon.try_fire() and clicks[0] == 2, "a pull one fire interval later clicks again, clicks=%d" % clicks[0])

	# A magazine with rounds but an empty reserve fires normally.
	weapon.in_magazine = 2
	await physics_frames(interval_frames)
	check(weapon.try_fire() and clicks[0] == 2, "rounds left, reserve empty: it fires, no click")

	# Refill ends the dry state at once.
	weapon.refill()
	check(weapon.try_fire(), "after a refill the gun fires")


## The distance of a node's transform from its rest: origin plus basis, in model units.
func _off(node: Node3D, rest: Transform3D) -> float:
	var t: Transform3D = node.transform
	return t.origin.distance_to(rest.origin) + (t.basis.x - rest.basis.x).length() \
			+ (t.basis.y - rest.basis.y).length() + (t.basis.z - rest.basis.z).length()


## Frames of animation to wait for `seconds`, plus a few spare.
func _frames(seconds: float) -> int:
	return int(seconds * 60.0) + 4


func _test_gun_model() -> void:
	var gun: GunModel = (load(PISTOL_SCENE) as PackedScene).instantiate() as GunModel
	check(gun != null, "the pistol wrapper's root is a GunModel")
	root.add_child(gun)
	await physics_frames(2)
	var slide: Node3D = gun.find_child("Slide", true, false) as Node3D
	var magazine: Node3D = gun.find_child("Magazine", true, false) as Node3D
	check(slide != null and magazine != null and gun.has_parts(), "the pistol has a Slide and a Magazine")
	var slide_rest: Transform3D = slide.transform
	var magazine_rest: Transform3D = magazine.transform

	# Size and orientation of the wrapper: 0.20 m long, barrel toward -Z.
	var length: AABB = _merged_aabb(gun, ["Frame", "Slide"])
	check(absf(length.size.z - 0.20) < 0.01 and length.size.x < 0.1 and length.size.y < 0.25,
		"the pistol is 0.20 m long along Z, size=%s" % length.size)
	var muzzle: Transform3D = gun.get_muzzle_transform()
	check(muzzle.origin.z < -0.1 and muzzle.origin.z > -0.25, "the muzzle is ahead of the grip, z=%.3f" % muzzle.origin.z)
	var port: Transform3D = gun.get_ejection_transform()
	check(port.origin.y > 0.0 and port.origin.z < 0.0 and port.origin.z > muzzle.origin.z,
		"the ejection port is on top, behind the muzzle: %s" % port.origin)
	check(is_equal_approx(muzzle.basis.z.length(), 1.0) and muzzle.basis.z.is_equal_approx(Vector3.BACK),
		"the muzzle's basis is level and unscaled")

	# One shot: the slide goes back by about its travel and returns within 0.08 s.
	check(gun.play_fire(false), "play_fire returns true with a slide")
	var farthest: float = 0.0
	for i in _frames(0.12):
		await physics_frames(1)
		farthest = maxf(farthest, slide.position.distance_to(slide_rest.origin))
	check(absf(farthest - TRAVEL) < 0.03, "the slide travels about %.2f, farthest %.3f" % [TRAVEL, farthest])
	check(slide.position.x > slide_rest.origin.x - 1e-6, "the slide moves back toward +X")
	check(_off(slide, slide_rest) < REST_TOLERANCE and not gun.is_slide_locked(), "after a shot the slide is at rest")
	check(_off(magazine, magazine_rest) < REST_TOLERANCE, "a shot does not touch the magazine")

	# A reload with rounds still in the gun: the magazine goes out and back, the slide stays.
	check(gun.play_reload(1.0), "play_reload returns true with a magazine")
	var deepest: float = 0.0
	var slide_moved: float = 0.0
	var direction_ok: bool = true
	var released: Array = []
	gun.magazine_dropped.connect(func(node: Node3D, speed: Vector3) -> void: released.append([node.position, speed]))
	for i in _frames(0.24):
		await physics_frames(1)
		if not magazine.visible:
			break
		var step: Vector3 = magazine.position - magazine_rest.origin
		deepest = maxf(deepest, step.length())
		slide_moved = maxf(slide_moved, _off(slide, slide_rest))
		if step.length() > 0.05:
			direction_ok = direction_ok and step.normalized().dot(magazine_rest.basis.y.normalized() * -1.0) > 0.99
	check(released.size() == 1 and (released[0][0] as Vector3).distance_to(magazine_rest.origin) > 0.4 \
			and (released[0][0] as Vector3).distance_to(magazine_rest.origin) < 0.5,
		"the old magazine is let go once, about 0.45 below its rest, %s" % [released])
	check(released.size() == 1 and (released[0][1] as Vector3).y < -0.1, "it is let go moving downward")
	check(deepest > 0.3, "the magazine slides out before it is let go, deepest %.3f" % deepest)
	check(direction_ok, "the old magazine drops along its own -Y")
	await physics_frames(_frames(0.8))
	check(slide_moved < REST_TOLERANCE, "a reload with rounds left does not move the slide")
	check(_off(magazine, magazine_rest) < REST_TOLERANCE, "after a reload the magazine is at rest")

	# The last round: the slide stays back, through the reload, until it ends.
	check(gun.play_fire(true), "the last round fires")
	await physics_frames(_frames(0.2))
	check(gun.is_slide_locked() and slide.position.distance_to(slide_rest.origin) > TRAVEL - 0.01,
		"after the last round the slide is locked back")
	await physics_frames(60)
	check(gun.is_slide_locked() and slide.position.distance_to(slide_rest.origin) > TRAVEL - 0.01,
		"the slide stays back as long as nothing reloads")
	gun.play_reload(1.0)
	await physics_frames(_frames(0.6))
	check(gun.is_slide_locked() and slide.position.distance_to(slide_rest.origin) > TRAVEL - 0.01,
		"the slide is still back while the new magazine goes in")
	await physics_frames(_frames(0.45))
	check(not gun.is_slide_locked() and _off(slide, slide_rest) < REST_TOLERANCE and _off(magazine, magazine_rest) < REST_TOLERANCE,
		"when the reload ends the slide has snapped forward, both parts at rest")

	# Interrupted reloads (a refill, a respawn): everything at rest at once.
	gun.play_reload(1.0)
	await physics_frames(30)
	check(_off(magazine, magazine_rest) > 0.1, "(setup) the magazine is out half way through")
	gun.reset()
	check(_off(magazine, magazine_rest) < REST_TOLERANCE and _off(slide, slide_rest) < REST_TOLERANCE,
		"reset in the middle of a reload puts the magazine at rest")
	await physics_frames(_frames(0.8))
	check(_off(magazine, magazine_rest) < REST_TOLERANCE, "a killed reload leaves no tween behind to move the magazine")

	gun.play_fire(true)
	await physics_frames(_frames(0.1))
	gun.play_reload(1.0)
	await physics_frames(20)
	gun.reset()
	check(not gun.is_slide_locked() and _off(slide, slide_rest) < REST_TOLERANCE and _off(magazine, magazine_rest) < REST_TOLERANCE,
		"reset in a locked-back reload frees the slide and rests both parts")
	await physics_frames(_frames(1.0))
	check(_off(slide, slide_rest) < REST_TOLERANCE, "a killed locked reload does not move the slide later")

	# A new reload over a running one, and a shot over a reload.
	gun.play_reload(1.0)
	await physics_frames(25)
	gun.play_reload(0.5)
	check(_off(magazine, magazine_rest) < REST_TOLERANCE, "a new reload starts from the magazine at rest")
	await physics_frames(_frames(0.6))
	check(_off(magazine, magazine_rest) < REST_TOLERANCE and _off(slide, slide_rest) < REST_TOLERANCE,
		"a reload that replaced another ends at rest")
	gun.play_reload(1.0)
	await physics_frames(25)
	gun.play_fire(false)
	check(_off(magazine, magazine_rest) < REST_TOLERANCE, "a shot over a reload puts the magazine at rest")
	await physics_frames(_frames(1.0))
	check(_off(magazine, magazine_rest) < REST_TOLERANCE and _off(slide, slide_rest) < REST_TOLERANCE,
		"after a shot over a reload both parts end at rest")

	# Placed somewhere else, the muzzle follows the wrapper.
	gun.global_transform = Transform3D(Basis(Vector3.UP, 1.0), Vector3(3.0, 2.0, -5.0))
	var moved: Transform3D = gun.get_muzzle_transform()
	var expected: Vector3 = gun.global_transform * muzzle.origin
	check(moved.origin.distance_to(expected) < 1e-3 and is_equal_approx(moved.basis.z.length(), 1.0),
		"the muzzle follows the wrapper: %s vs %s" % [moved.origin, expected])
	gun.queue_free()


## The merged box of the named meshes in the wrapper's own space.
func _merged_aabb(gun: Node3D, names: Array) -> AABB:
	var result := AABB()
	var first: bool = true
	var inverse: Transform3D = gun.global_transform.affine_inverse()
	for part_name: String in names:
		var mesh: MeshInstance3D = gun.find_child(part_name, true, false) as MeshInstance3D
		var box: AABB = inverse * mesh.global_transform * mesh.get_aabb()
		result = box if first else result.merge(box)
		first = false
	return result


## A wrapper with no parts (the rifle with its magazine taken out, or a pistol with
## the slide removed): every animation call is a safe no-op that returns false, and
## the muzzle and port spots come from the model's markers (or, with none, from the
## fallback offsets).
func _test_gun_model_missing_parts() -> void:
	var rifle: GunModel = (load(RIFLE_SCENE) as PackedScene).instantiate() as GunModel
	check(rifle != null, "the rifle wrapper's root is a GunModel too")
	var magazine_node: Node = rifle.find_child("Magazine", true, false)
	magazine_node.get_parent().remove_child(magazine_node)
	magazine_node.free()
	root.add_child(rifle)
	await physics_frames(2)
	check(not rifle.has_parts(), "the rifle without its magazine has no moving parts")
	check(not rifle.play_fire(false) and not rifle.play_fire(true) and not rifle.play_reload(1.0) and not rifle.play_reload(1.0, true),
		"every animation call on it returns false")
	rifle.reset()
	check(not rifle.is_slide_locked(), "a partless gun never locks its slide")
	var muzzle: Transform3D = rifle.get_muzzle_transform()
	var marker: Node3D = rifle.find_child("Muzzle", true, false) as Node3D
	check(muzzle.origin.distance_to(marker.global_position) < 1e-4 and muzzle.origin.z < -0.5,
		"the rifle's muzzle is its marker, %s" % muzzle.origin)
	check(rifle.get_ejection_transform().origin.distance_to((rifle.find_child("Ejection", true, false) as Node3D).global_position) < 1e-4,
		"the rifle's ejection port is its marker")
	rifle.queue_free()

	var bare := GunModel.new()
	bare.position = Vector3(1.0, 0.0, 0.0)
	root.add_child(bare)
	await physics_frames(1)
	check(not bare.play_fire(true) and not bare.play_reload(0.5) and not bare.has_parts(), "a bare GunModel does nothing")
	check(bare.get_muzzle_transform().origin.distance_to(Vector3(1.0, 0.0, 0.0) + bare.fallback_muzzle) < 1e-4,
		"a bare GunModel's muzzle is its origin plus the fallback")
	bare.queue_free()

	# A pistol that lost its slide still reloads, and still gives a muzzle spot.
	var pistol: GunModel = (load(PISTOL_SCENE) as PackedScene).instantiate() as GunModel
	var slide: Node = pistol.find_child("Slide", true, false)
	slide.get_parent().remove_child(slide)
	slide.free()
	root.add_child(pistol)
	await physics_frames(2)
	var magazine: Node3D = pistol.find_child("Magazine", true, false) as Node3D
	var magazine_rest: Vector3 = magazine.position
	check(not pistol.play_fire(false) and pistol.play_reload(0.5), "a pistol without a slide: no kick, but a reload")
	await physics_frames(_frames(0.6))
	check(magazine.position.distance_to(magazine_rest) < REST_TOLERANCE, "its magazine ends at rest")
	pistol.queue_free()


## The player's view of the gun, built by hand as the game does with a window.
func _test_gun_view() -> void:
	add_floor()
	var player: Player = add_player(Vector3(0.0, 0.2, 0.0))
	await physics_frames(30)
	var weapon: Weapon = player.weapon
	var gun: Node3D = (load(PISTOL_SCENE) as PackedScene).instantiate() as Node3D
	var view := GunView.new()
	player.camera.add_child(view)
	view.setup(player, weapon, gun, Player.PISTOL_HELD_AT)
	var model: GunModel = gun as GunModel
	var slide: Node3D = gun.find_child("Slide", true, false) as Node3D
	var slide_rest: Transform3D = slide.transform

	# Equip: starts lowered, rises to the held position and stays.
	await physics_frames(1)
	check(view.pose_offset().y < -0.1, "the gun starts lowered, y=%.3f" % view.pose_offset().y)
	await physics_frames(45)
	check(view.pose_offset().length() < 1e-3, "after the equip raise the gun is at its held position, %s" % view.pose_offset())

	# Recoil: a shot kicks it back, and it settles.
	var weapon_data: WeaponData = weapon.data
	var saved_spread: float = weapon_data.spread_degrees
	weapon_data.spread_degrees = 0.0
	check(weapon.try_fire(), "(setup) the player's gun fires")
	var kick: float = 0.0
	for i in 6:
		await physics_frames(1)
		kick = maxf(kick, view.pose_offset().z)
	check(kick > 0.04, "a shot kicks the gun back toward the player, %.3f m" % kick)
	var flash: MuzzleFlash = view.get_node("MuzzleFlash") as MuzzleFlash
	await physics_frames(10)
	check(not flash.is_active(), "the flash is over within a sixth of a second")
	await physics_frames(60)
	check(view.pose_offset().length() < 1e-3, "the recoil has sprung back, %s" % view.pose_offset())
	check(_off(slide, slide_rest) < REST_TOLERANCE, "the slide is back after the shot")

	# Camera kick: the view tilts up and springs back; the aim (the Weapon node,
	# under the head, not the camera) does not move.
	var aim_before: Basis = weapon.global_transform.basis
	weapon.refill()
	check(weapon.try_fire(), "(setup) a shot for the camera kick")
	var cam_up: float = 0.0
	var aim_moved: float = 0.0
	for i in 6:
		await physics_frames(1)
		cam_up = maxf(cam_up, player.camera.rotation.x)
		aim_moved = maxf(aim_moved, (weapon.global_transform.basis.z - aim_before.z).length())
	check(cam_up > deg_to_rad(0.5), "a shot tilts the camera up, %.2f deg" % rad_to_deg(cam_up))
	check(aim_moved < 1e-6, "the camera kick does not move the aim, %.6f" % aim_moved)
	await physics_frames(60)
	check(player.camera.rotation.length() < 1e-3, "the camera has sprung back, %s" % player.camera.rotation)

	# The flash shows at the moment of the shot.
	weapon.refill()
	weapon.try_fire()
	check(flash.is_active(), "the muzzle flash starts with the shot")
	var shells: Array[Node] = view.find_children("*", "EjectedShell", false, false)
	check(shells.size() == 1, "one shot throws one shell, %d" % shells.size())
	var shell: EjectedShell = shells[0] as EjectedShell
	var floor_y: float = player.global_position.y
	var lowest: float = INF
	var launched_up: bool = shell.velocity.y > 0.5
	check(launched_up and shell.top_level, "the shell is thrown upward and flies in the world, top_level")
	for i in 40:
		await physics_frames(1)
		if is_instance_valid(shell):
			lowest = minf(lowest, shell.global_position.y)
	check(lowest >= floor_y, "the shell never sinks below the floor, lowest %.3f" % lowest)
	await physics_frames(20)
	check(not is_instance_valid(shell) or shell.is_queued_for_deletion(), "the shell is freed after about 0.8 s")

	# Many shots: no more than the cap in the air.
	var most: int = 0
	for i in 30:
		weapon.refill()
		weapon.try_fire()
		await physics_frames(1)
		most = maxi(most, view.find_children("*", "EjectedShell", false, false).size())
	check(most > 3 and most <= GunView.MAX_SHELLS, "shells in flight are capped at %d, most seen %d" % [GunView.MAX_SHELLS, most])
	await physics_frames(70)
	check(view.find_children("*", "EjectedShell", false, false).is_empty(), "every shell is gone a second later")
	weapon_data.spread_degrees = saved_spread

	# Last round: the slide locks back, stays through the reload, and is released at the end.
	weapon.refill()
	weapon.in_magazine = 1
	weapon.try_fire()
	await physics_frames(10)
	check(model.is_slide_locked() and weapon.in_magazine == 0, "the last round locks the slide back")
	await physics_frames(10)
	weapon.try_fire()
	check(weapon.is_reloading, "(setup) the empty gun reloads when the trigger is pulled")
	await physics_frames(int(weapon_data.reload_time * 60.0 * 0.5))
	check(model.is_slide_locked() and view.pose_offset().x < -0.05,
		"half way through the reload the slide is back and the gun is tilted in, x=%.3f" % view.pose_offset().x)
	await physics_frames(int(weapon_data.reload_time * 60.0 * 0.5) + 25)
	check(not weapon.is_reloading and not model.is_slide_locked() and _off(slide, slide_rest) < REST_TOLERANCE,
		"after the reload the slide is forward again")
	check(view.pose_offset().length() < 2e-3, "the gun is back in its held position after the reload, %s" % view.pose_offset())

	# Refill in the middle of a reload (a respawn): the model is whole at once.
	weapon.in_magazine = 3
	weapon.start_reload()
	await physics_frames(20)
	weapon.refill()
	view.equip()
	check(_off(slide, slide_rest) < REST_TOLERANCE and not model.is_slide_locked(), "a refill mid-reload leaves the parts at rest")
	await physics_frames(60)
	check(view.pose_offset().length() < 1e-3, "and the gun rises to its held position")

	# Dry click: a twitch when nothing can fire.
	weapon.in_magazine = 0
	weapon.in_reserve = 0
	weapon.try_fire()
	await physics_frames(2)
	check(view.pose_offset().z > 0.003, "an empty click twitches the gun, z=%.4f" % view.pose_offset().z)
	await physics_frames(60)

	# Sway: turning the head moves the gun against the turn, and it follows back. No mouse events.
	player.rotation.y += 0.1
	await physics_frames(1)
	check(view.pose_offset().x > 0.003, "turning left swings the gun right, x=%.4f" % view.pose_offset().x)
	await physics_frames(60)
	check(view.pose_offset().length() < 1e-3, "the sway has settled with the head still")
	player.head.rotation.x += 0.1
	await physics_frames(1)
	check(view.pose_offset().y < -0.003, "looking up drops the gun, y=%.4f" % view.pose_offset().y)
	await physics_frames(60)

	# Walk bob and sprint pose.
	player.move_intent = Vector2(0.0, 1.0)
	var bob: float = 0.0
	var started_at: Vector3 = player.position
	for i in 45:
		await physics_frames(1)
		bob = maxf(bob, absf(view.pose_offset().y))
	check(bob > 0.002 and bob < 0.03, "walking bobs the gun, largest %.4f" % bob)
	check(view.pose_offset().y > -0.03, "a walk does not lower the gun like a sprint, y=%.3f" % view.pose_offset().y)
	player.wants_sprint = true
	await physics_frames(60)
	check(view.pose_offset().y < -0.025 and view.pose_offset().x < -0.015,
		"sprinting lowers the gun and brings it in, %s" % view.pose_offset())
	check(view.rotation.y > deg_to_rad(12.0), "sprinting turns the gun, yaw %.1f deg" % rad_to_deg(view.rotation.y))
	# A shot while sprinting brings the gun forward, and the pose returns later.
	weapon.refill()
	check(weapon.try_fire(), "(setup) a shot while sprinting")
	await physics_frames(20)
	check(view.rotation.y < deg_to_rad(6.0), "a shot takes the gun out of the sprint pose, yaw %.1f deg" % rad_to_deg(view.rotation.y))
	await physics_frames(roundi(GunView.SPRINT_FIRE_HOLD * 60.0) + 40)
	check(view.rotation.y > deg_to_rad(12.0), "after the hold the sprint pose comes back, yaw %.1f deg" % rad_to_deg(view.rotation.y))
	player.wants_sprint = false
	player.move_intent = Vector2.ZERO
	await physics_frames(90)
	check(view.pose_offset().length() < 2e-3, "stopping puts the gun back, %s" % view.pose_offset())
	check(player.position.distance_to(started_at) > 3.0, "(setup) the player really walked")

	view.queue_free()
