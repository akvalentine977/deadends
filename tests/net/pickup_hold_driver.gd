extends NetDriver
## Network test of taking pickups by holding the use action
## (scripts/help_acts.gd's PICKUP act, scripts/pickups.gd's piles, counted by
## place, and their messages).
##
## Run from the project directory (real time, about 30 s; exit status 0 = pass):
##     godot --headless --path . -- --host --port=24801 --driver=res://tests/net/pickup_hold_driver.gd
## What it does: this one file plays every part. Started with --host it hosts
## a game of three in the test room with its two pickups (--room-pickups,
## set here: a med kit and an ammunition pile) on UDP port 24801, on the
## baseline (the rule is everyone's), as Anthony, so Jeff and Lynette are
## bots (their brains stopped). It starts one headless copy of the game that
## joins over 127.0.0.1 and takes Jeff's place ("main"), and later a second
## one that joins late and takes Jeff's place back from the bot that stood
## in when the first left ("late"). Then, step by step (`go` host to client,
## `report` client to host):
##   1. take_kit: the client walks to the kit; it sees it BRIGHT and is
##      offered "Hold <use key>: med kit"; it holds the use action: on the host
##      the act runs the level's pickup_steps from its start and gives the kit
##      to the client; the kit is gone on both and the client carries it.
##   2. pile: the host cuts the client's rifle spare rounds (sent the game's
##      own way); it walks to the pile and holds: the host's count rises by
##      the level's share and the client's display follows; the pile stays
##      on both; the client knows its place has used it (refused "already
##      used", DULL). pile_again: short again, it holds for longer than the
##      pick-up time: nothing on the host (no act, no rounds, one use), and
##      its HUD says "Ammunition: Already used".
##   3. cheats: the host lays two kits where the room's kit lay and takes the
##      client's kit away; the client walks there and sends the take message
##      (`_submit_take`, which
##      carries nothing) FLOOD times in one frame: at half the pick-up time
##      nothing is taken; after it exactly one kit is (the client may carry
##      one), the other stays. Then it calls every receiving function of
##      HelpActs and Pickups on the host (`_receive_start` claiming an act
##      one step from its end, `_receive_end` completed, `_receive_taken`,
##      `_receive_pile_used`, `_receive_used_up`, `_receive_all` with nothing
##      lying), FLOOD times each: they are the host's messages ("authority")
##      and Godot refuses them (an ERROR line each on the host is expected):
##      on the host the kit and the pile still lie, no act runs, the client
##      still carries one kit and its place's uses are still one.
##   4. by place: the client leaves; a bot takes Jeff's place on the host and
##      is refused the pile "already used". The late client takes the place
##      from the bot through the real join path (Main.request_world): in the
##      call that adds its own player it already has the pickups still
##      lying (the pile there, the first kit gone, the cheat's other kit)
##      and knows its place has used the pile; short of rounds, it holds at
##      the pile: nothing is given on the host, and it is told why.
## Side effects: starts the client processes and kills any still running if the
## test overruns; opens the port for the length of the test; prints results.
## Writes no files.

const PORT: int = 24801
const OVERALL_LIMIT: float = 140.0
const PARTY: int = 3
const HOST_SLOT: int = 0
const JEFF: int = 1
const LYNETTE: int = 2
## Where Lynette's bot and the host's player wait, out of the way.
const LYNETTE_AWAY := Vector3(8.0, 0.05, 8.0)
const HOST_AWAY := Vector3(-8.0, 0.05, 8.0)
## The host's count of the client's rifle spare rounds before it uses a pile.
const LOW_SPARE: int = 10
## Messages sent in one frame by the cheating client.
const FLOOD: int = 10
## Physics steps a hold's time measured on the host may differ by.
const STEP_SLACK: int = 2
## Seconds given to: the host's level to load, a client to join and report,
## a step, a client's go, a walk, beyond a pick-up's time, a few steps.
const LOAD_WAIT: float = 10.0
const JOIN_WAIT: float = 25.0
const STEP_WAIT: float = 30.0
const GO_WAIT: float = 60.0
const WALK_WAIT: float = 8.0
const HOLD_SLACK: float = 2.0
const SETTLE: float = 0.5
## Metres from a point at which the client's walk stops.
const ARRIVED: float = 0.3

var _is_host: bool = false
var _phase: String = "main"
var _pids: Dictionary = {}
## Host: what the clients reported, by step name.
var _reports: Dictionary = {}
## Client: the steps the host has said go to.
var _go: Array[String] = []
## Late client: what it had in the call that added its own player.
var _at_player: Dictionary = {}
var data: DifficultyData = null


func _ready() -> void:
	var arguments: PackedStringArray = OS.get_cmdline_user_args()
	_is_host = arguments.has("--host")
	for argument: String in arguments:
		if argument.begins_with("--phase="):
			_phase = argument.trim_prefix("--phase=")
	label = "pickup-hold-host" if _is_host else "pickup-hold-%s" % _phase
	if _is_host:
		# This runs before boot.gd acts on --host, so the game is hosted with these.
		Net.next_level = Net.Level.ROOM
		Net.next_party_size = PARTY
		Net.wanted_slot = HOST_SLOT
		Net.room_pickups = true
	else:
		get_tree().node_added.connect(_on_node_added)
	_watchdog()
	if _is_host:
		await _run_host()
		_stop_clients()
	elif _phase == "late":
		await _run_late()
	else:
		await _run_main()
	finish()


func _watchdog() -> void:
	await wait_seconds(OVERALL_LIMIT)
	check(false, "test finished inside %.0f s" % OVERALL_LIMIT)
	_stop_clients()
	finish()


func _stop_clients() -> void:
	for pid: int in _pids.values():
		if pid > 0 and OS.is_process_running(pid):
			OS.kill(pid)


## Runs on the host: a client's driver says what it sees.
@rpc("any_peer", "call_remote", "reliable")
func report(step: String, view: Dictionary) -> void:
	if not from_the_client():
		return
	_reports[step] = view


## Runs on a client: the host's driver says the next step may begin.
@rpc("authority", "call_remote", "reliable")
func go(step: String) -> void:
	_go.append(step)


## A pickup list as plain arrays [id, kind, x, z], for messages.
static func _plain(items: Array) -> Array:
	var result: Array = []
	for item: Array in items:
		var at: Vector3 = item[2]
		result.append([int(item[0]), int(item[1]), snappedf(at.x, 0.01), snappedf(at.z, 0.01)])
	return result


# --- Host -------------------------------------------------------------------

func _bot(main: Node, slot: int) -> Player:
	return main.players_root.get_node_or_null(str(Net.bot_id(slot))) as Player


## The person in Jeff's place, or null.
func _jeff(main: Node) -> Player:
	for one: Player in main.all_players():
		if one.slot == JEFF and not one.is_bot():
			return one
	return null


func _stop_brain(bot: Player) -> void:
	var brain: BotBrain = bot.get_node_or_null("BotBrain") as BotBrain
	if brain != null:
		brain.release()
		brain.set_physics_process(false)


func _place(one: Player, at: Vector3) -> void:
	one.position = at
	one.velocity = Vector3.ZERO


func _step(peer: int, step: String, wait: float = STEP_WAIT) -> Dictionary:
	go.rpc_id(peer, step)
	var came: bool = await wait_until(func() -> bool: return _reports.has(step), wait)
	check(came, "the client reports '%s' within %.0f s" % [step, wait])
	return _reports.get(step, {})


func _start_client(phase: String) -> bool:
	var pid: int = OS.create_process(OS.get_executable_path(), PackedStringArray([
		"--headless", "--path", ProjectSettings.globalize_path("res://"), "--",
		"--join=127.0.0.1", "--port=%d" % PORT, "--name=Jeff", "--phase=%s" % phase,
		"--driver=res://tests/net/pickup_hold_driver.gd"]))
	_pids[phase] = pid
	check(pid > 0, "the '%s' client process started, pid %d" % [phase, pid])
	return pid > 0


func _id_of(pickups: Pickups, kind: int) -> int:
	for item: Array in pickups.items():
		if int(item[1]) == kind:
			return int(item[0])
	return -1


func _run_host() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, LOAD_WAIT)
	check(loaded, "host loads the level and gets its own player")
	if not loaded:
		return
	var main: Node = level()
	data = Difficulties.current()
	main.spawner.max_alive = 0
	var me: Player = main.player
	me.reads_input = false
	var found: bool = await wait_until(func() -> bool: return _bot(main, JEFF) != null and _bot(main, LYNETTE) != null, STEP_WAIT)
	check(found and Net.difficulty == Difficulties.BASELINE, "Jeff and Lynette are bots, on the baseline")
	if not found:
		return
	for slot: int in [JEFF, LYNETTE]:
		_stop_brain(_bot(main, slot))
	_place(_bot(main, LYNETTE), LYNETTE_AWAY)
	_place(me, HOST_AWAY)
	var pickups: Pickups = main.pickups
	var acts: HelpActs = main.help
	var kit: int = _id_of(pickups, Pickups.Kind.MED_KIT)
	var pile: int = _id_of(pickups, Pickups.Kind.AMMO_PILE)
	check(kit >= 0 and pile >= 0 and data.pile_uses_per_player == 1, "(setup) the room has a kit (%d) and a pile (%d); one use of a pile per place" % [kit, pile])
	if not _start_client("main"):
		return
	var joined: bool = await wait_until(func() -> bool: return _reports.has("joined"), JOIN_WAIT)
	check(joined, "the main client joins and reports")
	if not joined:
		return
	var remote: Player = _jeff(main)
	var peer: int = remote.peer_id
	var takes: Array[Array] = []
	pickups.picked_up.connect(func(kind: int, by: Player, _at: Vector3) -> void: takes.append([kind, by, Engine.get_physics_frames()]))
	var started: Array[int] = [-1]
	var acted: Array[bool] = [false]
	acts.help_progress.connect(func(helper: Player, _target: Player, fraction: float) -> void:
		if helper == remote and acts.kind_of(remote) == HelpActs.Kind.PICKUP:
			acted[0] = true
			if fraction == 0.0 and started[0] < 0:
				started[0] = Engine.get_physics_frames())

	# 1. The kit, by holding.
	var seen: Dictionary = await _step(peer, "take_kit")
	var took_at: int = int(takes[0][2]) if takes.size() == 1 else -1
	check(remote.med_kits == 1 and pickups.kind_of(kit) == -1 and takes.size() == 1 and takes[0][1] == remote and absi(took_at - started[0] - data.pickup_steps()) <= STEP_SLACK,
		"1: the client holding the use action at the kit takes it on the host after the level's %d steps from the act's start: kits %d, kit gone %s, %d steps" % [
			data.pickup_steps(), remote.med_kits, pickups.kind_of(kit) == -1, took_at - started[0]])
	var key: String = GameInput.action_binding_name("use")
	check(int(seen.get("highlight", -1)) == Pickups.Highlight.BRIGHT and String(seen.get("prompt", "")) == main.PROMPT_TAKE % [key, Pickups.KIND_NAMES[Pickups.Kind.MED_KIT]],
		"1: in reach the client saw it BRIGHT and was offered '%s': %d, '%s'" % [main.PROMPT_TAKE % [key, Pickups.KIND_NAMES[Pickups.Kind.MED_KIT]], int(seen.get("highlight", -1)), seen.get("prompt", "")])
	check(int(seen.get("kits", -1)) == 1 and not bool(seen.get("kit_there", true)) and int(seen.get("count", -1)) == pickups.count(),
		"1: and on the client the kit is gone and carried: kits %d, kit there %s, %d lying (host %d)" % [int(seen.get("kits", -1)), seen.get("kit_there", true), int(seen.get("count", -1)), pickups.count()])

	# 2. The pile, then again.
	var rifle_gun: Weapon = remote.guns[Weapons.Carry.PRIMARY]
	rifle_gun.set_rounds(rifle_gun.in_magazine, LOW_SPARE)
	remote._ammo_dirty[Weapons.Carry.PRIMARY] = true
	var wanted: int = data.box_topped_up(rifle_gun.data, LOW_SPARE)
	seen = await _step(peer, "pile")
	check(rifle_gun.in_reserve == wanted and wanted > LOW_SPARE and pickups.kind_of(pile) == Pickups.Kind.AMMO_PILE and pickups.uses_of(JEFF, pile) == 1,
		"2: the client's hold at the pile raises the host's count by the level's share: rifle %d (expected %d); the pile stays; Jeff's place has used it %d time" % [
			rifle_gun.in_reserve, wanted, pickups.uses_of(JEFF, pile)])
	check(int(seen.get("low_seen", -1)) == LOW_SPARE and int(seen.get("rifle", -1)) == wanted and bool(seen.get("pile_there", false)) and bool(seen.get("used_up", false))
			and int(seen.get("refusal", -1)) == Pickups.Refusal.ALREADY_USED,
		"2: on the client: saw %d then %d, the pile still there %s, its place's use known %s (refusal %d)" % [
			int(seen.get("low_seen", -1)), int(seen.get("rifle", -1)), seen.get("pile_there", false), seen.get("used_up", false), int(seen.get("refusal", -1))])
	rifle_gun.set_rounds(rifle_gun.in_magazine, LOW_SPARE)
	remote._ammo_dirty[Weapons.Carry.PRIMARY] = true
	acted[0] = false
	seen = await _step(peer, "pile_again")
	check(rifle_gun.in_reserve == LOW_SPARE and not acted[0] and pickups.uses_of(JEFF, pile) == 1,
		"2: short again, a second hold gives nothing on the host: rifle %d, act ran %s, uses %d" % [rifle_gun.in_reserve, acted[0], pickups.uses_of(JEFF, pile)])
	check(String(seen.get("prompt", "")) == "Ammunition: %s" % Pickups.REFUSAL_TEXTS[Pickups.Refusal.ALREADY_USED] and int(seen.get("highlight", -1)) == Pickups.Highlight.DULL and int(seen.get("rifle", -1)) == LOW_SPARE,
		"2: and its HUD says why, the pile DULL: '%s', %d, rifle %d" % [seen.get("prompt", ""), int(seen.get("highlight", -1)), int(seen.get("rifle", -1))])

	# 3. Cheats.
	remote.host_set_med_kits(0)
	# Two kits where the room's kit lay (the pile out of reach of it); the
	# client walks there before it cheats.
	var feet: Vector3 = Pickups.ROOM_PLACES[0][1]
	var kit_b: int = pickups.host_place_at(Pickups.Kind.MED_KIT, feet)
	var kit_c: int = pickups.host_place_at(Pickups.Kind.MED_KIT, feet)
	await wait_seconds(SETTLE)
	takes.clear()
	started[0] = -1
	seen = await _step(peer, "flood")
	await wait_seconds(data.pickup_seconds / 2.0)
	var half: bool = remote.med_kits == 0 and takes.is_empty()
	var done: bool = await wait_until(func() -> bool: return remote.med_kits == 1, data.pickup_seconds + HOLD_SLACK)
	await wait_seconds(data.pickup_seconds + SETTLE)
	var lying_kits: int = int(pickups.kind_of(kit_b) == Pickups.Kind.MED_KIT) + int(pickups.kind_of(kit_c) == Pickups.Kind.MED_KIT)
	took_at = int(takes[0][2]) if takes.size() == 1 else -1
	check(half and done and takes.size() == 1 and lying_kits == 1 and absi(took_at - started[0] - data.pickup_steps()) <= STEP_SLACK,
		"3: %d take messages in one frame: nothing at half time (%s); after the full %d steps exactly one kit taken: took %d after %d steps, %d of the 2 still lying" % [
			FLOOD, half, data.pickup_steps(), takes.size(), took_at - started[0], lying_kits])
	seen = await _step(peer, "release")
	var count_before: int = pickups.count()
	acted[0] = false
	seen = await _step(peer, "forge")
	await wait_seconds(SETTLE)
	check(pickups.count() == count_before and pickups.kind_of(pile) == Pickups.Kind.AMMO_PILE and acts.kind_of(remote) == -1 and not acted[0]
			and remote.med_kits == 1 and pickups.uses_of(JEFF, pile) == 1 and takes.size() == 1,
		"3: every receiving function called on the host by the client %d times changes nothing: %d lying (was %d), pile there %s, act %d, kits %d, uses %d, takes %d" % [
			FLOOD, pickups.count(), count_before, pickups.kind_of(pile) == Pickups.Kind.AMMO_PILE, acts.kind_of(remote), remote.med_kits, pickups.uses_of(JEFF, pile), takes.size()])

	# 4. By place: the client leaves, a bot stands in, a late joiner takes over.
	go.rpc_id(peer, "leave")
	var main_pid: int = _pids["main"]
	var exited: bool = await wait_until(func() -> bool: return not OS.is_process_running(main_pid), JOIN_WAIT)
	check(exited and OS.get_process_exit_code(main_pid) == 0, "the 'main' client's half passed, exit status %d" % (OS.get_process_exit_code(main_pid) if exited else -1))
	var stood_in: bool = await wait_until(func() -> bool: return _bot(main, JEFF) != null and multiplayer.get_peers().is_empty(), JOIN_WAIT)
	var bot: Player = _bot(main, JEFF)
	check(stood_in and bot != null and pickups.refusal_for(bot, pile) == Pickups.Refusal.ALREADY_USED,
		"4: a bot takes Jeff's place and is refused the pile 'already used': refusal %d" % (pickups.refusal_for(bot, pile) if bot != null else -1))
	if bot == null:
		return
	_stop_brain(bot)
	if not _start_client("late"):
		return
	var late_came: bool = await wait_until(func() -> bool: return _reports.has("late_joined"), JOIN_WAIT)
	check(late_came, "4: the late client joins and reports")
	if not late_came:
		return
	var late: Player = _jeff(main)
	seen = _reports["late_joined"]
	var at_list: Array = seen.get("at_pickups", [])
	var kit_seen: bool = false
	var pile_seen: bool = false
	for item: Array in at_list:
		kit_seen = kit_seen or int(item[0]) == kit
		pile_seen = pile_seen or int(item[0]) == pile
	check(late != null and late.slot == JEFF and at_list == _plain(pickups.items()) and pile_seen and not kit_seen and bool(seen.get("at_used_up", false)),
		"4: taking the place from the bot, in the call that adds its own player the late joiner has the pickups still lying (%s; host %s: the pile there %s, the first kit gone %s) and knows its place used the pile (%s)" % [
			at_list, _plain(pickups.items()), pile_seen, not kit_seen, seen.get("at_used_up", false)])
	var late_rifle: Weapon = late.guns[Weapons.Carry.PRIMARY]
	late_rifle.set_rounds(late_rifle.in_magazine, LOW_SPARE)
	late._ammo_dirty[Weapons.Carry.PRIMARY] = true
	acted[0] = false
	var late_acted: Array[bool] = [false]
	acts.help_progress.connect(func(helper: Player, _target: Player, _fraction: float) -> void:
		if helper == late and acts.kind_of(late) == HelpActs.Kind.PICKUP:
			late_acted[0] = true)
	seen = await _step(late.peer_id, "late_try")
	check(late_rifle.in_reserve == LOW_SPARE and not late_acted[0] and pickups.uses_of(JEFF, pile) == 1,
		"4: short of rounds, the late joiner's hold at the pile gives nothing on the host: rifle %d, act ran %s, uses %d" % [late_rifle.in_reserve, late_acted[0], pickups.uses_of(JEFF, pile)])
	check(String(seen.get("prompt", "")) == "Ammunition: %s" % Pickups.REFUSAL_TEXTS[Pickups.Refusal.ALREADY_USED] and int(seen.get("rifle", -1)) == LOW_SPARE,
		"4: and it is told why: '%s', rifle %d" % [seen.get("prompt", ""), int(seen.get("rifle", -1))])
	go.rpc_id(late.peer_id, "leave")
	var late_pid: int = _pids["late"]
	exited = await wait_until(func() -> bool: return not OS.is_process_running(late_pid), JOIN_WAIT)
	check(exited and OS.get_process_exit_code(late_pid) == 0, "the 'late' client's half passed, exit status %d" % (OS.get_process_exit_code(late_pid) if exited else -1))


# --- Clients ------------------------------------------------------------------

func _wait_go(step: String) -> bool:
	var arrived: bool = await wait_until(func() -> bool: return _go.has(step), GO_WAIT)
	check(arrived, "the host said go to '%s'" % step)
	return arrived


## Late client, in the call that adds its own player: the pickups it has and
## whether it knows its place used the pile.
func _on_node_added(node: Node) -> void:
	var one := node as Player
	if _phase != "late" or not _at_player.is_empty() or one == null or one.peer_id != multiplayer.get_unique_id():
		return
	var main: Node = get_tree().current_scene
	if main == null or not main.has_method("all_players"):
		return
	var pickups: Pickups = main.get("pickups") as Pickups
	var pile: int = _id_of(pickups, Pickups.Kind.AMMO_PILE)
	# The player is not yet is_own() here (main.player is set after), so
	# read the list the host sent.
	_at_player = {"pickups": _plain(pickups.items()), "used_up": pickups._used_up_here.has(pile)}


func _leave() -> void:
	if await _wait_go("leave"):
		await wait_seconds(0.3)
		Net.leave()
		await wait_seconds(0.2)


## Walks this machine's own player to `at` (flat) until it arrives, at most
## WALK_WAIT seconds, then turns to face `at`.
func _walk(me: Player, at: Vector3) -> void:
	var deadline: int = Time.get_ticks_msec() + int(WALK_WAIT * 1000.0)
	while Time.get_ticks_msec() < deadline:
		var to: Vector3 = at - me.global_position
		if Vector2(to.x, to.z).length() < ARRIVED:
			break
		me.rotation.y = atan2(-to.x, -to.z)
		me.move_intent = Vector2(0.0, 1.0)
		await get_tree().physics_frame
	me.move_intent = Vector2.ZERO
	await wait_seconds(SETTLE)
	var to: Vector3 = at - me.global_position
	me.rotation.y = atan2(-to.x, -to.z)
	await wait_seconds(SETTLE)


## Holds the use action until `done` is true or the pick-up time and
## HOLD_SLACK pass.
func _hold(me: Player, done: Callable) -> void:
	me.wants_use = true
	await wait_until(done, data.pickup_seconds + HOLD_SLACK)
	me.wants_use = false


func _run_main() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, JOIN_WAIT)
	check(loaded, "client joins, loads the level and is given its own player")
	if not loaded:
		return
	var main: Node = level()
	data = Difficulties.current()
	var me: Player = main.player
	me.reads_input = false
	var pickups: Pickups = main.pickups
	var acts: HelpActs = main.help
	report.rpc_id(1, "joined", {})

	# 1. The kit.
	if not await _wait_go("take_kit"):
		return
	var kit: int = _id_of(pickups, Pickups.Kind.MED_KIT)
	var kit_at: Vector3 = pickups.place_of(kit)
	await _walk(me, kit_at)
	var highlight: int = pickups.highlight_of(kit)
	var prompt: String = main.hud.prompt_label.text
	await _hold(me, func() -> bool: return me.med_kits == 1 and pickups.kind_of(kit) == -1)
	await wait_seconds(SETTLE)
	report.rpc_id(1, "take_kit", {"highlight": highlight, "prompt": prompt, "kits": me.med_kits, "kit_there": pickups.kind_of(kit) != -1, "count": pickups.count()})

	# 2. The pile.
	if not await _wait_go("pile"):
		return
	var rifle_gun: Weapon = me.guns[Weapons.Carry.PRIMARY]
	await wait_until(func() -> bool: return rifle_gun.in_reserve == LOW_SPARE, STEP_WAIT)
	var low_seen: int = rifle_gun.in_reserve
	var pile: int = _id_of(pickups, Pickups.Kind.AMMO_PILE)
	await _walk(me, pickups.place_of(pile))
	await _hold(me, func() -> bool: return rifle_gun.in_reserve != LOW_SPARE)
	await wait_until(func() -> bool: return pickups.used_up(me, pile), STEP_WAIT)
	await wait_seconds(SETTLE)
	report.rpc_id(1, "pile", {"low_seen": low_seen, "rifle": rifle_gun.in_reserve, "pile_there": pickups.kind_of(pile) == Pickups.Kind.AMMO_PILE,
		"used_up": pickups.used_up(me, pile), "refusal": pickups.refusal_for(me, pile)})
	if not await _wait_go("pile_again"):
		return
	await wait_until(func() -> bool: return rifle_gun.in_reserve == LOW_SPARE, STEP_WAIT)
	me.wants_use = true
	await wait_seconds(data.pickup_seconds + HOLD_SLACK)
	prompt = main.hud.prompt_label.text
	me.wants_use = false
	await wait_seconds(SETTLE)
	report.rpc_id(1, "pile_again", {"prompt": prompt, "highlight": pickups.highlight_of(pile), "rifle": rifle_gun.in_reserve})

	# 3. Cheats, straight to the host.
	if not await _wait_go("flood"):
		return
	await _walk(me, Pickups.ROOM_PLACES[0][1])
	await wait_until(func() -> bool: return me.med_kits == 0, STEP_WAIT)
	for i in FLOOD:
		acts._submit_take.rpc_id(1)
	report.rpc_id(1, "flood", {})
	if not await _wait_go("release"):
		return
	acts._submit_help.rpc_id(1, 0)
	await wait_seconds(SETTLE)
	report.rpc_id(1, "release", {})
	if not await _wait_go("forge"):
		return
	var own: int = multiplayer.get_unique_id()
	var needed: int = data.pickup_steps()
	var lying: Array = pickups.items()
	var some_kit: int = -1
	for item: Array in lying:
		if int(item[1]) == Pickups.Kind.MED_KIT:
			some_kit = int(item[0])
	for i in FLOOD:
		acts._receive_start.rpc_id(1, own, some_kit, HelpActs.Kind.PICKUP, needed - 1, needed)
		acts._receive_end.rpc_id(1, own, true)
		pickups._receive_taken.rpc_id(1, Net.section, some_kit, own)
		pickups._receive_pile_used.rpc_id(1, Net.section, pile, own)
		pickups._receive_used_up.rpc_id(1, Net.section, PackedInt32Array())
		pickups._receive_all.rpc_id(1, Net.section, PackedInt32Array(), PackedInt32Array(), PackedVector3Array(), true)
	await wait_seconds(SETTLE)
	report.rpc_id(1, "forge", {})
	await _leave()


func _run_late() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, JOIN_WAIT)
	check(loaded, "late client joins, loads the level and is given its own player")
	if not loaded:
		return
	var main: Node = level()
	data = Difficulties.current()
	var me: Player = main.player
	me.reads_input = false
	var pickups: Pickups = main.pickups
	report.rpc_id(1, "late_joined", {"at_pickups": _at_player.get("pickups", []), "at_used_up": _at_player.get("used_up", false)})
	if not await _wait_go("late_try"):
		return
	var rifle_gun: Weapon = me.guns[Weapons.Carry.PRIMARY]
	await wait_until(func() -> bool: return rifle_gun.in_reserve == LOW_SPARE, STEP_WAIT)
	var pile: int = _id_of(pickups, Pickups.Kind.AMMO_PILE)
	await _walk(me, pickups.place_of(pile))
	me.wants_use = true
	await wait_seconds(data.pickup_seconds + HOLD_SLACK)
	var prompt: String = main.hud.prompt_label.text
	me.wants_use = false
	await wait_seconds(SETTLE)
	report.rpc_id(1, "late_try", {"prompt": prompt, "rifle": rifle_gun.in_reserve})
	await _leave()
