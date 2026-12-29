extends TestCase
## Med kits and ammunition boxes, on the host, without a network: the
## pickups laid in the street (scripts/pickups.gd), what a player carries
## (scripts/player.gd), a kit's heal as a kind of the help act
## (scripts/help_acts.gd), the use action's priority (scripts/main.gd) and
## the bots (scripts/bot_brain.gd). Every number is read from the level's
## data file, never written here. The two-machine side is
## tests/net/pickups_driver.gd.
##
## What it pins (letters as in the task's guarantees):
##   a. no --difficulty: nobody carries a kit, no pickup is laid in the city
##      or the room, and the safe room gives none.
##   b. a kit heals a faced, hurt, standing teammate in reach by the level's
##      amount after the full hold, and is spent; letting go, moving out of
##      reach, turning away, the helper going down or dying, the target going
##      down, dying or reaching full health another way each cancel it, and
##      spend nothing and heal nothing.
##   c. the use action's priority, each boundary: a downed teammate, then a
##      door, then a faced hurt teammate, then oneself; a self-heal works
##      alone; the host refuses a self-heal hold with a door in reach; a kit
##      does not stand a downed player up (the revive does, and the kit stays).
##   d. no kit, no heal (a teammate or oneself); one kit cannot heal twice
##      (fifty holds in one step, a second hold during a heal under way).
##   e. holding the use action takes a kit (two players holding on one kit in
##      the same physics steps: exactly one has it); a player carrying one,
##      and a downed one, are refused and it stays; the HUD shows the kit
##      carried. (Moved from walking over it: tests/test_pickup_hold.gd
##      shows walking over takes nothing.)
##   f. a pile's use tops up each counted gun by the level's share, capped, on
##      the host's count (and marks the owner to be told), and the pile
##      stays; refused (nothing given, nothing spent) for a player with
##      nothing to gain, a bot, a downed player; an endless pistol is
##      untouched and a player whose only gun short is endless is refused.
##   g. the same seed lays the same pickups; each on a street square of the
##      route (never the start), clear of its edges; counts match the level;
##      spread along the route by the stated rule; on a built map none is
##      inside anything solid and each is on the walkable-area map.
##   i. a restart puts back every pickup and the starting kits; a new section
##      through the safe room lays new pickups and gives a kit to whoever has
##      none (and no second one).
##   j. bots: a hurt bot heals itself; a bot heals a badly hurt teammate; a
##      bot goes to a kit near it and takes it by holding the use intent when
##      nobody nearer needs it, and not when somebody does; a bot's kit goes
##      where it means it to (itself, not a
##      mildly hurt teammate in front of it; the badly hurt teammate it went
##      to, not a mildly hurt one nearer in front of it).
##   k. a heal under way when the section completes ends without spending
##      the kit or healing, and a hold arriving afterwards starts nothing.
## Side effects: builds test-room and city levels and frees them; sets
## Net.level, Net.difficulty and the seed for a while and puts them back.

const PHYSICS_FPS: int = 60
const SETTLE_FRAMES: int = 3
const MARGIN_FRAMES: int = 4
## Made-up client machines whose players the host keeps.
const MATE_ID: int = 71
const HELPER_ID: int = 72
const OTHER_ID: int = 73
const FOURTH_ID: int = 74
## Metres apart: in reach (inside DownRules.help_reach), and beyond it.
const NEAR: float = 1.2
const FAR_OFF: float = 1.0
## Hit points taken off a player who is to be "hurt" (leaves 30 of 100).
const HURT: float = 70.0
## Steps a hold runs before something is done to it in the cancel checks.
const PART_STEPS: int = 60
const FLOOD: int = 50
## A run seed with a safe room (as tests/test_help_acts.gd), and seeds for
## the placement sweep.
const SEED: int = 99
const SWEEP_SEEDS: Array[int] = [1, 2, 3, 7, 11, 42, 99, 123, 777, 2024, 31337, 424242, 9001, 5555, 8080, 65535, 100000, 271828, 314159, 1234567]
## Seconds this test holds a completed section before the next loads.
const TEST_PAUSE: float = 30.0
## Physics steps for the walkable-area map to come into use, at most.
const NAV_FRAMES: int = 240
## Metres a pickup may be from the walkable-area map's nearest point.
const NAV_SLACK: float = 0.3
## Metres from a pickup's middle checked for anything solid.
const SOLID_PROBE: float = 0.3
## Where the room checks stand: clear of the room's crates.
const SPOT := Vector3(0.0, 0.05, 3.0)
## Seconds given to a bot to heal itself, to walk to and heal a teammate,
## to walk to a kit (the hold that takes it is added: _bot_kit_frames).
const BOT_SELF_SECONDS: float = 6.0
const BOT_OTHER_SECONDS: float = 12.0
const BOT_KIT_SECONDS: float = 8.0
## Metres from a bot a kit is laid (inside the bots' range), and where a
## player who needs it stands (nearer).
const BOT_KIT_GAP: float = 6.0
const NEEDY_GAP: float = 2.5
## A badly hurt teammate's health for the bot checks (below the bots' line).
const BADLY_HURT_HEALTH: float = 30.0
## Health of a teammate hurt, but not badly enough for a bot to go to him
## (above BotBrain.HEAL_OTHER_BELOW), and where (from SPOT) one stands near
## the badly hurt teammate: nearer to where the bot stops, and in front of it.
const MILD_HURT_HEALTH: float = 90.0
const MILD_BESIDE := Vector3(5.6, 0.0, 0.3)

var _completed: Array[int] = [0]


func run() -> void:
	var saved_level: Net.Level = Net.level
	var saved: Array[int] = [Net.difficulty, Net.forced_seed, Net.wanted_weapon, Net.wanted_primary, Net.wanted_secondary]
	var saved_room: bool = Net.room_pickups
	Net.wanted_weapon = Weapons.Kind.PISTOL
	Net.wanted_primary = Weapons.Kind.RIFLE
	Net.wanted_secondary = Weapons.Kind.PISTOL
	Net.room_pickups = false
	await _check_a_baseline()
	await _check_b_heal_teammate()
	await _check_c_priority_room()
	await _check_c_priority_city()
	await _check_d_no_kit_no_twice()
	await _check_e_walk_over()
	await _check_f_box()
	_check_g_plans()
	await _check_g_built()
	await _check_i_restart_and_safe_room()
	await _check_j_bots()
	await _check_k_section_end()
	Net.level = saved_level
	Net.difficulty = saved[0]
	Net.forced_seed = saved[1]
	Net.wanted_weapon = saved[2]
	Net.wanted_primary = saved[3]
	Net.wanted_secondary = saved[4]
	Net.room_pickups = saved_room
	Net.begin_section(0, 0, Sections.DEFAULT_COUNT)
	HitRules.reset()


# --- Helpers --------------------------------------------------------------------

## A level on difficulty `level`: the test room, or the city of SEED.
func _new_level(level: int, city: bool = false) -> Node3D:
	Net.difficulty = level
	HitRules.reset()
	if city:
		Net.level = Net.Level.CITY
		Net.forced_seed = SEED
		Net.begin_section(SEED, 0, 2)
	else:
		Net.level = Net.Level.ROOM
	var main: Node3D = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	main.spawner.max_alive = 0
	if city:
		main.section_pause = TEST_PAUSE
		await physics_frames(int(main.SECTION_SETTLE * PHYSICS_FPS) + SETTLE_FRAMES)
	else:
		await physics_frames(SETTLE_FRAMES)
	main.player.reads_input = false
	_completed[0] = 0
	main.help.heal_completed.connect(func(_helper: Player, _target: Player) -> void: _completed[0] += 1)
	return main


func _free_level(main: Node3D) -> void:
	main.queue_free()
	await physics_frames(SETTLE_FRAMES)
	Net.difficulty = Difficulties.BASELINE
	Net.level = Net.Level.ROOM


## Puts `one` at `at`; a remote copy also stops gliding back to where it was.
func _place(one: Player, at: Vector3) -> void:
	one.global_position = at
	one.velocity = Vector3.ZERO
	one._net_position = at


## Turns `one` to face `at` (a remote copy keeps facing so).
func _face(one: Player, at: Vector3) -> void:
	var to: Vector3 = at - one.global_position
	one.rotation.y = atan2(-to.x, -to.z)
	one._net_yaw = one.rotation.y


func _down(one: Player) -> void:
	one.health.apply_damage(one.health.health)


## Back to full health and standing, then `HURT` taken off.
func _hurt(one: Player) -> void:
	one.health.reset()
	one.health.apply_damage(HURT)


## Steps until `cond` is true (at most `limit`), or -1.
func _steps_until(cond: Callable, limit: int) -> int:
	for i in limit:
		if cond.call():
			return i
		await physics_frames(1)
	return -1 if not cond.call() else limit


func _hurt_health() -> float:
	return 100.0 - HURT


func _healed_health() -> float:
	return minf(_hurt_health() + Difficulties.current().kit_heal_amount, 100.0)


# --- a. No --difficulty: nothing new -------------------------------------------

func _check_a_baseline() -> void:
	var main: Node3D = await _new_level(Difficulties.BASELINE, true)
	var bot: Player = main._create_player(Net.bot_id(1), main.player_spawns[1], 1, INF, main.BOT_WEAPON, main.BOT_OTHER)
	var mate: Player = main._create_player(MATE_ID, main.player_spawns[2], 2)
	await physics_frames(SETTLE_FRAMES)
	check(main.pickups.count() == 0, "a: no --difficulty: no pickup is laid in the city: %d" % main.pickups.count())
	check(main.player.med_kits == 0 and bot.med_kits == 0 and mate.med_kits == 0,
		"a: nobody carries a kit: own %d, bot %d, client %d" % [main.player.med_kits, bot.med_kits, mate.med_kits])
	check(not main.hud.med_kit_label.visible, "a: the HUD shows no kit")
	main.load_section(1)
	await physics_frames(SETTLE_FRAMES)
	check(Net.section == 1 and main.pickups.count() == 0 and main.player.med_kits == 0 and bot.med_kits == 0 and mate.med_kits == 0,
		"a: through the safe room: still no pickup and no kit: section %d, %d pickups, kits %d/%d/%d" % [Net.section, main.pickups.count(), main.player.med_kits, bot.med_kits, mate.med_kits])
	_hurt(main.player)
	await physics_frames(SETTLE_FRAMES)
	check(main.use_choice(main.player)[0] == main.UseAct.NONE and main.hud.prompt_label.text == "",
		"a: hurt with no kit and nothing in reach, the use action offers nothing: %s, '%s'" % [main.use_choice(main.player), main.hud.prompt_label.text])
	await _free_level(main)
	main = await _new_level(Difficulties.BASELINE)
	check(main.pickups.count() == 0, "a: none in the test room either: %d" % main.pickups.count())
	await _free_level(main)


# --- b. A kit on a teammate, and what cancels it --------------------------------

func _check_b_heal_teammate() -> void:
	var main: Node3D = await _new_level(Difficulties.Level.NORMAL)
	var data: DifficultyData = Difficulties.current()
	var acts: HelpActs = main.help
	var me: Player = main.player
	var mate: Player = main._create_player(MATE_ID, Vector3.ZERO, 1)
	await physics_frames(SETTLE_FRAMES)
	check(me.med_kits == data.starting_kits and mate.med_kits == data.starting_kits and data.starting_kits == 1,
		"b: (setup) on normal everyone starts with %d kit: own %d, client %d" % [data.starting_kits, me.med_kits, mate.med_kits])
	_place(me, SPOT)
	_place(mate, SPOT + Vector3(NEAR, 0.0, 0.0))
	_face(me, mate.global_position)
	_hurt(mate)
	await physics_frames(SETTLE_FRAMES)
	var choice: Array = main.use_choice(me)
	check(choice[0] == main.UseAct.HEAL and choice[1] == mate, "b: facing a hurt teammate in reach with a kit, the use action heals him: %s" % [choice])
	check(main.hud.prompt_label.text == main.PROMPT_HEAL % [GameInput.action_binding_name("use"), mate.display_name()],
		"b: the HUD offers it with the use action's binding: '%s'" % main.hud.prompt_label.text)
	me.wants_use = true
	await physics_frames(1)
	var first_line: String = main.hud.help_label.text
	var first_shown: bool = main.hud.help_bar.visible
	var steps: int = await _steps_until(func() -> bool: return mate.health.health > _hurt_health(), data.kit_heal_steps() + PHYSICS_FPS)
	me.wants_use = false
	check(first_shown and first_line == main.HEALING_TEXT % mate.display_name(), "b: from the hold's first frame the HUD says what it does: bar %s, '%s'" % [first_shown, first_line])
	check(steps >= data.kit_heal_steps() - 2 and steps <= data.kit_heal_steps() + MARGIN_FRAMES,
		"b: the full hold heals him after %.1f s (%d steps), not sooner: %d steps" % [data.kit_heal_seconds, data.kit_heal_steps(), steps])
	check(is_equal_approx(mate.health.health, _healed_health()) and me.med_kits == 0 and _completed[0] == 1,
		"b: by the kit's %.0f (to %.0f), and the kit is spent: health %.0f, kits %d, heals completed %d" % [data.kit_heal_amount, _healed_health(), mate.health.health, me.med_kits, _completed[0]])
	await physics_frames(SETTLE_FRAMES)
	# The helper from here on is a client's player on the host (host_hold is
	# what its request does), so its fate can be chosen.
	var helper: Player = main._create_player(HELPER_ID, Vector3.ZERO, 2)
	await physics_frames(SETTLE_FRAMES)
	_place(me, Vector3(-10.0, 0.05, 10.0))
	var at: Vector3 = SPOT + Vector3(0.0, 0.0, 3.0)
	var setup: Callable = func() -> void:
		if not helper.is_standing():
			helper.health.reset()
		_hurt(mate)
		helper.host_set_med_kits(1)
		_place(helper, at)
		_place(mate, at + Vector3(NEAR, 0.0, 0.0))
		_face(helper, mate.global_position)
	await _cancel_case(main, helper, mate, setup, "lets go", func() -> void: acts.host_hold(helper, 0))
	# Straight back, still facing him: only the reach can cancel it.
	await _cancel_case(main, helper, mate, setup, "moves out of reach",
		func() -> void: _place(helper, mate.global_position - Vector3(DownRules.current().help_reach + FAR_OFF, 0.0, 0.0)))
	await _cancel_case(main, helper, mate, setup, "turns away", func() -> void:
		helper.rotation.y += PI
		helper._net_yaw = helper.rotation.y)
	await _cancel_case(main, helper, mate, setup, "goes down", func() -> void: _down(helper))
	await _cancel_case(main, helper, mate, setup, "dies", func() -> void: helper.health.kill())
	await _cancel_case(main, helper, mate, setup, "sees the target go down", func() -> void: _down(mate), false)
	await _cancel_case(main, helper, mate, setup, "sees the target die", func() -> void: mate.health.kill(), false)
	await _cancel_case(main, helper, mate, setup, "sees the target reach full health another way", func() -> void: mate.health.heal(100.0), false)
	acts.host_hold(helper, 0)
	await _free_level(main)


## One cancelling condition: a heal runs PART_STEPS, `cancel` is done, and
## the heal must be gone (a hold on a teammate who went down goes on as the
## revive, which is what the use action now means) with the kit kept and
## (when `health_kept`) the target's health as it was.
func _cancel_case(main: Node3D, helper: Player, target: Player, setup: Callable, what: String, cancel: Callable, health_kept: bool = true) -> void:
	var acts: HelpActs = main.help
	setup.call()
	await physics_frames(SETTLE_FRAMES)
	var completed: int = _completed[0]
	acts.host_hold(helper, target.peer_id)
	await physics_frames(PART_STEPS)
	var running: bool = acts.kind_of(helper) == HelpActs.Kind.HEAL and acts.target_of(helper) == target
	var had: float = target.health.health
	cancel.call()
	await physics_frames(1)
	var gone: bool = acts.kind_of(helper) != HelpActs.Kind.HEAL
	check(running and gone and helper.med_kits == 1 and _completed[0] == completed and (not health_kept or is_equal_approx(target.health.health, had)),
		"b: a heal whose helper %s after %d steps is cancelled, spending nothing and healing nothing: running %s, gone %s, kits %d, completed +%d, health %.0f (was %.0f)" % [
			what, PART_STEPS, running, gone, helper.med_kits, _completed[0] - completed, target.health.health, had])
	acts.host_hold(helper, 0)
	await physics_frames(1)


# --- c. The use action's priority -------------------------------------------------

func _check_c_priority_room() -> void:
	var main: Node3D = await _new_level(Difficulties.Level.NORMAL)
	var data: DifficultyData = Difficulties.current()
	var me: Player = main.player
	_place(me, SPOT)
	await physics_frames(SETTLE_FRAMES)
	check(main.use_choice(me)[0] == main.UseAct.NONE and main.hud.prompt_label.text == "",
		"c: at full health with a kit and nobody near, the use action offers nothing: %s, '%s'" % [main.use_choice(me), main.hud.prompt_label.text])
	_hurt(me)
	await physics_frames(SETTLE_FRAMES)
	check(main.use_choice(me)[0] == main.UseAct.HEAL_SELF and main.hud.prompt_label.text == main.PROMPT_HEAL_SELF % GameInput.action_binding_name("use"),
		"c: hurt, with a kit and nothing else in reach, it heals yourself: %s, '%s'" % [main.use_choice(me), main.hud.prompt_label.text])
	me.wants_use = true
	await physics_frames(1)
	var first_line: String = main.hud.help_label.text
	var steps: int = await _steps_until(func() -> bool: return me.health.health > _hurt_health(), data.kit_heal_steps() + PHYSICS_FPS)
	me.wants_use = false
	check(first_line == main.HEALING_SELF_TEXT, "c: from its first frame the HUD says '%s': '%s'" % [main.HEALING_SELF_TEXT, first_line])
	check(steps >= data.kit_heal_steps() - 2 and steps <= data.kit_heal_steps() + MARGIN_FRAMES and is_equal_approx(me.health.health, _healed_health()) and me.med_kits == 0,
		"c: the full hold heals yourself by the kit's amount and spends it: %d steps (%d), health %.0f, kits %d" % [steps, data.kit_heal_steps(), me.health.health, me.med_kits])
	await physics_frames(SETTLE_FRAMES)
	_hurt(me)
	await physics_frames(SETTLE_FRAMES)
	check(main.use_choice(me)[0] == main.UseAct.NONE and main.hud.prompt_label.text == "",
		"c: with no kit left, hurt, the use action offers nothing: %s, '%s'" % [main.use_choice(me), main.hud.prompt_label.text])
	# A kit does not stand a downed teammate up: the revive does, free.
	me.host_set_med_kits(1)
	var mate: Player = main._create_player(MATE_ID, Vector3.ZERO, 1)
	await physics_frames(SETTLE_FRAMES)
	_place(mate, SPOT + Vector3(NEAR, 0.0, 0.0))
	_face(me, mate.global_position)
	_down(mate)
	await physics_frames(SETTLE_FRAMES)
	check(main.use_choice(me)[0] == main.UseAct.REVIVE, "c: a downed teammate in reach comes first, kit or not: %s" % [main.use_choice(me)])
	me.wants_use = true
	await physics_frames(SETTLE_FRAMES)
	var kind: int = main.help.kind_of(me)
	await _steps_until(func() -> bool: return mate.is_standing(), DownRules.current().revive_steps() + PHYSICS_FPS)
	me.wants_use = false
	check(kind == HelpActs.Kind.REVIVE and mate.is_standing() and is_equal_approx(mate.health.health, DownRules.current().revive_health) and me.med_kits == 1,
		"c: holding use on him is the revive, and the kit is kept: kind %d, up %s, health %.0f, kits %d" % [kind, mate.is_standing(), mate.health.health, me.med_kits])
	await _free_level(main)


func _check_c_priority_city() -> void:
	var main: Node3D = await _new_level(Difficulties.Level.NORMAL, true)
	var me: Player = main.player
	var room: SafeRoom = main.city.safe_room
	var mate: Player = main._create_player(MATE_ID, main.player_spawns[1], 1)
	var downed: Player = main._create_player(OTHER_ID, main.player_spawns[2], 2)
	await physics_frames(SETTLE_FRAMES)
	room.host_set_closed(true)
	var out: Vector3 = room.global_transform.basis.z
	var side: Vector3 = room.global_transform.basis.x
	var door: Vector3 = room.door_position()
	var inside_reach: Vector3 = door + out * (SafeRoom.USE_RANGE - 0.5) + Vector3(0.0, 0.05, 0.0)
	var outside_reach: Vector3 = door + out * (SafeRoom.USE_RANGE + 0.3) + Vector3(0.0, 0.05, 0.0)
	_hurt(me)
	_hurt(mate)
	_place(me, inside_reach)
	_place(mate, inside_reach + side * NEAR)
	_place(downed, inside_reach - side * NEAR)
	_face(me, mate.global_position)
	_down(downed)
	await physics_frames(SETTLE_FRAMES)
	var choice: Array = main.use_choice(me)
	check(choice[0] == main.UseAct.REVIVE and choice[1] == downed,
		"c: a downed teammate, a door, a faced hurt teammate and oneself all in reach: the revive wins: %s" % [choice])
	downed.health.host_get_up(DownRules.current().revive_health)
	_place(downed, main.player_spawns[2])
	await physics_frames(SETTLE_FRAMES)
	choice = main.use_choice(me)
	check(choice[0] == main.UseAct.DOOR, "c: with nobody down, the door wins over a faced hurt teammate and oneself: %s" % [choice])
	_place(me, outside_reach)
	_place(mate, outside_reach + out * NEAR)
	_face(me, mate.global_position)
	await physics_frames(SETTLE_FRAMES)
	choice = main.use_choice(me)
	check(choice[0] == main.UseAct.HEAL and choice[1] == mate and not room.in_use_range(me.global_position),
		"c: the door just out of reach (%.1f m): the faced hurt teammate wins over oneself: %s" % [SafeRoom.USE_RANGE + 0.3, choice])
	_face(me, me.global_position - out)
	await physics_frames(SETTLE_FRAMES)
	choice = main.use_choice(me)
	check(choice[0] == main.UseAct.HEAL_SELF, "c: turned away from him, it heals yourself: %s" % [choice])
	_place(mate, main.player_spawns[1])
	_place(me, inside_reach)
	await physics_frames(SETTLE_FRAMES)
	check(main.use_choice(me)[0] == main.UseAct.DOOR, "c: hurt with a kit, %.1f m from the door: the door: %s" % [SafeRoom.USE_RANGE - 0.5, main.use_choice(me)])
	_place(me, outside_reach)
	await physics_frames(SETTLE_FRAMES)
	check(main.use_choice(me)[0] == main.UseAct.HEAL_SELF, "c: %.1f m from it: yourself: %s" % [SafeRoom.USE_RANGE + 0.3, main.use_choice(me)])
	# The host's own check: a self-heal hold with a door in reach does nothing.
	mate.host_set_med_kits(1)
	_place(mate, inside_reach)
	await physics_frames(SETTLE_FRAMES)
	var had: float = mate.health.health
	main.help.host_hold(mate, mate.peer_id)
	await physics_frames(Difficulties.current().kit_heal_steps() + MARGIN_FRAMES)
	check(main.help.target_of(mate) == null and mate.med_kits == 1 and is_equal_approx(mate.health.health, had),
		"c: the host refuses a self-heal hold with a door in reach: act %s, kits %d, health %.0f" % [main.help.target_of(mate), mate.med_kits, mate.health.health])
	main.help.host_hold(mate, 0)
	await _free_level(main)


# --- d. No kit, no heal; one kit, one heal --------------------------------------

func _check_d_no_kit_no_twice() -> void:
	var main: Node3D = await _new_level(Difficulties.Level.NORMAL)
	var data: DifficultyData = Difficulties.current()
	var acts: HelpActs = main.help
	var helper: Player = main._create_player(HELPER_ID, Vector3.ZERO, 1)
	var mate: Player = main._create_player(MATE_ID, Vector3.ZERO, 2)
	var other: Player = main._create_player(OTHER_ID, Vector3.ZERO, 3)
	await physics_frames(SETTLE_FRAMES)
	_place(main.player, Vector3(-10.0, 0.05, 10.0))
	_place(helper, SPOT)
	_place(mate, SPOT + Vector3(NEAR, 0.0, 0.0))
	_place(other, SPOT + Vector3(NEAR * 0.7, 0.0, -NEAR * 0.7))
	_face(helper, mate.global_position)
	_hurt(mate)
	_hurt(helper)
	helper.host_set_med_kits(0)
	await physics_frames(SETTLE_FRAMES)
	acts.host_hold(helper, mate.peer_id)
	await physics_frames(data.kit_heal_steps() + MARGIN_FRAMES)
	check(acts.kind_of(helper) == -1 and is_equal_approx(mate.health.health, _hurt_health()),
		"d: no kit on the host: a hold on a faced hurt teammate starts nothing in %d steps: kind %d, health %.0f" % [data.kit_heal_steps(), acts.kind_of(helper), mate.health.health])
	acts.host_hold(helper, helper.peer_id)
	await physics_frames(data.kit_heal_steps() + MARGIN_FRAMES)
	check(acts.kind_of(helper) == -1 and is_equal_approx(helper.health.health, _hurt_health()),
		"d: nor a hold on oneself: kind %d, health %.0f" % [acts.kind_of(helper), helper.health.health])
	acts.host_hold(helper, 0)
	await physics_frames(1)
	# One kit, fifty holds in one step: one heal.
	helper.host_set_med_kits(1)
	for i in FLOOD:
		acts.host_hold(helper, mate.peer_id)
	await physics_frames(PART_STEPS)
	var got: int = acts.steps_of(helper)
	check(got <= PART_STEPS and got >= PART_STEPS - 2, "d: %d holds in one step count as one: %d steps after %d" % [FLOOD, got, PART_STEPS])
	await _steps_until(func() -> bool: return acts.target_of(helper) == null, data.kit_heal_steps())
	await physics_frames(SETTLE_FRAMES)
	check(is_equal_approx(mate.health.health, _healed_health()) and helper.med_kits == 0 and _completed[0] == 1,
		"d: one heal, the kit spent once: health %.0f, kits %d, completed %d" % [mate.health.health, helper.med_kits, _completed[0]])
	_hurt(mate)
	await physics_frames(data.kit_heal_steps() + MARGIN_FRAMES)
	check(is_equal_approx(mate.health.health, _hurt_health()) and _completed[0] == 1 and helper.med_kits == 0,
		"d: still holding, the spent kit cannot heal him again: health %.0f, completed %d" % [mate.health.health, _completed[0]])
	acts.host_hold(helper, 0)
	await physics_frames(1)
	# A second hold during a heal under way: the first is dropped, one heal in all.
	helper.host_set_med_kits(1)
	_hurt(other)
	_face(helper, (mate.global_position + other.global_position) / 2.0)
	acts.host_hold(helper, mate.peer_id)
	await physics_frames(PART_STEPS)
	acts.host_hold(helper, other.peer_id)
	await physics_frames(1)
	check(acts.target_of(helper) == other and acts.steps_of(helper) <= 1,
		"d: a hold on another during a heal drops the first and starts again: target %s, %d steps" % [acts.target_of(helper), acts.steps_of(helper)])
	await physics_frames(data.kit_heal_steps() + MARGIN_FRAMES)
	acts.host_hold(helper, mate.peer_id)
	await physics_frames(data.kit_heal_steps() + MARGIN_FRAMES)
	check(is_equal_approx(other.health.health, _healed_health()) and is_equal_approx(mate.health.health, _hurt_health()) and helper.med_kits == 0 and _completed[0] == 2,
		"d: one kit healed one of the two: other %.0f, first %.0f, kits %d, completed %d (1 before)" % [other.health.health, mate.health.health, helper.med_kits, _completed[0]])
	acts.host_hold(helper, 0)
	await _free_level(main)


# --- e. Walking over a kit -----------------------------------------------------------

func _check_e_walk_over() -> void:
	var main: Node3D = await _new_level(Difficulties.Level.NORMAL)
	var pickups: Pickups = main.pickups
	var me: Player = main.player
	var a: Player = main._create_player(MATE_ID, Vector3.ZERO, 1)
	var b: Player = main._create_player(OTHER_ID, Vector3.ZERO, 2)
	await physics_frames(SETTLE_FRAMES)
	var takes: Array[Array] = []
	pickups.picked_up.connect(func(kind: int, by: Player, at: Vector3) -> void: takes.append([kind, by, at, by.global_position]))
	a.host_set_med_kits(0)
	b.host_set_med_kits(0)
	_place(me, Vector3(-10.0, 0.05, 10.0))
	var kit_at: Vector3 = SPOT
	_place(a, kit_at + Vector3(-0.4, 0.05, 0.0))
	_place(b, kit_at + Vector3(0.4, 0.05, 0.0))
	pickups.host_place_at(Pickups.Kind.MED_KIT, kit_at)
	_face(a, kit_at)
	_face(b, kit_at)
	await physics_frames(SETTLE_FRAMES)
	main.help.host_hold_take(a)
	main.help.host_hold_take(b)
	await physics_frames(_take_steps() + MARGIN_FRAMES)
	main.help.host_hold(a, 0)
	main.help.host_hold(b, 0)
	await physics_frames(1)
	check(pickups.count() == 0 and a.med_kits + b.med_kits == 1 and takes.size() == 1,
		"e: two players holding the use action on a kit in the same steps: exactly one has it: %d and %d, %d left, %d taken" % [a.med_kits, b.med_kits, pickups.count(), takes.size()])
	# A player already carrying one is refused.
	var full: Player = a if a.med_kits == 1 else b
	var empty: Player = b if full == a else a
	_place(empty, Vector3(10.0, 0.05, 10.0))
	pickups.host_place_at(Pickups.Kind.MED_KIT, full.global_position - Vector3(0.0, 0.05, 0.0))
	await _hold_take(main, full)
	check(pickups.count() == 1 and full.med_kits == Player.MAX_MED_KITS, "e: a player already carrying %d is refused: %d left, he has %d" % [Player.MAX_MED_KITS, pickups.count(), full.med_kits])
	# A downed player takes nothing.
	_place(full, Vector3(10.0, 0.05, -2.0))
	_place(empty, pickups.items()[0][2] + Vector3(0.0, 0.05, 0.0))
	_down(empty)
	await _hold_take(main, empty)
	check(pickups.count() == 1 and empty.med_kits == 0, "e: a downed player lying on it and holding takes nothing: %d left, he has %d" % [pickups.count(), empty.med_kits])
	empty.health.host_get_up(DownRules.current().revive_health)
	_place(empty, Vector3(10.0, 0.05, 2.0))
	# The host's own player, by its use intent, in reach and facing it.
	me.host_set_med_kits(0)
	var target: Vector3 = pickups.items()[0][2]
	_place(me, target + Vector3(0.0, 0.05, Pickups.REACH * 0.5))
	_face(me, target + Vector3(0.0, 0.05, 0.0))
	await physics_frames(SETTLE_FRAMES)
	check(not main.hud.med_kit_label.visible, "e: (setup) carrying none, the HUD shows no kit")
	takes.clear()
	me.wants_use = true
	await _steps_until(func() -> bool: return me.med_kits == 1, _take_steps() + PHYSICS_FPS)
	me.wants_use = false
	check(me.med_kits == 1 and pickups.count() == 0 and takes.size() == 1 and takes[0][0] == Pickups.Kind.MED_KIT and takes[0][1] == me,
		"e: holding the use action %.1f m from it takes it: kits %d, %d left, %d taken" % [Pickups.REACH * 0.5, me.med_kits, pickups.count(), takes.size()])
	check(main.hud.med_kit_label.visible and main.hud.med_kit_label.text == main.hud.MED_KIT_TEXT,
		"e: the HUD shows the kit carried: %s '%s'" % [main.hud.med_kit_label.visible, main.hud.med_kit_label.text])
	await _free_level(main)


## Physics steps of the hold that takes a pickup on the level in play.
func _take_steps() -> int:
	return Difficulties.current().pickup_steps()


## `one` (a player the host keeps) holds the use action to take a pickup for
## the full time and a margin, then lets go.
func _hold_take(main: Node3D, one: Player) -> void:
	await physics_frames(SETTLE_FRAMES)
	main.help.host_hold_take(one)
	await physics_frames(_take_steps() + MARGIN_FRAMES)
	main.help.host_hold(one, 0)
	await physics_frames(1)


# --- f. Ammunition piles -----------------------------------------------------------

func _spares(one: Player) -> Array[int]:
	return [one.guns[Weapons.Carry.SECONDARY].in_reserve, one.guns[Weapons.Carry.PRIMARY].in_reserve]


func _check_f_box() -> void:
	var main: Node3D = await _new_level(Difficulties.Level.EXPERT)
	var data: DifficultyData = Difficulties.current()
	var pickups: Pickups = main.pickups
	var pistol: WeaponData = Weapons.data(Weapons.Kind.PISTOL)
	var rifle: WeaponData = Weapons.data(Weapons.Kind.RIFLE)
	var pistol_full: int = data.starting_spare(pistol)
	var rifle_full: int = data.starting_spare(rifle)
	var client: Player = main._create_player(MATE_ID, Vector3.ZERO, 1)
	var bot: Player = main._create_player(Net.bot_id(2), Vector3.ZERO, 2, 0.0, main.BOT_WEAPON, main.BOT_OTHER)
	await physics_frames(SETTLE_FRAMES)
	bot.get_node("BotBrain").set_physics_process(false)
	_place(main.player, Vector3(-10.0, 0.05, 10.0))
	_place(bot, Vector3(10.0, 0.05, 10.0))
	_place(client, SPOT)
	var low_pistol: int = 10
	var low_rifle: int = rifle_full - 5
	client.guns[Weapons.Carry.SECONDARY].set_rounds(pistol.magazine_size, low_pistol)
	client.guns[Weapons.Carry.PRIMARY].set_rounds(rifle.magazine_size, low_rifle)
	client._ammo_dirty = [false, false]
	var dirty_at_take: Array = []
	var on_take: Callable = func(_kind: int, by: Player, _at: Vector3) -> void:
		if by == client:
			dirty_at_take.append(client._ammo_dirty.duplicate())
	pickups.picked_up.connect(on_take)
	var first: int = pickups.host_place_at(Pickups.Kind.AMMO_PILE, SPOT - Vector3(0.0, 0.05, 0.0))
	await _hold_take(main, client)
	pickups.picked_up.disconnect(on_take)
	var wanted: Array[int] = [mini(low_pistol + roundi(data.box_share * pistol_full), pistol_full), mini(low_rifle + roundi(data.box_share * rifle_full), rifle_full)]
	check(_spares(client) == wanted and wanted[1] == rifle_full and pickups.count() == 1,
		"f: expert: a pile's use gives each counted gun %.2f of its starting spare, capped, and the pile stays: %s, expected %s (rifle capped at %d), %d lying" % [data.box_share, _spares(client), wanted, rifle_full, pickups.count()])
	check(dirty_at_take.size() == 1 and dirty_at_take[0] == [true, true], "f: and the owner is to be sent the host's count of both (the correction path): %s" % [dirty_at_take])
	check(client.guns[Weapons.Carry.SECONDARY].in_magazine == pistol.magazine_size and client.guns[Weapons.Carry.PRIMARY].in_magazine == rifle.magazine_size,
		"f: the magazines are untouched")
	# Full: nothing to gain, refused, and nothing spent.
	client.guns[Weapons.Carry.SECONDARY].set_rounds(pistol.magazine_size, pistol_full)
	client.guns[Weapons.Carry.PRIMARY].set_rounds(rifle.magazine_size, rifle_full)
	var second: int = pickups.host_place_at(Pickups.Kind.AMMO_PILE, SPOT - Vector3(0.0, 0.05, 0.0))
	await _hold_take(main, client)
	check(pickups.count() == 2 and _spares(client) == [pistol_full, rifle_full] and pickups.uses_of(client.slot, second) == 0,
		"f: a player with nothing to gain is refused and spends no use: %d lying, %s, uses %d" % [pickups.count(), _spares(client), pickups.uses_of(client.slot, second)])
	# A bot (endless spare rounds) is refused.
	_place(client, Vector3(-4.0, 0.05, 10.0))
	_place(bot, SPOT)
	await _hold_take(main, bot)
	check(pickups.uses_of(bot.slot, first) + pickups.uses_of(bot.slot, second) == 0 and _spares(bot) == [Player.ENDLESS, Player.ENDLESS],
		"f: a bot is refused (nothing to gain): uses %d, %s" % [pickups.uses_of(bot.slot, first) + pickups.uses_of(bot.slot, second), _spares(bot)])
	_place(bot, Vector3(10.0, 0.05, 10.0))
	# A downed player is refused.
	client.guns[Weapons.Carry.PRIMARY].set_rounds(rifle.magazine_size, 0)
	_place(client, SPOT)
	_down(client)
	await _hold_take(main, client)
	check(_spares(client)[1] == 0 and pickups.uses_of(client.slot, second) == 0, "f: a downed player lying on it and holding is refused: rifle spare %d" % _spares(client)[1])
	client.health.host_get_up(DownRules.current().revive_health)
	await _hold_take(main, client)
	check(pickups.count() == 2 and _spares(client)[1] == roundi(data.box_share * rifle_full) and pickups.uses_of(client.slot, second) == 1,
		"f: standing up and holding he uses the pile he had not used: %d lying, rifle spare %d, uses %d" % [pickups.count(), _spares(client)[1], pickups.uses_of(client.slot, second)])
	# The host's own player's count is its own.
	var me: Player = main.player
	me.guns[Weapons.Carry.PRIMARY].set_rounds(rifle.magazine_size, 0)
	_place(me, SPOT + Vector3(0.0, 0.0, 3.0))
	pickups.host_place_at(Pickups.Kind.AMMO_PILE, me.global_position - Vector3(0.0, 0.05, 0.0))
	# The host's own player holds by its use intent (the level turns it into the hold).
	me.wants_use = true
	await physics_frames(_take_steps() + MARGIN_FRAMES)
	me.wants_use = false
	check(_spares(me)[1] == roundi(data.box_share * rifle_full) and pickups.count() == 3,
		"f: the host's own player uses one onto its own count: rifle spare %d, %d lying" % [_spares(me)[1], pickups.count()])
	await _free_level(main)
	# Normal: the pistol's spare rounds are endless, the rifle's counted.
	main = await _new_level(Difficulties.Level.NORMAL)
	data = Difficulties.current()
	pickups = main.pickups
	rifle_full = data.starting_spare(rifle)
	client = main._create_player(MATE_ID, Vector3.ZERO, 1)
	await physics_frames(SETTLE_FRAMES)
	_place(main.player, Vector3(-10.0, 0.05, 10.0))
	_place(client, SPOT)
	var pile: int = pickups.host_place_at(Pickups.Kind.AMMO_PILE, SPOT - Vector3(0.0, 0.05, 0.0))
	await _hold_take(main, client)
	check(pickups.uses_of(client.slot, pile) == 0 and _spares(client) == [Player.ENDLESS, rifle_full],
		"f: normal: a player whose only gun short of nothing is the endless pistol is refused: uses %d, %s" % [pickups.uses_of(client.slot, pile), _spares(client)])
	client.guns[Weapons.Carry.PRIMARY].set_rounds(rifle.magazine_size, 0)
	await _hold_take(main, client)
	check(pickups.count() == 1 and _spares(client) == [Player.ENDLESS, roundi(data.box_share * rifle_full)],
		"f: normal: with the rifle short he uses it: the rifle gets its share, the endless pistol is untouched: %s" % [_spares(client)])
	await _free_level(main)


# --- g. Where they lie ----------------------------------------------------------------

## The route square index of `at` in `plan`, or -1.
func _route_index(plan: CityPlan, at: Vector3) -> int:
	return plan.route.find(_cell_of(plan, at))


func _cell_of(plan: CityPlan, at: Vector3) -> Vector2i:
	var size := Vector2(plan.width * CityBuilder.CELL_SIZE, plan.height * CityBuilder.CELL_SIZE)
	return Vector2i(floori((at.x + size.x / 2.0) / CityBuilder.CELL_SIZE), floori((at.z + size.y / 2.0) / CityBuilder.CELL_SIZE))


func _check_g_plans() -> void:
	var bad: Array[String] = []
	var checked: int = 0
	for level: int in Difficulties.NAMES.size():
		var data: DifficultyData = Difficulties.data(level)
		for seed_value: int in SWEEP_SEEDS:
			var plan: CityPlan = CityPlan.generate(seed_value)
			var first: Array = Pickups.plan_places(plan, data.kits_per_section, data.boxes_per_section)
			var again: Array = Pickups.plan_places(CityPlan.generate(seed_value), data.kits_per_section, data.boxes_per_section)
			if first != again:
				bad.append("seed %d: not the same twice" % seed_value)
			var kits: int = 0
			var boxes: int = 0
			var total: int = first.size()
			var stretch: int = plan.route.size() - 1
			for index: int in total:
				var kind: int = first[index][0]
				var at: Vector3 = first[index][1]
				kits += 1 if kind == Pickups.Kind.MED_KIT else 0
				boxes += 1 if kind == Pickups.Kind.AMMO_PILE else 0
				var cell: Vector2i = _cell_of(plan, at)
				var middle: Vector3 = CityBuilder.center_of(plan, cell)
				var off := Vector2(absf(at.x - middle.x), absf(at.z - middle.z))
				var route_at: int = _route_index(plan, at)
				var lo: int = 1 + (index * stretch) / total
				var hi: int = maxi(1 + ((index + 1) * stretch) / total, lo + 1)
				if not plan.is_road(cell) or cell == plan.start or at.y != 0.0:
					bad.append("seed %d: %s on %s (street %s, start %s)" % [seed_value, at, cell, plan.is_road(cell), cell == plan.start])
				if off.x > Pickups.MAX_OFFSET or off.y > Pickups.MAX_OFFSET:
					bad.append("seed %d: %s is %s from its square's middle" % [seed_value, at, off])
				if route_at < lo or route_at >= hi:
					bad.append("seed %d: pickup %d of %d on route square %d, not in its stretch %d..%d" % [seed_value, index, total, route_at, lo, hi - 1])
				checked += 1
			if kits != data.kits_per_section or boxes != data.boxes_per_section:
				bad.append("%s seed %d: %d kits, %d boxes" % [Difficulties.NAMES[level], seed_value, kits, boxes])
	check(bad.is_empty() and checked > 0, "g: over %d seeds and the five levels (%d pickups): the same seed lays the same, the level's counts, each on a route street square but the start, within %.1f m of its middle, in its stretch of the route: %s" % [
		SWEEP_SEEDS.size(), checked, Pickups.MAX_OFFSET, bad.slice(0, 5)])
	check(Pickups.MAX_OFFSET + Pickups.EDGE_CLEARANCE <= CityBuilder.CELL_SIZE / 2.0,
		"g: a pickup is at least %.1f m from every side of its square: %.1f + %.1f <= %.1f" % [Pickups.EDGE_CLEARANCE, Pickups.MAX_OFFSET, Pickups.EDGE_CLEARANCE, CityBuilder.CELL_SIZE / 2.0])


func _check_g_built() -> void:
	var main: Node3D = await _new_level(Difficulties.Level.EASY, true)
	var data: DifficultyData = Difficulties.current()
	var plan: CityPlan = main.city.plan
	var laid: Array = []
	for item: Array in main.pickups.items():
		laid.append([item[1], item[2]])
	check(laid == Pickups.plan_places(plan, data.kits_per_section, data.boxes_per_section),
		"g: the host lays exactly the plan of the section's seed: %d laid, %d planned" % [laid.size(), data.kits_per_section + data.boxes_per_section])
	var map: RID = main.get_world_3d().navigation_map
	await _steps_until(func() -> bool: return NavigationServer3D.map_get_iteration_id(map) > 0, NAV_FRAMES)
	var space: PhysicsDirectSpaceState3D = main.get_world_3d().direct_space_state
	var bad: Array[String] = []
	for item: Array in laid:
		var at: Vector3 = item[1]
		var probe := PhysicsShapeQueryParameters3D.new()
		var ball := SphereShape3D.new()
		ball.radius = SOLID_PROBE
		probe.shape = ball
		probe.transform = Transform3D(Basis(), at + Vector3(0.0, SOLID_PROBE + 0.05, 0.0))
		probe.collision_mask = 1 | Barricade.LAYER_BIT
		if not space.intersect_shape(probe).is_empty():
			bad.append("%s is inside something solid" % at)
		var nearest: Vector3 = NavigationServer3D.map_get_closest_point(map, at)
		if Vector2(nearest.x - at.x, nearest.z - at.z).length() > NAV_SLACK:
			bad.append("%s is %.2f m off the walkable map" % [at, Vector2(nearest.x - at.x, nearest.z - at.z).length()])
	check(bad.is_empty() and laid.size() == data.kits_per_section + data.boxes_per_section,
		"g: on the built map none of the %d is inside anything solid and each is on the walkable-area map: %s" % [laid.size(), bad])
	await _free_level(main)


# --- i. A restart, and the safe room ----------------------------------------------------

func _check_i_restart_and_safe_room() -> void:
	var main: Node3D = await _new_level(Difficulties.Level.NORMAL, true)
	var data: DifficultyData = Difficulties.current()
	var me: Player = main.player
	var mate: Player = main._create_player(MATE_ID, main.player_spawns[1], 1)
	await physics_frames(SETTLE_FRAMES)
	var all: int = data.kits_per_section + data.boxes_per_section
	var before: Array = main.pickups.items()
	check(before.size() == all, "i: (setup) the section has its %d pickups: %d" % [all, before.size()])
	me.host_set_med_kits(0)
	var kit_at: Vector3 = Vector3.INF
	for item: Array in before:
		if item[1] == Pickups.Kind.MED_KIT:
			kit_at = item[2]
			break
	_place(me, kit_at + Vector3(0.0, 0.05, 0.0))
	me.wants_use = true
	await physics_frames(_take_steps() + MARGIN_FRAMES)
	me.wants_use = false
	await physics_frames(SETTLE_FRAMES)
	check(main.pickups.count() == all - 1 and me.med_kits == 1, "i: (setup) one kit taken: %d left, kits %d" % [main.pickups.count(), me.med_kits])
	me.host_set_med_kits(0)
	mate.host_set_med_kits(0)
	_place(me, main.player_spawns[0])
	main.restart_round()
	await physics_frames(SETTLE_FRAMES)
	check(main.pickups.items() == before and me.med_kits == data.starting_kits and mate.med_kits == data.starting_kits,
		"i: a restart puts back every pickup where it lay and the starting kits: %d pickups (same %s), kits %d and %d" % [
			main.pickups.count(), main.pickups.items() == before, me.med_kits, mate.med_kits])
	# Through the safe room: whoever has none gets one; nobody gets a second.
	me.host_set_med_kits(0)
	mate.host_set_med_kits(1)
	main.load_section(1)
	await physics_frames(SETTLE_FRAMES)
	var after: Array = main.pickups.items()
	check(me.med_kits == 1 and mate.med_kits == 1, "i: the safe room gives a kit to whoever has none, and no second: %d and %d" % [me.med_kits, mate.med_kits])
	check(after.size() == all and after != before and main.pickups.items() == _laid_for(main, data),
		"i: and the new section lays new pickups from its own seed: %d, different %s" % [after.size(), after != before])
	await _free_level(main)
	# A level that starts with none.
	main = await _new_level(Difficulties.Level.EXPERT, true)
	data = Difficulties.current()
	check(main.player.med_kits == 0 and data.starting_kits == 0, "i: expert starts with none: %d" % main.player.med_kits)
	main.load_section(1)
	await physics_frames(SETTLE_FRAMES)
	check(main.player.med_kits == 1 and data.safe_room_kit == 1, "i: expert: the safe room gives one: %d" % main.player.med_kits)
	await _free_level(main)


## What the host should have laid for the section in play.
func _laid_for(main: Node3D, data: DifficultyData) -> Array:
	var result: Array = []
	var number: int = 0
	for place: Array in Pickups.plan_places(main.city.plan, data.kits_per_section, data.boxes_per_section):
		result.append([number, place[0], place[1]])
		number += 1
	return result


# --- j. Bots -------------------------------------------------------------------------------

func _check_j_bots() -> void:
	var main: Node3D = await _new_level(Difficulties.Level.NORMAL)
	var data: DifficultyData = Difficulties.current()
	var me: Player = main.player
	var bot: Player = main._create_player(Net.bot_id(1), Vector3.ZERO, 1, 0.0, main.BOT_WEAPON, main.BOT_OTHER)
	await physics_frames(SETTLE_FRAMES)
	_place(me, Vector3(-10.0, 0.05, 10.0))
	_place(bot, SPOT)
	# A hurt bot heals itself.
	_hurt(bot)
	var healed: bool = await _steps_until(func() -> bool: return bot.health.health > _hurt_health(), int(BOT_SELF_SECONDS * PHYSICS_FPS)) >= 0
	await physics_frames(SETTLE_FRAMES)
	check(healed and is_equal_approx(bot.health.health, _healed_health()) and bot.med_kits == 0,
		"j: a hurt bot with a kit heals itself: health %.0f (expected %.0f), kits %d" % [bot.health.health, _healed_health(), bot.med_kits])
	# A bot with a kit heals a badly hurt teammate.
	bot.host_set_med_kits(1)
	var mate: Player = main._create_player(MATE_ID, Vector3.ZERO, 2)
	await physics_frames(SETTLE_FRAMES)
	mate.host_set_med_kits(0)
	_place(mate, SPOT + Vector3(BOT_KIT_GAP, 0.0, 0.0))
	mate.health.apply_damage(mate.health.health - BADLY_HURT_HEALTH)
	healed = await _steps_until(func() -> bool: return mate.health.health > BADLY_HURT_HEALTH, int(BOT_OTHER_SECONDS * PHYSICS_FPS)) >= 0
	await physics_frames(SETTLE_FRAMES)
	check(healed and is_equal_approx(mate.health.health, minf(BADLY_HURT_HEALTH + data.kit_heal_amount, 100.0)) and bot.med_kits == 0,
		"j: a bot with a kit walks to a badly hurt teammate %.0f m off and heals him: health %.0f, bot's kits %d" % [BOT_KIT_GAP, mate.health.health, bot.med_kits])
	# A bot with none walks to a kit near it nobody nearer needs.
	_place(mate, Vector3(10.0, 0.05, -2.0))
	mate.host_set_med_kits(1)
	_place(bot, SPOT)
	await physics_frames(SETTLE_FRAMES)
	var kit_at: Vector3 = SPOT + Vector3(-BOT_KIT_GAP, -0.05, 0.0)
	main.pickups.host_place_at(Pickups.Kind.MED_KIT, kit_at)
	var took: bool = await _steps_until(func() -> bool: return bot.med_kits == 1, _bot_kit_frames()) >= 0
	check(took and main.pickups.count() == 0, "j: a bot with no kit goes to one %.0f m off and takes it by holding the use intent: kits %d, %d left" % [BOT_KIT_GAP, bot.med_kits, main.pickups.count()])
	# Not when a teammate with none is nearer to it.
	bot.host_set_med_kits(0)
	mate.host_set_med_kits(0)
	_place(bot, SPOT)
	_place(mate, kit_at + Vector3(0.0, 0.05, NEEDY_GAP))
	main.pickups.host_place_at(Pickups.Kind.MED_KIT, kit_at)
	await physics_frames(_bot_kit_frames())
	check(bot.med_kits == 0 and main.pickups.count() == 1, "j: but not when a teammate without one is nearer to it: kits %d, %d left" % [bot.med_kits, main.pickups.count()])
	await _free_level(main)
	await _check_j_bots_kit_goes_where_meant()


## Physics steps a bot is given to walk to a kit and hold to take it.
func _bot_kit_frames() -> int:
	return int(BOT_KIT_SECONDS * PHYSICS_FPS) + _take_steps()


## j. A bot's kit goes where the bot means it to, under the use action's
## order (a faced hurt teammate in reach comes before oneself; the nearest
## faced one before another): (1) a badly hurt bot with a mildly hurt
## teammate in front of it heals itself, not him; (2) a bot going to heal a
## badly hurt teammate, with a mildly hurt one nearer and in front of it
## where it would stop, heals the badly hurt one.
func _check_j_bots_kit_goes_where_meant() -> void:
	var main: Node3D = await _new_level(Difficulties.Level.NORMAL)
	var data: DifficultyData = Difficulties.current()
	var me: Player = main.player
	var bot: Player = main._create_player(Net.bot_id(1), Vector3.ZERO, 1, 0.0, main.BOT_WEAPON, main.BOT_OTHER)
	var mild: Player = main._create_player(OTHER_ID, Vector3.ZERO, 2)
	await physics_frames(SETTLE_FRAMES)
	_place(me, Vector3(-10.0, 0.05, 10.0))
	# (1) The bot badly hurt, a mildly hurt teammate straight in front of it.
	_place(bot, SPOT)
	bot.rotation.y = 0.0
	_place(mild, SPOT + Vector3(0.0, 0.0, -NEAR))
	bot.health.apply_damage(bot.health.health - BADLY_HURT_HEALTH)
	mild.health.apply_damage(mild.health.health - MILD_HURT_HEALTH)
	bot.host_set_med_kits(1)
	mild.host_set_med_kits(0)
	var healed: bool = await _steps_until(func() -> bool: return bot.med_kits == 0, int(BOT_SELF_SECONDS * PHYSICS_FPS)) >= 0
	await physics_frames(SETTLE_FRAMES)
	check(healed and is_equal_approx(bot.health.health, minf(BADLY_HURT_HEALTH + data.kit_heal_amount, 100.0)) and is_equal_approx(mild.health.health, MILD_HURT_HEALTH),
		"j: a bot at %.0f health with a teammate at %.0f in front of it heals itself, not him: kit spent %s, bot %.0f (expected %.0f), teammate %.0f (expected %.0f)" % [
			BADLY_HURT_HEALTH, MILD_HURT_HEALTH, healed, bot.health.health, minf(BADLY_HURT_HEALTH + data.kit_heal_amount, 100.0), mild.health.health, MILD_HURT_HEALTH])
	# (2) Going to a badly hurt teammate, a mildly hurt one nearer where it stops.
	var mate: Player = main._create_player(MATE_ID, Vector3.ZERO, 3)
	await physics_frames(SETTLE_FRAMES)
	bot.health.reset()
	bot.host_set_med_kits(1)
	mate.host_set_med_kits(0)
	_place(bot, SPOT)
	_place(mate, SPOT + Vector3(BOT_KIT_GAP, 0.0, 0.0))
	_place(mild, SPOT + MILD_BESIDE)
	mild.health.reset()
	mild.health.apply_damage(mild.health.health - MILD_HURT_HEALTH)
	mate.health.apply_damage(mate.health.health - BADLY_HURT_HEALTH)
	healed = await _steps_until(func() -> bool: return bot.med_kits == 0, int(BOT_OTHER_SECONDS * PHYSICS_FPS)) >= 0
	await physics_frames(SETTLE_FRAMES)
	check(healed and is_equal_approx(mate.health.health, minf(BADLY_HURT_HEALTH + data.kit_heal_amount, 100.0)) and is_equal_approx(mild.health.health, MILD_HURT_HEALTH),
		"j: a bot going to heal a teammate at %.0f, a teammate at %.0f nearer in front of it, heals the one it went to: kit spent %s, that one %.0f (expected %.0f), the nearer %.0f (expected %.0f)" % [
			BADLY_HURT_HEALTH, MILD_HURT_HEALTH, healed, mate.health.health, minf(BADLY_HURT_HEALTH + data.kit_heal_amount, 100.0), mild.health.health, MILD_HURT_HEALTH])
	await _free_level(main)


# --- k. The section's end ------------------------------------------------------------------

## A kit's heal under way when the section completes (a client's hold, which
## the host keeps until the client's own word that it let go arrives) ends
## there: no kit is spent and nobody healed after the section is over, and a
## hold that arrives afterwards starts nothing.
func _check_k_section_end() -> void:
	var main: Node3D = await _new_level(Difficulties.Level.NORMAL, true)
	var data: DifficultyData = Difficulties.current()
	var acts: HelpActs = main.help
	var helper: Player = main._create_player(HELPER_ID, main.player_spawns[1], 1)
	var mate: Player = main._create_player(MATE_ID, main.player_spawns[2], 2)
	await physics_frames(SETTLE_FRAMES)
	var at: Vector3 = main.player_spawns[1] + Vector3(0.0, 0.05, 0.0)
	_place(helper, at)
	_place(mate, at + Vector3(NEAR, 0.0, 0.0))
	_face(helper, mate.global_position)
	_hurt(mate)
	helper.host_set_med_kits(1)
	await physics_frames(SETTLE_FRAMES)
	check(main.use_choice(helper)[1] == mate, "(setup) k: the helper's use action heals the teammate: %s" % [main.use_choice(helper)])
	acts.host_hold(helper, mate.peer_id)
	await physics_frames(PART_STEPS)
	var under_way: bool = acts.target_of(helper) == mate
	main._complete_section()
	await physics_frames(data.kit_heal_steps() + MARGIN_FRAMES)
	check(under_way and main.section_state != main.SectionState.PLAYING and acts.target_of(helper) == null and helper.med_kits == 1 and is_equal_approx(mate.health.health, _hurt_health()),
		"k: a heal under way when the section completes ends there: under way %s, state %d, act %s, kits %d (expected 1), health %.0f (expected %.0f)" % [
			under_way, main.section_state, acts.target_of(helper), helper.med_kits, mate.health.health, _hurt_health()])
	acts.host_hold(helper, 0)
	acts.host_hold(helper, mate.peer_id)
	await physics_frames(data.kit_heal_steps() + MARGIN_FRAMES)
	check(acts.target_of(helper) == null and helper.med_kits == 1 and is_equal_approx(mate.health.health, _hurt_health()),
		"k: and a hold that arrives after it starts nothing: act %s, kits %d, health %.0f" % [acts.target_of(helper), helper.med_kits, mate.health.health])
	acts.host_hold(helper, 0)
	await _free_level(main)
