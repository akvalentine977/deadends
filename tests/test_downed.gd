extends TestCase
## Going down instead of dying (scripts/health.gd, scripts/player.gd, the
## numbers in scripts/down_rules.gd), without a network.
##
## What it pins, each against the numbers in the DownRules file, never literals:
##   a. zero health is down, not dead; the bleed-out alone kills at its set
##      time (not a step before); each zombie hit while down takes the set
##      slice off; a real zombie beside a downed player keeps hitting him.
##   b. a downed player cannot move, jump, shove, change weapon or open a
##      door; looking is free; the eye is lowered; the pistol carried as
##      secondary is put in hand (a reload of the gun in hand dropped, a scope
##      lowered) and fires at the slower rate with its normal reload; a player
##      who carries the machete cannot attack at all; the host's judge of a
##      client's shots (Player.host_fired with its fire-rate bucket) refuses a
##      downed pistol fired at the standing rate, a downed client's blade hit
##      and a shot from a gun that is not the pistol.
##   zombies: the rule by which a zombie prefers a standing player.
##   e. everyone down is a failed run (shown as everyone dead), one standing
##      player keeps it going, and a restart stands everyone up; a wave's end
##      treats the downed as the dead.
##   j. a player never hurt to zero behaves as before (shots at the data
##      file's rate, no bleed-out running).
## Side effects: builds the test-room level a few times (Net.level ROOM) and
## frees it; resets HitRules' buckets.

const PHYSICS_FPS: int = 60
const SETTLE_FRAMES: int = 3
const MARGIN_FRAMES: int = 4
## A made-up client machine whose player the host judges.
const CLIENT_ID: int = 83
## Hit points of a zombie that nothing here should kill.
const TOUGH: float = 5000.0
## Milliseconds between two judged requests, so the rate never refuses one.
const REST_MSEC: int = 5000
const T0: int = 9_000_000
## Shots of the bucket check: how many are sent, and the rounds put in the
## host's magazine so that only the rate can refuse them (a limit the game
## never writes).
const FLOOD_SHOTS: int = 30
const DEEP_MAGAZINE: int = 1000
## Shots whose gaps are measured.
const GAP_SHOTS: int = 4
## Physics steps intent is held for the movement checks.
const MOVE_FRAMES: int = 30
## Metres a downed player may drift (gravity settling) and still be "not moved".
const STILL: float = 0.02
## Hit points taken by the test zombie hits.
const HIT: float = 10.0

var rules: DownRules = DownRules.current()


func run() -> void:
	var saved_level: Net.Level = Net.level
	var saved: Array[int] = [Net.wanted_weapon, Net.wanted_primary, Net.wanted_secondary]
	Net.level = Net.Level.ROOM
	Net.wanted_weapon = Weapons.Kind.PISTOL
	Net.wanted_primary = Weapons.Kind.RIFLE
	Net.wanted_secondary = Weapons.Kind.PISTOL
	add_floor()
	await _check_a_going_down()
	await _check_b_movement_and_acts()
	await _check_b_weapons()
	await _check_b_rate()
	await _check_b_machete()
	await _check_zombie_choice()
	await _check_host_judges_downed_client()
	await _check_e_run_failed()
	Net.level = saved_level
	Net.wanted_weapon = saved[0]
	Net.wanted_primary = saved[1]
	Net.wanted_secondary = saved[2]
	HitRules.reset()


## A player that ignores the keyboard, holding `kind` and carrying `other`.
func _player(at: Vector3, kind: int = Weapons.Kind.PISTOL, other: int = -1) -> Player:
	var one: Player = (load("res://scenes/player.tscn") as PackedScene).instantiate()
	one.reads_input = false
	one.weapon_kind = kind
	one.other_kind = other
	one.position = at
	root.add_child(one)
	return one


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


func _still_zombie(at: Vector3) -> Zombie:
	var zombie: Zombie = (load("res://scenes/zombie.tscn") as PackedScene).instantiate()
	zombie.position = at
	root.add_child(zombie)
	zombie.move_speed = 0.0
	zombie.attack_damage = 0.0
	var health: Health = Health.find_on(zombie)
	health.max_health = TOUGH
	health.health = TOUGH
	return zombie


func _down(one: Player) -> void:
	one.health.apply_damage(one.health.health)


# --- a. Zero health is down; bleed-out; hits while down ------------------------

func _check_a_going_down() -> void:
	var one: Player = _player(Vector3(0.0, 0.05, 0.0))
	await physics_frames(SETTLE_FRAMES)
	var counts: Array[int] = [0, 0]
	one.went_down.connect(func() -> void: counts[0] += 1)
	one.died.connect(func() -> void: counts[1] += 1)
	_down(one)
	check(one.is_down() and one.is_alive() and not one.health.is_dead and one.health.health == 0.0,
		"a: zero health is down, not dead: down=%s, alive=%s, dead=%s, health %.0f" % [one.is_down(), one.is_alive(), one.health.is_dead, one.health.health])
	check(counts[0] == 1 and counts[1] == 0, "a: went_down once and died never: %d, %d" % [counts[0], counts[1]])
	check(one.health.bleed_steps_left == rules.bleed_out_steps(),
		"a: the bleed-out starts at the rules' %.0f s (%d steps): %d" % [rules.bleed_out_seconds, rules.bleed_out_steps(), one.health.bleed_steps_left])
	# More damage while down is a slice, never a death by itself.
	one.health.apply_damage(Health.MAX_REQUEST)
	check(not one.health.is_dead and one.health.bleed_steps_left == rules.bleed_out_steps() - rules.hit_slice_steps(),
		"a: any hit while down takes the %.0f s slice (%d steps) off, whatever its size: %d left, dead=%s" % [
			rules.hit_slice_seconds, rules.hit_slice_steps(), one.health.bleed_steps_left, one.health.is_dead])
	var left: int = one.health.bleed_steps_left
	await physics_frames(left - 2)
	check(one.is_down() and not one.health.is_dead, "a: still down %d steps before the bleed-out ends: dead=%s, %d left" % [2, one.health.is_dead, one.health.bleed_steps_left])
	await physics_frames(2 + MARGIN_FRAMES)
	check(one.health.is_dead and not one.is_down() and counts[1] == 1,
		"a: the bleed-out alone kills at its set time, exactly as death is: dead=%s, down=%s, died %d" % [one.health.is_dead, one.is_down(), counts[1]])
	one.queue_free()

	# The full bleed-out, nothing else.
	var two: Player = _player(Vector3(3.0, 0.05, 0.0))
	await physics_frames(SETTLE_FRAMES)
	_down(two)
	var start: int = Engine.get_physics_frames()
	var dead_at: Array[int] = [-1]
	two.died.connect(func() -> void: dead_at[0] = Engine.get_physics_frames())
	await physics_frames(rules.bleed_out_steps() + MARGIN_FRAMES)
	# The step it goes down in is the first of the bleed-out (the test acts
	# before the nodes' own step runs), so death comes one frame-count earlier.
	check(dead_at[0] - start == rules.bleed_out_steps() - 1,
		"a: untouched, he dies on the %dth step (%.0f s) after going down: on the %dth" % [rules.bleed_out_steps(), rules.bleed_out_seconds, dead_at[0] - start + 1])
	two.queue_free()

	# A real zombie beside a downed player keeps hitting him: each blow a slice.
	var three: Player = _player(Vector3(-6.0, 0.05, 0.0))
	await physics_frames(SETTLE_FRAMES)
	var zombie: Zombie = _still_zombie(Vector3(-6.0, 0.05, -1.0))
	zombie.attack_damage = HIT
	_down(three)
	var before: int = three.health.bleed_steps_left
	var blows: Array[int] = [0]
	three.health.damaged.connect(func(_amount: float, _source: Node) -> void: blows[0] += 1)
	var frames: int = int((Zombie.WINDUP_TIME + 2.0 * zombie.attack_interval) * PHYSICS_FPS) + MARGIN_FRAMES
	await physics_frames(frames)
	var lost: int = before - three.health.bleed_steps_left
	check(blows[0] >= 2 and lost == frames + blows[0] * rules.hit_slice_steps(),
		"a: a zombie keeps hitting a downed player, each blow a slice: %d blows, %d steps lost in %d (expected %d)" % [
			blows[0], lost, frames, frames + blows[0] * rules.hit_slice_steps()])
	zombie.queue_free()
	three.queue_free()
	await physics_frames(SETTLE_FRAMES)


# --- b. What a downed player can and cannot do ---------------------------------

func _check_b_movement_and_acts() -> void:
	var one: Player = _player(Vector3(0.0, 0.05, 5.0))
	await physics_frames(SETTLE_FRAMES * 3)
	var standing_eye: float = one.head.position.y
	_down(one)
	await physics_frames(SETTLE_FRAMES)
	var at: Vector3 = one.global_position
	one.move_intent = Vector2(1.0, 1.0)
	one.wants_sprint = true
	one.wants_jump = true
	await physics_frames(MOVE_FRAMES)
	one.move_intent = Vector2.ZERO
	one.wants_sprint = false
	one.wants_jump = false
	var moved: float = one.global_position.distance_to(at)
	check(moved < STILL, "b: a downed player held forward, sprinting and jumping for %d steps does not move: %.3f m" % [MOVE_FRAMES, moved])
	check(is_equal_approx(one.head.position.y, standing_eye - rules.eye_drop),
		"b: his eye is lowered by %.2f m: %.2f m, standing %.2f m" % [rules.eye_drop, one.head.position.y, standing_eye])
	var yaw: float = one.rotation.y
	one.look_by(0.5, 0.2)
	check(not is_equal_approx(one.rotation.y, yaw), "b: he can still look around: yaw %.2f -> %.2f" % [yaw, one.rotation.y])
	# The shove: a zombie right in front is not pushed.
	one.rotation.y = 0.0
	var zombie: Zombie = _still_zombie(one.global_position + Vector3(0.0, 0.0, -1.2))
	await physics_frames(SETTLE_FRAMES)
	var zombie_at: Vector3 = zombie.global_position
	one.wants_shove = true
	await physics_frames(SETTLE_FRAMES)
	one.wants_shove = false
	check(not one.can_shove() and one.host_shove() == -1 and zombie.global_position.distance_to(zombie_at) < STILL,
		"b: no shove while down: can_shove=%s, zombie moved %.2f m" % [one.can_shove(), zombie.global_position.distance_to(zombie_at)])
	# The weapon change.
	var held: int = one.held
	one.wants_held = Weapons.other_carry(held)
	await physics_frames(SETTLE_FRAMES)
	check(one.held == held and one.weapon_kind == Weapons.Kind.PISTOL, "b: no change of weapon while down: place %d (was %d), kind %d" % [one.held, held, one.weapon_kind])
	# A door.
	var room: SafeRoom = SafeRoom.create(1.0, 4.0)
	root.add_child(room)
	room.global_position = one.global_position + Vector3(0.0, -0.05, -1.5)
	await physics_frames(int(SafeRoom.USE_INTERVAL * PHYSICS_FPS) + MARGIN_FRAMES)
	check(room.in_use_range(one.global_position) and not room.host_use(one) and not room.is_closed(),
		"b: a door in reach cannot be worked while down: in reach=%s, still open=%s" % [room.in_use_range(one.global_position), not room.is_closed()])
	# j: the same door for one standing.
	var other: Player = _player(one.global_position + Vector3(1.0, 0.0, 0.0))
	await physics_frames(SETTLE_FRAMES)
	check(room.host_use(other) and room.is_closed(), "j: a standing player beside him works it as before: closed=%s" % room.is_closed())
	room.queue_free()
	zombie.queue_free()
	other.queue_free()
	# Up again (the host's revive): stands where he lay, eye back.
	one.health.host_get_up(rules.revive_health)
	await physics_frames(SETTLE_FRAMES)
	check(one.is_standing() and is_equal_approx(one.head.position.y, standing_eye) and one.global_position.distance_to(at) < STILL,
		"b: helped up he stands where he lay with his eye back: standing=%s, eye %.2f, moved %.2f m" % [one.is_standing(), one.head.position.y, one.global_position.distance_to(at)])
	one.queue_free()
	await physics_frames(SETTLE_FRAMES)


func _check_b_weapons() -> void:
	# The rifle in hand, mid-reload, the pistol carried: the pistol comes out.
	var one: Player = _player(Vector3(0.0, 0.05, 8.0), Weapons.Kind.RIFLE, Weapons.Kind.PISTOL)
	await physics_frames(SETTLE_FRAMES)
	var rifle: Weapon = one.weapon
	rifle.in_magazine = 1
	check(rifle.start_reload(), "(setup) the rifle starts a reload")
	_down(one)
	await physics_frames(SETTLE_FRAMES)
	check(one.weapon_kind == Weapons.Kind.PISTOL and one.weapon == one.guns[Weapons.Carry.SECONDARY] and not rifle.is_reloading,
		"b: going down puts the pistol in hand and drops the rifle's reload: kind %d, rifle reloading=%s" % [one.weapon_kind, rifle.is_reloading])
	# Its normal reload.
	var pistol: WeaponData = Weapons.data(Weapons.Kind.PISTOL)
	one.weapon.in_magazine = 0
	one.wants_reload = true
	await physics_frames(1)
	one.wants_reload = false
	var reloading: bool = one.weapon.is_reloading
	await physics_frames(DownRules.steps(pistol.reload_time) + MARGIN_FRAMES)
	check(reloading and one.weapon.in_magazine == pistol.magazine_size,
		"b: the downed pistol reloads normally in %.1f s: began=%s, %d rounds" % [pistol.reload_time, reloading, one.weapon.in_magazine])
	# Up again: the rifle is back in hand.
	one.health.host_get_up(rules.revive_health)
	await physics_frames(SETTLE_FRAMES)
	check(one.weapon_kind == Weapons.Kind.RIFLE and one.weapon == rifle and is_equal_approx(one.health.health, rules.revive_health),
		"b: helped up, the rifle he had before is back in hand at %.0f health: kind %d, health %.0f" % [rules.revive_health, one.weapon_kind, one.health.health])
	one.queue_free()

	# A scope goes down with him.
	var sniper: Player = _player(Vector3(3.0, 0.05, 8.0), Weapons.Kind.SNIPER, Weapons.Kind.PISTOL)
	await physics_frames(SETTLE_FRAMES)
	sniper.wants_aim = true
	await physics_frames(SETTLE_FRAMES)
	var was_scoped: bool = sniper.is_scoped()
	_down(sniper)
	await physics_frames(SETTLE_FRAMES)
	check(was_scoped and not sniper.is_scoped(), "b: going down lowers the scope: before %s, after %s" % [was_scoped, sniper.is_scoped()])
	sniper.queue_free()
	await physics_frames(SETTLE_FRAMES)


## Shots of `one` with a fresh press every other step for long enough to fire
## GAP_SHOTS times: the steps between them.
func _shot_gaps(one: Player) -> Array[int]:
	var frames: Array[int] = []
	var record: Callable = func() -> void: frames.append(Engine.get_physics_frames())
	one.weapon.fired.connect(record)
	one.aim_at(one.head.global_position + Vector3(0.0, 50.0, -1.0))
	var limit: int = int(GAP_SHOTS * one.weapon.data.fire_interval * rules.fire_interval_scale * PHYSICS_FPS * 2.0) + PHYSICS_FPS
	for i in limit:
		if frames.size() >= GAP_SHOTS:
			break
		one.wants_fire = i % 2 == 0
		await physics_frames(1)
	one.wants_fire = false
	one.weapon.fired.disconnect(record)
	var gaps: Array[int] = []
	for i in range(1, frames.size()):
		gaps.append(frames[i] - frames[i - 1])
	return gaps


func _check_b_rate() -> void:
	var pistol: WeaponData = Weapons.data(Weapons.Kind.PISTOL)
	var one: Player = _player(Vector3(0.0, 0.05, 11.0))
	await physics_frames(SETTLE_FRAMES)
	var standing: Array[int] = await _shot_gaps(one)
	one.weapon.refill()
	_down(one)
	await physics_frames(int(Player.SWITCH_TIME * PHYSICS_FPS) + MARGIN_FRAMES)
	var downed: Array[int] = await _shot_gaps(one)
	var slow: int = DownRules.steps(pistol.fire_interval * rules.fire_interval_scale)
	check(standing.size() == GAP_SHOTS - 1 and standing.min() <= DownRules.steps(pistol.fire_interval) + 1,
		"j: standing, the pistol fires at its data file's %.2f s: gaps %s steps" % [pistol.fire_interval, standing])
	check(downed.size() == GAP_SHOTS - 1 and downed.min() >= slow - 1,
		"b: down, it fires %.1f times slower, %.2f s (%d steps) apart at least: gaps %s" % [rules.fire_interval_scale, pistol.fire_interval * rules.fire_interval_scale, slow, downed])
	one.health.host_get_up(rules.revive_health)
	await physics_frames(int(Player.SWITCH_TIME * PHYSICS_FPS) + MARGIN_FRAMES)
	one.weapon.refill()
	var again: Array[int] = await _shot_gaps(one)
	check(again.size() == GAP_SHOTS - 1 and again.min() <= DownRules.steps(pistol.fire_interval) + 1,
		"b: up again, the standing rate is back: gaps %s" % [again])
	one.queue_free()
	await physics_frames(SETTLE_FRAMES)


func _check_b_machete() -> void:
	# The machete carried instead of a pistol, the rifle in hand.
	for kinds: Array in [[Weapons.Kind.RIFLE, Weapons.Kind.MACHETE], [Weapons.Kind.MACHETE, Weapons.Kind.RIFLE]]:
		var one: Player = _player(Vector3(6.0, 0.05, 11.0), kinds[0], kinds[1])
		await physics_frames(SETTLE_FRAMES)
		var zombie: Zombie = _still_zombie(one.global_position + Vector3(0.0, 0.0, -1.5))
		var shots: Array[int] = [0, 0]
		for gun: Weapon in one.guns:
			gun.fired.connect(func() -> void: shots[0] += 1)
			gun.swung.connect(func(_hits: int) -> void: shots[1] += 1)
		_down(one)
		await physics_frames(int(Player.SWITCH_TIME * PHYSICS_FPS) + MARGIN_FRAMES)
		one.aim_at(zombie.global_position + Vector3.UP)
		for i in PHYSICS_FPS:
			one.wants_fire = i % 2 == 0
			await physics_frames(1)
		one.wants_fire = false
		check(shots[0] == 0 and shots[1] == 0 and one.weapon_kind == kinds[0],
			"b: down with the machete carried (%s in hand) he cannot attack: %d shots, %d swings, still holds kind %d" % [
				Weapons.NAMES[kinds[0]], shots[0], shots[1], one.weapon_kind])
		zombie.queue_free()
		one.queue_free()
		await physics_frames(SETTLE_FRAMES)


# --- Zombies: whom they chase ---------------------------------------------------

func _check_zombie_choice() -> void:
	var downed: Player = _player(Vector3(20.0, 0.05, 0.0))
	var standing: Player = _player(Vector3(20.0, 0.05, 10.0))
	await physics_frames(SETTLE_FRAMES)
	_down(downed)
	var zombie: Zombie = _still_zombie(Vector3(22.0, 0.05, 0.0))
	await physics_frames(SETTLE_FRAMES)
	var extra: float = rules.zombie_prefers_standing_by
	# The downed one 2 m off, the standing one further than 2 m + the extra.
	standing.global_position = zombie.global_position + Vector3(0.0, 0.0, 2.0 + extra + 1.0)
	check(zombie._find_nearest_player() == downed, "zombies: a downed player 2 m off is chased when the nearest standing one is %.1f m off" % (2.0 + extra + 1.0))
	# The standing one within the extra of the downed one: he is chosen.
	standing.global_position = zombie.global_position + Vector3(0.0, 0.0, 2.0 + extra - 0.5)
	check(zombie._find_nearest_player() == standing, "zombies: a standing player %.1f m off is chosen over a downed one 2 m off (extra %.1f m)" % [2.0 + extra - 0.5, extra])
	# Beside the downed one: never ignored.
	standing.global_position = downed.global_position + Vector3(0.0, 0.0, 1.0)
	check(zombie._find_nearest_player() == standing, "zombies: a standing player beside the downed one is chosen")
	# Alone, the downed one is still chased.
	standing.queue_free()
	await physics_frames(1)
	check(zombie._find_nearest_player() == downed, "zombies: a downed player alone is not safe: chosen")
	zombie.queue_free()
	downed.queue_free()
	await physics_frames(SETTLE_FRAMES)


# --- b on the host: the judge of a downed client's shots -------------------------

func _check_host_judges_downed_client() -> void:
	var main: Node3D = await _new_level()
	var pistol: WeaponData = Weapons.data(Weapons.Kind.PISTOL)
	var client: Player = main._create_player(CLIENT_ID, Vector3(4.0, 0.0, 4.0), 1, 0.0, Weapons.Kind.RIFLE, Weapons.Kind.PISTOL)
	await physics_frames(SETTLE_FRAMES)
	var interval_ms: float = pistol.fire_interval * 1000.0
	# j: standing, the pistol at its own rate is never refused.
	client.host_held(Weapons.Carry.SECONDARY)
	client.weapon.in_magazine = DEEP_MAGAZINE
	var clock: int = T0
	var accepted: int = 0
	for i in FLOOD_SHOTS:
		if client.host_fired(clock + roundi(i * interval_ms)):
			accepted += 1
	check(accepted == FLOOD_SHOTS, "j: standing, %d pistol shots at the data file's rate are all accepted: %d" % [FLOOD_SHOTS, accepted])
	client.host_held(Weapons.Carry.PRIMARY)
	_down(client)
	await physics_frames(SETTLE_FRAMES)
	check(client.weapon_kind == Weapons.Kind.PISTOL, "b: the host's copy of a downed client has the pistol in hand: %d" % client.weapon_kind)
	client.weapon.in_magazine = DEEP_MAGAZINE
	# The standing rate while down: refused beyond the bucket.
	clock += REST_MSEC * 10
	accepted = 0
	for i in FLOOD_SHOTS:
		if client.host_fired(clock + roundi(i * interval_ms)):
			accepted += 1
	var most: int = int(HitRules.BURST_EXTRA_SHOTS + 1.0 + FLOOD_SHOTS * interval_ms / (interval_ms * rules.fire_interval_scale)) + 1
	check(accepted <= most and accepted < FLOOD_SHOTS,
		"b: a modified downed client firing at the standing rate: %d of %d accepted, at most %d (the bucket and the slower refill)" % [accepted, FLOOD_SHOTS, most])
	# The slower rate itself: all accepted.
	clock += REST_MSEC * 10
	accepted = 0
	for i in FLOOD_SHOTS:
		if client.host_fired(clock + roundi(i * interval_ms * rules.fire_interval_scale)):
			accepted += 1
	check(accepted == FLOOD_SHOTS, "b: at the downed rate every shot is accepted: %d of %d" % [accepted, FLOOD_SHOTS])
	await _free_level(main)

	# A downed client whose secondary is the machete: no shot and no blade hit.
	main = await _new_level()
	var cutter: Player = main._create_player(CLIENT_ID, Vector3(4.0, 0.0, 4.0), 1, 0.0, Weapons.Kind.MACHETE, Weapons.Kind.RIFLE)
	await physics_frames(SETTLE_FRAMES)
	var zombie: Zombie = main.spawner.spawn_at(Vector3(4.0, 0.0, 2.5))
	zombie.move_speed = 0.0
	zombie.attack_damage = 0.0
	await physics_frames(SETTLE_FRAMES)
	var number: int = int(String(zombie.name).trim_prefix("Z"))
	var health: Health = Health.find_on(zombie)
	_down(cutter)
	await physics_frames(SETTLE_FRAMES)
	var before: float = health.health
	var cut: bool = main.spawner.host_apply_hit(CLIENT_ID, number, T0 + REST_MSEC)
	var switched: bool = cutter.host_held(Weapons.Carry.PRIMARY)
	check(not switched and cutter.weapon_kind == Weapons.Kind.MACHETE,
		"b: the host refuses a downed client's change of weapon: changed=%s, kind %d" % [switched, cutter.weapon_kind])
	# The rifle in hand all the same (as if it had been): its shot is refused too.
	cutter.hold(Weapons.Carry.PRIMARY)
	var shot: bool = cutter.host_fired(T0 + 2 * REST_MSEC)
	check(not cut and not shot and health.health == before,
		"b: a downed client with no pistol: its blade hit (%s) and a rifle shot (%s) are refused, health %.0f of %.0f" % [cut, shot, health.health, before])
	await _free_level(main)


# --- e. The run fails when nobody stands -----------------------------------------

func _check_e_run_failed() -> void:
	var main: Node3D = await _new_level()
	var me: Player = main.player
	var other: Player = main._create_player(CLIENT_ID, main.player_spawns[1], 1)
	await physics_frames(SETTLE_FRAMES)
	_down(me)
	await physics_frames(SETTLE_FRAMES)
	check(me.is_down() and not main.can_restart() and main.spawner.enabled and not main.hud.message_label.visible,
		"e: one standing player keeps the run going: down=%s, can restart=%s, spawning=%s" % [me.is_down(), main.can_restart(), main.spawner.enabled])
	check(main.hud.down_label.visible and main.hud.down_label.text.contains("DOWN"),
		"e: the owner sees his DOWN state: '%s'" % main.hud.down_label.text.replace("\n", " | "))
	_down(other)
	await physics_frames(SETTLE_FRAMES)
	check(not me.is_alive() and not other.is_alive() and main.can_restart() and not main.spawner.enabled,
		"e: everyone down: the run has failed, shown as everyone dead: dead %s/%s, can restart=%s, spawning=%s" % [
			not me.is_alive(), not other.is_alive(), main.can_restart(), main.spawner.enabled])
	check(main.hud.message_label.visible and main.hud.message_label.text.contains("Press Enter to restart") and not main.hud.down_label.visible,
		"e: with today's message: '%s'" % main.hud.message_label.text.replace("\n", " | "))
	main.restart_round()
	await physics_frames(SETTLE_FRAMES)
	check(me.is_standing() and other.is_standing() and me.health.health == me.health.max_health and other.health.health == other.health.max_health,
		"e: a restart stands everyone up at full health: %s/%s, %.0f/%.0f" % [me.is_standing(), other.is_standing(), me.health.health, other.health.health])
	# A wave's end treats a downed player as today's rule treats the dead.
	_down(other)
	main._on_wave_finished(1)
	await physics_frames(SETTLE_FRAMES)
	check(other.is_standing() and other.health.health == other.health.max_health,
		"e: a wave's end stands a downed player up at full health, as it brings the dead back: %s, %.0f" % [other.is_standing(), other.health.health])
	await _free_level(main)

	# Alone: going down ends the run at once.
	main = await _new_level()
	_down(main.player)
	await physics_frames(SETTLE_FRAMES)
	check(not main.player.is_alive() and main.can_restart() and main.hud.message_label.text.begins_with("You died"),
		"e: alone, going down ends the run: alive=%s, message '%s'" % [main.player.is_alive(), main.hud.message_label.text.replace("\n", " | ")])
	await _free_level(main)
