extends TestCase
## Checks the scope's LOOK (not its rule, which tests/test_scope.gd covers): the
## held gun's raise to the eye and its lowering (GunView), the view hiding ITSELF
## once raised (these views are built by hand on a headless player, which has no
## Player hide line, so only GunView can hide them), a view that is not the
## scoped gun ignoring the signal, the light of a shot while hidden, and the HUD's
## scope picture: reticle centre on the screen centre, the fade in, the hide at once.
## Pixels are not checked (a headless run draws none); the pictures are taken by hand.
## Side effects: adds a floor, a player, three guns' views and a HUD under `root`.

const SNIPER_DATA: String = "res://data/weapons/sniper_rifle.tres"
const PISTOL_DATA: String = "res://data/weapons/pistol.tres"
const SNIPER_SCENE: String = "res://scenes/models/sniper_model.tscn"
const PISTOL_SCENE: String = "res://scenes/models/pistol_model.tscn"
const PHYSICS_FPS: int = 60
## Physics steps for a small change to take effect, and for the equip raise and a
## recoil spring to settle.
const SETTLE_FRAMES: int = 3
const EQUIP_FRAMES: int = 50
const SPRING_FRAMES: int = 60
## Frames the raise may take: its time in steps, less and more (a step of rounding
## and the one that carries the signal).
const RAISE_FRAMES_LESS: int = 2
const RAISE_FRAMES_MORE: int = 5
## Metres the eyepiece's middle may be off the camera's axis point when at the eye.
const EYE_TOLERANCE: float = 0.004
## Metres the pose may be from rest and still count as back at rest.
const REST_TOLERANCE: float = 0.002
## Screens the reticle centre is checked on (width, height), and the centres worked
## out by hand (written as literals, not computed by the code under test).
const SCREENS: Array[Vector2] = [Vector2(1280, 720), Vector2(1920, 1080), Vector2(1001, 677)]
const SCREEN_CENTRES: Array[Vector2] = [Vector2(640, 360), Vector2(960, 540), Vector2(500.5, 338.5)]
## The HUD's fade: the frames it may take (its time in steps, less and more).
const FADE_FRAMES_LESS: int = 2
const FADE_FRAMES_MORE: int = 4
const LIMIT_FRAMES: int = 120


func run() -> void:
	await _check_gun_view()
	await _check_hud()
	await _check_switch_while_scoped()


## Steps until `done` is true (at most LIMIT_FRAMES), returning how many steps it took, or -1.
func _steps_until(done: Callable) -> int:
	for step in LIMIT_FRAMES:
		if done.call():
			return step
		await physics_frames(1)
	return -1


func _view_for(player: Player, weapon: Weapon, scene: String, held_at: Vector3) -> GunView:
	var gun: Node3D = (load(scene) as PackedScene).instantiate() as Node3D
	var view := GunView.new()
	player.camera.add_child(view)
	view.setup(player, weapon, gun, held_at)
	return view


func _check_gun_view() -> void:
	check(is_equal_approx(GunView.RAISE_SECONDS, Player.SCOPE_TIME), "the gun comes up in the camera's zoom time: %.3f s against %.3f s" % [GunView.RAISE_SECONDS, Player.SCOPE_TIME])
	add_floor()
	var player: Player = add_player(Vector3(0.0, 0.2, 0.0))
	await physics_frames(SETTLE_FRAMES)
	var weapon: Weapon = player.weapon
	weapon.data = (load(SNIPER_DATA) as WeaponData).duplicate()
	weapon.data.spread_degrees = 0.0
	weapon.refill()
	var view: GunView = _view_for(player, weapon, SNIPER_SCENE, Player.SNIPER_HELD_AT)
	var gun: GunModel = view.get_child(0) as GunModel
	# A pistol in the other hand, and a sniper not in hand (hidden, as a stowed gun is).
	var pistol_weapon := Weapon.new()
	pistol_weapon.data = (load(PISTOL_DATA) as WeaponData).duplicate()
	root.add_child(pistol_weapon)
	var pistol_view: GunView = _view_for(player, pistol_weapon, PISTOL_SCENE, Player.PISTOL_HELD_AT)
	var stowed_weapon := Weapon.new()
	stowed_weapon.data = (load(SNIPER_DATA) as WeaponData).duplicate()
	root.add_child(stowed_weapon)
	var stowed_view: GunView = _view_for(player, stowed_weapon, SNIPER_SCENE, Player.SNIPER_HELD_AT)
	stowed_view.visible = false
	await physics_frames(EQUIP_FRAMES)
	var changes: Array[bool] = []
	player.scope_changed.connect(func(scoped: bool) -> void: changes.append(scoped))
	check(view.raise_amount() == 0.0 and not view.is_at_eye() and view.visible and view.pose_offset().length() < REST_TOLERANCE,
		"held: raise %.2f, at eye=%s, visible=%s, %.4f m from the held position" % [view.raise_amount(), view.is_at_eye(), view.visible, view.pose_offset().length()])

	# Scope up: raised over about SCOPE_TIME, then THIS view hides itself.
	player.wants_aim = true
	var samples: Array[float] = []
	var steps: int = await _steps_until(func() -> bool:
		samples.append(view.raise_amount())
		return view.is_at_eye())
	var expected: int = int(Player.SCOPE_TIME * PHYSICS_FPS)
	check(changes == [true] and steps >= expected - RAISE_FRAMES_LESS and steps <= expected + RAISE_FRAMES_MORE,
		"aiming raises the gun to the eye in about %d steps: took %d, signals %s" % [expected, steps, changes])
	var rising: bool = true
	var middle_seen: bool = false
	for index in range(1, samples.size()):
		rising = rising and samples[index] >= samples[index - 1]
		middle_seen = middle_seen or (samples[index] > 0.2 and samples[index] < 0.8)
	check(rising and middle_seen and is_equal_approx(view.raise_amount(), 1.0), "the raise grows steadily through the middle and ends at 1: seen %s" % [samples])
	await physics_frames(1)
	check(not view.visible and view.is_at_eye(), "the view hid itself once raised (nothing else hides it here): visible=%s, at eye=%s" % [view.visible, view.is_at_eye()])
	# The eyepiece's middle is on the camera's axis, a few centimetres out; the gun is level.
	var eyepiece_in_camera: Vector3 = player.camera.global_transform.affine_inverse() * (gun.global_transform * gun.eyepiece)
	check(eyepiece_in_camera.distance_to(Vector3(0.0, 0.0, -GunView.EYE_DISTANCE)) < EYE_TOLERANCE and view.rotation.length() < deg_to_rad(0.5),
		"at the eye the scope's eyepiece is %.3f, %.3f, %.3f m from the camera (wanted 0, 0, %.2f), gun turn %.2f deg" % [eyepiece_in_camera.x, eyepiece_in_camera.y, eyepiece_in_camera.z, -GunView.EYE_DISTANCE, rad_to_deg(view.rotation.length())])
	# The other guns: a gun with no scope and a gun not in hand do not move.
	check(pistol_view.raise_amount() == 0.0 and pistol_view.visible and pistol_view.pose_offset().length() < REST_TOLERANCE,
		"a gun with no scope ignores the signal: raise %.2f, visible=%s" % [pistol_view.raise_amount(), pistol_view.visible])
	check(stowed_view.raise_amount() == 0.0 and not stowed_view.visible and not stowed_view.is_scope_raised(),
		"a scoped gun that is not in hand ignores it too: raise %.2f, visible=%s" % [stowed_view.raise_amount(), stowed_view.visible])

	# A shot while hidden: the star is not drawn on the gun but the scene is still lit.
	var flash: MuzzleFlash = view.get_node("MuzzleFlash") as MuzzleFlash
	check(weapon.try_fire(), "(setup) the sniper fires while scoped")
	await physics_frames(1)
	var light: MuzzleFlash = player.camera.get_node_or_null("HiddenMuzzleLight") as MuzzleFlash
	check(light != null and light.is_active() and light.is_visible_in_tree() and light.light_only and not flash.is_visible_in_tree(),
		"a shot with the view hidden: the light-only flash is up (exists=%s) and the gun's own flash is not drawn" % [light != null])
	check(view.pose_offset().length() > REST_TOLERANCE or view.is_at_eye(), "the recoil still moves the hidden gun (offset %.3f m)" % view.pose_offset().length())

	# A reload ends the scope: the gun shows and goes down, then comes up again.
	await physics_frames(int(weapon.data.fire_interval * PHYSICS_FPS) + SETTLE_FRAMES)
	check(weapon.start_reload() and weapon.is_reloading, "(setup) a reload starts")
	await physics_frames(SETTLE_FRAMES)
	check(changes == [true, false] and view.visible and not view.is_at_eye() and view.raise_amount() < 1.0,
		"a reload lowers the scope and shows the gun at once: signals %s, visible=%s, raise %.2f" % [changes, view.visible, view.raise_amount()])
	var waited: int = 0
	while weapon.is_reloading and waited < 10 * PHYSICS_FPS:
		await physics_frames(1)
		waited += 1
	steps = await _steps_until(func() -> bool: return view.is_at_eye())
	check(steps >= 0 and changes == [true, false, true], "the reload done, the scope (button still held) raises the gun again: %d steps, signals %s" % [steps, changes])

	# Scope down: shown again at once, lowered over about LOWER_SECONDS, back at rest.
	player.wants_aim = false
	await physics_frames(2)
	var shown_after_signal: bool = view.visible
	var raise_after_signal: float = view.raise_amount()
	check(changes == [true, false, true, false] and shown_after_signal and raise_after_signal > 0.0 and raise_after_signal < 1.0 and not view.is_at_eye(),
		"letting go shows the gun at once, low-way down: signals %s, visible=%s, raise %.2f" % [changes, shown_after_signal, raise_after_signal])
	steps = await _steps_until(func() -> bool: return view.raise_amount() == 0.0)
	var lower_expected: int = int(GunView.LOWER_SECONDS * PHYSICS_FPS)
	check(steps >= 0 and steps <= lower_expected + RAISE_FRAMES_MORE, "the raise returns to 0 in about %d steps: took %d" % [lower_expected, steps])
	await physics_frames(SPRING_FRAMES)
	check(view.raise_amount() == 0.0 and view.visible and view.pose_offset().length() < REST_TOLERANCE and not view.is_scope_raised(),
		"and the gun is back at its held pose: raise %.2f, visible=%s, %.4f m from rest" % [view.raise_amount(), view.visible, view.pose_offset().length()])
	check(stowed_view.raise_amount() == 0.0 and not stowed_view.visible, "the gun not in hand stays down and hidden when the scope goes down: visible=%s" % stowed_view.visible)
	check(pistol_view.raise_amount() == 0.0 and pistol_view.visible, "and the gun with no scope never moved")


func _check_hud() -> void:
	# The reticle's centre is the screen's centre, whatever the size.
	for index in SCREENS.size():
		var size: Vector2 = SCREENS[index]
		var centre: Vector2 = Hud.scope_reticle_centre(size)
		check(centre == SCREEN_CENTRES[index], "the reticle centre on a %s screen is %s (expected %s)" % [size, centre, SCREEN_CENTRES[index]])
		# And the lines drawn round it are balanced on it, with a gap at the middle.
		var radius: float = Hud.scope_lens_radius(size)
		var lines: Array[Array] = Hud.scope_reticle_lines(centre, radius, size.y)
		var sum := Vector2.ZERO
		var nearest: float = INF
		for line: Array in lines:
			var from: Vector2 = line[0]
			var to: Vector2 = line[1]
			if absf(from.y - to.y) < 0.001 and absf(from.y - centre.y) < 0.001 or absf(from.x - to.x) < 0.001 and absf(from.x - centre.x) < 0.001:
				sum += (from + to) / 2.0 - centre
				nearest = minf(nearest, minf(from.distance_to(centre), to.distance_to(centre)))
		check(lines.size() >= 8 + 3 and nearest > 0.0 and absf(nearest - radius * Hud.SCOPE_GAP) < 0.01 and sum.length() < 0.5,
			"the posts and fine lines on a %s screen are balanced round the centre (sum of midpoints %s) with a gap of %.1f px (expected %.1f) at the middle" % [size, sum, nearest, radius * Hud.SCOPE_GAP])
	var hud := Hud.new()
	root.add_child(hud)
	await physics_frames(SETTLE_FRAMES)
	var view_size: Vector2 = hud.scope_overlay.size
	check(Hud.scope_reticle_centre(view_size) == hud.get_viewport().get_visible_rect().size / 2.0, "the overlay covers the screen, so the reticle sits on the screen's middle: overlay %s" % view_size)

	check(not hud.scope_overlay.visible and hud.crosshair.visible and hud.scope_fade() == 0.0, "no scope picture before the scope goes up")
	hud.set_scope(true)
	check(hud.scope_overlay.visible and not hud.crosshair.visible and hud.scope_fade() == 0.0, "the picture starts at the dark iris, crosshair hidden: fade %.2f" % hud.scope_fade())
	var samples: Array[float] = []
	var steps: int = await _steps_until(func() -> bool:
		samples.append(hud.scope_fade())
		return hud.scope_fade() >= 1.0)
	var expected: int = int(Hud.SCOPE_FADE_SECONDS * PHYSICS_FPS)
	var rising: bool = true
	for index in range(1, samples.size()):
		rising = rising and samples[index] >= samples[index - 1]
	check(steps >= expected - FADE_FRAMES_LESS and steps <= expected + FADE_FRAMES_MORE and rising and samples.size() > 3 and samples[2] > 0.0 and samples[2] < 1.0,
		"the picture fades 0 to 1 in about %d steps (%.1f s): took %d, seen %s" % [expected, Hud.SCOPE_FADE_SECONDS, steps, samples])
	await physics_frames(SETTLE_FRAMES)
	check(hud.scope_fade() == 1.0 and hud.scope_overlay.visible, "and stays fully shown: fade %.2f" % hud.scope_fade())
	hud.set_scope(false)
	check(not hud.scope_overlay.visible and hud.crosshair.visible and hud.scope_fade() == 0.0, "set_scope(false) hides it at once, with no frame passed: visible=%s, fade %.2f" % [hud.scope_overlay.visible, hud.scope_fade()])
	hud.set_scope(true)
	await physics_frames(2)
	check(hud.scope_fade() > 0.0 and hud.scope_fade() < 1.0, "a second raise fades in again from the start: fade %.2f" % hud.scope_fade())
	hud.set_scope(false)


## A real two-gun player (sniper and pistol): the sniper's own view hides
## itself at the eye (nothing in Player does it), and changing to the pistol
## while scoped leaves the stowed sniper hidden when the scope then goes down.
func _check_switch_while_scoped() -> void:
	var saved_level: Net.Level = Net.level
	var saved: Array[int] = [Net.wanted_weapon, Net.wanted_primary, Net.wanted_secondary]
	Net.level = Net.Level.ROOM
	Net.wanted_weapon = Weapons.Kind.SNIPER
	Net.wanted_primary = Weapons.Kind.SNIPER
	Net.wanted_secondary = Weapons.Kind.PISTOL
	var main: Node3D = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	main.spawner.max_alive = 0
	await physics_frames(10)
	var me: Player = main.player
	me.reads_input = false
	# A headless run has no held guns; give it them, as a window would.
	if me._gun_view == null:
		me._add_gun_model()
	if me.held != Weapons.Carry.PRIMARY:
		me.hold(Weapons.Carry.PRIMARY)
		await physics_frames(30)
	var sniper_view: GunView = me._gun_views[Weapons.Carry.PRIMARY]
	var pistol_view: GunView = me._gun_views[Weapons.Carry.SECONDARY]
	check(sniper_view != null and pistol_view != null and me.weapon.data.scope_zoom > 1.0,
		"a player carrying the sniper and the pistol, the sniper in hand")
	if sniper_view == null or pistol_view == null:
		main.queue_free()
		await physics_frames(5)
		return
	me.wants_aim = true
	var took: int = await _steps_until(func() -> bool: return not sniper_view.visible)
	check(took >= 0 and me.is_scoped() and sniper_view.is_at_eye(),
		"the sniper's own view hides itself once at the eye: took %d steps, scoped=%s" % [took, me.is_scoped()])
	me.hold(Weapons.Carry.SECONDARY)
	await physics_frames(30)
	check(not me.is_scoped() and pistol_view.visible and not sniper_view.visible and not sniper_view.is_scope_raised(),
		"changing to the pistol while scoped: scope down, pistol shown, the stowed sniper stays hidden: scoped=%s, pistol %s, sniper %s"
			% [me.is_scoped(), pistol_view.visible, sniper_view.visible])
	me.wants_aim = false
	me.hold(Weapons.Carry.PRIMARY)
	await physics_frames(30)
	check(sniper_view.visible and is_zero_approx(sniper_view.raise_amount()) and not pistol_view.visible,
		"and taking the sniper out again shows it at the held pose: visible=%s, raise %.2f" % [sniper_view.visible, sniper_view.raise_amount()])
	main.queue_free()
	await physics_frames(5)
	Net.level = saved_level
	Net.wanted_weapon = saved[0]
	Net.wanted_primary = saved[1]
	Net.wanted_secondary = saved[2]
