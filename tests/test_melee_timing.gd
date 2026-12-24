extends TestCase
## Checks WHEN a melee swing's damage is requested (WeaponData.hit_delay).
##
## What it covers: with a delay the damage lands exactly that many physics steps
## after the swing starts and not before, while swung is emitted at the start
## with the zombies in reach THEN; the zombies hurt are those in reach when the
## delay ends (one that walks in is hit, one that was pushed out is not);
## holster(), refill(), the owner's death and leaving the tree cancel it; a delay
## of 0 is immediate; the delay changes neither the swing interval nor ready_in.
## The weapon is stepped by hand (its own physics processing is switched off and
## _physics_process called with one step's time), so "exactly N steps" does not
## depend on the order the engine visits nodes in. One check runs on real frames.
## Every figure is read from the machete's data file.
## Side effects: adds a weapon, zombies and a holder under `root`.

const MACHETE_DATA: String = "res://data/weapons/machete.tres"
const ZOMBIE_SCENE: PackedScene = preload("res://scenes/zombie.tscn")
const PHYSICS_FPS: int = 60
## Where the blade is held (metres up); it points along -Z.
const HAND_HEIGHT: float = 1.0
## Metres in front of the blade: a zombie inside its reach, and one outside.
const IN_REACH: float = 1.5
const OUT_OF_REACH: float = 6.0
## Steps for a zombie to settle in the tree before a weapon looks for it.
const SETTLE_FRAMES: int = 3
## Steps of margin around a timing measured on real frames.
const FRAME_MARGIN: int = 2
## Steps run after a cancel, so a late hit would have shown.
const AFTER_STEPS: int = 30


func run() -> void:
	await _check_lands_on_time()
	await _check_reach_is_judged_at_the_end()
	await _check_cancelled()
	await _check_no_delay_is_immediate()
	await _check_interval_unchanged()
	await _check_real_frames()


## A machete (with `delay` seconds of hit_delay when given) whose own physics
## processing is off: step() moves it on.
func _blade(delay: float = -1.0) -> Weapon:
	var data: WeaponData = (load(MACHETE_DATA) as WeaponData).duplicate() as WeaponData
	if delay >= 0.0:
		data.hit_delay = delay
	var weapon := Weapon.new()
	weapon.data = data
	weapon.position = Vector3(0.0, HAND_HEIGHT, 0.0)
	root.add_child(weapon)
	weapon.set_physics_process(false)
	return weapon


func _step(weapon: Weapon, count: int = 1) -> void:
	for i in count:
		weapon._physics_process(1.0 / PHYSICS_FPS)


## A zombie that stays where it is, `ahead` metres in front of the blade.
func _zombie(ahead: float) -> Zombie:
	var zombie: Zombie = ZOMBIE_SCENE.instantiate() as Zombie
	zombie.position = Vector3(0.0, 0.0, -ahead)
	root.add_child(zombie)
	zombie.set_physics_process(false)
	return zombie


func _health_of(zombie: Zombie) -> float:
	return Health.find_on(zombie).health


## Hit points the blade takes from one zombie, read from its data file.
func _damage(weapon: Weapon) -> float:
	return weapon.data.damage


func _steps_of(delay: float) -> int:
	return roundi(delay * PHYSICS_FPS)


func _check_lands_on_time() -> void:
	var weapon: Weapon = _blade()
	var zombie: Zombie = _zombie(IN_REACH)
	await physics_frames(SETTLE_FRAMES)
	var full: float = _health_of(zombie)
	var steps: int = _steps_of(weapon.data.hit_delay)
	check(steps > 0, "(setup) the machete's data file has a delay: %.3f s is %d steps" % [weapon.data.hit_delay, steps])
	var swings: Array[int] = []
	weapon.swung.connect(func(hits: int) -> void: swings.append(hits))
	check(weapon.try_fire(), "(setup) the swing starts")
	check(swings == [1] and is_equal_approx(_health_of(zombie), full),
		"at the start swung is emitted at once with the one zombie in reach, and nothing is hurt yet: swings %s, health %.1f of %.1f" % [swings, _health_of(zombie), full])
	_step(weapon, steps - 1)
	check(is_equal_approx(_health_of(zombie), full),
		"%d steps after the swing (one short of the delay's %d) the zombie is still unhurt: %.1f of %.1f" % [steps - 1, steps, _health_of(zombie), full])
	_step(weapon)
	check(is_equal_approx(_health_of(zombie), full - _damage(weapon)),
		"on step %d (hit_delay %.2f s) the blade's %.0f lands: health %.1f, expected %.1f" % [steps, weapon.data.hit_delay, _damage(weapon), _health_of(zombie), full - _damage(weapon)])
	_step(weapon, AFTER_STEPS)
	check(is_equal_approx(_health_of(zombie), full - _damage(weapon)) and swings == [1],
		"and it lands once: health %.1f after %d more steps, swung emitted %s" % [_health_of(zombie), AFTER_STEPS, swings])
	zombie.queue_free()
	weapon.queue_free()


func _check_reach_is_judged_at_the_end() -> void:
	var weapon: Weapon = _blade()
	var steps: int = _steps_of(weapon.data.hit_delay)
	var walker: Zombie = _zombie(OUT_OF_REACH)
	var pushed: Zombie = _zombie(IN_REACH)
	pushed.position.x = weapon.data.max_range * 0.25
	await physics_frames(SETTLE_FRAMES)
	var full: float = _health_of(walker)
	var swings: Array[int] = []
	weapon.swung.connect(func(hits: int) -> void: swings.append(hits))
	weapon.try_fire()
	check(swings == [1], "swung carries the zombies in reach at the START: one (the one that will be pushed out), %s" % [swings])
	_step(weapon, 1)
	walker.position = Vector3(0.0, 0.0, -IN_REACH)
	pushed.position = Vector3(0.0, 0.0, -OUT_OF_REACH)
	_step(weapon, steps - 1)
	check(is_equal_approx(_health_of(walker), full - _damage(weapon)),
		"a zombie that walked into reach during the delay is hit: health %.1f, expected %.1f" % [_health_of(walker), full - _damage(weapon)])
	check(is_equal_approx(_health_of(pushed), full),
		"one that was pushed out of reach during the delay is not: health %.1f of %.1f" % [_health_of(pushed), full])
	walker.queue_free()
	pushed.queue_free()
	weapon.queue_free()


func _check_cancelled() -> void:
	var steps: int = _steps_of((load(MACHETE_DATA) as WeaponData).hit_delay)
	var zombie: Zombie = _zombie(IN_REACH)
	await physics_frames(SETTLE_FRAMES)
	var full: float = _health_of(zombie)

	var weapon: Weapon = _blade()
	weapon.try_fire()
	_step(weapon, steps - 1)
	weapon.holster()
	_step(weapon, AFTER_STEPS)
	check(is_equal_approx(_health_of(zombie), full), "holstering the blade one step before its hit cancels it: health %.1f of %.1f" % [_health_of(zombie), full])
	weapon.queue_free()

	weapon = _blade()
	weapon.try_fire()
	_step(weapon, steps - 1)
	weapon.refill()
	_step(weapon, AFTER_STEPS)
	check(is_equal_approx(_health_of(zombie), full), "a refill (a new round) cancels a swing in progress too: health %.1f of %.1f" % [_health_of(zombie), full])
	weapon.queue_free()

	# The owner dies during the delay: a holder with a Health, owning the weapon.
	var holder := Node3D.new()
	var holder_health := Health.new()
	holder_health.name = "Health"
	holder.add_child(holder_health)
	root.add_child(holder)
	weapon = _blade()
	root.remove_child(weapon)
	holder.add_child(weapon)
	weapon.owner = holder
	weapon.position = Vector3(0.0, HAND_HEIGHT, 0.0)
	weapon.set_physics_process(false)
	weapon.try_fire()
	_step(weapon, steps - 1)
	holder_health.apply_damage(holder_health.max_health)
	check(holder_health.is_dead, "(setup) the owner died during the delay")
	_step(weapon, 1)
	check(is_equal_approx(_health_of(zombie), full), "a swing whose owner died before the delay ended does no damage: health %.1f of %.1f" % [_health_of(zombie), full])
	holder.queue_free()

	# Out of the tree and back before the delay ends.
	weapon = _blade()
	weapon.try_fire()
	_step(weapon, steps - 1)
	root.remove_child(weapon)
	root.add_child(weapon)
	weapon.set_physics_process(false)
	_step(weapon, AFTER_STEPS)
	check(is_equal_approx(_health_of(zombie), full), "a swing whose weapon left the tree before the delay ended does no damage: health %.1f of %.1f" % [_health_of(zombie), full])
	weapon.queue_free()
	zombie.queue_free()


func _check_no_delay_is_immediate() -> void:
	var weapon: Weapon = _blade(0.0)
	var zombie: Zombie = _zombie(IN_REACH)
	await physics_frames(SETTLE_FRAMES)
	var full: float = _health_of(zombie)
	var swings: Array[int] = []
	weapon.swung.connect(func(hits: int) -> void: swings.append(hits))
	weapon.try_fire()
	check(swings == [1] and is_equal_approx(_health_of(zombie), full - _damage(weapon)),
		"hit_delay 0: the damage is requested inside try_fire, before any step: swings %s, health %.1f, expected %.1f" % [swings, _health_of(zombie), full - _damage(weapon)])
	check(weapon.hit_delay_steps() == 0, "and it waits no steps: %d" % weapon.hit_delay_steps())
	zombie.queue_free()
	weapon.queue_free()


## The step at which the next swing is allowed, with and without a delay.
func _check_interval_unchanged() -> void:
	var allowed: Array[int] = []
	for delay: float in [0.0, (load(MACHETE_DATA) as WeaponData).hit_delay]:
		var weapon: Weapon = _blade(delay)
		weapon.try_fire()
		var at: int = 0
		while not weapon.can_fire() and at < PHYSICS_FPS * 4:
			_step(weapon)
			at += 1
		allowed.append(at)
		weapon.ready_in(1.0)
		_step(weapon, PHYSICS_FPS - 1)
		allowed.append(1 if weapon.can_fire() else 0)
		_step(weapon, 1)
		allowed.append(1 if weapon.can_fire() else 0)
		weapon.queue_free()
	check(allowed.size() == 6 and allowed[0] == allowed[3] and allowed[1] == allowed[4] and allowed[2] == allowed[5] and allowed[0] > 0,
		"the next swing and ready_in(1 s) are allowed on the same steps with and without the delay: without %s, with %s (steps to the next swing, ready one step early, ready on time)" % [allowed.slice(0, 3), allowed.slice(3, 6)])


## The same thing on the engine's own frames: unhurt a couple of steps early,
## hurt a couple of steps late.
func _check_real_frames() -> void:
	var weapon: Weapon = _blade()
	weapon.set_physics_process(true)
	var zombie: Zombie = _zombie(IN_REACH)
	await physics_frames(SETTLE_FRAMES)
	var full: float = _health_of(zombie)
	var steps: int = _steps_of(weapon.data.hit_delay)
	weapon.try_fire()
	await physics_frames(steps - FRAME_MARGIN)
	var early: float = _health_of(zombie)
	await physics_frames(FRAME_MARGIN * 2)
	var late: float = _health_of(zombie)
	check(is_equal_approx(early, full) and is_equal_approx(late, full - _damage(weapon)),
		"on real frames: unhurt %d frames after the swing (%.1f of %.1f), hurt %d frames after (%.1f, expected %.1f)" % [steps - FRAME_MARGIN, early, full, steps + FRAME_MARGIN, late, full - _damage(weapon)])
	zombie.queue_free()
	weapon.queue_free()
