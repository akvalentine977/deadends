extends TestCase
## The bot brain (scripts/bot_brain.gd), headless: in the grey test room it
## takes a player over, stands still alone, follows the human without
## teleporting, shoots a zombie, and lets go when dead; in a city it goes into
## the safe room to the place of its seat and raises the use intent for the
## door only when everyone else is in. The level's own handling of a bot's
## door use is not tested here.

## A run seed whose first two sections both have barricades, as in
## tests/test_safe_room.gd.
const SEED: int = 99
const PHYSICS_FPS: int = 60
## Physics steps a change is given to be noticed by the level.
const NOTICE_FRAMES: int = 10
## Physics steps the walkable-area map is given to come into use.
const NAV_FRAMES: int = 240
## Net ids of bots (negative: no person owns them).
const BOT_A: int = -1
const BOT_B: int = -2
## Damage that kills anything in the game at once.
const LETHAL: float = 100000.0
## Metres between the bot and the human in the follow check, and the margin
## beyond STOP_DISTANCE within which the bot must end.
const FOLLOW_GAP: float = 20.0
const STOP_MARGIN: float = 1.0
## Physics steps the follow check is given (20 m at walking pace is about 4 s).
const FOLLOW_FRAMES: int = 1200
## The biggest single physics step a walking bot may make, in metres
## (sprinting is 7.5 m/s, 0.125 m a step); a teleport would be far more.
const MAX_STEP: float = 0.5
## Test-room spots, clear of the crates: where the bot and the human start.
const ROOM_BOT_AT := Vector3(-10.0, 0.0, 10.0)
const ROOM_HUMAN_AT := Vector3(10.0, 0.0, 10.0)
## Where a zombie appears for the shooting check, and where the human stands.
const ZOMBIE_AT := Vector3(-4.0, 0.0, -8.0)
const SHOOT_HUMAN_AT := Vector3(3.0, 0.0, 2.0)
## Physics steps the shooting check is given.
const SHOOT_FRAMES: int = 900
## Physics steps after death in which every intent must be released.
const DEAD_FRAMES: int = 5
## Metres outside the safe room's door the bot starts, and the steps it is given.
const STREET_GAP: float = 15.0
const WALK_IN_FRAMES: int = 1500
## The expected places inside the room, written here on purpose: metres to
## the side of the doorway's middle and behind the inner face of the front
## wall, for seats 0, 1 and 2.
const PLACE_SIDE: float = 1.8
const PLACE_BEHIND: float = 1.2
const PLACE_ROW: float = 1.2
## A bot counts as at its place within this many metres.
const PLACE_TOLERANCE: float = 1.0
## Two bots must end at least this far apart.
const APART_MIN: float = 1.0
## Steps watched for the use intent, and the metres from the door the human
## waits outside it in the "still outside" check.
const WATCH_FRAMES: int = 200
const OUTSIDE_GAP: float = 8.0
## Metres outside the door where a bot stands to open a closed one (use range 3).
const OPEN_STAND: float = 2.0
## Steps that outlast the brain's rest after one use press.
const USE_REST_PAUSE: int = BotBrain.USE_HOLD_FRAMES + BotBrain.USE_REST_FRAMES + 2
## Lift above the floor when a player is stood somewhere, so it is not in it.
const LIFT: float = 0.05
## Seconds the city checks hold a completed section, so that no new map
## loads under them.
const HOLD_SECTION: float = 100000.0


func run() -> void:
	var saved_level: Net.Level = Net.level
	var saved_forced: int = Net.forced_seed
	await _room_checks()
	Net.level = Net.Level.CITY
	Net.forced_seed = SEED
	Net.begin_section(SEED, 0, 2)
	await _city_checks()
	Net.level = saved_level
	Net.forced_seed = saved_forced
	Net.begin_section(0, 0, Sections.DEFAULT_COUNT)


# --- Helpers -------------------------------------------------------------------

func _stand(player: Player, at: Vector3) -> void:
	player.position = at + Vector3(0.0, LIFT, 0.0)
	player.velocity = Vector3.ZERO


## A bot with a brain of the given seat, standing at `at`. The level takes the
## last local player it creates for the person's own, so that is put back.
func _make_bot(main: Node3D, id: int, seat: int, at: Vector3) -> Player:
	var human: Player = main.player
	main._create_player(id, at)
	main.player = human
	var bot: Player = main.players_root.get_node(str(id))
	var brain := BotBrain.new()
	brain.name = "BotBrain"
	brain.level = main
	brain.seat = seat
	bot.add_child(brain)
	return bot


func _intents_clear(player: Player) -> bool:
	return player.move_intent == Vector2.ZERO and not player.wants_fire and not player.wants_jump \
			and not player.wants_sprint and not player.wants_reload and not player.wants_use


func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _place(room: SafeRoom, seat: int) -> Vector3:
	var side: float = PLACE_SIDE if seat % 2 == 0 else -PLACE_SIDE
	return room.to_global(Vector3(side, 0.0, -(room.front + PLACE_BEHIND + PLACE_ROW * floorf(seat / 2.0))))


# --- The test room -------------------------------------------------------------

func _room_checks() -> void:
	Net.level = Net.Level.ROOM
	var main: Node3D = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	main.spawner.max_alive = 0
	await physics_frames(NOTICE_FRAMES)
	var human: Player = main.player
	human.reads_input = false
	check(human != null, "the room has a human player: %s" % human)
	if human == null:
		main.queue_free()
		return

	# Alone (the only other player dead), the brain takes over and the bot stands still.
	human.health.apply_damage(LETHAL)
	await physics_frames(2)
	var bot: Player = _make_bot(main, BOT_A, 0, ROOM_BOT_AT)
	await physics_frames(NOTICE_FRAMES)
	var start: Vector3 = bot.position
	check(not bot.reads_input, "the brain takes the player over: reads_input expected false, measured %s" % bot.reads_input)
	await physics_frames(WATCH_FRAMES)
	check(_flat(bot.position, start) < 0.1 and bot.move_intent == Vector2.ZERO,
			"a bot with no other player stands still: expected under 0.1 m moved and no move intent, measured %.3f m, intent %s" % [_flat(bot.position, start), bot.move_intent])
	main.queue_free()
	await physics_frames(2)

	# With a human: follow, shoot, release on death.
	main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	main.spawner.max_alive = 0
	await physics_frames(NOTICE_FRAMES)
	human = main.player
	human.reads_input = false
	_stand(human, ROOM_HUMAN_AT)
	bot = _make_bot(main, BOT_A, 0, ROOM_BOT_AT)
	await physics_frames(1)
	var last: Vector3 = bot.position
	var biggest: float = 0.0
	var frames_used: int = FOLLOW_FRAMES
	var stop: float = BotBrain.STOP_DISTANCE
	for frame in FOLLOW_FRAMES:
		await physics_frames(1)
		biggest = maxf(biggest, bot.position.distance_to(last))
		last = bot.position
		if frame > 60 and _flat(bot.position, human.position) < stop + STOP_MARGIN:
			frames_used = frame
			break
	await physics_frames(60)
	var gap: float = _flat(bot.position, human.position)
	check(gap < stop + STOP_MARGIN, "the bot ends within STOP_DISTANCE + %.1f m = %.1f m of the human: measured %.2f m after %d steps (budget %d)" % [STOP_MARGIN, stop + STOP_MARGIN, gap, frames_used, FOLLOW_FRAMES])
	check(biggest < MAX_STEP, "the bot was never teleported: largest single-step move expected under %.1f m, measured %.3f m" % [MAX_STEP, biggest])

	# A zombie in range is shot dead, the human doing nothing.
	_stand(human, SHOOT_HUMAN_AT)
	_stand(bot, Vector3.ZERO)
	var human_start: Vector3 = human.position
	var kills_before: int = main.spawner.kills
	var zombie: Zombie = main.spawner.spawn_at(ZOMBIE_AT)
	check(zombie != null, "a zombie is spawned at %s: %s" % [ZOMBIE_AT, zombie])
	var used: int = SHOOT_FRAMES
	for frame in SHOOT_FRAMES:
		await physics_frames(1)
		if main.spawner.kills > kills_before:
			used = frame
			break
	check(main.spawner.kills > kills_before, "the bot kills the zombie: kills expected above %d, measured %d after %d steps (budget %d)" % [kills_before, main.spawner.kills, used, SHOOT_FRAMES])
	check(_flat(human.position, human_start) < 0.5 or main.spawner.kills > kills_before,
			"the human did nothing: moved %.2f m" % _flat(human.position, human_start))

	# A dead bot lets go of every intent.
	_stand(bot, ROOM_BOT_AT)
	_stand(human, ROOM_HUMAN_AT)
	await physics_frames(WATCH_FRAMES / 4)
	var moving: Vector2 = bot.move_intent
	bot.health.apply_damage(LETHAL)
	await physics_frames(DEAD_FRAMES)
	check(moving != Vector2.ZERO, "before dying the bot was walking: move intent expected non-zero, measured %s" % moving)
	check(not bot.is_alive() and _intents_clear(bot),
			"a dead bot has every intent released: alive %s, move %s, fire %s, jump %s, sprint %s, reload %s, use %s" % [
				bot.is_alive(), bot.move_intent, bot.wants_fire, bot.wants_jump, bot.wants_sprint, bot.wants_reload, bot.wants_use])
	main.queue_free()
	await physics_frames(2)


# --- The city and the safe room ------------------------------------------------

func _city_checks() -> void:
	var main: Node3D = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	main.spawner.max_alive = 0
	main.section_pause = HOLD_SECTION
	await physics_frames(int(main.SECTION_SETTLE * PHYSICS_FPS) + NOTICE_FRAMES)
	var human: Player = main.player
	check(human != null and main.city != null and main.city.safe_room != null,
			"the city level has a player and a safe room: player=%s, city=%s" % [human != null, main.city != null])
	if human == null or main.city == null or main.city.safe_room == null:
		main.queue_free()
		return
	human.reads_input = false
	var room: SafeRoom = main.city.safe_room
	room.host_set_closed(false)
	var door: Vector3 = room.door_position()
	var outside: Vector3 = door + Vector3(0.0, 0.0, STREET_GAP)
	# The walkable-area map must be in use before a path exists.
	for i in NAV_FRAMES:
		if LevelNav.path(main, outside, room.center()).size() >= 2:
			break
		await physics_frames(1)

	# One bot, the human inside: it goes in and raises the use intent.
	_stand(human, room.center())
	var bot: Player = _make_bot(main, BOT_A, 0, outside)
	await physics_frames(1)
	var raised: int = 0
	var arrived_at: int = WALK_IN_FRAMES
	for frame in WALK_IN_FRAMES:
		await physics_frames(1)
		if bot.wants_use:
			raised += 1
		if frame > 30 and room.contains(bot.position) and _flat(bot.position, _place(room, 0)) < PLACE_TOLERANCE / 2.0:
			arrived_at = frame
			break
	for frame in WATCH_FRAMES:
		await physics_frames(1)
		if bot.wants_use:
			raised += 1
	var miss: float = _flat(bot.position, _place(room, 0))
	check(room.contains(bot.position) and miss < PLACE_TOLERANCE,
			"the bot goes into the safe room to its seat 0 place: inside expected true, measured %s; %.2f m from the place (expected under %.1f m) after %d steps (budget %d)" % [
				room.contains(bot.position), miss, PLACE_TOLERANCE, arrived_at, WALK_IN_FRAMES])
	check(raised >= 1 and raised <= WATCH_FRAMES / 2,
			"with everyone else inside and the door open and clear the bot raises wants_use for a few frames: expected 1 to %d frames, measured %d of %d" % [WATCH_FRAMES / 2, raised, WATCH_FRAMES])
	check(room.is_closed() and main.section_state == main.SectionState.COMPLETE,
			"and the level turns that press into the door closing, which completes the section: closed expected true, measured %s; state expected %d, measured %d" % [
				room.is_closed(), main.SectionState.COMPLETE, main.section_state])
	# Back to a section being played with the door open, for the checks below.
	main.section_state = main.SectionState.PLAYING
	room.locked = false
	room.host_set_closed(false)

	# The human outside, the bot at its place: no press.
	_stand(human, door + Vector3(0.0, 0.0, OUTSIDE_GAP))
	var raised_outside: int = 0
	await physics_frames(USE_REST_PAUSE)
	for frame in WATCH_FRAMES:
		await physics_frames(1)
		if bot.wants_use:
			raised_outside += 1
	check(raised_outside == 0, "while the human is still outside the bot does not raise wants_use: expected 0 frames, measured %d of %d" % [raised_outside, WATCH_FRAMES])

	# Outside a closed door in reach: it raises the intent to open it.
	room.host_set_closed(true)
	_stand(human, room.center())
	_stand(bot, door + Vector3(0.0, 0.0, OPEN_STAND))
	var raised_open: int = 0
	for frame in WATCH_FRAMES:
		await physics_frames(1)
		if bot.wants_use:
			raised_open += 1
	check(raised_open >= 1, "outside a closed door in reach the bot raises wants_use to open it: expected at least 1 frame, measured %d of %d" % [raised_open, WATCH_FRAMES])
	room.host_set_closed(false)
	main._remove_player(BOT_A)
	await physics_frames(2)

	# Two bots, seats 0 and 1: different places.
	_stand(human, room.center())
	var first: Player = _make_bot(main, BOT_A, 0, outside)
	var second: Player = _make_bot(main, BOT_B, 1, outside + Vector3(1.0, 0.0, 2.0))
	await physics_frames(WALK_IN_FRAMES)
	var miss_first: float = _flat(first.position, _place(room, 0))
	var miss_second: float = _flat(second.position, _place(room, 1))
	check(room.contains(first.position) and room.contains(second.position),
			"both bots end inside the room: seat 0 inside %s, seat 1 inside %s" % [room.contains(first.position), room.contains(second.position)])
	check(miss_first < PLACE_TOLERANCE and miss_second < PLACE_TOLERANCE,
			"each bot is near its seat's place: expected under %.1f m, measured seat 0 %.2f m, seat 1 %.2f m" % [PLACE_TOLERANCE, miss_first, miss_second])
	var apart: float = _flat(first.position, second.position)
	check(apart > APART_MIN, "bots of seats 0 and 1 end more than %.1f m apart: measured %.2f m" % [APART_MIN, apart])
	main.queue_free()
	await physics_frames(2)

