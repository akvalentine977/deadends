extends NetDriver
## Network test of the short protection after being helped up
## (scripts/health.gd, numbers in the level's file read through
## scripts/down_rules.gd), on a named level where it is on.
##
## Run from the project directory (real time, about 60 s; exit status 0 = pass):
##     godot --headless --path . -- --host --port=24791 --driver=res://tests/net/protect_driver.gd
## What it does: this one file plays every part. Started with --host it hosts
## a game of three in the test room on UDP port 24791 on the normal level
## (the baseline has no protection), as Anthony, so Jeff and Lynette are bots
## (their brains stopped). It starts one headless copy of the game that joins
## over 127.0.0.1 and takes Jeff's place ("main"), and later a second one that
## joins late and takes Lynette's ("late"). Then, step by step (`go` host to
## client, `report` client to host):
##   1. the host puts the client's player down and the host's own player (a
##      person) helps it up with the use action: on the host it is protected
##      for DownRules.protect_steps(), a hit on the host's copy takes nothing,
##      and the client sees itself protected (steps left within
##      STEP_TOLERANCE of the host's) at full revive health; when it runs out
##      both say not protected, the client's protection_changed said true then
##      false, and a hit lands again.
##   2. cheat: there is no client message that gives protection. The only
##      receiving function, Health._receive_state, is the host's message to
##      the others ("authority"); the client forges it to the host FORGED
##      times in one frame, for its own player and for the host's player,
##      claiming a long protection: on the host neither is protected and a
##      hit on the client's player still lands.
##   3. late joiner: the host lengthens the protection (LATE_PROTECT seconds,
##      a value the game never sets, so that a process can start inside it),
##      puts the client down again and helps it up; the late client, in the
##      very call that adds its own player, already knows the first client's
##      player is protected, with the host's steps left; it then sees the
##      protection end with the host.
## Side effects: starts the client processes and kills any still running if the
## test overruns; changes the normal level's protect_seconds in the host
## process for part 3 and puts it back; opens the port for the length of the
## test; prints results. Writes no files.

const PORT: int = 24791
const OVERALL_LIMIT: float = 140.0
const PARTY: int = 3
const HOST_SLOT: int = 0
const JEFF: int = 1
const LYNETTE: int = 2
## Where the client lies, where Lynette's bot and the host's player wait.
const DOWN_PLACE := Vector3(-6.0, 0.05, 8.0)
const LYNETTE_AWAY := Vector3(8.0, 0.05, -8.0)
const HOST_AWAY := Vector3(8.0, 0.05, 8.0)
## Metres beside the downed client the host's player stands to help.
const NEAR: float = 1.2
## Hit points of a test hit.
const HIT: float = 5.0
## Physics steps two machines' counts of the protection left may differ by
## (the message's travel and a step either side).
const STEP_TOLERANCE: int = 30
## Forged messages in one frame.
const FORGED: int = 10
## Steps of protection the forged messages claim.
const FORGED_STEPS: int = 100000
## Seconds of protection in part 3 (long enough to start a process in).
const LATE_PROTECT: float = 20.0
## Seconds given to: the host's level to load, a client to join and report,
## a step, a client's go, a help to complete, a few steps to settle.
const LOAD_WAIT: float = 10.0
const JOIN_WAIT: float = 25.0
const STEP_WAIT: float = 30.0
const GO_WAIT: float = 60.0
const HELP_WAIT: float = 10.0
const SETTLE: float = 0.5

var _is_host: bool = false
var _phase: String = "main"
var _pids: Dictionary = {}
## Host: what the clients reported, by step name.
var _reports: Dictionary = {}
## Client: the steps the host has said go to.
var _go: Array[String] = []
## Client: what its own player's (main) or the first client's player's (late)
## protection_changed said, in order.
var _said: Array = []
## Late client: what it knew of the first client's player in the call that
## added its own player: [protected, steps left] ([] before).
var _at_player: Array = []


func _ready() -> void:
	var arguments: PackedStringArray = OS.get_cmdline_user_args()
	_is_host = arguments.has("--host")
	for argument: String in arguments:
		if argument.begins_with("--phase="):
			_phase = argument.trim_prefix("--phase=")
	label = "protect-host" if _is_host else "protect-%s" % _phase
	if _is_host:
		# This runs before boot.gd acts on --host, so the game is hosted with these.
		Net.next_level = Net.Level.ROOM
		Net.next_party_size = PARTY
		Net.wanted_slot = HOST_SLOT
		Net.next_difficulty = Difficulties.Level.NORMAL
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


## Runs on the host: a client's driver says what it sees; the host notes its
## own count of the first client's protection at that moment.
@rpc("any_peer", "call_remote", "reliable")
func report(step: String, view: Dictionary) -> void:
	if not multiplayer.is_server():
		return
	var main: Node = level()
	var remote: Player = _client_player(main) if main != null else null
	view["host_steps"] = remote.health.protect_steps_left() if remote != null else -1
	view["host_protected"] = remote.is_protected() if remote != null else false
	_reports[step] = view


## Runs on a client: the host's driver says the next step may begin.
@rpc("authority", "call_remote", "reliable")
func go(step: String) -> void:
	_go.append(step)


## The first client's player: the one person who is not the host.
func _client_player(main: Node) -> Player:
	var owner_id: int = Net.slot_owner[JEFF] if multiplayer.is_server() else 0
	for one: Player in main.all_players():
		if multiplayer.is_server() and one.peer_id == owner_id:
			return one
		if not multiplayer.is_server() and one.peer_id > 1 and not one.is_bot() and (_phase == "main" or one.peer_id != multiplayer.get_unique_id()):
			return one
	return null


# --- Host -------------------------------------------------------------------

func _bot(main: Node, slot: int) -> Player:
	return main.players_root.get_node_or_null(str(Net.bot_id(slot))) as Player


func _place(one: Player, at: Vector3) -> void:
	one.position = at
	one.velocity = Vector3.ZERO


## Sends `step` to the client `peer`, waits for its report, and returns it.
func _step(peer: int, step: String, wait: float = STEP_WAIT) -> Dictionary:
	go.rpc_id(peer, step)
	var came: bool = await wait_until(func() -> bool: return _reports.has(step), wait)
	check(came, "the client reports '%s' within %.0f s" % [step, wait])
	return _reports.get(step, {})


## The host's own player helps `remote` (down at DOWN_PLACE) up with the use
## action. Returns whether he got up.
func _help_up(me: Player, remote: Player) -> bool:
	_place(me, remote.position + Vector3(NEAR, 0.0, 0.0))
	await wait_seconds(0.1)
	me.wants_use = true
	var up: bool = await wait_until(func() -> bool: return remote.is_standing(), DownRules.current().revive_seconds + HELP_WAIT)
	me.wants_use = false
	_place(me, HOST_AWAY)
	return up


## A hit of HIT on `one`'s health on the host: whether it landed.
func _hit_lands(one: Player) -> bool:
	var before: float = one.health.health
	one.health.apply_damage(HIT, null, Health.KIND_MELEE)
	return one.health.health < before


func _start_client(phase: String) -> bool:
	var pid: int = OS.create_process(OS.get_executable_path(), PackedStringArray([
		"--headless", "--path", ProjectSettings.globalize_path("res://"), "--",
		"--join=127.0.0.1", "--port=%d" % PORT, "--phase=%s" % phase,
		"--driver=res://tests/net/protect_driver.gd"]))
	_pids[phase] = pid
	check(pid > 0, "the '%s' client process started, pid %d" % [phase, pid])
	return pid > 0


func _run_host() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, LOAD_WAIT)
	check(loaded, "host loads the level and gets its own player")
	if not loaded:
		return
	var main: Node = level()
	main.spawner.max_alive = 0
	var me: Player = main.player
	me.reads_input = false
	var rules: DownRules = DownRules.current()
	check(Net.difficulty == Difficulties.Level.NORMAL and rules.protect_steps() > 0, "the game plays normal, with %d steps of protection" % rules.protect_steps())
	var found: bool = await wait_until(func() -> bool: return _bot(main, JEFF) != null and _bot(main, LYNETTE) != null, STEP_WAIT)
	check(found, "Jeff and Lynette are bots")
	if not found:
		return
	for slot: int in [JEFF, LYNETTE]:
		var brain: BotBrain = _bot(main, slot).get_node_or_null("BotBrain") as BotBrain
		brain.release()
		brain.set_physics_process(false)
	_place(_bot(main, JEFF), DOWN_PLACE)
	_place(_bot(main, LYNETTE), LYNETTE_AWAY)
	_place(me, HOST_AWAY)
	if not _start_client("main"):
		return
	var joined: bool = await wait_until(func() -> bool: return _reports.has("joined"), JOIN_WAIT)
	check(joined, "the main client joins and reports")
	if not joined:
		return
	var remote: Player = _client_player(main)
	var peer: int = remote.peer_id

	# 1. Down, helped up, protected on both machines, then not.
	remote.health.apply_damage(remote.health.health)
	await wait_seconds(SETTLE)
	var up: bool = await _help_up(me, remote)
	var steps_now: int = remote.health.protect_steps_left()
	check(up and remote.is_protected() and steps_now > rules.protect_steps() - STEP_TOLERANCE,
		"1: helped up by the host's player, the client's player is protected on the host: up=%s, %d steps left of %d" % [up, steps_now, rules.protect_steps()])
	var during: bool = _hit_lands(remote)
	check(not during and is_equal_approx(remote.health.health, rules.revive_health),
		"1: a hit on it on the host takes nothing: landed=%s, health %.1f" % [during, remote.health.health])
	var seen: Dictionary = await _step(peer, "protected")
	check(bool(seen.get("protected", false)) and absi(int(seen.get("steps", -1000)) - int(seen.get("host_steps", 0))) <= STEP_TOLERANCE
			and is_equal_approx(float(seen.get("health", 0.0)), rules.revive_health),
		"1: the client sees itself protected with the host's steps left and its health untouched: protected=%s, %d steps, host %d, health %.1f" % [
			seen.get("protected", false), int(seen.get("steps", -1)), int(seen.get("host_steps", -1)), float(seen.get("health", 0.0))])
	var ended: bool = await wait_until(func() -> bool: return not remote.is_protected(), rules.protect_seconds + SETTLE)
	check(ended, "1: on the host the protection runs out: protected=%s" % remote.is_protected())
	seen = await _step(peer, "unprotected")
	check(not bool(seen.get("protected", true)) and seen.get("said", []) == [true, false],
		"1: and the client agrees it is over; its protection_changed said true then false: protected=%s, said %s" % [seen.get("protected", true), seen.get("said", [])])
	check(_hit_lands(remote), "1: a hit lands again on the host: health %.1f" % remote.health.health)

	# 2. The forged state, to the host.
	var host_health: float = me.health.health
	seen = await _step(peer, "forge")
	await wait_seconds(SETTLE)
	check(not remote.is_protected() and not me.is_protected() and remote.health.protect_steps_left() == 0,
		"2: %d forged state messages from the client claiming %d steps of protection change nothing on the host: client's player protected=%s, host's protected=%s" % [
			FORGED, FORGED_STEPS, remote.is_protected(), me.is_protected()])
	check(_hit_lands(remote) and is_equal_approx(me.health.health, host_health), "2: and a hit on the client's player still lands: health %.1f" % remote.health.health)

	# 3. A late joiner during the protection.
	rules.protect_seconds = LATE_PROTECT
	remote.health.apply_damage(remote.health.health)
	await wait_seconds(SETTLE)
	up = await _help_up(me, remote)
	check(up and remote.is_protected(), "3: helped up again, protected for %.0f s on the host: %s, %d steps left" % [LATE_PROTECT, remote.is_protected(), remote.health.protect_steps_left()])
	if not _start_client("late"):
		return
	var late_came: bool = await wait_until(func() -> bool: return _reports.has("late_joined"), JOIN_WAIT)
	check(late_came, "3: the late client joins and reports")
	if not late_came:
		return
	seen = _reports["late_joined"]
	check(bool(seen.get("at_protected", false)) and bool(seen.get("host_protected", false)),
		"3: in the call that adds its own player the late joiner already knows the client's player is protected: %s (%d steps), host %s" % [
			seen.get("at_protected", false), int(seen.get("at_steps", -1)), seen.get("host_protected", false)])
	check(absi(int(seen.get("steps", -1000)) - int(seen.get("host_steps", 0))) <= STEP_TOLERANCE,
		"3: with the host's steps left: %d, host %d" % [int(seen.get("steps", -1)), int(seen.get("host_steps", -1))])
	var late_peer: int = 0
	for one: Player in main.all_players():
		if not one.is_bot() and one.peer_id != 1 and one.peer_id != peer:
			late_peer = one.peer_id
	ended = await wait_until(func() -> bool: return not remote.is_protected(), LATE_PROTECT + SETTLE)
	check(ended, "3: on the host the long protection runs out")
	seen = await _step(late_peer, "late_ended")
	check(not bool(seen.get("protected", true)) and seen.get("said", []) == [false],
		"3: the late joiner sees it end too (protection_changed false, once): protected=%s, said %s" % [seen.get("protected", true), seen.get("said", [])])
	rules.protect_seconds = Difficulties.data(Difficulties.Level.NORMAL).protect_seconds
	for one_peer: int in [late_peer, peer]:
		go.rpc_id(one_peer, "leave")
	for phase: String in ["late", "main"]:
		var pid: int = _pids[phase]
		var exited: bool = await wait_until(func() -> bool: return not OS.is_process_running(pid), JOIN_WAIT)
		check(exited and OS.get_process_exit_code(pid) == 0, "the '%s' client's half passed, exit status %d" % [phase, OS.get_process_exit_code(pid) if exited else -1])


# --- Clients ------------------------------------------------------------------

func _wait_go(step: String) -> bool:
	var arrived: bool = await wait_until(func() -> bool: return _go.has(step), GO_WAIT)
	check(arrived, "the host said go to '%s'" % step)
	return arrived


## Late client, in the call that adds its own player: what it knows of the
## first client's player.
func _on_node_added(node: Node) -> void:
	var one := node as Player
	if _phase != "late" or not _at_player.is_empty() or one == null or one.peer_id != multiplayer.get_unique_id():
		return
	var main: Node = get_tree().current_scene
	if main == null or not main.has_method("all_players"):
		return
	var first: Player = _client_player(main)
	_at_player = [first.is_protected(), first.health.protect_steps_left()] if first != null else [false, -1]


func _leave() -> void:
	if await _wait_go("leave"):
		await wait_seconds(0.3)
		Net.leave()
		await wait_seconds(0.2)


func _run_main() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, JOIN_WAIT)
	check(loaded, "client joins, loads the level and is given its own player")
	if not loaded:
		return
	var main: Node = level()
	var me: Player = main.player
	me.reads_input = false
	me.protection_changed.connect(func(protected: bool) -> void: _said.append(protected))
	report.rpc_id(1, "joined", {})
	if not await _wait_go("protected"):
		return
	await wait_until(func() -> bool: return me.is_protected(), STEP_WAIT)
	report.rpc_id(1, "protected", {"protected": me.is_protected(), "steps": me.health.protect_steps_left(), "health": me.health.health})
	if not await _wait_go("unprotected"):
		return
	await wait_until(func() -> bool: return not me.is_protected(), STEP_WAIT)
	await wait_seconds(SETTLE)
	report.rpc_id(1, "unprotected", {"protected": me.is_protected(), "said": _said.duplicate()})
	if not await _wait_go("forge"):
		return
	# A modified client: the host's state message, forged, sent to the host.
	for i in FORGED:
		me.health._receive_state.rpc_id(1, me.health.max_health, false, false, 0, FORGED_STEPS)
		var host_player: Node = main.players_root.get_node_or_null("1")
		if host_player != null:
			(host_player as Player).health._receive_state.rpc_id(1, me.health.max_health, false, false, 0, FORGED_STEPS)
	await wait_seconds(SETTLE)
	report.rpc_id(1, "forge", {})
	await _leave()


func _run_late() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, JOIN_WAIT)
	check(loaded, "late client joins, loads the level and is given its own player")
	if not loaded:
		return
	var main: Node = level()
	main.player.reads_input = false
	var first: Player = _client_player(main)
	check(first != null, "the late client sees the first client's player")
	if first == null:
		return
	first.protection_changed.connect(func(protected: bool) -> void: _said.append(protected))
	report.rpc_id(1, "late_joined", {"at_protected": _at_player[0] if _at_player.size() > 0 else false, "at_steps": _at_player[1] if _at_player.size() > 1 else -1,
		"steps": first.health.protect_steps_left()})
	if not await _wait_go("late_ended"):
		return
	await wait_until(func() -> bool: return not first.is_protected(), STEP_WAIT)
	await wait_seconds(SETTLE)
	report.rpc_id(1, "late_ended", {"protected": first.is_protected(), "said": _said.duplicate()})
	await _leave()
