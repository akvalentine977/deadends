extends NetDriver
## Network test of the safe room's door: a client works it through the use
## key, the host refuses what the rules forbid, both machines agree on the
## door, closing it with everyone inside ends the section on both, and a
## player who joins later finds the door as it stands.
##
## Run from the project directory (real time, about 15 s; exit status 0 = pass):
##     godot --headless --path . -- --host --port=24691 --driver=res://tests/net/safe_room_driver.gd
## What it does: this one file plays every half. Started with --host it hosts
## a two-section city run with a fixed seed on UDP port 24691 and starts a
## second headless copy of the game, with this same file, that joins over
## 127.0.0.1 (--phase=play). In order:
##   1. From the start square the client sends the door message itself, many
##      times: the host's door does not move (out of reach).
##   2. The client's player stands outside the door, in reach, and holds the
##      use key (its `wants_use` intent): the door closes on both machines.
##      Everyone is outside, so the section goes on.
##   3. The client sends the door message for the NEXT section: nothing moves.
##      Then it sends the right one many times in one frame: the door changes
##      exactly once (it opens).
##   4. Both players go inside and the client closes the door: the section is
##      complete on both machines, and the door is locked (the client's
##      messages during the pause do not open it).
##   5. Section 2 has a new room with a closed door on both machines, and
##      begins in a start room whose door is closed on both, with both players
##      inside. The client opens that door with the use key.
##   6. The host opens the end room's door, the client
##      leaves, and a third process joins (--phase=late): in the very call
##      that puts its own player into the tree, the end room's door is already
##      open and not solid, and so is the start room's.
## The host keeps step with each client by `go` (host to client) and `report`
## (client to host) messages, sent through this node.
## Side effects: starts those two child processes, one at a time, and kills
## one if the test overruns; opens the port for the length of the test; prints
## results. Writes no files.

## Seconds this test holds a completed section before the next loads, so that
## it can act inside the gap (in play there is no wait but the loading).
const TEST_PAUSE: float = 4.0
const PORT: int = 24691
const SEED: int = 99
const SECTIONS: int = 2
const OVERALL_LIMIT: float = 80.0
## Door messages sent in one go by the cheating checks.
const FLOOD: int = 30
## Seconds a step is given to show up on the other machine.
const STEP_WAIT: float = 15.0
## Seconds a new client process is given to start, join and report.
const JOIN_WAIT: float = 20.0
## Seconds given for something that must NOT happen.
const QUIET: float = 1.0
## Seconds a moved player is given to be seen in its new place by the host.
const MOVE_WAIT: float = 0.5
## Seconds waited beyond the door's interval between uses.
const INTERVAL_MARGIN: float = 0.3
## Metres from the door's middle a player stands to work it.
const STAND_OFF: float = 2.0
## Seconds the host's own level is given to load.
const HOST_LOAD_WAIT: float = 10.0
## Seconds a client is given to load the city and be given its player.
const CLIENT_LOAD_WAIT: float = 15.0
## Seconds a change this machine was just told of is given to take effect here.
const CHANGE_WAIT: float = 5.0
## Seconds a client waits for the host's next go: longer than any host step.
const GO_WAIT: float = 30.0
## Seconds past the pause the host gives the next section to load.
const LOAD_MARGIN: float = 3.0
## Physics steps the use key is held for one press.
const PRESS_FRAMES: int = 6
## Seconds a client gives its last report to leave, and its goodbye after it.
const FLUSH: float = 0.3
const GOODBYE: float = 0.2

var _is_host: bool = false
var _phase: String = ""
var _client_pid: int = -1
## Host: what the clients reported, by report name.
var _reports: Dictionary = {}
## Client: the steps the host has said go to.
var _go: Array[String] = []
## Client: the door as it was in the call that put this machine's own player
## into the tree (see _door). Empty until that moment.
var _at_player: Dictionary = {}
## Host: how many times its door has changed since last zeroed.
var _changes: int = 0


func _ready() -> void:
	var arguments: PackedStringArray = OS.get_cmdline_user_args()
	_is_host = arguments.has("--host")
	for argument: String in arguments:
		if argument.begins_with("--phase="):
			_phase = argument.trim_prefix("--phase=")
	label = "door-host" if _is_host else "door-%s" % _phase
	if _is_host:
		# This runs before boot.gd acts on --host, so the run is hosted with these.
		Net.forced_seed = SEED
		Net.forced_sections = SECTIONS
		Net.next_level = Net.Level.CITY
	else:
		get_tree().node_added.connect(_on_node_added)
	_watchdog()
	if _is_host:
		await _run_host()
	elif _phase == "late":
		await _run_late_client()
	else:
		await _run_client()
	finish()


func _watchdog() -> void:
	await wait_seconds(OVERALL_LIMIT)
	check(false, "test finished inside %.0f s" % OVERALL_LIMIT)
	_stop_client()
	finish()


func _stop_client() -> void:
	if _client_pid > 0 and OS.is_process_running(_client_pid):
		OS.kill(_client_pid)


## Runs on the host: a client's driver says what it sees. Only the one
## expected client is believed.
@rpc("any_peer", "call_remote", "reliable")
func report(step: String, view: Dictionary) -> void:
	if not from_the_client():
		return
	_reports[step] = view


## Runs on a client: the host's driver says the next step may begin. Only the
## host (the authority) can send it.
@rpc("authority", "call_remote", "reliable")
func go(step: String) -> void:
	_go.append(step)


# --- What every half looks at --------------------------------------------------

## The safe room's door and the run, as this machine has them.
func _door(main: Node) -> Dictionary:
	var room: SafeRoom = main.city.safe_room if main.city != null else null
	if room == null:
		return {"has_room": false}
	return {
		"has_room": true,
		"closed": room.is_closed(),
		"layer": (room.get_node("Door") as StaticBody3D).collision_layer,
		"shape_off": (room.get_node("Door/CollisionShape3D") as CollisionShape3D).disabled,
		"section": Net.section,
		"state": int(main.section_state),
		"prompt": main.hud.prompt_label.text,
		"has_start": main.city.start_room != null,
		"start_closed": main.city.start_room != null and main.city.start_room.is_closed(),
		"in_start": main.player != null and main.city.at_start(main.player.position),
		"message": main.hud.message_label.text if main.hud.message_label.visible else "",
	}


func _text(view: Dictionary) -> String:
	return "closed=%s, layer %d, section %d, state %d, prompt '%s', start room=%s, its door closed=%s, player at start=%s" % [
		view.get("closed", "?"), int(view.get("layer", -1)), int(view.get("section", -2)) + 1, int(view.get("state", -1)), view.get("prompt", ""),
		view.get("has_start", "?"), view.get("start_closed", "?"), view.get("in_start", "?")]


## Client: runs inside add_child of every node. When it is this machine's own
## player, records the door right then, before anything else can run.
func _on_node_added(node: Node) -> void:
	var one := node as Player
	if not _at_player.is_empty() or one == null or one.peer_id != multiplayer.get_unique_id():
		return
	var main: Node = one.get_parent().get_parent()
	if main == null or not main.has_method("all_barricades"):
		return
	_at_player = _door(main)


func _stand(player: Player, at: Vector3) -> void:
	player.position = at + Vector3(0.0, 0.05, 0.0)
	player.velocity = Vector3.ZERO


# --- Host -------------------------------------------------------------------

func _start_client(phase: String) -> bool:
	_client_pid = OS.create_process(OS.get_executable_path(), PackedStringArray([
		"--headless", "--path", ProjectSettings.globalize_path("res://"), "--",
		"--join=127.0.0.1", "--port=%d" % PORT, "--phase=%s" % phase,
		"--driver=res://tests/net/safe_room_driver.gd"]))
	check(_client_pid > 0, "the '%s' client process started, pid %d" % [phase, _client_pid])
	return _client_pid > 0


## Tells the client to do `step` and waits for its report of that name.
## Returns the report, or {} when none came.
func _ask(step: String) -> Dictionary:
	go.rpc_id(multiplayer.get_peers()[0], step)
	var came: bool = await wait_until(func() -> bool: return _reports.has(step), STEP_WAIT)
	check(came, "the client reports after '%s' within %.0f s, reports so far %s" % [step, STEP_WAIT, _reports.keys()])
	return _reports.get(step, {})


func _client_passed(main: Node, phase: String) -> bool:
	var exited: bool = await wait_until(func() -> bool: return not OS.is_process_running(_client_pid), JOIN_WAIT)
	check(exited, "the '%s' client process exits by itself within %.0f s, still running=%s" % [phase, JOIN_WAIT, OS.is_process_running(_client_pid)])
	if not exited:
		_stop_client()
		return false
	var code: int = OS.get_process_exit_code(_client_pid)
	check(code == 0, "the '%s' client's half passed, exit status %d" % [phase, code])
	var alone: bool = await wait_until(func() -> bool:
		return main.all_players().size() == 1 and multiplayer.get_peers().is_empty(), STEP_WAIT)
	check(alone, "the host is alone again, %d players and %d peers" % [main.all_players().size(), multiplayer.get_peers().size()])
	return code == 0 and alone


func _run_host() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, HOST_LOAD_WAIT)
	check(loaded, "host loads the level and gets its own player within %.0f s, level loaded=%s" % [HOST_LOAD_WAIT, level() != null])
	if not loaded:
		return
	var main: Node = level()
	main.spawner.max_alive = 0
	main.section_pause = TEST_PAUSE
	main.player.reads_input = false
	var room: SafeRoom = main.city.safe_room
	room.door_changed.connect(func(_closed: bool) -> void: _changes += 1)
	check(room.is_closed(), "the host's door starts closed, closed=%s" % room.is_closed())
	if not _start_client("play"):
		return
	var joined: bool = await wait_until(func() -> bool: return main.all_players().size() == 2 and _reports.has("play_joined"), JOIN_WAIT)
	check(joined, "the client joins and reports, %d players" % main.all_players().size())
	if not joined:
		_stop_client()
		return
	var seen: Dictionary = _reports["play_joined"]
	check(seen["has_room"] and seen["closed"] and seen["layer"] == 1, "when its player appeared the client's door was closed, as a section's begins: %s" % _text(seen))
	check(not seen["has_start"] and main.city.start_room == null, "the first section has no start room on either machine: client %s, host %s" % [seen["has_start"], main.city.start_room != null])

	# The steps below begin from an open door.
	room.host_set_closed(false)
	await wait_seconds(QUIET)
	_changes = 0

	# 1. Out of reach.
	await _ask("far")
	await wait_seconds(QUIET)
	check(not room.is_closed() and _changes == 0, "%d door messages from the start square do not move the host's door, changes=%d" % [FLOOD, _changes])

	# 2. In reach, through the use key.
	seen = await _ask("close")
	var closed: bool = await wait_until(func() -> bool: return room.is_closed(), STEP_WAIT)
	check(closed and _changes == 1, "the client's use key, in reach, closes the host's door once, changes=%d" % _changes)
	check(seen.get("closed", false) and seen.get("layer", 0) == 1 and seen.get("prompt", "") == "%s  open the door" % GameInput.action_binding_name("use"),
		"the client sees it closed and solid and is offered to open it: %s" % _text(seen))
	await wait_seconds(QUIET)
	check(main.section_state == main.SectionState.PLAYING, "with everyone outside a closed door does not end the section, state %d" % main.section_state)

	# 3. A message for another section, then a flood for this one.
	_changes = 0
	await _ask("wrong")
	await wait_seconds(QUIET)
	check(room.is_closed() and _changes == 0, "a door message for section %d does not move section %d's door, changes=%d" % [Net.section + 2, Net.section + 1, _changes])
	seen = await _ask("flood")
	await wait_seconds(QUIET)
	check(not room.is_closed() and _changes == 1, "%d door messages in one frame move the door exactly once, changes=%d, closed=%s" % [FLOOD, _changes, room.is_closed()])

	# 4. Everyone inside, and the client closes it.
	_stand(main.player, room.center())
	seen = await _ask("inside")
	var complete: bool = await wait_until(func() -> bool: return main.section_state == main.SectionState.COMPLETE, STEP_WAIT)
	check(complete and room.is_closed() and room.locked,
		"with both players inside, the client closing the door completes the section on the host: state %d, closed=%s, locked=%s" % [main.section_state, room.is_closed(), room.locked])
	if not complete:
		_stop_client()
		return
	seen = await _ask("paused")
	check(seen.get("state", -1) == main.SectionState.COMPLETE and seen.get("closed", false) and str(seen.get("message", "")) == "",
		"the client has the section complete and the door closed: %s, '%s'" % [_text(seen), str(seen.get("message", "")).replace("\n", " | ")])
	check(room.is_closed() and Net.section == 0, "the client's %d door messages during the pause left the door shut, closed=%s" % [FLOOD, room.is_closed()])

	# 5. The next section's room.
	var next: bool = await wait_until(func() -> bool: return Net.section == 1 and main.section_state == main.SectionState.PLAYING, main.section_pause + LOAD_MARGIN)
	check(next, "after the pause the host is on section 2, section %d" % (Net.section + 1))
	if not next:
		_stop_client()
		return
	room = main.city.safe_room
	check(room.is_closed() and not room.locked, "section 2's door is closed and unlocked on the host, closed=%s, locked=%s" % [room.is_closed(), room.locked])
	seen = await _ask("next")
	check(seen.get("section", -1) == 1 and seen.get("closed", false) and seen.get("layer", 0) == 1, "and closed on the client: %s" % _text(seen))
	var start: SafeRoom = main.city.start_room
	check(start != null and start.is_closed() and start.contains(main.player.position),
		"the host begins section 2 inside a start room with its door closed: room=%s, closed=%s" % [start != null, start != null and start.is_closed()])
	check(seen.get("has_start", false) and seen.get("start_closed", false) and seen.get("in_start", false), "and so does the client: %s" % _text(seen))
	if start == null:
		_stop_client()
		return
	_changes = 0
	start.door_changed.connect(func(_closed: bool) -> void: _changes += 1)
	seen = await _ask("out")
	var let_out: bool = await wait_until(func() -> bool: return not start.is_closed(), STEP_WAIT)
	check(let_out and _changes == 1, "the client's use key opens the start room's door on the host, once: closed=%s, changes=%d" % [start.is_closed(), _changes])
	check(not seen.get("start_closed", true), "and on the client: %s" % _text(seen))
	await wait_seconds(QUIET)
	check(main.section_state == main.SectionState.PLAYING and Net.section == 1, "which does not end or change the section, state %d, section %d" % [main.section_state, Net.section + 1])

	# 6. A late joiner finds it as it stands.
	room.host_set_closed(false)
	seen = await _ask("shut")
	check(not seen.get("closed", true) and seen.get("section", -1) == 1, "the host opening section 2's end door reaches the client: %s" % _text(seen))
	if not await _client_passed(main, "play"):
		return
	check(main.section_state == main.SectionState.PLAYING and not room.is_closed(), "the door is still open and section 2 goes on, state %d" % main.section_state)
	if not _start_client("late"):
		return
	var late: bool = await wait_until(func() -> bool: return _reports.has("late_joined"), JOIN_WAIT)
	check(late, "a new client joins and reports within %.0f s, reports so far %s" % [JOIN_WAIT, _reports.keys()])
	if not late:
		_stop_client()
		return
	seen = _reports["late_joined"]
	check(seen["has_room"] and not seen["closed"] and seen["layer"] == 0 and seen["shape_off"] and seen["section"] == 1,
		"when its player appeared the late joiner's end door, which begins closed, was already open and not solid: %s, shape_off=%s" % [_text(seen), seen.get("shape_off", "?")])
	check(seen.get("has_start", false) and not seen.get("start_closed", true), "and so was its start room's door: %s" % _text(seen))
	await _client_passed(main, "late")


# --- Clients ----------------------------------------------------------------

## Waits for the level and this machine's player; null if they never come.
func _wait_for_level() -> Node:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null and level().city != null, CLIENT_LOAD_WAIT)
	check(loaded, "client joins, loads the city and is given its own player within %.0f s, level loaded=%s" % [CLIENT_LOAD_WAIT, level() != null])
	if not loaded:
		return null
	var main: Node = level()
	main.player.reads_input = false
	check(not _at_player.is_empty(), "the door was recorded as the client's own player entered the tree, %d entries" % _at_player.size())
	return main


## Waits until the host's driver has said `step`.
func _wait_go(step: String) -> void:
	var arrived: bool = await wait_until(func() -> bool: return _go.has(step), GO_WAIT)
	check(arrived, "the host said go to '%s' within %.0f s, said so far %s" % [step, GO_WAIT, _go])


## Holds the use key for a few physics steps, as a player would.
func _press_use(main: Node) -> void:
	main.player.wants_use = true
	for i in PRESS_FRAMES:
		await get_tree().physics_frame
	main.player.wants_use = false


func _leave() -> void:
	await wait_seconds(FLUSH)
	Net.leave()
	await wait_seconds(GOODBYE)


func _run_client() -> void:
	var main: Node = await _wait_for_level()
	if main == null:
		return
	var room: SafeRoom = main.city.safe_room
	report.rpc_id(1, "play_joined", _at_player)

	await _wait_go("far")
	for i in FLOOD:
		room._request_use.rpc_id(1, Net.section)
	report.rpc_id(1, "far", _door(main))

	await _wait_go("close")
	_stand(main.player, room.door_position() + Vector3(0.0, 0.0, STAND_OFF))
	await wait_seconds(MOVE_WAIT)
	check(main.hud.prompt_label.text == "%s  close the door" % GameInput.action_binding_name("use"), "in reach, the client is offered to close the door: '%s'" % main.hud.prompt_label.text)
	await _press_use(main)
	var closed: bool = await wait_until(func() -> bool: return room.is_closed(), CHANGE_WAIT)
	check(closed, "the client's own door closes when the host says so, within %.0f s: %s" % [CHANGE_WAIT, _text(_door(main))])
	await get_tree().physics_frame
	report.rpc_id(1, "close", _door(main))

	await _wait_go("wrong")
	room._request_use.rpc_id(1, Net.section + 1)
	report.rpc_id(1, "wrong", _door(main))

	await _wait_go("flood")
	for i in FLOOD:
		room._request_use.rpc_id(1, Net.section)
	var opened: bool = await wait_until(func() -> bool: return not room.is_closed(), CHANGE_WAIT)
	check(opened, "the flood opened the client's door within %.0f s: %s" % [CHANGE_WAIT, _text(_door(main))])
	report.rpc_id(1, "flood", _door(main))

	await _wait_go("inside")
	await wait_seconds(QUIET)
	check(not room.is_closed(), "and it did not flap shut again: closed=%s" % room.is_closed())
	_stand(main.player, room.door_position() + Vector3(0.0, 0.0, -STAND_OFF))
	await wait_seconds(MOVE_WAIT)
	await _press_use(main)
	report.rpc_id(1, "inside", _door(main))

	await _wait_go("paused")
	var shown: bool = await wait_until(func() -> bool: return main.section_state == main.SectionState.COMPLETE, CHANGE_WAIT)
	check(shown and room.is_closed(), "the client has the section complete behind a closed door: %s" % _text(_door(main)))
	# Past the door's own interval, so that only the lock can refuse these.
	await wait_seconds(SafeRoom.USE_INTERVAL + INTERVAL_MARGIN)
	for i in FLOOD:
		room._request_use.rpc_id(1, Net.section)
	await wait_seconds(QUIET)
	check(room.is_closed(), "the door stays shut on the client during the pause: %s" % _text(_door(main)))
	report.rpc_id(1, "paused", _door(main))

	await _wait_go("next")
	var moved: bool = await wait_until(func() -> bool: return Net.section == 1 and main.section_state == main.SectionState.PLAYING, CHANGE_WAIT)
	check(moved and main.city.safe_room != room, "the client is on section 2 with a new safe room: section %d, state %d, new room=%s" % [Net.section + 1, main.section_state, main.city.safe_room != room])
	room = main.city.safe_room
	report.rpc_id(1, "next", _door(main))

	await _wait_go("out")
	var start: SafeRoom = main.city.start_room
	check(start != null, "the client has a start room in section 2, has one=%s" % (start != null))
	if start != null:
		# Inside the room, the door lies along its own -Z.
		_stand(main.player, start.to_global(Vector3(0.0, 0.0, -(start.front / 2.0 + STAND_OFF))))
		await wait_seconds(MOVE_WAIT)
		check(start.contains(main.player.position) and main.hud.prompt_label.text == "%s  open the door" % GameInput.action_binding_name("use"),
			"inside the start room, in reach, the client is offered to open the door: '%s'" % main.hud.prompt_label.text)
		await _press_use(main)
		var let_out: bool = await wait_until(func() -> bool: return not start.is_closed(), CHANGE_WAIT)
		check(let_out, "the client's own start-room door opens when the host says so, within %.0f s: %s" % [CHANGE_WAIT, _text(_door(main))])
	report.rpc_id(1, "out", _door(main))

	await _wait_go("shut")
	var shut: bool = await wait_until(func() -> bool: return not room.is_closed(), CHANGE_WAIT)
	check(shut, "the host's opening of section 2's end door reaches the client within %.0f s: %s" % [CHANGE_WAIT, _text(_door(main))])
	report.rpc_id(1, "shut", _door(main))
	await _leave()


func _run_late_client() -> void:
	var main: Node = await _wait_for_level()
	if main == null:
		return
	check(not _at_player.get("closed", true), "joined to an open end door: %s" % _text(_at_player))
	report.rpc_id(1, "late_joined", _at_player)
	await _leave()
