extends TestCase
## Checks the scope: which guns have one, the aim intent turning it on and
## off, the view narrowing by the gun's zoom and coming back, the view turning
## slower through it, a reload and death lowering it, the HUD's scope picture,
## and that a shot goes where it went without the scope.
## The right mouse button itself is not pressed here (a headless run has no
## pointer to capture): the intent `wants_aim` is what the button sets.
## Side effects: it builds the level scene twice and frees it each time, and
## for that while sets Net.level and Net.wanted_weapon, which it puts back.

const PHYSICS_FPS: int = 60
## Physics steps for a small change to take effect.
const SETTLE_FRAMES: int = 3
## Physics steps that outlast the zoom's easing.
const ZOOM_FRAMES: int = int(Player.SCOPE_TIME * PHYSICS_FPS) + ZOOM_MARGIN_FRAMES
## Physics steps added to the zoom's own time, so the check comes after it.
const ZOOM_MARGIN_FRAMES: int = 4
## Metres two shots' end points may differ and still count as one place.
const SAME_PLACE_METRES: float = 0.01
## Seconds a reload of the whole magazine may take, whichever way the gun
## reloads; the test waits for it to end, at most this long.
const RELOAD_LIMIT: float = 10.0
## Degrees the field of view may be off the worked-out figure.
const FOV_TOLERANCE: float = 0.05
## A made-up machine id for a second player.
const OTHER_ID: int = 81
## More damage than a player has health.
const LETHAL: float = 100000.0


func run() -> void:
	_check_data()
	await _check_view()


func _check_data() -> void:
	var zooms: Array[float] = []
	for kind: int in Weapons.NAMES.size():
		zooms.append(Weapons.data(kind).scope_zoom)
	check(is_equal_approx(zooms[Weapons.Kind.SNIPER], 4.0) and is_equal_approx(zooms[Weapons.Kind.PISTOL], 1.0)
			and is_equal_approx(zooms[Weapons.Kind.SHOTGUN], 1.0) and is_equal_approx(zooms[Weapons.Kind.RIFLE], 1.0),
		"only the sniper rifle has a scope, 4x: zooms by kind %s" % [zooms])
	check(InputMap.has_action("aim") and InputMap.action_get_events("aim").size() == 1 and (InputMap.action_get_events("aim")[0] as InputEventMouseButton).button_index == MOUSE_BUTTON_RIGHT,
		"the aim action is the right mouse button (button %d): has action=%s, events %s" % [MOUSE_BUTTON_RIGHT, InputMap.has_action("aim"), InputMap.action_get_events("aim") if InputMap.has_action("aim") else []])
	var half: float = Player.zoomed_fov(90.0, 2.0)
	check(absf(half - rad_to_deg(2.0 * atan(0.5))) < FOV_TOLERANCE and is_equal_approx(Player.zoomed_fov(75.0, 1.0), 75.0) and is_equal_approx(Player.zoomed_fov(75.0, 0.2), 75.0),
		"a 2x zoom of a 90 degree view is %.2f degrees (expected 53.13); 1x, or less, leaves it alone: %.2f" % [half, Player.zoomed_fov(75.0, 0.2)])


func _check_view() -> void:
	var saved_level: Net.Level = Net.level
	var saved_weapon: int = Net.wanted_weapon
	Net.level = Net.Level.ROOM
	Net.wanted_weapon = Weapons.Kind.SNIPER
	var main: Node3D = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	main.spawner.max_alive = 0
	await physics_frames(SETTLE_FRAMES)
	var me: Player = main.player
	me.reads_input = false
	var base: float = me.camera.fov
	var zoom: float = me.weapon.data.scope_zoom
	# A headless run has no held gun; give it one, as a window would.
	if me._gun_view == null:
		me._add_gun_model()
	var changes: Array[bool] = []
	me.scope_changed.connect(func(scoped: bool) -> void: changes.append(scoped))
	check(not me.is_scoped() and is_equal_approx(me.scope_zoom(), 1.0) and is_equal_approx(me.look_scale(), 1.0) and not main.hud.scope_overlay.visible and main.hud.crosshair.visible,
		"not aiming: no scope, the view turns at full speed, the HUD shows its crosshair: scoped=%s, look scale %.2f" % [me.is_scoped(), me.look_scale()])

	me.wants_aim = true
	await physics_frames(1)
	check(me.is_scoped() and changes == [true] and is_equal_approx(me.look_scale(), 1.0 / zoom),
		"aiming with the sniper rifle raises the scope at once and the view turns %.0f times slower: scoped=%s, changes %s, look scale %.3f" % [zoom, me.is_scoped(), changes, me.look_scale()])
	check(me.camera.fov < base and me.camera.fov > Player.zoomed_fov(base, zoom) + FOV_TOLERANCE,
		"after one step the view is on its way in, not there yet: %.1f degrees between %.1f and %.1f" % [me.camera.fov, Player.zoomed_fov(base, zoom), base])
	await physics_frames(ZOOM_FRAMES)
	check(absf(me.camera.fov - Player.zoomed_fov(base, zoom)) < FOV_TOLERANCE,
		"after %d steps the view is %.0fx: %.2f degrees, expected %.2f (from %.1f)" % [ZOOM_FRAMES, zoom, me.camera.fov, Player.zoomed_fov(base, zoom), base])
	check(main.hud.scope_overlay.visible and not main.hud.crosshair.visible, "the HUD shows the scope picture and no crosshair: scope %s, crosshair %s" % [main.hud.scope_overlay.visible, main.hud.crosshair.visible])
	check(me._gun_view != null and not me._gun_view.visible, "the held gun is hidden while scoped: view exists=%s, visible=%s" % [me._gun_view != null, me._gun_view.visible if me._gun_view != null else false])

	# The shot goes where the player looks, scope or no scope.
	var ends: Array[Vector3] = []
	me.weapon.shot_fired.connect(func(_from: Vector3, to: Vector3, _hit: Object) -> void: ends.append(to))
	me.aim_at(me.head.global_position + Vector3(0.0, 0.0, -10.0))
	me.weapon.try_fire()
	me.wants_aim = false
	await physics_frames(int(me.weapon.data.fire_interval * PHYSICS_FPS) + SETTLE_FRAMES)
	me.weapon.try_fire()
	check(ends.size() == 2 and ends[0].distance_to(ends[1]) < SAME_PLACE_METRES, "a shot through the scope ends where one without it does: %d shots, %.3f m apart" % [ends.size(), ends[0].distance_to(ends[1]) if ends.size() == 2 else -1.0])
	await physics_frames(ZOOM_FRAMES)
	check(not me.is_scoped() and changes == [true, false] and absf(me.camera.fov - base) < FOV_TOLERANCE and not main.hud.scope_overlay.visible and main.hud.crosshair.visible,
		"letting go lowers it: scoped=%s, changes %s, view %.2f degrees expected %.2f, crosshair back=%s" % [me.is_scoped(), changes, me.camera.fov, base, main.hud.crosshair.visible])
	check(me._gun_view != null and me._gun_view.visible, "and the held gun is shown again: visible=%s" % (me._gun_view.visible if me._gun_view != null else false))

	# A reload lowers the scope for as long as it lasts.
	me.wants_aim = true
	await physics_frames(ZOOM_FRAMES)
	check(me.is_scoped(), "aiming again raises it again: scoped=%s" % me.is_scoped())
	# A gun loaded one round at a time will not start while its last shot's wait runs.
	await physics_frames(int(me.weapon.data.fire_interval * PHYSICS_FPS) + SETTLE_FRAMES)
	var reload_began: bool = me.weapon.start_reload()
	check(reload_began and me.weapon.is_reloading, "a reload starts (two rounds were fired): began=%s, reloading=%s, %d rounds in" % [reload_began, me.weapon.is_reloading, me.weapon.in_magazine])
	await physics_frames(ZOOM_FRAMES)
	check(not me.is_scoped() and absf(me.camera.fov - base) < FOV_TOLERANCE, "during the reload the scope is down though the button is held: scoped=%s, view %.2f" % [me.is_scoped(), me.camera.fov])
	var waited: int = 0
	while me.weapon.is_reloading and waited < int(RELOAD_LIMIT * PHYSICS_FPS):
		await physics_frames(1)
		waited += 1
	await physics_frames(ZOOM_FRAMES)
	check(me.is_scoped() and absf(me.camera.fov - Player.zoomed_fov(base, zoom)) < FOV_TOLERANCE, "and it comes back up when the reload is done: scoped=%s, view %.2f" % [me.is_scoped(), me.camera.fov])

	# Another machine's player aiming changes nothing on this screen.
	var other: Player = main._create_player(OTHER_ID, Vector3(4.0, 0.0, 4.0), 1, 0.0, Weapons.Kind.SNIPER)
	await physics_frames(SETTLE_FRAMES)
	var other_fov: float = other.camera.fov
	other.wants_aim = true
	await physics_frames(ZOOM_FRAMES)
	check(is_equal_approx(other.camera.fov, other_fov) and other.is_scoped(), "a remote copy that aims is scoped but its camera is left alone: %.2f degrees, was %.2f" % [other.camera.fov, other_fov])

	# Death lowers it.
	me.health.apply_damage(LETHAL)
	await physics_frames(ZOOM_FRAMES)
	check(not me.is_scoped() and absf(me.camera.fov - base) < FOV_TOLERANCE and not main.hud.scope_overlay.visible, "a dead player's scope is down: scoped=%s, view %.2f, picture shown=%s" % [me.is_scoped(), me.camera.fov, main.hud.scope_overlay.visible])
	me.wants_aim = false

	# With the screen's own player unscoped, another machine's player raising
	# its scope must not reach this screen's HUD.
	other.wants_aim = false
	await physics_frames(SETTLE_FRAMES)
	other.wants_aim = true
	await physics_frames(ZOOM_FRAMES)
	check(other.is_scoped() and not main.hud.scope_overlay.visible and main.hud.crosshair.visible,
		"another player's scope going up leaves this HUD alone: its scoped=%s, picture shown=%s, crosshair shown=%s" % [other.is_scoped(), main.hud.scope_overlay.visible, main.hud.crosshair.visible])
	other.wants_aim = false

	main.queue_free()
	await physics_frames(SETTLE_FRAMES)

	# A gun with no scope: aiming does nothing.
	Net.wanted_weapon = Weapons.Kind.PISTOL
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	main.spawner.max_alive = 0
	await physics_frames(SETTLE_FRAMES)
	me = main.player
	me.reads_input = false
	base = me.camera.fov
	me.wants_aim = true
	await physics_frames(ZOOM_FRAMES)
	check(not me.is_scoped() and is_equal_approx(me.camera.fov, base) and is_equal_approx(me.look_scale(), 1.0) and not main.hud.scope_overlay.visible,
		"aiming with the pistol does nothing: scoped=%s, view %.2f of %.2f, look scale %.2f" % [me.is_scoped(), me.camera.fov, base, me.look_scale()])
	main.queue_free()
	await physics_frames(SETTLE_FRAMES)
	Net.level = saved_level
	Net.wanted_weapon = saved_weapon
