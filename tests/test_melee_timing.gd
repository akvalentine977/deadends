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
## depend on the order the engine visits nodes in. A hand step taken in the
## physics frame of the swing itself counts for nothing (the weapon counts from
## the frame after: see Weapon._physics_process), so each hand-stepped check
## waits one frame after its swing. One check runs on real frames, and one with
## real Players in the level (a person's and a bot's), whose own physics step
## starts the swing before the weapon's (parent first): the damage lands
## exactly hit_delay_steps() frames after the frame of the swing for both.
## And a swing in progress lands nothing when its owner may no longer attack
## by the time the delay ends (Player.may_attack): he went down carrying no
## pistol (the machete stays in hand), or he started helping a teammate up.
## Every figure is read from the machete's data file.
## Side effects: adds a weapon, zombies and a holder under `root`; builds the
## level scene once (Net.level ROOM) and puts Net's choices back.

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
## Most hand steps waited for the next swing (4 s): a test limit, far above
## the machete's interval.
const READY_LIMIT_STEPS: int = PHYSICS_FPS * 4
## A bot slot for the real-player check, and where the two players stand
## (apart, so neither blade reaches the other's zombie).
const BOT_SLOT: int = 2
const PERSON_AT := Vector3(-6.0, 0.0, 8.0)
const BOT_AT := Vector3(2.0, 0.0, 8.0)
## Hit points of a zombie nothing here should kill.
const TOUGH: float = 5000.0
## Metres beside the person a teammate stands (inside DownRules.help_reach).
const HELP_GAP: float = 1.2


func run() -> void:
	await _check_lands_on_time()
	await _check_reach_is_judged_at_the_end()
	await _check_cancelled()
	await _check_no_delay_is_immediate()
	await _check_interval_unchanged()
	await _check_real_frames()
	await _check_real_players()
	await _check_attack_taken_away()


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
	await physics_frames(1)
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
	await physics_frames(1)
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
	await physics_frames(1)
	_step(weapon, steps - 1)
	weapon.holster()
	_step(weapon, AFTER_STEPS)
	check(is_equal_approx(_health_of(zombie), full), "holstering the blade one step before its hit cancels it: health %.1f of %.1f" % [_health_of(zombie), full])
	weapon.queue_free()

	weapon = _blade()
	weapon.try_fire()
	await physics_frames(1)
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
	await physics_frames(1)
	_step(weapon, steps - 1)
	holder_health.apply_damage(holder_health.max_health)
	check(holder_health.is_dead, "(setup) the owner died during the delay")
	_step(weapon, 1)
	check(is_equal_approx(_health_of(zombie), full), "a swing whose owner died before the delay ended does no damage: health %.1f of %.1f" % [_health_of(zombie), full])
	holder.queue_free()

	# Out of the tree and back before the delay ends.
	weapon = _blade()
	weapon.try_fire()
	await physics_frames(1)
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
		check(weapon.try_fire(), "(setup) the swing with hit_delay %.2f s starts" % delay)
		var at: int = 0
		while not weapon.can_fire() and at < READY_LIMIT_STEPS:
			_step(weapon)
			at += 1
		# A can_fire() that never came true would have ended the loop at its limit.
		check(weapon.can_fire() and at < READY_LIMIT_STEPS,
			"hit_delay %.2f s: the next swing is allowed before the %d-step limit: can_fire %s after %d steps" % [delay, READY_LIMIT_STEPS, weapon.can_fire(), at])
		allowed.append(at)
		weapon.ready_in(1.0)
		_step(weapon, PHYSICS_FPS - 1)
		allowed.append(1 if weapon.can_fire() else 0)
		_step(weapon, 1)
		allowed.append(1 if weapon.can_fire() else 0)
		weapon.queue_free()
	check(allowed.size() == 6 and allowed[0] == allowed[3] and allowed[1] == allowed[4] and allowed[2] == allowed[5] and allowed[0] > 0,
		"the next swing and ready_in(1 s) are allowed on the same steps with and without the delay: without %s, with %s (steps to the next swing, ready one step early, ready on time)" % [allowed.slice(0, 3), allowed.slice(3, 6)])
	check(allowed.slice(1, 3) == [0, 1] and allowed.slice(4, 6) == [0, 1],
		"ready_in(1 s) is not ready one step early and is ready on time, with and without the delay: [early, on time] should be [0, 1]; without %s, with %s" % [allowed.slice(1, 3), allowed.slice(4, 6)])


## A person's player and a bot, each a real Player in the level with the
## machete in hand and a zombie in reach: one press of the trigger, and the
## frame the damage lands on is counted from the frame swung was emitted on.
## The Player's own physics step starts the swing, then its Weapon (a child)
## takes its step in the same frame.
func _check_real_players() -> void:
	var saved_level: Net.Level = Net.level
	var saved: Array[int] = [Net.wanted_weapon, Net.wanted_primary, Net.wanted_secondary]
	Net.level = Net.Level.ROOM
	Net.wanted_weapon = Weapons.Kind.MACHETE
	var main: Node3D = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	main.spawner.max_alive = 0
	await physics_frames(SETTLE_FRAMES)
	var person: Player = main.player
	person.reads_input = false
	person.position = PERSON_AT
	var bot: Player = main._create_player(Net.bot_id(BOT_SLOT), BOT_AT, BOT_SLOT, 0.0, Weapons.Kind.MACHETE, Weapons.Kind.PISTOL)
	await physics_frames(SETTLE_FRAMES)
	var brain: Node = bot.get_node_or_null("BotBrain")
	if brain != null:
		brain.set_physics_process(false)
	for who: Player in [person, bot]:
		var label: String = "a bot" if who.is_bot() else "a person"
		check(who.weapon.data.melee, "(setup) %s has the machete in hand: %s" % [label, who.weapon.data.display_name])
		var zombie: Zombie = main.spawner.spawn_at(who.global_position + Vector3(0.0, 0.0, -IN_REACH))
		zombie.move_speed = 0.0
		zombie.attack_damage = 0.0
		var health: Health = Health.find_on(zombie)
		health.max_health = TOUGH
		health.health = TOUGH
		await physics_frames(SETTLE_FRAMES)
		who.aim_at(zombie.global_position + Vector3.UP * Weapon.MELEE_AIM_HEIGHT)
		var swing_frames: Array[int] = []
		var land_frames: Array[int] = []
		who.weapon.swung.connect(func(_hits: int) -> void: swing_frames.append(Engine.get_physics_frames()))
		health.damaged.connect(func(_amount: float, _source: Node) -> void: land_frames.append(Engine.get_physics_frames()))
		who.wants_fire = true
		await physics_frames(1)
		who.wants_fire = false
		var delay: int = who.weapon.hit_delay_steps()
		await physics_frames(delay + AFTER_STEPS)
		var measured: int = land_frames[0] - swing_frames[0] if swing_frames.size() == 1 and land_frames.size() == 1 else -1
		check(delay > 0 and measured == delay,
			"%s: one press swings once and the damage lands hit_delay_steps() = %d frames after the frame of the swing (hit_delay %.2f s); measured %d (swing at frame %s, damage at %s)" % [
				label, delay, who.weapon.data.hit_delay, measured, swing_frames, land_frames])
		zombie.queue_free()
	main.queue_free()
	await physics_frames(SETTLE_FRAMES)
	Net.level = saved_level
	Net.wanted_weapon = saved[0]
	Net.wanted_primary = saved[1]
	Net.wanted_secondary = saved[2]


## A real person's player, the machete in hand and no pistol carried, swings
## at a zombie in reach; one step later he may no longer attack: (1) he goes
## down (a standing bot keeps the run going), (2) he holds the use action on
## a downed teammate in reach. Either way the swing in progress lands nothing.
func _check_attack_taken_away() -> void:
	var saved_level: Net.Level = Net.level
	var saved: Array[int] = [Net.wanted_weapon, Net.wanted_primary, Net.wanted_secondary]
	Net.level = Net.Level.ROOM
	Net.wanted_weapon = Weapons.Kind.MACHETE
	Net.wanted_primary = Weapons.Kind.RIFLE
	Net.wanted_secondary = Weapons.Kind.MACHETE
	for case: String in ["goes down", "starts helping a teammate up"]:
		var main: Node3D = (load("res://scenes/main.tscn") as PackedScene).instantiate()
		root.add_child(main)
		main.spawner.max_alive = 0
		await physics_frames(SETTLE_FRAMES)
		var person: Player = main.player
		person.reads_input = false
		person.position = PERSON_AT
		var bot: Player = main._create_player(Net.bot_id(BOT_SLOT), PERSON_AT + Vector3(HELP_GAP, 0.0, 0.0), BOT_SLOT, 0.0, Weapons.Kind.RIFLE, Weapons.Kind.PISTOL)
		await physics_frames(SETTLE_FRAMES)
		var brain: Node = bot.get_node_or_null("BotBrain")
		if brain != null:
			brain.set_physics_process(false)
		if case != "goes down":
			bot.health.apply_damage(bot.health.health)
		check(person.weapon.data.melee and person.pistol_place() < 0,
			"(setup, %s) the machete in hand and no pistol carried: %s, pistol place %d" % [case, person.weapon.data.display_name, person.pistol_place()])
		var zombie: Zombie = main.spawner.spawn_at(PERSON_AT + Vector3(0.0, 0.0, -IN_REACH))
		zombie.move_speed = 0.0
		zombie.attack_damage = 0.0
		var health: Health = Health.find_on(zombie)
		health.max_health = TOUGH
		health.health = TOUGH
		await physics_frames(SETTLE_FRAMES)
		person.aim_at(zombie.global_position + Vector3.UP * Weapon.MELEE_AIM_HEIGHT)
		var swings: Array[int] = [0]
		person.weapon.swung.connect(func(_hits: int) -> void: swings[0] += 1)
		person.wants_fire = true
		await physics_frames(1)
		person.wants_fire = false
		if case == "goes down":
			person.health.apply_damage(person.health.health)
		else:
			person.wants_use = true
		await physics_frames(1)
		var barred: bool = not person.may_attack()
		await physics_frames(person.weapon.hit_delay_steps() + AFTER_STEPS)
		person.wants_use = false
		check(swings[0] == 1 and barred and person.weapon.data.melee,
			"(setup, %s) the swing started, then he may not attack, the machete still in hand: swings %d, barred %s" % [case, swings[0], barred])
		check(is_equal_approx(health.health, TOUGH),
			"a swing whose owner %s before its delay ended does no damage: zombie health %.1f of %.1f" % [case, health.health, TOUGH])
		main.queue_free()
		await physics_frames(SETTLE_FRAMES)
	Net.level = saved_level
	Net.wanted_weapon = saved[0]
	Net.wanted_primary = saved[1]
	Net.wanted_secondary = saved[2]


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
