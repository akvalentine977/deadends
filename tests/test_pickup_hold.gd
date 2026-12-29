extends TestCase
## Taking pickups by holding the use action, on the host, without a network:
## the PICKUP kind of the help act (scripts/help_acts.gd), the pickups' rules,
## piles and highlight (scripts/pickups.gd), the use action's order and the
## HUD's words (scripts/main.gd), and a bot fetching a kit
## (scripts/bot_brain.gd). Every number is read from the level's data file or
## the scripts' constants, never written here. The two-machine side is
## tests/net/pickup_hold_driver.gd.
##
## What it pins (numbers as in the task's guarantees):
##   G1. walking over a kit and a pile, and standing on them for twice the
##       pick-up time without the use action, takes nothing (the host's own
##       player by its move intent; a client's player standing).
##   G2. holding the use action in reach for the full time takes it, after
##       the level's pickup_steps counted from the act's start; letting go
##       one step early takes nothing and the next hold starts from zero;
##       walking out of reach, or turning away, mid-hold cancels it.
##   G3. from in front of the kit, behind it and either side: just inside
##       the reach (facing it) takes it; just outside does not; facing away
##       just inside does not.
##   G4. a pile stays after use; the same player cannot use it again;
##       another player can; a full player's hold is refused and does not
##       spend his use (he can use it once short); after a round restart the
##       first can again; the uses are counted by place (Player.slot).
##   G5. a person whose place passes to a bot through the real leaving path
##       (Main._on_peer_left) leaves the place's use spent: the bot is
##       refused "already used" (not merely "nothing to gain"), and a person
##       standing in that place afterwards is refused too, short of rounds.
##   G6. pile_uses_per_player at 2 allows exactly two uses; at 0 (no limit)
##       five holds give five.
##   G7. the use action's order: a downed teammate and a kit both in reach
##       and faced: the hold helps the teammate up and the kit stays; a pile
##       he may use comes before a kit's self-heal, and (in the city) before
##       a safe room's door in reach; one he may not use falls through to
##       the heal, or the door.
##   G9. on a real seed (the city), a bot with no kit near a laid kit takes it
##       by a PICKUP act; in the room, while a living zombie is within the
##       bot's safe range it does not hold, and once the zombie is dead it
##       takes the kit.
##   G10. no Label3D under the Pickups node; the highlight goes BRIGHT within
##       HIGHLIGHT_RANGE and OFF beyond it for the screen's own player only,
##       DULL for a kit he may not take and a pile his place has used,
##       highlight_changed reporting each change.
##   HUD: "Hold <use key>: med kit" with the use action's current binding;
##       "Med kit: Carrying one" and "Ammunition: Already used" when refused;
##       the progress line and bar mid-hold.
## Side effects: builds test-room and city levels and frees them; sets
## Net.level, Net.difficulty, Net.bots, the slots in play and the seed for a
## while, and changes pile_uses_per_player in memory for G6; puts them back.

const PHYSICS_FPS: int = 60
const SETTLE_FRAMES: int = 3
## Steps a hold's completion may differ from the level's count by.
const STEP_SLACK: int = 1
## Made-up client machines whose players the host keeps.
const A_ID: int = 81
const B_ID: int = 82
const C_ID: int = 83
const LEAVER_ID: int = 84
const NEWCOMER_ID: int = 85
## Where pickups are laid in the room (clear of its crates), and where a
## player is put out of the way.
const SPOT := Vector3(0.0, 0.0, 3.0)
const AWAY := Vector3(-10.0, 0.05, 10.0)
## The height a player's feet are put at above the floor.
const LIFT: float = 0.05
## Metres inside and outside the reach the G3 places are.
const EDGE: float = 0.05
## Metres from a downed teammate the helper stands (inside the help reach).
const NEAR: float = 1.2
## Spare rifle rounds of a player who is "short".
const SHORT_RIFLE: int = 0
## Hit points taken off a player to make him hurt.
const HURT: float = 70.0
## Holds in the no-limit check, and metres between G6's piles (so the
## player at one is out of reach of the other).
const MANY: int = 5
const G6_SPACING: float = 3.0
## Metres within and beyond HIGHLIGHT_RANGE the highlight checks stand.
const HIGHLIGHT_EDGE: float = 0.1
## A city seed (as tests/test_pickups.gd) whose normal level lays kits.
const SEED: int = 99
## Seconds given to a bot to walk to a kit (the hold is added), and the
## metres from the kit it starts.
const BOT_WALK_SECONDS: float = 8.0
const BOT_GAP: float = 3.0
## The zombie of the safety check: metres from the bot (inside
## BotBrain.SELF_HEAL_SAFE_RANGE), its hit points (enough to outlast the
## watch), and seconds watched.
const ZOMBIE_GAP: float = 5.0
const TOUGH: float = 100000.0
const WATCH_SECONDS: float = 4.0
## Seconds a completed section waits in the city (none here completes).
const TEST_PAUSE: float = 30.0


func run() -> void:
	var saved_level: Net.Level = Net.level
	var saved: Array[int] = [Net.difficulty, Net.forced_seed, Net.wanted_weapon, Net.wanted_primary, Net.wanted_secondary]
	var saved_room: bool = Net.room_pickups
	var saved_bots: bool = Net.bots
	var saved_slots: Array = Net.slots_in_play.duplicate()
	Net.wanted_weapon = Weapons.Kind.PISTOL
	Net.wanted_primary = Weapons.Kind.RIFLE
	Net.wanted_secondary = Weapons.Kind.PISTOL
	Net.room_pickups = false
	await _check_g1_walk_over()
	await _check_g2_hold()
	await _check_g3_all_round()
	await _check_g4_pile()
	await _check_g5_by_place()
	await _check_g6_limit()
	await _check_g7_order()
	await _check_g10_highlight_and_hud()
	await _check_g9_bot_city()
	await _check_g9_bot_safety()
	Net.level = saved_level
	Net.difficulty = saved[0]
	Net.forced_seed = saved[1]
	Net.wanted_weapon = saved[2]
	Net.wanted_primary = saved[3]
	Net.wanted_secondary = saved[4]
	Net.room_pickups = saved_room
	Net.bots = saved_bots
	Net.slots_in_play.assign(saved_slots)
	Net.begin_section(0, 0, Sections.DEFAULT_COUNT)
	HitRules.reset()


# --- Helpers --------------------------------------------------------------------

## A level on difficulty `level`: the test room, or the city of SEED.
func _new_level(level: int = Difficulties.BASELINE, city: bool = false) -> Node3D:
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


func _turn_away(one: Player) -> void:
	one.rotation.y += PI
	one._net_yaw = one.rotation.y


func _take_steps() -> int:
	return Difficulties.current().pickup_steps()


## The host's count of `one`'s rifle spare rounds.
func _rifle(one: Player) -> int:
	return one.guns[Weapons.Carry.PRIMARY].in_reserve


func _short(one: Player) -> void:
	var gun: Weapon = one.guns[Weapons.Carry.PRIMARY]
	gun.set_rounds(gun.in_magazine, SHORT_RIFLE)


func _full(one: Player) -> void:
	for gun: Weapon in one.guns:
		gun.set_rounds(gun.in_magazine, Difficulties.current().starting_spare(gun.data))


## What a use of a pile leaves the rifle at, from SHORT_RIFLE.
func _rifle_after_use() -> int:
	return Difficulties.current().box_topped_up(Weapons.data(Weapons.Kind.RIFLE), SHORT_RIFLE)


## `one` (a player the host keeps) holds to take for the full time and a
## margin, then lets go. Returns whether a PICKUP act ran.
func _hold(main: Node3D, one: Player) -> bool:
	var ran: Array[bool] = [false]
	main.help.host_hold_take(one)
	for i in _take_steps() + SETTLE_FRAMES:
		await physics_frames(1)
		if main.help.pickup_of(one) >= 0:
			ran[0] = true
	main.help.host_hold(one, 0)
	await physics_frames(1)
	return ran[0]


## Steps until `cond` is true (at most `limit`), or -1.
func _steps_until(cond: Callable, limit: int) -> int:
	for i in limit:
		if cond.call():
			return i
		await physics_frames(1)
	return -1 if not cond.call() else limit


# --- G1. Walking over takes nothing ---------------------------------------------

func _check_g1_walk_over() -> void:
	var main: Node3D = await _new_level()
	var pickups: Pickups = main.pickups
	var me: Player = main.player
	var a: Player = main._create_player(A_ID, AWAY, 1)
	await physics_frames(SETTLE_FRAMES)
	var kit_at: Vector3 = SPOT
	var pile_at: Vector3 = SPOT + Vector3(0.0, 0.0, -3.0)
	var kit: int = pickups.host_place_at(Pickups.Kind.MED_KIT, kit_at)
	var pile: int = pickups.host_place_at(Pickups.Kind.AMMO_PILE, pile_at)
	_short(me)
	_short(a)
	var takes: Array[int] = [0]
	pickups.picked_up.connect(func(_kind: int, _by: Player, _at: Vector3) -> void: takes[0] += 1)
	# The host's own player walks over both, by its move intent (north, -Z).
	_place(me, kit_at + Vector3(0.0, LIFT, 2.0))
	_face(me, pile_at + Vector3(0.0, LIFT, -2.0))
	await physics_frames(SETTLE_FRAMES)
	var start_z: float = me.global_position.z
	me.move_intent = Vector2(0.0, 1.0)
	await _steps_until(func() -> bool: return me.global_position.z < pile_at.z - 1.0, PHYSICS_FPS * 4)
	me.move_intent = Vector2.ZERO
	check(me.global_position.z < pile_at.z - 1.0 and start_z > kit_at.z, "G1: (setup) the host's player walked over the kit and the pile: z %.2f to %.2f" % [start_z, me.global_position.z])
	check(me.med_kits == 0 and pickups.count() == 2 and _rifle(me) == SHORT_RIFLE and pickups.uses_of(me.slot, pile) == 0 and takes[0] == 0,
		"G1: walking over a kit and a pile takes nothing: kits %d, %d lying, rifle %d, uses %d, takes %d" % [me.med_kits, pickups.count(), _rifle(me), pickups.uses_of(me.slot, pile), takes[0]])
	# Standing on each for twice the pick-up time, without the use action.
	for one: Player in [me, a]:
		for at: Vector3 in [kit_at, pile_at]:
			_place(one, at + Vector3(0.0, LIFT, 0.0))
			await physics_frames(_take_steps() * 2)
			_place(one, AWAY)
	check(me.med_kits == 0 and a.med_kits == 0 and pickups.count() == 2 and _rifle(me) == SHORT_RIFLE and _rifle(a) == SHORT_RIFLE and takes[0] == 0 and pickups.kind_of(kit) == Pickups.Kind.MED_KIT,
		"G1: standing on each for %d steps (twice the pick-up time) without the use action takes nothing (own player and a client's): kits %d/%d, %d lying, rifles %d/%d, takes %d" % [
			_take_steps() * 2, me.med_kits, a.med_kits, pickups.count(), _rifle(me), _rifle(a), takes[0]])
	await _free_level(main)


# --- G2. The hold -----------------------------------------------------------------

func _check_g2_hold() -> void:
	var main: Node3D = await _new_level()
	var pickups: Pickups = main.pickups
	var acts: HelpActs = main.help
	var a: Player = main._create_player(A_ID, AWAY, 1)
	await physics_frames(SETTLE_FRAMES)
	_place(main.player, AWAY)
	var needed: int = _take_steps()
	check(needed == DownRules.steps(Difficulties.current().pickup_seconds) and needed > 0, "G2: (setup) the hold is the level's %.1f s: %d steps" % [Difficulties.current().pickup_seconds, needed])
	var kit: int = pickups.host_place_at(Pickups.Kind.MED_KIT, SPOT)
	var stand: Vector3 = SPOT + Vector3(0.0, LIFT, Pickups.REACH * 0.5)
	_place(a, stand)
	_face(a, SPOT)
	await physics_frames(SETTLE_FRAMES)
	# The full time.
	acts.host_hold_take(a)
	var started: int = await _steps_until(func() -> bool: return acts.pickup_of(a) == kit, SETTLE_FRAMES)
	var took: int = await _steps_until(func() -> bool: return a.med_kits == 1, needed + SETTLE_FRAMES)
	acts.host_hold(a, 0)
	check(started >= 0 and acts.kind_of(a) == -1 and a.med_kits == 1 and pickups.count() == 0 and absi(took - needed) <= STEP_SLACK,
		"G2: holding the use action in reach, facing it, takes the kit after %d steps from the act's start: started %s, taken after %d steps, kits %d, %d lying" % [
			needed, started >= 0, took, a.med_kits, pickups.count()])
	# One step early.
	a.host_set_med_kits(0)
	kit = pickups.host_place_at(Pickups.Kind.MED_KIT, SPOT)
	await physics_frames(SETTLE_FRAMES)
	acts.host_hold_take(a)
	await _steps_until(func() -> bool: return acts.steps_of(a) >= needed - 1, needed + SETTLE_FRAMES)
	var at_release: int = acts.steps_of(a)
	acts.host_hold(a, 0)
	await physics_frames(SETTLE_FRAMES)
	check(at_release == needed - 1 and a.med_kits == 0 and pickups.count() == 1 and acts.kind_of(a) == -1,
		"G2: letting go one step early (%d of %d) takes nothing: kits %d, %d lying, act %d" % [at_release, needed, a.med_kits, pickups.count(), acts.kind_of(a)])
	acts.host_hold_take(a)
	await physics_frames(1)
	var fresh: int = acts.steps_of(a)
	took = await _steps_until(func() -> bool: return a.med_kits == 1, needed + SETTLE_FRAMES)
	acts.host_hold(a, 0)
	check(fresh == 0 and a.med_kits == 1 and took >= needed - STEP_SLACK,
		"G2: the next hold starts from zero (%d steps after its first step) and needs the full time again: taken after %d more steps (needed %d)" % [fresh, took, needed])
	# Out of reach mid-hold.
	a.host_set_med_kits(0)
	kit = pickups.host_place_at(Pickups.Kind.MED_KIT, SPOT)
	_place(a, stand)
	_face(a, SPOT)
	await physics_frames(SETTLE_FRAMES)
	acts.host_hold_take(a)
	await physics_frames(needed / 2)
	var running: bool = acts.pickup_of(a) == kit
	_place(a, SPOT + Vector3(0.0, LIFT, Pickups.REACH + EDGE))
	await physics_frames(needed)
	acts.host_hold(a, 0)
	check(running and a.med_kits == 0 and pickups.count() == 1,
		"G2: walking out of reach (%.2f m) mid-hold cancels it: was running %s, kits %d, %d lying" % [Pickups.REACH + EDGE, running, a.med_kits, pickups.count()])
	# Turning away mid-hold.
	_place(a, stand)
	_face(a, SPOT)
	await physics_frames(SETTLE_FRAMES)
	acts.host_hold_take(a)
	await physics_frames(needed / 2)
	running = acts.pickup_of(a) == kit
	_turn_away(a)
	await physics_frames(needed)
	acts.host_hold(a, 0)
	check(running and a.med_kits == 0 and pickups.count() == 1,
		"G2: turning away mid-hold cancels it: was running %s, kits %d, %d lying" % [running, a.med_kits, pickups.count()])
	await _free_level(main)


# --- G3. From all round ------------------------------------------------------------

func _check_g3_all_round() -> void:
	var main: Node3D = await _new_level()
	var pickups: Pickups = main.pickups
	var a: Player = main._create_player(A_ID, AWAY, 1)
	await physics_frames(SETTLE_FRAMES)
	_place(main.player, AWAY)
	var sides: Dictionary = {"in front (north)": Vector3(0.0, 0.0, -1.0), "behind (south)": Vector3(0.0, 0.0, 1.0),
		"to the east": Vector3(1.0, 0.0, 0.0), "to the west": Vector3(-1.0, 0.0, 0.0)}
	var wrong: Array[String] = []
	var cases: int = 0
	for side: String in sides:
		var way: Vector3 = sides[side]
		for case: Array in [["just inside", Pickups.REACH - EDGE, false, true], ["just outside", Pickups.REACH + EDGE, false, false], ["facing away just inside", Pickups.REACH - EDGE, true, false]]:
			if pickups.count() == 0:
				pickups.host_place_at(Pickups.Kind.MED_KIT, SPOT)
			a.host_set_med_kits(0)
			_place(a, SPOT + way * float(case[1]) + Vector3(0.0, LIFT, 0.0))
			_face(a, SPOT)
			if bool(case[2]):
				_turn_away(a)
			await physics_frames(SETTLE_FRAMES)
			await _hold(main, a)
			var took: bool = a.med_kits == 1
			cases += 1
			if took != bool(case[3]):
				wrong.append("%s, %s (%.2f m): took %s" % [side, case[0], float(case[1]), took])
	check(wrong.is_empty() and cases == 12,
		"G3: from in front, behind and either side, just inside the %.2f m reach facing it takes the kit, just outside or facing away does not (%d cases): wrong %s" % [Pickups.REACH, cases, wrong])
	await _free_level(main)


# --- G4. A pile -----------------------------------------------------------------------

func _check_g4_pile() -> void:
	var main: Node3D = await _new_level()
	var pickups: Pickups = main.pickups
	var a: Player = main._create_player(A_ID, AWAY, 1)
	var b: Player = main._create_player(B_ID, AWAY, 2)
	var c: Player = main._create_player(C_ID, AWAY, 3)
	await physics_frames(SETTLE_FRAMES)
	_place(main.player, AWAY)
	check(Difficulties.current().pile_uses_per_player == 1, "G4: (setup) the baseline allows %d use of a pile per place" % Difficulties.current().pile_uses_per_player)
	var pile: int = pickups.host_place_at(Pickups.Kind.AMMO_PILE, SPOT)
	var stand: Vector3 = SPOT + Vector3(0.0, LIFT, Pickups.REACH * 0.5)
	var use: Callable = func(one: Player) -> void:
		_place(one, stand)
		_face(one, SPOT)
	use.call(a)
	_short(a)
	await physics_frames(SETTLE_FRAMES)
	await _hold(main, a)
	check(_rifle(a) == _rifle_after_use() and pickups.count() == 1 and pickups.kind_of(pile) == Pickups.Kind.AMMO_PILE and pickups.uses_of(a.slot, pile) == 1,
		"G4: a player short of rounds uses the pile: rifle %d (expected %d); the pile stays: %d lying; his place's uses %d" % [_rifle(a), _rifle_after_use(), pickups.count(), pickups.uses_of(a.slot, pile)])
	_short(a)
	var ran: bool = await _hold(main, a)
	check(_rifle(a) == SHORT_RIFLE and not ran and pickups.uses_of(a.slot, pile) == 1 and pickups.refusal_for(a, pile) == Pickups.Refusal.ALREADY_USED,
		"G4: the same player, short again, cannot use it again: rifle %d, act ran %s, uses %d, refusal %d" % [_rifle(a), ran, pickups.uses_of(a.slot, pile), pickups.refusal_for(a, pile)])
	_place(a, AWAY)
	use.call(b)
	_short(b)
	await physics_frames(SETTLE_FRAMES)
	await _hold(main, b)
	check(_rifle(b) == _rifle_after_use() and pickups.uses_of(b.slot, pile) == 1 and pickups.count() == 1,
		"G4: another player can: rifle %d, uses %d, %d lying" % [_rifle(b), pickups.uses_of(b.slot, pile), pickups.count()])
	_place(b, AWAY)
	use.call(c)
	_full(c)
	var full_rifle: int = _rifle(c)
	await physics_frames(SETTLE_FRAMES)
	ran = await _hold(main, c)
	check(_rifle(c) == full_rifle and not ran and pickups.uses_of(c.slot, pile) == 0 and pickups.refusal_for(c, pile) == Pickups.Refusal.NOTHING_TO_GAIN,
		"G4: a full player's hold is refused and spends no use: rifle %d, act ran %s, uses %d" % [_rifle(c), ran, pickups.uses_of(c.slot, pile)])
	_short(c)
	await _hold(main, c)
	check(_rifle(c) == _rifle_after_use() and pickups.uses_of(c.slot, pile) == 1, "G4: short afterwards, he uses it: rifle %d, uses %d" % [_rifle(c), pickups.uses_of(c.slot, pile)])
	# A restart forgets the uses.
	main.restart_round()
	await physics_frames(SETTLE_FRAMES)
	check(pickups.kind_of(pile) == Pickups.Kind.AMMO_PILE and pickups.uses_of(a.slot, pile) == 0, "G4: a restart keeps the pile and forgets the uses: kind %d, uses %d" % [pickups.kind_of(pile), pickups.uses_of(a.slot, pile)])
	use.call(a)
	_short(a)
	await physics_frames(SETTLE_FRAMES)
	await _hold(main, a)
	check(_rifle(a) == _rifle_after_use() and pickups.uses_of(a.slot, pile) == 1, "G4: after a round restart he can use it again: rifle %d, uses %d" % [_rifle(a), pickups.uses_of(a.slot, pile)])
	await _free_level(main)


# --- G5. Counted by place -------------------------------------------------------------

func _check_g5_by_place() -> void:
	Net.bots = true
	Net.slots_in_play.assign([0, 1, 2, 3])
	var main: Node3D = await _new_level()
	var pickups: Pickups = main.pickups
	_place(main.player, AWAY)
	var place: int = 2
	main._remove_player_everywhere(Net.bot_id(place))
	await physics_frames(SETTLE_FRAMES)
	var leaver: Player = main._create_player(LEAVER_ID, AWAY, place, 0.0)
	await physics_frames(SETTLE_FRAMES)
	var pile: int = pickups.host_place_at(Pickups.Kind.AMMO_PILE, SPOT)
	_place(leaver, SPOT + Vector3(0.0, LIFT, Pickups.REACH * 0.5))
	_face(leaver, SPOT)
	_short(leaver)
	await physics_frames(SETTLE_FRAMES)
	await _hold(main, leaver)
	check(pickups.uses_of(place, pile) == 1 and _rifle(leaver) == _rifle_after_use(), "G5: (setup) a person in place %d uses the pile: uses %d" % [place, pickups.uses_of(place, pile)])
	# He leaves: a bot takes the place over (the real path).
	main._on_peer_left(LEAVER_ID)
	await physics_frames(1)
	var bot: Player = main.players_root.get_node_or_null(str(Net.bot_id(place))) as Player
	check(bot != null and bot.slot == place, "G5: (setup) a bot holds the place now")
	if bot == null:
		await _free_level(main)
		Net.bots = false
		return
	bot.get_node("BotBrain").set_physics_process(false)
	check(pickups.refusal_for(bot, pile) == Pickups.Refusal.ALREADY_USED and pickups.used_up(bot, pile),
		"G5: the bot in that place is refused 'already used' (counted like anyone, before 'nothing to gain'): refusal %d" % pickups.refusal_for(bot, pile))
	# A person takes the place from the bot.
	var stood: Vector3 = bot.global_position
	main._remove_player_everywhere(bot.peer_id)
	await physics_frames(SETTLE_FRAMES)
	var newcomer: Player = main._create_player(NEWCOMER_ID, stood, place, 0.0)
	await physics_frames(SETTLE_FRAMES)
	_place(newcomer, SPOT + Vector3(0.0, LIFT, Pickups.REACH * 0.5))
	_face(newcomer, SPOT)
	_short(newcomer)
	await physics_frames(SETTLE_FRAMES)
	var ran: bool = await _hold(main, newcomer)
	check(not ran and _rifle(newcomer) == SHORT_RIFLE and pickups.refusal_for(newcomer, pile) == Pickups.Refusal.ALREADY_USED and pickups.uses_of(place, pile) == 1,
		"G5: a person taking that place over, short of rounds, cannot use it either: act ran %s, rifle %d, refusal %d, uses %d" % [ran, _rifle(newcomer), pickups.refusal_for(newcomer, pile), pickups.uses_of(place, pile)])
	await _free_level(main)
	Net.bots = false


# --- G6. The limit ---------------------------------------------------------------------

func _check_g6_limit() -> void:
	var main: Node3D = await _new_level()
	var data: DifficultyData = Difficulties.current()
	var saved: int = data.pile_uses_per_player
	var pickups: Pickups = main.pickups
	var a: Player = main._create_player(A_ID, AWAY, 1)
	await physics_frames(SETTLE_FRAMES)
	_place(main.player, AWAY)
	for limit: int in [2, 0]:
		data.pile_uses_per_player = limit
		# Each limit's pile on its own spot, away from the one before.
		var at: Vector3 = SPOT + Vector3(G6_SPACING * (2 - limit), 0.0, 0.0)
		var pile: int = pickups.host_place_at(Pickups.Kind.AMMO_PILE, at)
		_place(a, at + Vector3(0.0, LIFT, Pickups.REACH * 0.5))
		_face(a, at)
		var given: int = 0
		var tries: int = 3 if limit > 0 else MANY
		for i in tries:
			_short(a)
			await physics_frames(SETTLE_FRAMES)
			await _hold(main, a)
			given += 1 if _rifle(a) != SHORT_RIFLE else 0
		var expected: int = limit if limit > 0 else tries
		check(given == expected and pickups.uses_of(a.slot, pile) == expected,
			"G6: pile_uses_per_player %d: %d holds give %d uses (expected %d), counted %d" % [limit, tries, given, expected, pickups.uses_of(a.slot, pile)])
		_place(a, AWAY)
		main.restart_round()
		await physics_frames(SETTLE_FRAMES)
	data.pile_uses_per_player = saved
	await _free_level(main)


# --- G7. The use action's order -------------------------------------------------------

func _check_g7_order() -> void:
	var main: Node3D = await _new_level()
	var pickups: Pickups = main.pickups
	var acts: HelpActs = main.help
	var me: Player = main.player
	var mate: Player = main._create_player(A_ID, AWAY, 1)
	await physics_frames(SETTLE_FRAMES)
	var kit: int = pickups.host_place_at(Pickups.Kind.MED_KIT, SPOT)
	_place(me, SPOT + Vector3(0.0, LIFT, Pickups.REACH * 0.5))
	_place(mate, me.global_position + Vector3(NEAR * 0.5, 0.0, -NEAR * 0.5))
	_face(me, SPOT)
	mate.health.apply_damage(mate.health.health)
	await physics_frames(SETTLE_FRAMES)
	check(mate.is_down() and pickups.choice_for(me) == kit, "G7: (setup) a downed teammate and a kit he may take are both in reach and faced")
	check(main.use_choice(me)[0] == main.UseAct.REVIVE, "G7: the use action means the teammate: %s" % [main.use_choice(me)])
	me.wants_use = true
	await physics_frames(SETTLE_FRAMES)
	var kind: int = acts.kind_of(me)
	var up: int = await _steps_until(func() -> bool: return mate.is_standing(), DownRules.current().revive_steps() + PHYSICS_FPS)
	me.wants_use = false
	await physics_frames(1)
	check(kind == HelpActs.Kind.REVIVE and up >= 0 and pickups.kind_of(kit) == Pickups.Kind.MED_KIT and me.med_kits == 0,
		"G7: the hold helps him up (kind %d), and the kit is still lying when he stands: up %s, kit there %s, kits %d" % [kind, up >= 0, pickups.kind_of(kit) == Pickups.Kind.MED_KIT, me.med_kits])
	await _free_level(main)
	# A pile before the self-heal, on a level with kits.
	main = await _new_level(Difficulties.Level.NORMAL)
	pickups = main.pickups
	me = main.player
	await physics_frames(SETTLE_FRAMES)
	var pile: int = pickups.host_place_at(Pickups.Kind.AMMO_PILE, SPOT)
	_place(me, SPOT + Vector3(0.0, LIFT, Pickups.REACH * 0.5))
	_face(me, SPOT)
	me.health.apply_damage(HURT)
	_short(me)
	await physics_frames(SETTLE_FRAMES)
	check(me.med_kits == 1 and main.use_choice(me)[0] == main.UseAct.PICKUP,
		"G7: hurt, carrying a kit, short of rounds by a pile: the pile comes before the heal: %s" % [main.use_choice(me)])
	me.wants_use = true
	await physics_frames(_take_steps() + SETTLE_FRAMES)
	me.wants_use = false
	await physics_frames(1)
	check(pickups.uses_of(me.slot, pile) == 1 and me.med_kits == 1 and main.use_choice(me)[0] == main.UseAct.HEAL_SELF,
		"G7: the hold used the pile, not the kit; the pile used, the use action falls through to the heal: uses %d, kits %d, %s" % [pickups.uses_of(me.slot, pile), me.med_kits, main.use_choice(me)])
	await _free_level(main)


# --- G10. No text; the highlight; and the HUD's words ------------------------------

func _check_g10_highlight_and_hud() -> void:
	var main: Node3D = await _new_level()
	var pickups: Pickups = main.pickups
	var me: Player = main.player
	var a: Player = main._create_player(A_ID, AWAY, 1)
	await physics_frames(SETTLE_FRAMES)
	var kit: int = pickups.host_place_at(Pickups.Kind.MED_KIT, SPOT)
	var pile: int = pickups.host_place_at(Pickups.Kind.AMMO_PILE, SPOT + Vector3(6.0, 0.0, 0.0))
	await physics_frames(SETTLE_FRAMES)
	var labels: Array[Node] = pickups.find_children("*", "Label3D", true, false)
	check(labels.is_empty() and pickups.get_child_count() == 2, "G10: no Label3D under the Pickups node (%d pickups): %d found" % [pickups.get_child_count(), labels.size()])
	var said: Array = []
	pickups.highlight_changed.connect(func(id: int, _kind: int, state: int) -> void: said.append([id, state]))
	var range_m: float = Pickups.HIGHLIGHT_RANGE
	# Only the screen's own player counts: a client's player beside the kit.
	_place(me, AWAY)
	_place(a, SPOT + Vector3(0.0, LIFT, 1.0))
	await physics_frames(SETTLE_FRAMES)
	check(pickups.highlight_of(kit) == Pickups.Highlight.OFF, "G10: another player beside the kit lights nothing on this screen: %d" % pickups.highlight_of(kit))
	_place(a, AWAY)
	_place(me, SPOT + Vector3(0.0, LIFT, range_m - HIGHLIGHT_EDGE))
	await physics_frames(SETTLE_FRAMES)
	check(pickups.highlight_of(kit) == Pickups.Highlight.BRIGHT and said.has([kit, Pickups.Highlight.BRIGHT]),
		"G10: the own player %.1f m from the kit (inside %.1f m), carrying none: BRIGHT, and said so: %d, %s" % [range_m - HIGHLIGHT_EDGE, range_m, pickups.highlight_of(kit), said])
	_place(me, SPOT + Vector3(0.0, LIFT, range_m + HIGHLIGHT_EDGE))
	await physics_frames(SETTLE_FRAMES)
	check(pickups.highlight_of(kit) == Pickups.Highlight.OFF and said.back() == [kit, Pickups.Highlight.OFF],
		"G10: %.1f m off (outside): OFF again: %d, last said %s" % [range_m + HIGHLIGHT_EDGE, pickups.highlight_of(kit), said.back()])
	# The prompt, the progress line and bar, in reach.
	_place(me, SPOT + Vector3(0.0, LIFT, Pickups.REACH * 0.5))
	_face(me, SPOT)
	await physics_frames(SETTLE_FRAMES)
	var key: String = GameInput.action_binding_name("use")
	check(main.hud.prompt_label.text == main.PROMPT_TAKE % [key, "med kit"] and main.hud.prompt_label.text == "Hold %s: med kit" % key,
		"G10: in reach the HUD offers '%s' with the use action's binding: '%s'" % [main.PROMPT_TAKE % [key, "med kit"], main.hud.prompt_label.text])
	me.wants_use = true
	await physics_frames(_take_steps() / 2)
	var line: String = main.hud.help_label.text
	var bar: float = main.hud.help_bar.value
	var shown: bool = main.hud.help_bar.visible
	await physics_frames(_take_steps())
	me.wants_use = false
	check(line == main.TAKING_TEXT % "med kit" and shown and bar > 0.3 and bar < 0.7,
		"G10: mid-hold the HUD says '%s' with the bar about half: '%s', bar shown %s at %.2f" % [main.TAKING_TEXT % "med kit", line, shown, bar])
	# DULL: carrying one, by another kit; and a pile his place has used.
	check(me.med_kits == 1, "G10: (setup) he took it")
	var second: int = pickups.host_place_at(Pickups.Kind.MED_KIT, SPOT)
	await physics_frames(SETTLE_FRAMES)
	check(pickups.highlight_of(second) == Pickups.Highlight.DULL and main.hud.prompt_label.text == "Med kit: %s" % Pickups.REFUSAL_TEXTS[Pickups.Refusal.CARRYING_ONE],
		"G10: a kit he may not take (carrying one) is DULL, and the HUD says why: %d, '%s'" % [pickups.highlight_of(second), main.hud.prompt_label.text])
	var pile_at: Vector3 = pickups.place_of(pile)
	_place(me, pile_at + Vector3(0.0, LIFT, Pickups.REACH * 0.5))
	_face(me, pile_at)
	_short(me)
	await physics_frames(SETTLE_FRAMES)
	check(pickups.highlight_of(pile) == Pickups.Highlight.BRIGHT and main.hud.prompt_label.text == "Hold %s: ammunition" % key,
		"G10: short of rounds by a pile: BRIGHT, '%s'" % main.hud.prompt_label.text)
	me.wants_use = true
	await physics_frames(_take_steps() + SETTLE_FRAMES)
	me.wants_use = false
	_short(me)
	await physics_frames(SETTLE_FRAMES)
	check(pickups.uses_of(me.slot, pile) == 1 and pickups.highlight_of(pile) == Pickups.Highlight.DULL and main.hud.prompt_label.text == "Ammunition: %s" % Pickups.REFUSAL_TEXTS[Pickups.Refusal.ALREADY_USED],
		"G10: the pile used, short again: DULL, and the HUD says '%s': uses %d, %d, '%s'" % [
			"Ammunition: " + Pickups.REFUSAL_TEXTS[Pickups.Refusal.ALREADY_USED], pickups.uses_of(me.slot, pile), pickups.highlight_of(pile), main.hud.prompt_label.text])
	await _free_level(main)


# --- G9. A bot fetches a kit by holding ------------------------------------------------

func _check_g9_bot_city() -> void:
	var main: Node3D = await _new_level(Difficulties.Level.NORMAL, true)
	var pickups: Pickups = main.pickups
	var acts: HelpActs = main.help
	var kit: int = -1
	for item: Array in pickups.items():
		if int(item[1]) == Pickups.Kind.MED_KIT:
			kit = int(item[0])
			break
	check(kit >= 0, "G9: (setup) the city of seed %d on normal lays a kit" % SEED)
	if kit < 0:
		await _free_level(main)
		return
	var kit_at: Vector3 = pickups.place_of(kit)
	var bot: Player = main._create_player(Net.bot_id(1), kit_at + Vector3(BOT_GAP, LIFT, 0.0), 1, 0.0, main.BOT_WEAPON, main.BOT_OTHER)
	await physics_frames(SETTLE_FRAMES)
	bot.host_set_med_kits(0)
	check(main.player.med_kits == 1, "G9: (setup) the person carries his starting kit, so does not need this one")
	var acted: Array[bool] = [false]
	var limit: int = int(BOT_WALK_SECONDS * PHYSICS_FPS) + _take_steps()
	var took: int = -1
	for i in limit:
		await physics_frames(1)
		if acts.pickup_of(bot) == kit:
			acted[0] = true
		if bot.med_kits == 1:
			took = i
			break
	check(took >= 0 and acted[0] and pickups.kind_of(kit) == -1,
		"G9: on seed %d a bot %.0f m from a kit goes to it and takes it by holding the use intent (a PICKUP act ran %s): kits %d after %d steps, kit gone %s" % [
			SEED, BOT_GAP, acted[0], bot.med_kits, took, pickups.kind_of(kit) == -1])
	# G7 again, here where there is a door: a pile he may use comes before it.
	var me: Player = main.player
	var room: SafeRoom = main.city.safe_room
	var out: Vector3 = room.global_transform.basis.z
	var stand: Vector3 = room.door_position() + out * (SafeRoom.USE_RANGE - Pickups.REACH) + Vector3(0.0, LIFT, 0.0)
	var pile_at: Vector3 = stand + out * (Pickups.REACH * 0.5)
	pile_at.y = 0.0
	pickups.host_place_at(Pickups.Kind.AMMO_PILE, pile_at)
	_place(me, stand)
	_face(me, pile_at)
	_short(me)
	await physics_frames(SETTLE_FRAMES)
	check(main._door_in_reach(me) != null and main.use_choice(me)[0] == main.UseAct.PICKUP,
		"G7: a door and a pile he may use both in reach: the pile comes first: door in reach %s, %s" % [main._door_in_reach(me) != null, main.use_choice(me)])
	_full(me)
	await physics_frames(SETTLE_FRAMES)
	check(main.use_choice(me)[0] == main.UseAct.DOOR, "G7: with nothing to gain from it, the door: %s" % [main.use_choice(me)])
	await _free_level(main)


func _check_g9_bot_safety() -> void:
	var main: Node3D = await _new_level(Difficulties.Level.NORMAL)
	var pickups: Pickups = main.pickups
	var acts: HelpActs = main.help
	_place(main.player, AWAY)
	var bot: Player = main._create_player(Net.bot_id(1), SPOT + Vector3(BOT_GAP, LIFT, 0.0), 1, 0.0, main.BOT_WEAPON, main.BOT_OTHER)
	await physics_frames(SETTLE_FRAMES)
	bot.host_set_med_kits(0)
	var kit: int = pickups.host_place_at(Pickups.Kind.MED_KIT, SPOT)
	var zombie: Zombie = main.spawner.spawn_at(SPOT + Vector3(-ZOMBIE_GAP, 0.0, 0.0))
	await physics_frames(1)
	zombie.set_physics_process(false)
	Health.find_on(zombie).max_health = TOUGH
	Health.find_on(zombie).health = TOUGH
	var held: Array[bool] = [false]
	for i in int(WATCH_SECONDS * PHYSICS_FPS):
		await physics_frames(1)
		if acts.pickup_of(bot) >= 0 or bot.wants_use:
			held[0] = true
	check(BotBrain.SELF_HEAL_SAFE_RANGE > ZOMBIE_GAP + Pickups.REACH and not held[0] and bot.med_kits == 0 and pickups.kind_of(kit) == Pickups.Kind.MED_KIT,
		"G9: with a living zombie within %.0f m it never holds the use intent at the kit in %.0f s: held %s, kits %d" % [BotBrain.SELF_HEAL_SAFE_RANGE, WATCH_SECONDS, held[0], bot.med_kits])
	Health.find_on(zombie).kill()
	var took: int = await _steps_until(func() -> bool: return bot.med_kits == 1, int(BOT_WALK_SECONDS * PHYSICS_FPS) + _take_steps())
	check(took >= 0 and pickups.kind_of(kit) == -1, "G9: once the zombie is dead it takes the kit: kits %d after %d steps" % [bot.med_kits, took])
	await _free_level(main)
