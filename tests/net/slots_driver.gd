extends NetDriver
## Network test of the places in a game: bots fill the places nobody plays, a
## machine that joins takes a bot over by name, a taken name falls to the
## next free one, a full game turns a joiner away, and a bot comes back when
## a machine leaves.
##
## Run from the project directory (real time, about 20 s; exit status 0 = pass):
##     godot --headless --path . -- --host --port=24711 --driver=res://tests/net/slots_driver.gd
## What it does: this one file plays every half. Started with --host it hosts
## a game of three in the test room as Lynette, on UDP port 24711, so Anthony
## and Jeff are bots. It stops the bots' brains (so they stay where they are
## put), moves Jeff's bot, turns it and hurts it, and then starts headless
## copies of the game, with this same file, that join over 127.0.0.1:
##   1. --phase=jeff --name=Jeff --weapon=shotgun: must become Jeff where the
##      bot stood, facing as it faced, with its health, on both machines; the
##      bot is gone; and Jeff carries the shotgun on the host, on its own
##      machine and on the machine that joins next.
##   2. --phase=second --name=Jeff: Jeff is taken, so it gets the first free
##      name, Anthony, and that bot is gone. No bots are left.
##   3. --phase=full: every place is played; it must be told the game is full.
##   4. The host hurts Jeff's player and tells that client to leave: a bot
##      named Jeff must stand where the player stood, with its health, on the
##      host and on the client that stayed.
## The host keeps step with each client by `go` (host to client) and `report`
## (client to host) messages, sent through this node.
## Side effects: starts those child processes and kills any still running if
## the test overruns; opens the port for the length of the test; prints
## results. Writes no files.

const PORT: int = 24711
const OVERALL_LIMIT: float = 80.0
## Survivors in the hosted game, and the host's own place (Lynette).
const PARTY: int = 3
const HOST_SLOT: int = 2
const JEFF: int = 1
const ANTHONY: int = 0
## Where Jeff's bot is put, how it is turned, and the health it is left.
const BOT_PLACE := Vector3(6.0, 0.0, 3.0)
const BOT_YAW: float = 1.0
const BOT_HEALTH: float = 60.0
## The health Jeff's player is left before its machine goes.
const LEAVER_HEALTH: float = 25.0
## Metres a taken-over place may be from where its last holder stood.
const PLACE_TOLERANCE: float = 0.5
## Radians a taken-over facing may differ.
const YAW_TOLERANCE: float = 0.05
## Seconds a step is given to show up on the other machine.
const STEP_WAIT: float = 15.0
## Seconds a new client process is given to start, join and report.
const JOIN_WAIT: float = 20.0
## Seconds the host's own level is given to load.
const HOST_LOAD_WAIT: float = 10.0
## Seconds a client is given to load and be given its player.
const CLIENT_LOAD_WAIT: float = 15.0
## Seconds a client waits for the host's next go: longer than any host step.
const GO_WAIT: float = 40.0
## Seconds a client gives its last report to leave, and its goodbye after it.
const FLUSH: float = 0.3
const GOODBYE: float = 0.2

var _is_host: bool = false
var _phase: String = ""
var _pids: Dictionary = {}
## Host: what the clients reported, by report name.
var _reports: Dictionary = {}
## Client: the steps the host has said go to.
var _go: Array[String] = []
## Client: why the session ended, once it has.
var _ended: Array[String] = []


func _ready() -> void:
	var arguments: PackedStringArray = OS.get_cmdline_user_args()
	_is_host = arguments.has("--host")
	for argument: String in arguments:
		if argument.begins_with("--phase="):
			_phase = argument.trim_prefix("--phase=")
	label = "slots-host" if _is_host else "slots-%s" % _phase
	if _is_host:
		# This runs before boot.gd acts on --host, so the game is hosted with these.
		Net.next_level = Net.Level.ROOM
		Net.next_party_size = PARTY
		Net.wanted_slot = HOST_SLOT
	else:
		Net.session_ended.connect(func(reason: String) -> void: _ended.append(reason))
	_watchdog()
	if _is_host:
		await _run_host()
	elif _phase == "full":
		await _run_full_client()
	else:
		await _run_client()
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
	if multiplayer.is_server():
		_reports[step] = view


## Runs on a client: the host's driver says the next step may begin.
@rpc("authority", "call_remote", "reliable")
func go(step: String) -> void:
	_go.append(step)


# --- What every half looks at --------------------------------------------------

## Every player this machine has: name -> [is a bot, health, alive, x, z, yaw, gun].
func _roster(main: Node) -> Dictionary:
	var result: Dictionary = {}
	for one: Player in main.all_players():
		result[one.display_name()] = [one.is_bot(), one.health.health, one.is_alive(), one.position.x, one.position.z, one.rotation.y, one.weapon.data.display_name]
	return result


func _view(main: Node) -> Dictionary:
	var me: Player = main.player
	return {
		"slot": me.slot if me != null else -1,
		"name": me.display_name() if me != null else "",
		"at": me.position if me != null else Vector3.ZERO,
		"yaw": me.rotation.y if me != null else 0.0,
		"health": me.health.health if me != null else -1.0,
		"my_slot": Net.my_slot,
		"gun": me.weapon.data.display_name if me != null else "",
		"rounds": me.weapon.in_magazine if me != null else -1,
		"roster": _roster(main),
	}


func _text(view: Dictionary) -> String:
	var at: Vector3 = view.get("at", Vector3.ZERO)
	return "%s (slot %d) at (%.1f, %.1f) yaw %.2f health %.0f, sees %s" % [
		view.get("name", "?"), int(view.get("slot", -2)), at.x, at.z, float(view.get("yaw", 0.0)), float(view.get("health", -1.0)), _who(view.get("roster", {}))]


## "Anthony(bot) Jeff Lynette" from a roster.
func _who(roster: Dictionary) -> String:
	var names: Array = roster.keys()
	names.sort()
	var words: PackedStringArray = []
	for one: String in names:
		words.append("%s(bot)" % one if roster[one][0] else one)
	return " ".join(words)


# --- Host -------------------------------------------------------------------

func _start_client(phase: String, name: String, gun: String = "") -> bool:
	var arguments := PackedStringArray([
		"--headless", "--path", ProjectSettings.globalize_path("res://"), "--",
		"--join=127.0.0.1", "--port=%d" % PORT, "--phase=%s" % phase,
		"--driver=res://tests/net/slots_driver.gd"])
	if name != "":
		arguments.append("--name=%s" % name)
	if gun != "":
		arguments.append("--weapon=%s" % gun)
	var pid: int = OS.create_process(OS.get_executable_path(), arguments)
	_pids[phase] = pid
	check(pid > 0, "the '%s' client process started, pid %d" % [phase, pid])
	return pid > 0


func _exit_status(phase: String) -> int:
	var pid: int = _pids[phase]
	var exited: bool = await wait_until(func() -> bool: return not OS.is_process_running(pid), JOIN_WAIT)
	check(exited, "the '%s' client process exits by itself within %.0f s, still running=%s" % [phase, JOIN_WAIT, OS.is_process_running(pid)])
	if not exited:
		OS.kill(pid)
		return -1
	return OS.get_process_exit_code(pid)


## The machine that plays place `slot`.
func _peer_of(slot: int) -> int:
	return Net.slot_owner[slot]


func _run_host() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, HOST_LOAD_WAIT)
	check(loaded, "host loads the level and gets its own player within %.0f s, level loaded=%s" % [HOST_LOAD_WAIT, level() != null])
	if not loaded:
		return
	var main: Node = level()
	main.spawner.max_alive = 0
	main.player.reads_input = false
	check(_who(_roster(main)) == "Anthony(bot) Jeff(bot) Lynette" and main.player.display_name() == "Lynette",
		"a game of three hosted as Lynette has Anthony and Jeff as bots: %s, own '%s'" % [_who(_roster(main)), main.player.display_name()])
	var jeff_bot: Player = main.players_root.get_node_or_null(str(Net.bot_id(JEFF))) as Player
	var anthony_bot: Player = main.players_root.get_node_or_null(str(Net.bot_id(ANTHONY))) as Player
	if jeff_bot == null or anthony_bot == null:
		check(false, "both bots exist")
		return
	# Stopped brains, so the bots stay where they are put.
	for bot: Player in [jeff_bot, anthony_bot]:
		var brain: Node = bot.get_node_or_null("BotBrain")
		check(brain != null, "%s's bot has a brain" % bot.display_name())
		if brain != null:
			brain.set_physics_process(false)
	jeff_bot.position = BOT_PLACE + Vector3(0.0, 0.05, 0.0)
	jeff_bot.rotation.y = BOT_YAW
	jeff_bot.health.apply_damage(jeff_bot.health.max_health - BOT_HEALTH)
	await wait_seconds(0.5)
	var bot_at: Vector3 = jeff_bot.position

	# 1. A machine joins as Jeff.
	if not _start_client("jeff", "Jeff", "shotgun"):
		return
	var joined: bool = await wait_until(func() -> bool: return _reports.has("jeff_joined"), JOIN_WAIT)
	check(joined, "the first client joins and reports within %.0f s, reports so far %s" % [JOIN_WAIT, _reports.keys()])
	if not joined:
		_stop_clients()
		return
	var seen: Dictionary = _reports["jeff_joined"]
	var at: Vector3 = seen["at"]
	check(seen["name"] == "Jeff" and seen["slot"] == JEFF and seen["my_slot"] == JEFF, "asking for Jeff, the client is Jeff: %s" % _text(seen))
	check(at.distance_to(bot_at) < PLACE_TOLERANCE and absf(angle_difference(seen["yaw"], BOT_YAW)) < YAW_TOLERANCE,
		"its player is where the bot stood (%.1f, %.1f) and faces as it faced (%.2f): %.2f m off, yaw %.2f" % [bot_at.x, bot_at.z, BOT_YAW, at.distance_to(bot_at), seen["yaw"]])
	check(is_equal_approx(seen["health"], BOT_HEALTH), "with the bot's health %.0f on its own machine: %.0f" % [BOT_HEALTH, seen["health"]])
	check(_who(seen["roster"]) == "Anthony(bot) Jeff Lynette", "and sees one bot left, Anthony: %s" % _who(seen["roster"]))
	var jeff_id: int = _peer_of(JEFF)
	var jeff: Player = main.players_root.get_node_or_null(str(jeff_id)) as Player
	check(jeff != null and not jeff.is_bot() and jeff.display_name() == "Jeff" and is_equal_approx(jeff.health.health, BOT_HEALTH)
			and main.players_root.get_node_or_null(str(Net.bot_id(JEFF))) == null,
		"on the host Jeff is machine %d's player with health %.0f and the bot is gone: %s" % [jeff_id, jeff.health.health if jeff != null else -1.0, _who(_roster(main))])
	check(main.all_players().size() == PARTY, "the game still has %d players, got %d" % [PARTY, main.all_players().size()])
	var shotgun: WeaponData = Weapons.data(Weapons.Kind.SHOTGUN)
	check(seen["gun"] == shotgun.display_name and seen["rounds"] == shotgun.magazine_size, "started with --weapon=shotgun, the client carries a loaded shotgun: '%s', %d shells" % [seen["gun"], seen["rounds"]])
	check(jeff != null and jeff.weapon.data == shotgun and main.player.weapon.data.display_name == "Pistol",
		"and the host has Jeff with the shotgun's numbers, itself with the pistol: '%s', '%s'" % [jeff.weapon.data.display_name if jeff != null else "?", main.player.weapon.data.display_name])

	# 2. A second machine asks for Jeff too and gets what is free.
	if not _start_client("second", "Jeff"):
		_stop_clients()
		return
	joined = await wait_until(func() -> bool: return _reports.has("second_joined"), JOIN_WAIT)
	check(joined, "the second client joins and reports within %.0f s, reports so far %s" % [JOIN_WAIT, _reports.keys()])
	if not joined:
		_stop_clients()
		return
	seen = _reports["second_joined"]
	check(seen["name"] == "Anthony" and seen["slot"] == ANTHONY, "asking for Jeff, who is taken, the second client is the first free name, Anthony: %s" % _text(seen))
	check(_who(seen["roster"]) == "Anthony Jeff Lynette" and _who(_roster(main)) == "Anthony Jeff Lynette",
		"no bots are left on either machine: client %s, host %s" % [_who(seen["roster"]), _who(_roster(main))])
	var guns: Dictionary = seen["roster"]
	check(guns["Jeff"][6] == "Shotgun" and guns["Lynette"][6] == "Pistol" and seen["gun"] == "Pistol",
		"the machine that joined later sees Jeff with the shotgun and the others with pistols: Jeff '%s', Lynette '%s', itself '%s'" % [guns["Jeff"][6], guns["Lynette"][6], seen["gun"]])

	# 3. A third machine finds the game full.
	if not _start_client("full", ""):
		_stop_clients()
		return
	var code: int = await _exit_status("full")
	check(code == 0, "the third client was told the game is full and said so, exit status %d" % code)
	check(main.all_players().size() == PARTY and Net.free_slots().is_empty(), "and the game is as it was: %d players, free places %s" % [main.all_players().size(), Net.free_slots()])

	# 4. Jeff's machine leaves: a bot takes the place as it stood.
	jeff.health.apply_damage(jeff.health.health - LEAVER_HEALTH)
	await wait_seconds(0.5)
	var jeff_at: Vector3 = jeff.position
	go.rpc_id(jeff_id, "leave")
	code = await _exit_status("jeff")
	check(code == 0, "the first client's half passed, exit status %d" % code)
	var back: bool = await wait_until(func() -> bool: return main.players_root.get_node_or_null(str(Net.bot_id(JEFF))) != null, STEP_WAIT)
	var bot: Player = main.players_root.get_node_or_null(str(Net.bot_id(JEFF))) as Player
	check(back and bot != null and bot.get_node_or_null("BotBrain") != null and _who(_roster(main)) == "Anthony Jeff(bot) Lynette",
		"when Jeff's machine leaves a bot with a brain takes the place: %s" % _who(_roster(main)))
	if bot != null:
		check(bot.position.distance_to(jeff_at) < PLACE_TOLERANCE + 1.0 and is_equal_approx(bot.health.health, LEAVER_HEALTH),
			"where the player stood, with its health %.0f: %.2f m off, health %.0f" % [LEAVER_HEALTH, bot.position.distance_to(jeff_at), bot.health.health])
	check(Array(Net.free_slots()) == [JEFF], "and Jeff can be joined as again: free places %s" % Net.free_slots())
	var second_id: int = _peer_of(ANTHONY)
	go.rpc_id(second_id, "back")
	var told: bool = await wait_until(func() -> bool: return _reports.has("back"), STEP_WAIT)
	check(told, "the client that stayed reports within %.0f s, reports so far %s" % [STEP_WAIT, _reports.keys()])
	if told:
		seen = _reports["back"]
		var roster: Dictionary = seen["roster"]
		check(_who(roster) == "Anthony Jeff(bot) Lynette" and is_equal_approx(roster["Jeff"][1], LEAVER_HEALTH),
			"it sees Jeff as a bot with health %.0f: %s, health %.0f" % [LEAVER_HEALTH, _who(roster), roster.get("Jeff", [false, -1.0])[1]])
	go.rpc_id(second_id, "leave")
	code = await _exit_status("second")
	check(code == 0, "the second client's half passed, exit status %d" % code)


# --- Clients ----------------------------------------------------------------

func _wait_go(step: String) -> void:
	var arrived: bool = await wait_until(func() -> bool: return _go.has(step), GO_WAIT)
	check(arrived, "the host said go to '%s' within %.0f s, said so far %s" % [step, GO_WAIT, _go])


func _leave() -> void:
	await wait_seconds(FLUSH)
	Net.leave()
	await wait_seconds(GOODBYE)


func _run_client() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, CLIENT_LOAD_WAIT)
	check(loaded, "client joins, loads the level and is given its own player within %.0f s, level loaded=%s" % [CLIENT_LOAD_WAIT, level() != null])
	if not loaded:
		return
	var main: Node = level()
	main.player.reads_input = false
	# A moment for the health the place came with to arrive.
	await wait_seconds(0.5)
	check(main.player.is_own() and main.player.slot == Net.my_slot and main.player.camera.current,
		"its own player holds the place the host confirmed: slot %d, confirmed %d" % [main.player.slot, Net.my_slot])
	report.rpc_id(1, "%s_joined" % _phase, _view(main))
	if _phase == "second":
		await _wait_go("back")
		var bot: Player = null
		for one: Player in main.all_players():
			if one.display_name() == "Jeff":
				bot = one
		check(bot != null and bot.is_bot() and not bot.is_local() and bot.get_node_or_null("BotBrain") == null,
			"here Jeff is now a remote copy of a bot, with no brain of its own: bot=%s" % (bot != null and bot.is_bot()))
		report.rpc_id(1, "back", _view(main))
	await _wait_go("leave")
	await _leave()


## The machine that must be turned away.
func _run_full_client() -> void:
	var over: bool = await wait_until(func() -> bool: return not _ended.is_empty(), CLIENT_LOAD_WAIT)
	check(over and _ended[0] == Net.GAME_FULL_REASON and level() == null,
		"turned away with '%s' and no level loaded: ended=%s" % [Net.GAME_FULL_REASON, _ended])
