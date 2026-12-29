extends TestCase
## Clear first, then help up; and the short protection after getting up
## (scripts/bot_brain.gd _tick_help, scripts/health.gd, the numbers in the
## difficulty level's file read through scripts/down_rules.gd), without a
## network. The two-machine side is tests/net/protect_driver.gd.
##
## What it pins, every number read from DownRules.current(), never a literal:
##   setup: on every named level clear-first is on, the break range is
##      inside the clear range, and the protection lasts some time.
##   G1. a bot within reach of a downed teammate, a living zombie inside the
##      clear range of him and plenty of bleed-out left, does NOT hold the
##      use intent (no act starts); with the zombie moved outside the range
##      it holds at once and helps him up. A zombie inside the range but
##      behind a wall does not hold it back.
##   G2. with the bleed-out left at or under the rush time it holds
##      regardless, a zombie inside the break range: not a step before the
##      bleed-out crosses the rush time, and within a step or two after.
##   G3. a hold under way is NOT let go by a zombie between the break range
##      and the clear range (the act keeps counting), IS let go within a
##      step or two of one entering the break range (the act ends), is not
##      begun again while that zombie stays, and is begun again, from zero,
##      once it is gone.
##   two bots: both beside a downed teammate with a killable zombie inside
##      the clear range: neither holds while it lives, they shoot it dead
##      (neither stands waiting for the other), then one of them helps him
##      up and the other does not hold on him meanwhile.
##   G4. after Health.host_get_up, for exactly DownRules.protect_steps()
##      steps (the step of getting up counted) no hit of any kind takes
##      anything (a zombie's blow, a bullet, a made-up kind); the step after
##      it ends a hit lands. Player.protection_changed says true then false,
##      once each; a player helped up by the help act (a bot's) is protected
##      too.
##   G5. on the baseline level nothing changed: a bot beside a downed
##      teammate holds at once with a zombie inside what would be the clear
##      range, and a player helped up is hurt by a hit in the very next step;
##      nothing says protected.
##   look: a headless player has no ProtectionRing; a ring tied to a player
##      by hand shows while he is protected and hides after.
## Side effects: builds the test-room level several times and frees it; sets
## Net.level and Net.difficulty for a while and puts them back.

const PHYSICS_FPS: int = 60
const SETTLE_FRAMES: int = 3
const MARGIN_FRAMES: int = 4
## Where the downed teammate lies, and metres from him a bot is put (inside
## DownRules.help_reach less BotBrain.HELP_START_MARGIN on every level).
const DOWN_AT := Vector3(0.0, 0.05, 6.0)
const NEAR: float = 0.9
## Where the host's own player waits when it is not the one down.
const AWAY := Vector3(-12.0, 0.05, -12.0)
## Steps a bot is watched for not holding; steps a hold runs before the
## zombie is moved; steps a let-go or a fresh hold may take.
const WATCH_FRAMES: int = 90
const PART_FRAMES: int = 60
const REACT_FRAMES: int = 3
## Metres beyond the clear range a zombie is put to count as outside it.
const OUTSIDE: float = 2.0
## Hit points of a zombie that nothing here should kill.
const TOUGH: float = 100000.0
## Steps above the rush time the G2 check starts from.
const ABOVE_RUSH_FRAMES: int = 30
## The wall of the behind-a-wall check: metres wide, high and thick.
const WALL_WIDTH: float = 10.0
const WALL_HEIGHT: float = 4.0
const WALL_THICKNESS: float = 0.4
## A made-up client machine whose player stands AWAY, so that one player
## down is not everyone down (a failed run).
const OTHER_ID: int = 87
## Steps given to two bots to shoot a zombie dead and help him up.
const TWO_BOTS_LIMIT: int = 20 * PHYSICS_FPS
## Damage of the G4 hits, and a kind of damage no weapon has (yet).
const HIT: float = 5.0
const OTHER_KIND: StringName = &"fire"

var rules: DownRules = null


func run() -> void:
	var saved_level: Net.Level = Net.level
	var saved_difficulty: int = Net.difficulty
	Net.level = Net.Level.ROOM
	add_floor()
	_check_setup()
	Net.difficulty = Difficulties.Level.NORMAL
	rules = DownRules.current()
	await _check_g1()
	await _check_g1_wall()
	await _check_g2()
	await _check_g3()
	await _check_two_bots()
	await _check_g4()
	await _check_look()
	Net.difficulty = Difficulties.BASELINE
	rules = DownRules.current()
	await _check_g5()
	Net.level = saved_level
	Net.difficulty = saved_difficulty
	HitRules.reset()


func _new_level() -> Node3D:
	HitRules.reset()
	var main: Node3D = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	main.spawner.max_alive = 0
	await physics_frames(SETTLE_FRAMES)
	main.player.reads_input = false
	return main


func _free_level(main: Node3D) -> void:
	main.queue_free()
	await physics_frames(SETTLE_FRAMES)


func _place(one: Player, at: Vector3) -> void:
	one.global_position = at
	one.velocity = Vector3.ZERO
	one._net_position = at


func _down(one: Player) -> void:
	one.health.apply_damage(one.health.health)


## A zombie that neither moves nor hits, at `at`, with TOUGH hit points
## (`tough` false: the level's own).
func _still_zombie(main: Node3D, at: Vector3, tough: bool = true) -> Zombie:
	var zombie: Zombie = main.spawner.spawn_at(at)
	zombie.set_physics_process(false)
	zombie.move_speed = 0.0
	zombie.attack_damage = 0.0
	if tough:
		Health.find_on(zombie).max_health = TOUGH
		Health.find_on(zombie).health = TOUGH
	return zombie


## Puts `zombie` `metres` (flat) north of the downed place.
func _zombie_at(zombie: Zombie, metres: float) -> void:
	zombie.global_position = Vector3(DOWN_AT.x, 0.0, DOWN_AT.z - metres)


## The test room, the host's player down at DOWN_AT, one bot NEAR beside
## him (its brain running), and a still zombie `metres` north of him.
## Returns [main, me, bot, zombie].
func _scene(metres: float) -> Array:
	var main: Node3D = await _new_level()
	var me: Player = main.player
	var bot: Player = main._create_player(Net.bot_id(1), Vector3.ZERO, 1, 0.0, main.BOT_WEAPON, main.BOT_OTHER)
	await physics_frames(SETTLE_FRAMES)
	_place(me, DOWN_AT)
	_place(bot, DOWN_AT + Vector3(NEAR, 0.0, 0.0))
	var zombie: Zombie = _still_zombie(main, DOWN_AT)
	_zombie_at(zombie, metres)
	_down(me)
	return [main, me, bot, zombie]


## Steps until `cond` is true (at most `limit`), or -1.
func _steps_until(cond: Callable, limit: int) -> int:
	for i in limit:
		if cond.call():
			return i
		await physics_frames(1)
	return -1 if not cond.call() else limit


# --- Setup ---------------------------------------------------------------------

func _check_setup() -> void:
	for level: int in Difficulties.NAMES.size():
		var named: DownRules = Difficulties.data(level).down_rules()
		check(named.clears_first() and named.bot_break_range > 0.0 and named.bot_break_range < named.bot_clear_range,
			"setup: %s: clear-first on, the break range inside the clear range: break %.1f m, clear %.1f m" % [Difficulties.NAMES[level], named.bot_break_range, named.bot_clear_range])
		check(named.protect_steps() > 0 and named.bot_rush_seconds > named.revive_seconds and named.bot_rush_seconds < named.bleed_out_seconds,
			"setup: %s: protection %d steps; the rush time %.1f s lies between the revive %.1f s and the bleed-out %.1f s" % [
				Difficulties.NAMES[level], named.protect_steps(), named.bot_rush_seconds, named.revive_seconds, named.bleed_out_seconds])


# --- G1 --------------------------------------------------------------------------

func _check_g1() -> void:
	var inside: float = rules.bot_clear_range * 0.5
	var parts: Array = await _scene(inside)
	var main: Node3D = parts[0]
	var me: Player = parts[1]
	var bot: Player = parts[2]
	var zombie: Zombie = parts[3]
	var held: Array[int] = [0]
	for i in WATCH_FRAMES:
		await physics_frames(1)
		if bot.wants_use or main.help.target_of(bot) != null:
			held[0] += 1
	check(held[0] == 0 and me.is_down() and me.health.bleed_seconds_left() > rules.bot_rush_seconds,
		"G1: a bot %.1f m from a downed teammate, a zombie %.1f m from him (clear range %.1f m), %.0f s of bleed-out left: holds the use intent on 0 of %d steps: %d" % [
			NEAR, inside, rules.bot_clear_range, me.health.bleed_seconds_left(), WATCH_FRAMES, held[0]])
	_zombie_at(zombie, rules.bot_clear_range + OUTSIDE)
	var steps: int = await _steps_until(func() -> bool: return main.help.target_of(bot) == me, REACT_FRAMES + 2)
	check(steps >= 0 and bot.wants_use, "G1: with the zombie moved out to %.1f m the bot holds at once: an act after %d steps (at most %d)" % [
		rules.bot_clear_range + OUTSIDE, steps, REACT_FRAMES + 2])
	var up: int = await _steps_until(func() -> bool: return me.is_standing(), rules.revive_steps() + PHYSICS_FPS)
	check(up >= 0 and me.is_standing(), "G1: and helps him up: up after %d steps" % up)
	check(me.is_protected(), "G4: helped up by the help act (a bot's), he is protected: %s" % me.is_protected())
	await _free_level(main)


## A zombie inside the clear range but on the other side of a wall (in the
## next street, on a roof) is not on him: the bot helps at once.
func _check_g1_wall() -> void:
	var inside: float = rules.bot_clear_range * 0.5
	var parts: Array = await _scene(inside)
	var main: Node3D = parts[0]
	var me: Player = parts[1]
	var bot: Player = parts[2]
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	wall.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(WALL_WIDTH, WALL_HEIGHT, WALL_THICKNESS)
	shape.shape = box
	wall.add_child(shape)
	wall.position = Vector3(DOWN_AT.x, WALL_HEIGHT / 2.0, DOWN_AT.z - inside / 2.0)
	main.add_child(wall)
	var steps: int = await _steps_until(func() -> bool: return main.help.target_of(bot) == me, REACT_FRAMES + 2)
	check(steps >= 0, "G1: a zombie %.1f m from him but behind a wall does not hold the bot back: an act after %d steps" % [inside, steps])
	await _free_level(main)


# --- G2 --------------------------------------------------------------------------

func _check_g2() -> void:
	var inside: float = rules.bot_break_range * 0.5
	var parts: Array = await _scene(inside)
	var main: Node3D = parts[0]
	var me: Player = parts[1]
	var bot: Player = parts[2]
	var rush_steps: int = DownRules.steps(rules.bot_rush_seconds)
	me.health.bleed_steps_left = rush_steps + ABOVE_RUSH_FRAMES
	var first_hold_left: Array[int] = [-1]
	for i in ABOVE_RUSH_FRAMES + PHYSICS_FPS:
		await physics_frames(1)
		if bot.wants_use and first_hold_left[0] < 0:
			first_hold_left[0] = me.health.bleed_steps_left
			break
	check(first_hold_left[0] >= 0 and first_hold_left[0] <= rush_steps and first_hold_left[0] >= rush_steps - REACT_FRAMES,
		"G2: a zombie %.1f m from him (break range %.1f m), the bot holds once the bleed-out left is at or under the rush time (%d steps), not before: first held with %d steps left" % [
			inside, rules.bot_break_range, rush_steps, first_hold_left[0]])
	var up: int = await _steps_until(func() -> bool: return me.is_standing(), rules.revive_steps() + PHYSICS_FPS)
	check(up >= 0 and me.is_standing(), "G2: and goes on to help him up with the zombie there: up after %d steps" % up)
	await _free_level(main)


# --- G3 --------------------------------------------------------------------------

func _check_g3() -> void:
	var parts: Array = await _scene(rules.bot_clear_range + OUTSIDE)
	var main: Node3D = parts[0]
	var me: Player = parts[1]
	var bot: Player = parts[2]
	var zombie: Zombie = parts[3]
	var acts: HelpActs = main.help
	await physics_frames(PART_FRAMES)
	var before: int = acts.steps_of(bot)
	check(before > PART_FRAMES / 2, "(setup) G3: with the zombie outside, a hold is under way: %d steps" % before)
	var between: float = (rules.bot_break_range + rules.bot_clear_range) / 2.0
	_zombie_at(zombie, between)
	var dropped: Array[int] = [0]
	for i in PART_FRAMES:
		await physics_frames(1)
		if not bot.wants_use or acts.target_of(bot) != me:
			dropped[0] += 1
	var after: int = acts.steps_of(bot)
	check(dropped[0] == 0 and after >= before + PART_FRAMES - 1 and me.is_down(),
		"G3: a zombie at %.1f m (between the break range %.1f m and the clear range %.1f m) does not end the hold: let go on %d of %d steps, the act went from %d to %d steps" % [
			between, rules.bot_break_range, rules.bot_clear_range, dropped[0], PART_FRAMES, before, after])
	var close: float = rules.bot_break_range * 0.5
	_zombie_at(zombie, close)
	var let_go: int = await _steps_until(func() -> bool: return not bot.wants_use and acts.target_of(bot) == null, REACT_FRAMES + 2)
	check(let_go >= 0 and let_go <= REACT_FRAMES, "G3: a zombie coming to %.1f m (inside the break range) makes it let go: after %d steps (at most %d)" % [close, let_go, REACT_FRAMES])
	var again: Array[int] = [0]
	for i in PART_FRAMES:
		await physics_frames(1)
		if bot.wants_use or acts.target_of(bot) != null:
			again[0] += 1
	check(again[0] == 0, "G3: and it does not hold again while the zombie stays: held on %d of %d steps" % [again[0], PART_FRAMES])
	_zombie_at(zombie, rules.bot_clear_range + OUTSIDE)
	var resumed: int = await _steps_until(func() -> bool: return acts.target_of(bot) == me, REACT_FRAMES + 2)
	check(resumed >= 0 and acts.steps_of(bot) <= REACT_FRAMES + 2,
		"G3: with the zombie gone again it holds again, from zero (the progress was lost): after %d steps, the act at %d steps" % [resumed, acts.steps_of(bot)])
	await _free_level(main)


# --- Two bots ----------------------------------------------------------------------

func _check_two_bots() -> void:
	var main: Node3D = await _new_level()
	var me: Player = main.player
	var a: Player = main._create_player(Net.bot_id(1), Vector3.ZERO, 1, 0.0, main.BOT_WEAPON, main.BOT_OTHER)
	var b: Player = main._create_player(Net.bot_id(2), Vector3.ZERO, 2, 0.0, main.BOT_WEAPON, main.BOT_OTHER)
	await physics_frames(SETTLE_FRAMES)
	_place(me, DOWN_AT)
	_place(a, DOWN_AT + Vector3(NEAR, 0.0, 0.0))
	_place(b, DOWN_AT - Vector3(NEAR, 0.0, 0.0))
	# A zombie of the level's own health: they must shoot it dead.
	var zombie: Zombie = _still_zombie(main, DOWN_AT, false)
	_zombie_at(zombie, rules.bot_clear_range * 0.5)
	_down(me)
	var acts: HelpActs = main.help
	var held_while_alive: Array[int] = [0]
	var both_on_him: Array[int] = [0]
	var helpers: Dictionary = {}
	var steps: int = 0
	while not me.is_standing() and steps < TWO_BOTS_LIMIT:
		await physics_frames(1)
		steps += 1
		var alive: bool = is_instance_valid(zombie) and zombie.is_alive()
		if alive and (a.wants_use or b.wants_use):
			held_while_alive[0] += 1
		var helper: Player = acts.helper_of(me)
		if helper != null:
			helpers[helper.peer_id] = true
			var other: Player = b if helper == a else a
			if other.help_wanted_id == me.peer_id:
				both_on_him[0] += 1
	check(held_while_alive[0] == 0, "two bots: neither holds the use intent while the zombie %.1f m from him lives: held on %d steps" % [rules.bot_clear_range * 0.5, held_while_alive[0]])
	var dead: bool = not is_instance_valid(zombie) or not zombie.is_alive()
	check(dead and me.is_standing(), "two bots: they shoot the zombie dead and help him up (neither waits for the other): zombie dead=%s, up=%s after %d steps" % [
		dead, me.is_standing(), steps])
	check(helpers.size() == 1 and both_on_him[0] <= 1,
		"two bots: one of them helps him; the other does not hold on him meanwhile: %d helper(s), the other held on %d steps" % [helpers.size(), both_on_him[0]])
	await _free_level(main)


# --- G4 --------------------------------------------------------------------------

## Another player standing AWAY (one down is then not everyone down).
func _bystander(main: Node3D) -> Player:
	var other: Player = main._create_player(OTHER_ID, AWAY, 2)
	await physics_frames(SETTLE_FRAMES)
	_place(other, AWAY)
	return other


func _check_g4() -> void:
	var main: Node3D = await _new_level()
	var me: Player = main.player
	await _bystander(main)
	_place(me, DOWN_AT)
	var zombie: Zombie = _still_zombie(main, DOWN_AT + Vector3(0.0, -0.05, -1.0))
	await physics_frames(SETTLE_FRAMES)
	var said: Array = []
	me.protection_changed.connect(func(protected: bool) -> void: said.append(protected))
	_down(me)
	await physics_frames(1)
	var n: int = rules.protect_steps()
	check(n == DownRules.steps(rules.protect_seconds) and n > 0, "(setup) G4: protection of %.1f s is %d steps" % [rules.protect_seconds, n])
	me.health.host_get_up(rules.revive_health)
	var kinds: Array[StringName] = [Health.KIND_MELEE, Health.KIND_BULLET, OTHER_KIND]
	var landed_during: Array[String] = []
	var protected_steps: int = 0
	for k in n:
		var kind: StringName = kinds[k % kinds.size()]
		var before: float = me.health.health
		if me.is_protected():
			protected_steps += 1
		me.health.apply_damage(HIT, zombie if kind == Health.KIND_MELEE else null, kind)
		if me.health.health < before:
			landed_during.append("%s at step %d" % [kind, k])
		await physics_frames(1)
	check(landed_during.is_empty() and protected_steps == n and me.is_standing() and is_equal_approx(me.health.health, rules.revive_health),
		"G4: for the %d steps after getting up (protected on %d), a zombie's blow, a bullet and a '%s' hit take nothing: landed %s, health %.1f of %.1f" % [
			n, protected_steps, OTHER_KIND, landed_during, me.health.health, rules.revive_health])
	var at_end: float = me.health.health
	var still: bool = me.is_protected()
	me.health.apply_damage(HIT, zombie, Health.KIND_MELEE)
	check(not still and is_equal_approx(me.health.health, at_end - HIT),
		"G4: the step after it ends (step %d) a zombie's blow lands again: protected=%s, health %.1f -> %.1f" % [n, still, at_end, me.health.health])
	await physics_frames(1)
	check(said == [true, false], "G4: Player.protection_changed said true at getting up and false at the end, once each: %s" % [said])
	await _free_level(main)


# --- Look ----------------------------------------------------------------------------

func _check_look() -> void:
	var main: Node3D = await _new_level()
	var me: Player = main.player
	await _bystander(main)
	check(me.get_node_or_null("ProtectionRing") == null, "look: a headless player has no ProtectionRing")
	var ring: ProtectionRing = ProtectionRing.attach(me)
	var hidden_before: bool = not ring.visible
	_down(me)
	await physics_frames(1)
	me.health.host_get_up(rules.revive_health)
	var shown: bool = ring.visible
	await physics_frames(rules.protect_steps() + MARGIN_FRAMES)
	check(hidden_before and shown and not ring.visible, "look: a ring tied by hand is hidden, shows while he is protected, and hides after: %s, %s, %s" % [
		not hidden_before, shown, ring.visible])
	await _free_level(main)


# --- G5 --------------------------------------------------------------------------

func _check_g5() -> void:
	var normal: DownRules = Difficulties.data(Difficulties.Level.NORMAL).down_rules()
	var inside: float = normal.bot_clear_range * 0.5
	var parts: Array = await _scene(inside)
	var main: Node3D = parts[0]
	var me: Player = parts[1]
	var bot: Player = parts[2]
	var steps: int = await _steps_until(func() -> bool: return main.help.target_of(bot) == me, REACT_FRAMES + 2)
	check(steps >= 0, "G5: baseline: a bot beside a downed teammate holds at once with a zombie %.1f m from him (normal's clear range %.1f m): an act after %d steps" % [
		inside, normal.bot_clear_range, steps])
	var up: int = await _steps_until(func() -> bool: return me.is_standing(), rules.revive_steps() + PHYSICS_FPS)
	check(up >= 0, "G5: baseline: and helps him up: after %d steps" % up)
	var said: Array = []
	me.protection_changed.connect(func(protected: bool) -> void: said.append(protected))
	_down(me)
	await physics_frames(1)
	me.health.host_get_up(rules.revive_health)
	await physics_frames(1)
	var before: float = me.health.health
	me.health.apply_damage(HIT, parts[3], Health.KIND_MELEE)
	check(is_equal_approx(me.health.health, before - HIT) and not me.is_protected() and said.is_empty(),
		"G5: baseline: helped up, a zombie's blow in the very next step lands: health %.1f -> %.1f, protected=%s, protection_changed said %s" % [
			before, me.health.health, me.is_protected(), said])
	await _free_level(main)
