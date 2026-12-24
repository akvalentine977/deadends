extends TestCase
## The help act (scripts/help_acts.gd): helping a downed teammate up, on the
## host, without a network. Every number is read from the DownRules file.
##
## What it pins:
##   c. a full, unbroken hold of the use action beside a downed teammate
##      stands him up after DownRules.revive_seconds (not a step sooner) with
##      DownRules.revive_health and the weapon he had in hand before going
##      down; letting go, moving out of reach, the helper going down or dying,
##      and the target dying each cancel it, and the next hold starts again
##      from zero; damage to either does not cancel it. A release and a fresh
##      hold (or a switch to another target and back) with no host step
##      between them still start the act again from zero.
##   d. two helpers on one downed player are not faster than one (the second
##      waits; it takes over from zero if the first lets go); one helper
##      cannot help two at once (naming another cancels the first); with the
##      nearer of two downed teammates already being helped by someone else,
##      the use action means the other, and a bot beside them helps him at once.
##   g. (unit) a bot walks to a downed person and helps him up; a person
##      helps a downed bot up; a downed bot fires its pistol at a zombie in
##      view; a bot taking over a downed leaver's place is down with the
##      leaver's bleed-out.
##   i. (unit) the host's side of the cheats: a hold naming the helper
##      itself, a hold on a player out of reach, and 50 holds in one step,
##      change nothing.
##   f. the safe room: a downed player outside holds the section's end back,
##      one inside does not, a dead one outside does not (as today); and a bot
##      does not make for the safe room while a teammate is down; a bot outside
##      the shut door, a teammate down inside, opens it and helps him up.
##   the use action's priority: a downed teammate in reach wins over a door
##      in reach; with nobody down the door works as before; the HUD offers
##      "Hold <the use action's binding>  help NAME up" and shows progress.
## Side effects: builds the test-room level and a city level and frees them;
## sets Net.level, Net.bots and the seed, and puts them back.

const PHYSICS_FPS: int = 60
const SETTLE_FRAMES: int = 3
const MARGIN_FRAMES: int = 4
## Made-up client machines whose players the host keeps.
const TARGET_ID: int = 83
const HELPER_A: int = 84
const HELPER_B: int = 85
const LEAVER_ID: int = 86
## A run seed with a safe room, as in tests/test_safe_room.gd.
const SEED: int = 99
## Metres apart: in reach (inside DownRules.help_reach), and out of it.
const NEAR: float = 1.2
const FAR_OFF: float = 1.0
## Metres from a helper to a downed teammate nearer than NEAR.
const NEAR_TAKEN: float = 0.8
## Steps a hold runs before something is done to it in the cancel checks.
const PART_STEPS: int = 60
## How many hold messages the flood check sends in one step.
const FLOOD: int = 50
## Hit points taken by a hit in the "damage does not cancel" check.
const HIT: float = 10.0
## Steps a bot is given to walk to a downed teammate and help him up.
const BOT_WALK_FRAMES: int = 600
## Where the bot-revive check puts the bot and the downed person, metres apart.
const BOT_GAP: float = 6.0
## Hit points of a zombie that nothing here should kill.
const TOUGH: float = 100000.0
## Metres from the safe room's door the city checks stand.
const STAND_OFF: float = 2.0
## Seconds this test holds a completed section before the next loads.
const TEST_PAUSE: float = 30.0
## Physics steps for the walkable-area map to come into use.
const NAV_FRAMES: int = 240
## Metres from the safe room's door to a teammate down out of a bot's range.
const BEYOND_RANGE: float = 10.0

var rules: DownRules = DownRules.current()


func run() -> void:
	var saved_level: Net.Level = Net.level
	var saved_bots: bool = Net.bots
	var saved_slots: Array[int] = Net.slots_in_play.duplicate()
	var saved_forced: int = Net.forced_seed
	Net.level = Net.Level.ROOM
	await _check_c_full_hold_and_cancels()
	await _check_c_between_steps()
	await _check_d_two_helpers()
	await _check_d_helped_one_nearer()
	await _check_i_host_cheats()
	await _check_g_bots()
	Net.level = Net.Level.CITY
	Net.forced_seed = SEED
	Net.begin_section(SEED, 0, 2)
	await _check_f_and_use_priority()
	Net.level = saved_level
	Net.bots = saved_bots
	Net.slots_in_play = saved_slots
	Net.forced_seed = saved_forced
	Net.begin_section(0, 0, Sections.DEFAULT_COUNT)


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


## Puts `one` at `at`; a remote copy also stops gliding back to where it was.
func _place(one: Player, at: Vector3) -> void:
	one.global_position = at
	one.velocity = Vector3.ZERO
	one._net_position = at


func _down(one: Player) -> void:
	one.health.apply_damage(one.health.health)


## Steps until `cond` is true (at most `limit`), or -1.
func _steps_until(cond: Callable, limit: int) -> int:
	for i in limit:
		if cond.call():
			return i
		await physics_frames(1)
	return -1 if not cond.call() else limit


# --- c. A full hold, and what cancels it ---------------------------------------

func _check_c_full_hold_and_cancels() -> void:
	var main: Node3D = await _new_level()
	var acts: HelpActs = main.help
	var me: Player = main.player
	var target: Player = main._create_player(TARGET_ID, Vector3.ZERO, 1, 0.0, Weapons.Kind.RIFLE, Weapons.Kind.PISTOL)
	await physics_frames(SETTLE_FRAMES)
	_place(me, Vector3(0.0, 0.05, 0.0))
	_place(target, Vector3(NEAR, 0.05, 0.0))
	_down(target)
	await physics_frames(SETTLE_FRAMES)
	check(target.weapon_kind == Weapons.Kind.PISTOL, "(setup) the downed target has the pistol in hand: %d" % target.weapon_kind)
	check(main.hud.prompt_label.text == "Hold %s  help %s up" % [GameInput.action_binding_name("use"), target.display_name()],
		"c: in reach of a downed teammate the HUD offers the help with the use action's binding: '%s'" % main.hud.prompt_label.text)
	# The full hold, by the host's own player through its use intent.
	me.wants_use = true
	var steps: int = await _steps_until(func() -> bool: return target.is_standing(), rules.revive_steps() + PHYSICS_FPS)
	await physics_frames(1)
	var bar_shown: bool = main.hud.help_bar.visible
	me.wants_use = false
	check(steps >= rules.revive_steps() and steps <= rules.revive_steps() + MARGIN_FRAMES,
		"c: an unbroken hold stands him up after %.1f s (%d steps), not sooner: %d steps" % [rules.revive_seconds, rules.revive_steps(), steps])
	check(target.is_standing() and is_equal_approx(target.health.health, rules.revive_health) and target.weapon_kind == Weapons.Kind.RIFLE,
		"c: he stands with %.0f health and the rifle he had before back in hand: health %.0f, kind %d" % [rules.revive_health, target.health.health, target.weapon_kind])
	check(target.global_position.distance_to(Vector3(NEAR, 0.05, 0.0)) < 0.1, "c: where he lay: %.2f m off" % target.global_position.distance_to(Vector3(NEAR, 0.05, 0.0)))
	check(not bar_shown, "c: the progress bar goes when it is done")
	await physics_frames(SETTLE_FRAMES)

	# The helper from here on is a client's player on the host (host_hold is
	# what its request does), so its fate can be chosen without ending the round.
	var helper: Player = main._create_player(HELPER_A, Vector3.ZERO, 2)
	await physics_frames(SETTLE_FRAMES)
	_place(helper, Vector3(0.0, 0.05, 2.0))
	_place(target, Vector3(NEAR, 0.05, 2.0))
	_place(me, Vector3(-10.0, 0.05, -10.0))

	# 1. Letting go.
	await _cancel_case(main, helper, target, "lets go", func() -> void: acts.host_hold(helper, 0), func() -> void: acts.host_hold(helper, target.peer_id))
	# 2. Out of reach.
	await _cancel_case(main, helper, target, "moves out of reach",
		func() -> void: _place(helper, target.global_position + Vector3(rules.help_reach + FAR_OFF, 0.0, 0.0)),
		func() -> void: _place(helper, target.global_position + Vector3(0.0, 0.0, NEAR)))
	# 3. The helper goes down (me stands, so the run goes on).
	await _cancel_case(main, helper, target, "goes down", func() -> void: _down(helper),
		func() -> void: helper.health.host_get_up(rules.revive_health))
	# 4. The helper dies.
	await _cancel_case(main, helper, target, "dies", func() -> void: helper.health.kill(),
		func() -> void:
			helper.health.reset()
			_place(helper, target.global_position + Vector3(0.0, 0.0, NEAR)))
	# 5. Damage does not cancel it.
	if target.is_standing():
		_down(target)
	acts.host_hold(helper, target.peer_id)
	await physics_frames(PART_STEPS)
	var before: int = acts.steps_of(helper)
	helper.health.apply_damage(HIT)
	target.health.apply_damage(HIT)
	await physics_frames(1)
	check(before > 0 and acts.steps_of(helper) == before + 1 and acts.target_of(helper) == target,
		"c: hits on the helper and on the target do not cancel it: %d steps, then %d" % [before, acts.steps_of(helper)])
	# 6. The target dies.
	target.health.kill()
	await physics_frames(1)
	check(acts.target_of(helper) == null and acts.steps_of(helper) == -1, "c: the target dying cancels it: act %s" % acts.target_of(helper))
	acts.host_hold(helper, 0)
	await _free_level(main)


## One cancelling condition: a hold runs PART_STEPS, `cancel` is done, the act
## must be gone; `restore` puts things back, and a new hold must start from 0
## and need the whole time again.
func _cancel_case(main: Node3D, helper: Player, target: Player, what: String, cancel: Callable, restore: Callable) -> void:
	var acts: HelpActs = main.help
	if not target.is_down():
		target.health.reset()
		_down(target)
	acts.host_hold(helper, target.peer_id)
	await physics_frames(PART_STEPS)
	var got: int = acts.steps_of(helper)
	cancel.call()
	await physics_frames(1)
	var ended: bool = acts.target_of(helper) == null
	check(got >= PART_STEPS - 2 and ended and target.is_down(),
		"c: the helper who %s after %d steps cancels the act: had %d, act gone=%s, target still down=%s" % [what, PART_STEPS, got, ended, target.is_down()])
	restore.call()
	acts.host_hold(helper, 0)
	await physics_frames(1)
	acts.host_hold(helper, target.peer_id)
	await physics_frames(2)
	check(acts.steps_of(helper) >= 0 and acts.steps_of(helper) <= 2,
		"c: after the helper %s, the next hold starts again from zero: %d steps" % [what, acts.steps_of(helper)])
	var left: int = await _steps_until(func() -> bool: return target.is_standing(), rules.revive_steps() + PHYSICS_FPS)
	check(left >= rules.revive_steps() - 3, "c: and needs the whole %d steps again: %d more" % [rules.revive_steps(), left + 2])
	acts.host_hold(helper, 0)
	await physics_frames(1)


# --- c. A break that falls between two host steps ---------------------------------

## A client's release and re-press (or a switch to another target and back)
## can reach the host in one batch, with no host step between them. The
## break still counts: the act starts again from zero.
func _check_c_between_steps() -> void:
	var main: Node3D = await _new_level()
	var acts: HelpActs = main.help
	var target: Player = main._create_player(TARGET_ID, Vector3.ZERO, 1)
	var other: Player = main._create_player(HELPER_B, Vector3.ZERO, 3)
	var helper: Player = main._create_player(HELPER_A, Vector3.ZERO, 2)
	await physics_frames(SETTLE_FRAMES)
	_place(main.player, Vector3(-10.0, 0.05, -10.0))
	_place(helper, Vector3(0.0, 0.05, 2.0))
	_place(target, Vector3(NEAR, 0.05, 2.0))
	_place(other, Vector3(0.0, 0.05, 2.0 + NEAR))
	_down(target)
	_down(other)
	for way: String in ["lets go and holds again", "names another and then him again"]:
		acts.host_hold(helper, target.peer_id)
		await physics_frames(PART_STEPS)
		var had: int = acts.steps_of(helper)
		if way == "lets go and holds again":
			acts.host_hold(helper, 0)
		else:
			acts.host_hold(helper, other.peer_id)
		acts.host_hold(helper, target.peer_id)
		await physics_frames(1)
		check(had >= PART_STEPS - 2 and acts.target_of(helper) == target and acts.steps_of(helper) >= 0 and acts.steps_of(helper) <= 1,
			"c: a helper who %s with no host step between starts again from zero: had %d steps, then %d on %s" % [way, had, acts.steps_of(helper), acts.target_of(helper)])
		acts.host_hold(helper, 0)
		await physics_frames(1)
	check(target.is_down() and other.is_down(), "c: and nobody was helped up meanwhile: %s, %s" % [target.is_down(), other.is_down()])
	await _free_level(main)


# --- d. Two helpers, two targets -------------------------------------------------

func _check_d_two_helpers() -> void:
	var main: Node3D = await _new_level()
	var acts: HelpActs = main.help
	var target: Player = main._create_player(TARGET_ID, Vector3.ZERO, 1)
	var a: Player = main._create_player(HELPER_A, Vector3.ZERO, 2)
	var b: Player = main._create_player(HELPER_B, Vector3.ZERO, 3)
	await physics_frames(SETTLE_FRAMES)
	_place(main.player, Vector3(-10.0, 0.05, -10.0))
	_place(target, Vector3(0.0, 0.05, 0.0))
	_place(a, Vector3(NEAR, 0.05, 0.0))
	_place(b, Vector3(-NEAR, 0.05, 0.0))
	_down(target)
	acts.host_hold(a, target.peer_id)
	acts.host_hold(b, target.peer_id)
	await physics_frames(1)
	var second_acts: Array[int] = [0]
	var watch: Callable = func() -> void:
		if acts.target_of(b) != null:
			second_acts[0] += 1
	root.get_tree().physics_frame.connect(watch)
	var steps: int = await _steps_until(func() -> bool: return target.is_standing(), rules.revive_steps() + PHYSICS_FPS)
	root.get_tree().physics_frame.disconnect(watch)
	check(steps >= rules.revive_steps() - 1, "d: two helpers holding on one player take the whole %d steps, not fewer: %d" % [rules.revive_steps(), steps + 1])
	check(second_acts[0] == 0, "d: and the second never had an act of its own: it had one on %d steps" % second_acts[0])
	acts.host_hold(a, 0)
	acts.host_hold(b, 0)
	# The first lets go half way: the second takes over from zero.
	_down(target)
	acts.host_hold(a, target.peer_id)
	await physics_frames(1)
	acts.host_hold(b, target.peer_id)
	await physics_frames(PART_STEPS)
	acts.host_hold(a, 0)
	await physics_frames(2)
	check(acts.helper_of(target) == b and acts.steps_of(b) <= 2, "d: when the first lets go the second takes over from zero: helper %s, %d steps" % [acts.helper_of(target), acts.steps_of(b)])
	acts.host_hold(b, 0)
	await physics_frames(1)
	# One helper, two targets (the second lying within reach of the helper too).
	var second: Player = b
	_place(second, a.global_position + Vector3(0.0, 0.0, NEAR))
	_down(second)
	acts.host_hold(a, target.peer_id)
	await physics_frames(PART_STEPS)
	acts.host_hold(a, second.peer_id)
	await physics_frames(1)
	var acting: int = 0
	for one: Player in [target, second]:
		if acts.helper_of(one) != null:
			acting += 1
	check(acting == 1 and acts.helper_of(target) == null and acts.helper_of(second) == a and acts.steps_of(a) <= 1,
		"d: one helper naming a second target drops the first and starts again: %d acts, on the first %s, %d steps" % [acting, acts.helper_of(target), acts.steps_of(a)])
	await physics_frames(rules.revive_steps() + MARGIN_FRAMES)
	check(second.is_standing() and target.is_down(), "d: only the one he held on is up: second %s, first still down %s" % [second.is_standing(), target.is_down()])
	await _free_level(main)


# --- d. Someone else helping the nearer one ----------------------------------------

## Two downed teammates in a helper's reach, the nearer already being helped
## by someone else: the use action means the other one (a bot that goes to
## him helps him at once, not after the first is up).
func _check_d_helped_one_nearer() -> void:
	var main: Node3D = await _new_level()
	var acts: HelpActs = main.help
	var bot: Player = main._create_player(Net.bot_id(1), Vector3.ZERO, 1, 0.0, main.BOT_WEAPON, main.BOT_OTHER)
	var taken: Player = main._create_player(TARGET_ID, Vector3.ZERO, 2)
	var free: Player = main._create_player(LEAVER_ID, Vector3.ZERO, 3)
	var other_helper: Player = main._create_player(HELPER_A, Vector3.ZERO, 0)
	await physics_frames(SETTLE_FRAMES)
	var brain: BotBrain = bot.get_node("BotBrain") as BotBrain
	brain.set_physics_process(false)
	brain.release()
	var at := Vector3(0.0, 0.05, 6.0)
	_place(main.player, Vector3(-10.0, 0.05, -10.0))
	_place(bot, at)
	_place(taken, at + Vector3(NEAR_TAKEN, 0.0, 0.0))
	_place(free, at - Vector3(NEAR, 0.0, 0.0))
	_place(other_helper, taken.global_position + Vector3(0.0, 0.0, NEAR))
	_down(taken)
	_down(free)
	acts.host_hold(other_helper, taken.peer_id)
	await physics_frames(1)
	check(acts.helper_of(taken) == other_helper, "(setup) someone else is helping the nearer one: %s" % acts.helper_of(taken))
	var choice: Array = main.use_choice(bot)
	check(choice[0] == main.UseAct.REVIVE and choice[1] == free,
		"d: with the nearer downed teammate (%.1f m) being helped by someone else, the use action means the other (%.1f m): %s" % [NEAR_TAKEN, NEAR, choice])
	brain.set_physics_process(true)
	var steps: int = await _steps_until(func() -> bool: return free.is_standing(), 2 * rules.revive_steps() + PHYSICS_FPS)
	check(steps >= 0 and steps <= rules.revive_steps() + PHYSICS_FPS / 2,
		"d: a bot beside them helps the other up at once, within %d steps, not after the first is up: %d steps" % [rules.revive_steps() + PHYSICS_FPS / 2, steps])
	acts.host_hold(other_helper, 0)
	await _free_level(main)


# --- i. The host's side of the cheats --------------------------------------------

func _check_i_host_cheats() -> void:
	var main: Node3D = await _new_level()
	var acts: HelpActs = main.help
	var target: Player = main._create_player(TARGET_ID, Vector3.ZERO, 1)
	var helper: Player = main._create_player(HELPER_A, Vector3.ZERO, 2)
	await physics_frames(SETTLE_FRAMES)
	_place(main.player, Vector3(-10.0, 0.05, -10.0))
	_place(target, Vector3(10.0, 0.05, 10.0))
	_place(helper, Vector3(-10.0, 0.05, 10.0))
	# Claiming to help itself up, while down.
	_down(target)
	acts.host_hold(target, target.peer_id)
	# A hold on a player across the room.
	acts.host_hold(helper, target.peer_id)
	await physics_frames(rules.revive_steps() + MARGIN_FRAMES)
	check(target.is_down() and acts.target_of(target) == null and acts.target_of(helper) == null,
		"i: a hold naming itself and a hold from %.0f m away change nothing in %d steps: down=%s" % [HelpActs.flat_distance(helper, target), rules.revive_steps(), target.is_down()])
	# Fifty holds in one step, in reach: the act counts one step per step.
	acts.host_hold(helper, 0)
	_place(helper, target.global_position + Vector3(NEAR, 0.0, 0.0))
	await physics_frames(1)
	for i in FLOOD:
		acts.host_hold(helper, target.peer_id)
	await physics_frames(PART_STEPS)
	var got: int = acts.steps_of(helper)
	check(got <= PART_STEPS and got >= PART_STEPS - 2, "i: %d holds in one step count as one: %d steps after %d" % [FLOOD, got, PART_STEPS])
	await _free_level(main)


# --- g. Bots ---------------------------------------------------------------------

func _check_g_bots() -> void:
	# A bot helps a downed person up.
	var main: Node3D = await _new_level()
	var me: Player = main.player
	var bot: Player = main._create_player(Net.bot_id(1), Vector3(0.0, 0.0, 0.0), 1, 0.0, main.BOT_WEAPON, main.BOT_OTHER)
	await physics_frames(SETTLE_FRAMES)
	_place(bot, Vector3(-BOT_GAP, 0.05, 6.0))
	_place(me, Vector3(0.0, 0.05, 6.0))
	_down(me)
	var steps: int = await _steps_until(func() -> bool: return me.is_standing(), BOT_WALK_FRAMES)
	check(steps >= rules.revive_steps() and me.is_standing() and main.help.target_of(bot) == null,
		"g: a bot %.0f m away walks to a downed person and helps him up: up=%s after %d steps (at least %d)" % [BOT_GAP, me.is_standing(), steps, rules.revive_steps()])
	await physics_frames(SETTLE_FRAMES)
	check(not bot.wants_use, "g: and lets go of the use intent once he is up: %s" % bot.wants_use)
	# A person helps a downed bot up.
	_place(bot, Vector3(0.0, 0.05, 6.0 + NEAR))
	_down(bot)
	await physics_frames(SETTLE_FRAMES)
	var moved_from: Vector3 = bot.global_position
	me.wants_use = true
	steps = await _steps_until(func() -> bool: return bot.is_standing(), rules.revive_steps() + PHYSICS_FPS)
	me.wants_use = false
	check(bot.is_standing() and steps >= rules.revive_steps() - 1, "g: a person holding the use action beside a downed bot helps it up: up=%s after %d steps" % [bot.is_standing(), steps])
	check(moved_from.distance_to(bot.global_position) < 0.2, "g: the downed bot did not move meanwhile: %.2f m" % moved_from.distance_to(bot.global_position))
	# A downed bot fires its pistol at a zombie in view.
	var zombie: Zombie = main.spawner.spawn_at(bot.global_position + Vector3(0.0, -0.05, -8.0))
	zombie.move_speed = 0.0
	zombie.attack_damage = 0.0
	Health.find_on(zombie).max_health = TOUGH
	Health.find_on(zombie).health = TOUGH
	_place(me, Vector3(8.0, 0.05, 0.0))
	_down(bot)
	var shots: Array[int] = [0]
	bot.weapon.fired.connect(func() -> void: shots[0] += 1)
	await physics_frames(2 * PHYSICS_FPS)
	check(bot.is_down() and bot.weapon_kind == Weapons.Kind.PISTOL and shots[0] > 0 and Health.find_on(zombie).health < TOUGH,
		"g: a downed bot fires its pistol at a zombie in view: %d shots, zombie hurt %s" % [shots[0], Health.find_on(zombie).health < TOUGH])
	await _free_level(main)

	# A bot taking a downed leaver's place is down with the leaver's bleed-out.
	Net.bots = true
	Net.slots_in_play = [0, 1, 2, 3]
	main = await _new_level()
	main._remove_player_everywhere(Net.bot_id(2))
	await physics_frames(SETTLE_FRAMES)
	var leaver: Player = main._create_player(LEAVER_ID, Vector3(4.0, 0.0, -6.0), 2, 0.0)
	await physics_frames(SETTLE_FRAMES)
	_down(leaver)
	await physics_frames(PART_STEPS)
	var left: int = leaver.health.bleed_steps_left
	main._on_peer_left(LEAVER_ID)
	await physics_frames(1)
	var back: Player = main.players_root.get_node_or_null(str(Net.bot_id(2))) as Player
	check(back != null and back.is_down() and absi(back.health.bleed_steps_left - (left - 1)) <= 1,
		"g: a bot taking a downed leaver's place is down with his bleed-out: down=%s, %d left, leaver had %d" % [
			back.is_down() if back != null else false, back.health.bleed_steps_left if back != null else -1, left])
	await _free_level(main)
	Net.bots = false


# --- f. The safe room, and the use action's priority -----------------------------

func _check_f_and_use_priority() -> void:
	var main: Node3D = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	main.spawner.max_alive = 0
	main.section_pause = TEST_PAUSE
	await physics_frames(int(main.SECTION_SETTLE * PHYSICS_FPS) + SETTLE_FRAMES)
	var me: Player = main.player
	me.reads_input = false
	var room: SafeRoom = main.city.safe_room
	var other: Player = main._create_player(TARGET_ID, main.player_spawns[1], 1)
	await physics_frames(SETTLE_FRAMES)
	var door: Vector3 = room.door_position()
	var outside: Vector3 = room.to_global(Vector3(0.0, 0.0, STAND_OFF))
	# The use action: a downed teammate and the door both in reach.
	room.host_set_closed(true)
	_place(me, outside + Vector3(0.0, 0.05, 0.0))
	_place(other, outside + room.global_transform.basis.x * NEAR + Vector3(0.0, 0.05, 0.0))
	_down(other)
	await physics_frames(int(SafeRoom.USE_INTERVAL * PHYSICS_FPS) + MARGIN_FRAMES)
	check(room.in_use_range(me.global_position) and main.hud.prompt_label.text.begins_with("Hold"),
		"use: with a door and a downed teammate in reach the HUD offers the help: '%s'" % main.hud.prompt_label.text)
	me.wants_use = true
	await physics_frames(PART_STEPS)
	check(room.is_closed() and main.help.target_of(me) == other,
		"use: a press works on the downed teammate, not the door: door closed=%s, helping %s" % [room.is_closed(), main.help.target_of(me)])
	check(main.hud.help_bar.visible and main.hud.help_label.text == main.HELPING_TEXT % other.display_name(),
		"use: the HUD shows the progress: bar %s, '%s'" % [main.hud.help_bar.visible, main.hud.help_label.text])
	me.wants_use = false
	await physics_frames(SETTLE_FRAMES)
	# f. Completion: me inside, door closed, the other downed outside.
	var inside_at: Vector3 = room.center() + Vector3(0.0, 0.05, 0.0)
	_place(me, inside_at)
	room.host_set_closed(true)
	var blocked: bool = main.finish_reached()
	_place(other, inside_at + room.global_transform.basis.x * NEAR)
	var downed_inside: bool = main.finish_reached()
	_place(other, outside + Vector3(0.0, 0.05, 0.0))
	other.health.kill()
	var dead_outside: bool = main.finish_reached()
	room.host_set_closed(false)
	_place(me, outside + Vector3(0.0, 0.05, 0.0))
	check(not blocked, "f: a downed player outside holds the section's end back (he can still be saved): complete=%s" % blocked)
	check(downed_inside, "f: a downed player inside counts as in: complete=%s" % downed_inside)
	check(dead_outside, "f: a dead player outside does not hold it back, as today: complete=%s" % dead_outside)
	await physics_frames(SETTLE_FRAMES)
	# The door as before with nobody down.
	other.health.reset()
	_place(other, main.player_spawns[1])
	await physics_frames(int(SafeRoom.USE_INTERVAL * PHYSICS_FPS) + MARGIN_FRAMES)
	me.wants_use = true
	await physics_frames(SETTLE_FRAMES)
	me.wants_use = false
	check(room.is_closed() and main.hud.prompt_label.text != "" and not main.hud.prompt_label.text.begins_with("Hold"),
		"use: with nobody down the use action works the door as before: closed=%s, prompt '%s'" % [room.is_closed(), main.hud.prompt_label.text])
	room.host_set_closed(false)
	# A bot near the door does not make for the safe room while a teammate is down.
	var bot: Player = main._create_player(Net.bot_id(2), Vector3.ZERO, 2, 0.0, main.BOT_WEAPON, main.BOT_OTHER)
	await physics_frames(SETTLE_FRAMES)
	_place(bot, outside + Vector3(0.0, 0.05, 0.0))
	_place(me, outside + room.global_transform.basis.x * (2.0 * NEAR) + Vector3(0.0, 0.05, 0.0))
	_place(other, outside + room.global_transform.basis.z * (rules.bot_help_range + BEYOND_RANGE) + Vector3(0.0, 0.05, 0.0))
	_down(other)
	await physics_frames(NAV_FRAMES / 4)
	var brain: BotBrain = bot.get_node("BotBrain") as BotBrain
	check(not brain._to_safe_room and room.contains(bot.global_position) == false,
		"f: a bot by the safe room does not go in while a teammate is down (%.0f m away, out of its range): making for it=%s" % [
			HelpActs.flat_distance(bot, other), brain._to_safe_room])
	other.health.host_get_up(rules.revive_health)
	await physics_frames(NAV_FRAMES / 4)
	check(brain._to_safe_room, "f: once nobody is down it makes for the room again: %s" % brain._to_safe_room)
	# A teammate down inside the room, its door shut, the bot outside: the
	# bot opens the door (a use press, as a person would) and helps him up.
	room.host_set_closed(true)
	_place(me, main.player_spawns[0])
	_place(other, room.center() + Vector3(0.0, 0.05, 0.0))
	_place(bot, outside + Vector3(0.0, 0.05, 0.0))
	await physics_frames(SETTLE_FRAMES)
	_down(other)
	var steps: int = await _steps_until(func() -> bool: return other.is_standing(), BOT_WALK_FRAMES)
	check(steps >= 0 and other.is_standing() and not room.is_closed(),
		"f: a bot outside the closed door, a teammate down inside (%.0f m away), opens the door and helps him up: up=%s after %d steps, door closed=%s" % [
			HelpActs.flat_distance(bot, other), other.is_standing(), steps, room.is_closed()])
	main.queue_free()
	await physics_frames(SETTLE_FRAMES)
