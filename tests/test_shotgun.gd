extends TestCase
## Checks the pump shotgun: its data (and that the pistol's is unchanged), the
## Weapon's one-round-at-a-time reload (counts, signals, interruption by a shot,
## the chamber step after an empty start, the reserve running out mid-loop), the
## session's weapon setting (Net, the launch argument, the Player's Weapon), the
## model's moving parts (GunModel: pump, shell insert, hand target, back to
## rest) and the owner's view (GunView: pump after a shot, the shell thrown by
## the pump, recoil and flash scales, the reload roll). The two-process check
## that a client's shots are judged by the shotgun is tests/net/shotgun_driver.gd.
## Visuals have no pixels to check headless: these are the numbers behind them.

const SHOTGUN_DATA: String = "res://data/weapons/shotgun.tres"
const PISTOL_DATA: String = "res://data/weapons/pistol.tres"
const SHOTGUN_SCENE: String = "res://scenes/models/shotgun_model.tscn"
const PISTOL_SCENE: String = "res://scenes/models/pistol_model.tscn"
## How close to rest "back at rest" means, in the model's own units.
const REST_TOLERANCE: float = 1e-3


func run() -> void:
	_test_data()
	await _test_pistol_reload_unchanged()
	await _test_loop()
	await _test_interrupt()
	await _test_empty_start()
	await _test_reserve_runs_out()
	await _test_refused_and_edge_cases()
	await _test_session_setting()
	await _test_gun_model()
	await _test_gun_view()


## A gun with its own copy of the data at `path` (the shared file is never changed).
func _add_weapon(path: String) -> Weapon:
	var weapon := Weapon.new()
	weapon.data = (load(path) as WeaponData).duplicate()
	weapon.data.spread_degrees = 0.0
	root.add_child(weapon)
	return weapon


## Counts every reload-related signal of `weapon`, in order, as text.
class Log:
	var started: int = 0
	var finished: int = 0
	var loading: int = 0
	var loaded: int = 0
	var chambering: int = 0
	var dry: int = 0
	var shots: int = 0
	var order: Array[String] = []
	var durations: Array[float] = []

	func _init(weapon: Weapon) -> void:
		weapon.reload_started.connect(func(duration: float) -> void:
			started += 1
			order.append("started")
			durations.append(duration))
		weapon.reload_finished.connect(func() -> void:
			finished += 1
			order.append("finished"))
		weapon.round_loading.connect(func(_duration: float) -> void:
			loading += 1
			order.append("loading"))
		weapon.round_loaded.connect(func(_in_magazine: int) -> void:
			loaded += 1
			order.append("loaded"))
		weapon.chambering.connect(func(duration: float) -> void:
			chambering += 1
			order.append("chambering")
			durations.append(duration))
		weapon.dry_fired.connect(func() -> void: dry += 1)
		weapon.shot_fired.connect(func(_from: Vector3, _to: Vector3, _hit: Object) -> void: shots += 1)


func _frames(seconds: float) -> int:
	return int(seconds * 60.0)


func _test_data() -> void:
	var pistol: WeaponData = load(PISTOL_DATA) as WeaponData
	check(not pistol.reload_one_at_a_time and not pistol.pump_action and pistol.recoil_scale == 1.0 \
			and pistol.flash_scale == 1.0 and pistol.casing == 0 and pistol.model_path == "",
		"the pistol's data keeps the defaults of every new field")
	check(pistol.damage == 34.0 and pistol.fire_interval == 0.12 and pistol.magazine_size == 12 \
			and pistol.starting_reserve == 96 and pistol.reload_time == 1.3 and pistol.pellets == 1,
		"and its old numbers are as they were")
	var shotgun: WeaponData = load(SHOTGUN_DATA) as WeaponData
	check(shotgun != null and shotgun.pellets == 8 and shotgun.damage == 13.0 and shotgun.spread_degrees == 4.5 \
			and shotgun.fire_interval == 0.9 and not shotgun.automatic and shotgun.magazine_size == 6 \
			and shotgun.starting_reserve == 36 and shotgun.max_range == 30.0,
		"the shotgun: 8 pellets of 13, 4.5 degrees, 0.9 s, semi-automatic, 6 in the tube, 36 spare, 30 m")
	check(shotgun.reload_one_at_a_time and shotgun.reload_time == 0.5 and shotgun.chamber_time == 0.45 \
			and shotgun.pump_action and shotgun.recoil_scale == 2.0 and shotgun.flash_scale == 1.6 and shotgun.casing == 1,
		"and it loads one round per 0.5 s, chambers in 0.45 s, pumps, kicks twice and flashes 1.6 times as much")
	check(load(shotgun.model_path) is PackedScene, "its model path loads a scene")


## The pistol's whole-magazine reload: one started, one finished, no round-level signals.
func _test_pistol_reload_unchanged() -> void:
	var weapon: Weapon = _add_weapon(PISTOL_DATA)
	var log := Log.new(weapon)
	weapon.in_magazine = 5
	check(weapon.start_reload() and weapon.is_reloading, "(setup) the pistol starts a reload")
	await physics_frames(_frames(weapon.data.reload_time) - 10)
	check(weapon.in_magazine == 5 and weapon.is_reloading, "the pistol's magazine is still unchanged shortly before the end")
	await physics_frames(20)
	check(weapon.in_magazine == 12 and weapon.in_reserve == 89 and not weapon.is_reloading,
		"after reload_time the whole magazine is filled in one go, %d in, %d spare" % [weapon.in_magazine, weapon.in_reserve])
	check(log.started == 1 and log.finished == 1 and log.loading == 0 and log.loaded == 0 and log.chambering == 0,
		"the pistol emits reload_started and reload_finished once and no round signals")
	check(is_equal_approx(log.durations[0], 1.3), "reload_started carries the whole reload time, %s" % [log.durations])
	weapon.queue_free()


## The loop: one round per reload_time until full, each announced.
func _test_loop() -> void:
	var weapon: Weapon = _add_weapon(SHOTGUN_DATA)
	var log := Log.new(weapon)
	weapon.in_magazine = 2
	var ammo: Array[Vector2i] = []
	weapon.ammo_changed.connect(func(m: int, r: int) -> void: ammo.append(Vector2i(m, r)))
	check(weapon.start_reload(), "the shotgun starts a reload with room in the tube")
	check(log.started == 1 and log.loading == 1 and log.loaded == 0 and weapon.is_reloading,
		"it announces the start once and the first round's loading at once")
	check(is_equal_approx(log.durations[0], 0.5), "reload_started carries the time of one round, %s" % [log.durations])
	check(not weapon.start_reload(), "a second start_reload during a reload is refused")
	await physics_frames(_frames(0.4))
	check(weapon.in_magazine == 2 and log.loaded == 0, "no round is in before reload_time has passed")
	await physics_frames(_frames(0.2))
	check(weapon.in_magazine == 3 and weapon.in_reserve == weapon.data.starting_reserve - 1 and log.loaded == 1,
		"after about 0.6 s one round is in: %d in the tube, %d spare, %d loaded" % [weapon.in_magazine, weapon.in_reserve, log.loaded])
	check(ammo.size() > 0 and ammo[ammo.size() - 1] == Vector2i(3, weapon.data.starting_reserve - 1), "ammo_changed announced it, %s" % [ammo])
	await physics_frames(_frames(1.7))
	check(weapon.in_magazine == 6 and weapon.in_reserve == weapon.data.starting_reserve - 4 and not weapon.is_reloading,
		"after four rounds the tube is full and the reload is over: %d, %d spare" % [weapon.in_magazine, weapon.in_reserve])
	check(log.started == 1 and log.finished == 1 and log.loaded == 4 and log.loading == 4 and log.chambering == 0,
		"one start, one finish, 4 rounds loaded and 4 loadings, no chamber step (started %d finished %d loaded %d loading %d chambering %d)" \
			% [log.started, log.finished, log.loaded, log.loading, log.chambering])
	check(log.order.back() == "finished" and log.order[log.order.size() - 2] == "loaded",
		"the last round is announced before reload_finished: %s" % [log.order])
	await physics_frames(_frames(1.0))
	check(log.loaded == 4 and log.finished == 1 and weapon.in_magazine == 6, "nothing more happens afterwards")
	weapon.queue_free()


## Firing cancels the loop; nothing loaded yet means the press is ignored.
func _test_interrupt() -> void:
	var weapon: Weapon = _add_weapon(SHOTGUN_DATA)
	var log := Log.new(weapon)
	weapon.in_magazine = 2
	weapon.start_reload()
	await physics_frames(_frames(1.2))
	check(weapon.in_magazine == 4 and log.loaded == 2, "(setup) two rounds went in, %d in the tube" % weapon.in_magazine)
	check(weapon.can_fire(), "a shotgun with rounds in the tube is ready to fire mid-reload")
	check(weapon.try_fire(), "firing mid-reload fires at once")
	check(not weapon.is_reloading and log.finished == 1 and log.started == 1,
		"and cancels the reload with one reload_finished (started %d, finished %d)" % [log.started, log.finished])
	check(log.shots == 8 and weapon.in_magazine == 3, "the shot is 8 pellets and takes one round, %d pellets, %d left" % [log.shots, weapon.in_magazine])
	check(log.order.find("finished") < log.order.size() - 1 or log.order.back() == "finished", "(the finish came with the cancel)")
	var loaded_before: int = log.loaded
	await physics_frames(_frames(1.5))
	check(log.loaded == loaded_before and log.finished == 1 and weapon.in_magazine == 3 and log.loading == loaded_before + 1,
		"the cancelled loop loads nothing more and does not finish again, %d loaded" % log.loaded)

	# At once even when the first round of this reload has not landed: rounds were already in.
	weapon.refill()
	weapon.in_magazine = 3
	await physics_frames(_frames(1.0))
	log.started = 0
	log.finished = 0
	weapon.start_reload()
	await physics_frames(_frames(0.1))
	check(weapon.try_fire() and log.finished == 1 and weapon.in_magazine == 2,
		"with rounds already in the tube the press fires before the first new round lands")

	# The cooldown: the shot after a cancel is still paced by the fire interval.
	await physics_frames(_frames(0.2))
	check(not weapon.try_fire(), "the next shot waits for the fire interval")
	await physics_frames(_frames(0.8))
	check(weapon.try_fire(), "and goes off after it")

	# Empty gun, nothing loaded: the press is ignored (no click, no cancel).
	weapon.refill()
	weapon.in_magazine = 0
	log.started = 0
	log.finished = 0
	log.dry = 0
	await physics_frames(_frames(1.0))
	check(weapon.start_reload(), "(setup) an empty shotgun starts a reload")
	check(not weapon.try_fire() and weapon.is_reloading and log.finished == 0 and log.dry == 0,
		"with nothing loaded yet a press is ignored: no shot, no cancel, no dry click")
	check(not weapon.can_fire() and not weapon.can_interrupt_reload(), "and the gun says it cannot fire")
	weapon.queue_free()


## An empty start: the first round is followed by a chamber step, in which nothing fires.
func _test_empty_start() -> void:
	var weapon: Weapon = _add_weapon(SHOTGUN_DATA)
	var log := Log.new(weapon)
	weapon.in_magazine = 0
	check(weapon.start_reload(), "an empty shotgun starts a reload")
	await physics_frames(_frames(0.45))
	check(log.loaded == 0 and log.chambering == 0, "no round before 0.5 s")
	await physics_frames(_frames(0.15))
	check(weapon.in_magazine == 1 and log.loaded == 1 and log.chambering == 1,
		"at 0.5 s the first round is in and the chamber step begins: %d in, chambering %d" % [weapon.in_magazine, log.chambering])
	check(is_equal_approx(log.durations.back(), 0.45), "chambering carries the chamber time, %s" % [log.durations])
	check(weapon.is_reloading and log.finished == 0 and log.loading == 1,
		"the reload goes on through the chamber step (no finish, no next round yet)")
	check(not weapon.try_fire() and weapon.is_reloading and log.finished == 0 and log.shots == 0 and log.dry == 0,
		"firing during the chamber step is ignored, though a round is in")
	check(not weapon.can_fire() and not weapon.can_interrupt_reload(), "can_fire is false in the chamber step")
	await physics_frames(_frames(0.2))
	check(log.loading == 1 and weapon.in_magazine == 1, "still chambering 0.8 s in")
	await physics_frames(_frames(0.2))
	check(log.loading == 2 and weapon.in_magazine == 1 and weapon.can_interrupt_reload(),
		"after the chamber step the loop resumes with the next round, and firing is allowed")
	await physics_frames(_frames(0.5))
	check(weapon.in_magazine == 2 and log.loaded == 2 and log.chambering == 1,
		"the second round lands one reload_time after the chamber step, %d in, chambering %d" % [weapon.in_magazine, log.chambering])
	check(weapon.try_fire() and log.finished == 1 and log.shots == 8 and weapon.in_magazine == 1,
		"a shot now cancels the reload and fires")
	weapon.queue_free()

	# Only one round to put in: the reload finishes after the chamber step, not before.
	var last: Weapon = _add_weapon(SHOTGUN_DATA)
	var last_log := Log.new(last)
	last.in_magazine = 0
	last.in_reserve = 1
	last.start_reload()
	await physics_frames(_frames(0.6))
	check(last.in_magazine == 1 and last.in_reserve == 0 and last_log.loaded == 1 and last_log.chambering == 1 and last_log.finished == 0 and last.is_reloading,
		"with one spare round the chamber step still follows it and the reload is not finished yet")
	await physics_frames(_frames(0.5))
	check(not last.is_reloading and last_log.finished == 1 and last_log.started == 1 and last_log.loading == 1,
		"it finishes once, after the chamber step, with no further round (started %d, finished %d)" % [last_log.started, last_log.finished])
	check(last.try_fire() and last.in_magazine == 0, "and the chambered round fires")
	last.queue_free()

	# Not empty: no chamber step at all.
	var plain: Weapon = _add_weapon(SHOTGUN_DATA)
	var plain_log := Log.new(plain)
	plain.in_magazine = 5
	plain.start_reload()
	await physics_frames(_frames(0.6))
	check(plain_log.loaded == 1 and plain_log.chambering == 0 and not plain.is_reloading and plain_log.finished == 1,
		"a reload that starts with a round in the tube has no chamber step")
	plain.queue_free()


## The reserve runs out in the middle of the loop.
func _test_reserve_runs_out() -> void:
	var weapon: Weapon = _add_weapon(SHOTGUN_DATA)
	var log := Log.new(weapon)
	weapon.in_magazine = 3
	weapon.in_reserve = 2
	weapon.start_reload()
	await physics_frames(_frames(1.2))
	check(weapon.in_magazine == 5 and weapon.in_reserve == 0 and log.loaded == 2 and log.finished == 1 and not weapon.is_reloading,
		"two spare rounds go in and the reload ends: %d in, %d spare, loaded %d" % [weapon.in_magazine, weapon.in_reserve, log.loaded])
	check(log.loading == 2 and log.started == 1, "no third round is started (loading %d)" % log.loading)
	check(not weapon.start_reload(), "with nothing spare a new reload is refused")

	# A reserve that never runs out (-1) loads until the tube is full and stays -1.
	var endless: Weapon = _add_weapon(SHOTGUN_DATA)
	endless.data.starting_reserve = -1
	endless.in_reserve = -1
	endless.in_magazine = 4
	endless.start_reload()
	await physics_frames(_frames(1.2))
	check(endless.in_magazine == 6 and endless.in_reserve == -1 and not endless.is_reloading, "an endless reserve fills the tube and stays endless")
	weapon.queue_free()
	endless.queue_free()


func _test_refused_and_edge_cases() -> void:
	var weapon: Weapon = _add_weapon(SHOTGUN_DATA)
	var log := Log.new(weapon)
	check(not weapon.start_reload() and log.started == 0, "a full tube refuses a reload")

	# The pump is part of the shot: no reload starts until the fire interval is over.
	check(weapon.try_fire() and not weapon.start_reload() and log.started == 0, "a reload cannot start while the pump is still working")
	await physics_frames(_frames(0.95))
	check(weapon.start_reload() and log.started == 1, "it can once the fire interval has passed")
	weapon.queue_free()

	# A refill in the middle of a loop: one finish, and a later empty reload chambers again.
	var refilled: Weapon = _add_weapon(SHOTGUN_DATA)
	var refilled_log := Log.new(refilled)
	refilled.in_magazine = 0
	refilled.start_reload()
	await physics_frames(_frames(0.6))
	check(refilled_log.chambering == 1, "(setup) in the chamber step")
	refilled.refill()
	check(not refilled.is_reloading and refilled_log.finished == 1 and refilled.in_magazine == 6, "a refill ends the reload with one reload_finished")
	await physics_frames(_frames(1.0))
	check(refilled_log.loaded == 1 and refilled_log.finished == 1, "and the loop does not carry on")
	refilled.in_magazine = 0
	refilled.start_reload()
	await physics_frames(_frames(0.6))
	check(refilled_log.chambering == 2 and not refilled.try_fire(), "an empty start after that chambers again, and nothing fires in it")
	refilled.queue_free()

	# A shot from the loop's own signal (a listener) does not corrupt the weapon.
	var hasty: Weapon = _add_weapon(SHOTGUN_DATA)
	hasty.in_magazine = 3
	hasty.round_loaded.connect(func(_n: int) -> void: hasty.try_fire())
	var hasty_log := Log.new(hasty)
	hasty.start_reload()
	await physics_frames(_frames(0.6))
	check(hasty_log.finished == 1 and hasty_log.shots == 8 and not hasty.is_reloading and hasty.in_magazine == 3,
		"a listener that fires on round_loaded cancels the loop cleanly: finished %d, in tube %d" % [hasty_log.finished, hasty.in_magazine])
	hasty.queue_free()


## Which gun a session gives: Net, the launch argument, the Player.
func _test_session_setting() -> void:
	var boot: GDScript = load("res://scripts/boot.gd") as GDScript
	var none: Dictionary = boot.parse_launch_arguments(PackedStringArray(["--solo"]))
	var shotgun: Dictionary = boot.parse_launch_arguments(PackedStringArray(["--solo", "--weapon=shotgun"]))
	var pistol: Dictionary = boot.parse_launch_arguments(PackedStringArray(["--weapon=shotgun", "--weapon=pistol"]))
	var unknown: Dictionary = boot.parse_launch_arguments(PackedStringArray(["--weapon=bazooka"]))
	check(none["weapon"] == "" and Weapons.named(shotgun["weapon"]) == Weapons.Kind.SHOTGUN and Weapons.named(pistol["weapon"]) == Weapons.Kind.PISTOL and Weapons.named(unknown["weapon"]) == -1,
		"--weapon=shotgun is read, a later one wins, none is empty and an unknown one is no kind: '%s' '%s' '%s' '%s'" % [none["weapon"], shotgun["weapon"], pistol["weapon"], unknown["weapon"]])

	# Each Player carries the gun of its own kind (Player.weapon_kind, which the
	# level sets from what that player's machine asked for), remote copies too.
	check(Weapons.data(Weapons.Kind.PISTOL).display_name == "Pistol" and Weapons.data(Weapons.Kind.SHOTGUN).pellets == 8,
		"the kinds name the pistol's and the shotgun's data: '%s', %d pellets" % [Weapons.data(Weapons.Kind.PISTOL).display_name, Weapons.data(Weapons.Kind.SHOTGUN).pellets])
	var player: Player = _player_of_kind(Weapons.Kind.SHOTGUN, Vector3(0.0, 0.2, 0.0), "P1")
	check(player.weapon.data.display_name == "Shotgun" and player.weapon.in_magazine == 6 and player.weapon.in_reserve == 36,
		"the Player's Weapon gets the shotgun's data and starts with a full tube: %s %d/%d" % [player.weapon.data.display_name, player.weapon.in_magazine, player.weapon.in_reserve])
	var plain: Player = _player_of_kind(Weapons.Kind.PISTOL, Vector3(2.0, 0.2, 0.0), "P2")
	check(plain.weapon.data.display_name == "Pistol" and plain.weapon.in_magazine == 12 and player.weapon.data.display_name == "Shotgun",
		"a pistol player beside it has the pistol, and the first keeps its shotgun: '%s' %d, '%s'" % [plain.weapon.data.display_name, plain.weapon.in_magazine, player.weapon.data.display_name])
	player.queue_free()
	plain.queue_free()
	await physics_frames(2)


## The distance of a node's transform from its rest.
func _off(node: Node3D, rest: Transform3D) -> float:
	var t: Transform3D = node.transform
	return t.origin.distance_to(rest.origin) + (t.basis.x - rest.basis.x).length() \
			+ (t.basis.y - rest.basis.y).length() + (t.basis.z - rest.basis.z).length()


func _test_gun_model() -> void:
	var gun: GunModel = (load(SHOTGUN_SCENE) as PackedScene).instantiate() as GunModel
	check(gun != null, "the shotgun wrapper's root is a GunModel")
	root.add_child(gun)
	await physics_frames(2)
	var pump: Node3D = gun.find_child("Pump", true, false) as Node3D
	var shell: Node3D = gun.find_child("Shell", true, false) as Node3D
	var port: Node3D = gun.find_child("LoadingPort", true, false) as Node3D
	check(pump != null and shell != null and port != null and gun.has_parts(), "the shotgun has a Pump, a Shell and a LoadingPort")
	check(not shell.visible and not gun.is_shell_in_hand() and gun.get_pump_offset() == 0.0, "at rest the shell is hidden and the pump is home")
	var pump_rest: Transform3D = pump.transform
	var shell_rest: Transform3D = shell.transform

	# The wrapper's contract: grip at the origin, barrel along -Z, 1.0 m long, port on the right.
	var muzzle: Transform3D = gun.get_muzzle_transform()
	check(muzzle.origin.z < -0.6 and muzzle.origin.z > -0.8 and absf(muzzle.origin.x) < 0.01,
		"the muzzle is 0.7 m ahead of the grip, on the axis: %s" % muzzle.origin)
	var eject: Transform3D = gun.get_ejection_transform()
	check(eject.origin.x > 0.01 and eject.origin.z < 0.0 and eject.origin.z > muzzle.origin.z,
		"the ejection port is on the gun's right (+X), ahead of the grip: %s" % eject.origin)
	var length: float = (gun.find_child("Frame", true, false) as MeshInstance3D).get_aabb().size.z
	check(absf(length - 1.0) < 0.02, "the gun is 1.0 m long, %.3f" % length)
	var port_at: Vector3 = gun.to_local(port.global_position)
	check(port_at.y < muzzle.origin.y and port_at.z < 0.0 and port_at.z > muzzle.origin.z, "the loading port is under the receiver, ahead of the grip: %s" % port_at)
	var hand: Node3D = gun.get_hand_target()
	check(hand != null and hand.name == "HandTarget", "there is a HandTarget")

	# Pump: back by 8 cm toward the stock (+Z in the wrapper), the shell thrown at full back, home again.
	var ejected: Array[int] = [0]
	var at_eject: Array[float] = []
	gun.shell_ejected.connect(func() -> void:
		ejected[0] += 1
		at_eject.append(gun.get_pump_offset()))
	check(gun.play_pump(0.5), "play_pump returns true with a pump")
	var farthest: float = 0.0
	var direction_ok: bool = true
	for i in _frames(0.6):
		await physics_frames(1)
		farthest = maxf(farthest, pump.position.distance_to(pump_rest.origin))
		var step: Vector3 = gun.to_local(pump.global_position) - gun.to_local((pump.get_parent() as Node3D).to_global(pump_rest.origin))
		if step.length() > 0.02:
			direction_ok = direction_ok and step.z > 0.0
	check(absf(farthest - 0.08) < 0.005, "the pump travels 8 cm, farthest %.4f" % farthest)
	check(direction_ok, "and toward the stock (+Z of the wrapper)")
	check(ejected[0] == 1 and at_eject[0] > 0.97, "one shell is thrown, with the pump full back: %d, at %.2f" % [ejected[0], at_eject[0] if at_eject.size() > 0 else -1.0])
	check(_off(pump, pump_rest) < REST_TOLERANCE and gun.get_pump_offset() == 0.0, "the pump is home after its stroke")

	# The pump of a chamber step throws nothing; a delay holds the start back.
	check(gun.play_pump(0.4, 0.0, false), "a pump without ejection")
	await physics_frames(_frames(0.5))
	check(ejected[0] == 1 and _off(pump, pump_rest) < REST_TOLERANCE, "it throws no shell and ends at rest")
	gun.play_pump(0.4, 0.3, true)
	await physics_frames(_frames(0.2))
	check(_off(pump, pump_rest) < REST_TOLERANCE, "with a 0.3 s delay the pump has not moved at 0.2 s")
	await physics_frames(_frames(0.2))
	check(gun.get_pump_offset() > 0.3 and ejected[0] == 1, "and is moving at 0.4 s, before the shell is thrown, offset %.2f" % gun.get_pump_offset())
	# Interrupted: reset() puts it home at once and nothing is thrown later.
	gun.reset()
	check(_off(pump, pump_rest) < REST_TOLERANCE, "reset() puts the pump home at once")
	await physics_frames(_frames(0.6))
	check(ejected[0] == 1, "and a cancelled pump throws no shell")

	# Loading a shell.
	check(gun.play_shell_insert(0.5), "play_shell_insert returns true")
	await physics_frames(2)
	check(shell.visible and gun.is_shell_in_hand(), "the shell is shown and in the hand")
	var from_port: float = gun.to_local(shell_middle(shell)).distance_to(port_at)
	check(from_port > 0.35, "it starts far from the loading port, %.2f m" % from_port)
	check(hand.global_position.distance_to(shell_middle(shell)) < 0.01, "HandTarget sits on the shell's middle")
	var start_local: Vector3 = gun.to_local(shell_middle(shell))
	check(start_local.y < port_at.y - 0.25 and start_local.x > 0.1, "from below and to the right of the gun (lower left in the rolled pose): %s" % start_local)
	var nearest: float = INF
	var tracked: bool = true
	var below: bool = true
	for i in _frames(0.55):
		await physics_frames(1)
		if not shell.visible:
			break
		var middle: Vector3 = shell_middle(shell)
		nearest = minf(nearest, gun.to_local(middle).distance_to(port_at))
		tracked = tracked and hand.global_position.distance_to(middle) < 0.01
		below = below and gun.to_local(middle).y <= port_at.y + 0.01
	check(nearest < 0.04, "it is pushed up to the loading port, nearest %.3f m" % nearest)
	check(tracked and below, "HandTarget followed it all the way, and it came from below")
	await physics_frames(_frames(0.2))
	check(not shell.visible and not gun.is_shell_in_hand() and _off(shell, shell_rest) < REST_TOLERANCE,
		"after its time the shell has vanished into the gun and is at rest")
	check(_off(pump, pump_rest) < REST_TOLERANCE, "the pump was not touched")

	# Interrupted mid-way: everything at rest at once.
	gun.play_shell_insert(0.5)
	await physics_frames(_frames(0.2))
	check(shell.visible, "(setup) the shell is in flight")
	gun.reset()
	check(not shell.visible and not gun.is_shell_in_hand() and _off(shell, shell_rest) < REST_TOLERANCE, "reset() hides the shell and puts it at rest at once")
	await physics_frames(_frames(0.6))
	check(not shell.visible, "and the cancelled animation does not bring it back")
	# Starting a pump cancels a shell insert (the chamber step after the round lands).
	gun.play_shell_insert(0.5)
	await physics_frames(_frames(0.2))
	gun.play_pump(0.4, 0.0, false)
	check(not shell.visible and not gun.is_shell_in_hand(), "a pump cancels the shell insert and leaves the shell at rest")
	await physics_frames(_frames(0.5))
	check(_off(pump, pump_rest) < REST_TOLERANCE and not shell.visible, "and ends with everything at rest")
	gun.queue_free()

	# The pistol: no pump, no shell, its own animations unchanged.
	var pistol: GunModel = (load(PISTOL_SCENE) as PackedScene).instantiate() as GunModel
	root.add_child(pistol)
	await physics_frames(2)
	check(not pistol.play_pump(0.5) and not pistol.play_shell_insert(0.5) and pistol.get_pump_offset() == 0.0 and not pistol.is_shell_in_hand(),
		"the pistol has no pump and no shell: the new calls return false")
	check(pistol.get_hand_target() != null and pistol.play_reload(0.5), "and still has its HandTarget and its reload")
	await physics_frames(_frames(0.6))
	pistol.queue_free()


## The world position of the middle of the Shell's mesh.
func shell_middle(shell: Node3D) -> Vector3:
	var mesh := shell as MeshInstance3D
	return shell.global_transform * mesh.get_aabb().get_center()


## The owner's view of the shotgun, built by hand as the game does with a window.
func _test_gun_view() -> void:
	add_floor()
	var player: Player = add_player(Vector3(0.0, 0.2, 0.0))
	await physics_frames(30)
	var weapon: Weapon = player.weapon
	weapon.data = (load(SHOTGUN_DATA) as WeaponData).duplicate()
	weapon.data.spread_degrees = 0.0
	weapon.refill()
	var gun: GunModel = (load(SHOTGUN_SCENE) as PackedScene).instantiate() as GunModel
	var view := GunView.new()
	player.camera.add_child(view)
	view.setup(player, weapon, gun, Player.SHOTGUN_HELD_AT)
	var pump: Node3D = gun.find_child("Pump", true, false) as Node3D
	var shell: Node3D = gun.find_child("Shell", true, false) as Node3D
	var pump_rest: Transform3D = pump.transform
	var log := Log.new(weapon)
	await physics_frames(50)
	check(view.pose_offset().length() < 1e-3, "after the equip raise the shotgun is at its held position")
	var flash: MuzzleFlash = view.get_node("MuzzleFlash") as MuzzleFlash
	var shell_kinds: Array[int] = []

	# A shot: the kick is twice the pistol's, the flash is bigger, the pump works after it, the pump throws the shell.
	check(weapon.try_fire(), "(setup) the shotgun fires")
	var kick: float = 0.0
	var cam_up: float = 0.0
	for i in 6:
		await physics_frames(1)
		kick = maxf(kick, view.pose_offset().z)
		cam_up = maxf(cam_up, player.camera.rotation.x)
	check(kick > GunView.RECOIL_BACK * 1.5, "the shotgun kicks the gun back about twice as far as the pistol, %.3f m" % kick)
	check(cam_up > deg_to_rad(GunView.CAMERA_KICK_PITCH_DEGREES * 1.8), "and kicks the camera about twice as far, %.2f deg" % rad_to_deg(cam_up))
	check(is_equal_approx(flash.strength, 1.6), "the flash is 1.6 times the pistol's, strength %.2f" % flash.strength)
	check(view.find_children("*", "EjectedShell", false, false).is_empty(), "the shot itself throws no shell")
	check(is_equal_approx(gun.get_pump_offset(), 0.0), "and the pump has not moved yet (the kick goes first)")
	await physics_frames(_frames(0.2))
	check(gun.get_pump_offset() > 0.0, "the pump starts after the kick, offset %.2f" % gun.get_pump_offset())
	var thrown: Array[Node] = []
	var max_pump: float = 0.0
	for i in _frames(0.6):
		await physics_frames(1)
		max_pump = maxf(max_pump, gun.get_pump_offset())
		thrown = view.find_children("*", "EjectedShell", false, false)
		if not thrown.is_empty() and shell_kinds.is_empty():
			shell_kinds.append((thrown[0] as EjectedShell).kind)
			check(gun.get_pump_offset() > 0.9, "the shell leaves with the pump at full back, %.2f" % gun.get_pump_offset())
	check(max_pump > 0.99, "the pump goes fully back, %.2f" % max_pump)
	check(shell_kinds.size() == 1 and shell_kinds[0] == EjectedShell.Kind.SHOTSHELL_12GA, "the thrown shell is a 12-gauge one, kind %s" % [shell_kinds])
	check(_off(pump, pump_rest) < REST_TOLERANCE, "the pump is home before the next shot is allowed (the fire interval is over at 0.9 s)")
	check(view.find_children("*", "EjectedShell", false, false).size() <= 1, "one shot throws one shell")
	await physics_frames(_frames(0.5))
	check(view.pose_offset().length() < 2e-3, "the gun is back at its held position, %s" % view.pose_offset())

	# A reload: the gun is rolled so the port faces the player and stays so for the whole loop.
	weapon.in_magazine = 0
	weapon.try_fire()
	check(weapon.is_reloading, "(setup) the empty shotgun reloads on a pull")
	var shells_start: int = view.find_children("*", "EjectedShell", false, false).size()
	await physics_frames(_frames(0.3))
	check(view.rotation.z < deg_to_rad(-60.0) and view.pose_offset().x < -0.08,
		"the gun is rolled onto its side and brought in, roll %.0f deg, x %.3f" % [rad_to_deg(view.rotation.z), view.pose_offset().x])
	check(gun.is_shell_in_hand() and shell.visible, "a shell is on its way in")
	var chamber_pump: float = 0.0
	for i in _frames(0.7):
		await physics_frames(1)
		chamber_pump = maxf(chamber_pump, gun.get_pump_offset())
	check(weapon.in_magazine == 1 and weapon.is_reloading and chamber_pump > 0.9,
		"the first round is in and the chamber step works the pump, %d in, pump %.2f" % [weapon.in_magazine, chamber_pump])
	check(view.find_children("*", "EjectedShell", false, false).size() == shells_start, "the chamber pump throws no shell")
	await physics_frames(_frames(0.6))
	check(view.rotation.z < deg_to_rad(-60.0), "the roll holds for the whole loop, roll %.0f deg" % rad_to_deg(view.rotation.z))
	check(weapon.in_magazine >= 2 and weapon.try_fire(), "(setup) with two rounds in, a pull fires")
	check(not weapon.is_reloading and not gun.is_shell_in_hand() and not shell.visible and _off(pump, pump_rest) < REST_TOLERANCE,
		"the interrupted reload snaps every part to rest")
	await physics_frames(_frames(0.2))
	check(view.rotation.z > deg_to_rad(-30.0), "and the gun rolls back, roll %.0f deg" % rad_to_deg(view.rotation.z))
	await physics_frames(_frames(1.5))
	check(view.pose_offset().length() < 2e-3 and view.rotation.length() < 0.01, "the gun is back at its held position after the interrupted reload")

	# A reload that runs to its end returns too.
	weapon.refill()
	weapon.in_magazine = 5
	weapon.start_reload()
	await physics_frames(_frames(0.2))
	check(view.rotation.z < deg_to_rad(-30.0), "a one-round reload also rolls the gun")
	await physics_frames(_frames(0.8))
	check(not weapon.is_reloading and not shell.visible and _off(pump, pump_rest) < REST_TOLERANCE and view.pose_offset().length() < 2e-3,
		"when it ends the shell is gone and the gun is back in its held position")
	check(log.finished == 2 and log.started == 2, "(setup) the weapon's own pair: two reloads started and finished, %d and %d" % [log.started, log.finished])
	view.queue_free()


## A Player carrying gun `kind`, added to the tree at `at` under the name `node_name`.
func _player_of_kind(kind: int, at: Vector3, node_name: String) -> Player:
	var player: Player = (load("res://scenes/player.tscn") as PackedScene).instantiate()
	player.reads_input = false
	player.weapon_kind = kind
	player.name = node_name
	player.position = at
	root.add_child(player)
	return player
