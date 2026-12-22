extends NetDriver
## Network test of runs and sections: a host and a client complete a section
## together and both arrive on the same new map; the client rejoins mid-run
## and arrives in the host's section; the last completion ends the run on both.
##
## Run from the project directory (real time, about 30 s; exit status 0 = pass):
##     godot --headless --path . -- --host --port=24671 --driver=res://tests/net/section_driver.gd
## What it does: this one file plays both halves. Started with --host it hosts
## a city run with a fixed first seed (SEED: both of its sections have two
## barricades) and SECTIONS sections (as --sections=2 would; the client is
## never told the count except by the host) on UDP port 24671, and starts a
## second headless copy of the game, with this same file, that joins over
## 127.0.0.1. In order:
##   1. The client reports the map, section number and section count it was
##      given; they must be the host's (section 1 of 2).
##   2. The host hurts Barricade0 and kills the client's player; the client
##      sees both.
##   3. The host's player, the only living one, goes into the safe room and
##      the door is closed: section 1 is complete on both machines, with the
##      message on the client.
##   4. After the pause both machines are on section 2: the client's map has
##      the same plan signature as the host's and is section 2's (not section
##      1's); the client's player is alive, with full health, on the ground in
##      the new start square; the new section's barricades are whole on the
##      client.
##   5. Late join without a third process: the client leaves and joins again
##      (same process, a new network id). It must arrive in section 2 of 2 on
##      the host's map, in the start square.
##   6. Both players stand in the safe room, where nothing happens until the
##      door is closed: then the run is over on both machines, and nothing
##      loads after the pause.
## The two halves keep step with `go` (host to client) and `report` (client to
## host) messages, sent through this node.
## Side effects: starts that one child process and kills it if the test
## overruns; opens the port for the length of the test; prints results.
## Writes no files.

## Seconds this test holds a completed section before the next loads, so that
## it can act inside the gap (in play there is no wait but the loading).
const TEST_PAUSE: float = 4.0
const PORT: int = 24671
## First seed of the run. Its sections 1 and 2 have 2 and 2 barricades.
const SEED: int = 99
## Sections in the run, as --sections=2.
const SECTIONS: int = 2
## Barricades in section 2 of run SEED, written here on purpose.
const NEXT_BARRICADES: int = 2
const OVERALL_LIMIT: float = 70.0
## Damage that kills a player at once.
const LETHAL: float = 100000.0
## Pistol hits the host takes off Barricade0 in the first section.
const HITS: int = 3
## Seconds a step is given to show up on the other machine.
const STEP_WAIT: float = 15.0

var _is_host: bool = false
var _client_pid: int = -1
## Host: what the client reported for each phase, by phase name.
var _reports: Dictionary = {}
## Client: the phases the host has said go to.
var _go: Array[String] = []


func _ready() -> void:
	_is_host = OS.get_cmdline_user_args().has("--host")
	label = "sect-host" if _is_host else "sect-client"
	if _is_host:
		# This runs before boot.gd acts on --host, so the run is hosted with these.
		Net.forced_seed = SEED
		Net.forced_sections = SECTIONS
		Net.next_level = Net.Level.CITY
	_watchdog()
	if _is_host:
		await _run_host()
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


## Runs on the host: the client's driver finished a phase and says what it
## sees. Only the expected client is believed.
@rpc("any_peer", "call_remote", "reliable")
func report(phase: String, view: Dictionary) -> void:
	if not from_the_client():
		return
	_reports[phase] = view


## Runs on the client: the host's driver says the next phase may begin. Only
## the host (the authority) can send it.
@rpc("authority", "call_remote", "reliable")
func go(phase: String) -> void:
	_go.append(phase)


# --- What both halves look at ----------------------------------------------------

## What this machine sees of the run, the map and its own player.
func _view(main: Node) -> Dictionary:
	var me: Player = main.player
	var plan: CityPlan = main.city.plan
	var whole: int = 0
	for barricade: Barricade in main.all_barricades():
		if not barricade.is_destroyed() and is_equal_approx(barricade.health.health, barricade.health.max_health) \
				and barricade.collision_layer == Barricade.LAYER_BIT:
			whole += 1
	return {
		"signature": plan.signature(),
		"section": Net.section,
		"count": Net.section_count,
		"run_seed": Net.run_seed,
		"state": int(main.section_state),
		"alive": me != null and me.is_alive(),
		"health": me.health.health if me != null else -1.0,
		"max": me.health.max_health if me != null else -1.0,
		"in_start": me != null and main.city.at_start(me.position),
		"on_floor": me != null and me.is_on_floor(),
		"barricades": main.all_barricades().size(),
		"whole": whole,
		"first_health": main.all_barricades()[0].health.health if not main.all_barricades().is_empty() else -1.0,
		"message": main.hud.message_label.text if main.hud.message_label.visible else "",
		"line": main.hud.section_label.text,
	}


## Puts `player` (this machine's own) in the safe room, standing still.
func _stand_in_room(main: Node, player: Player, offset: Vector3) -> void:
	player.position = main.city.safe_room.center() + offset + Vector3(0.0, 0.05, 0.0)
	player.velocity = Vector3.ZERO


# --- Host -------------------------------------------------------------------

func _run_host() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, 10.0)
	check(loaded, "host loads the level and gets its own player")
	if not loaded:
		return
	var main: Node = level()
	main.spawner.max_alive = 0
	main.section_pause = TEST_PAUSE
	main.player.reads_input = false
	var first_signature: String = CityPlan.generate(Sections.section_seed(SEED, 0)).signature()
	var second_signature: String = CityPlan.generate(Sections.section_seed(SEED, 1)).signature()
	check(main.city != null and main.city.plan.signature() == first_signature and Net.section == 0 and Net.section_count == SECTIONS,
		"host plays section 1 of %d on seed %d, section %d of %d" % [SECTIONS, SEED, Net.section + 1, Net.section_count])
	if main.city == null:
		return

	_client_pid = OS.create_process(OS.get_executable_path(), PackedStringArray([
		"--headless", "--path", ProjectSettings.globalize_path("res://"), "--",
		"--join=127.0.0.1", "--port=%d" % PORT, "--driver=res://tests/net/section_driver.gd"]))
	check(_client_pid > 0, "client process started, pid %d" % _client_pid)
	if _client_pid <= 0:
		return
	var joined: bool = await wait_until(func() -> bool: return main.all_players().size() == 2 and _reports.has("joined"), 20.0)
	check(joined, "host sees two players and the client's first report, sees %d players" % main.all_players().size())
	if not joined:
		_stop_client()
		return
	var seen: Dictionary = _reports["joined"]
	check(seen["signature"] == first_signature, "the client built section 1's map: %s against %s" % [str(seen["signature"]).left(12), first_signature.left(12)])
	check(seen["section"] == 0 and seen["count"] == SECTIONS and seen["run_seed"] == SEED,
		"the client was told section 1 of %d of run %d, got section %d of %d of run %d" % [SECTIONS, SEED, int(seen["section"]) + 1, seen["count"], seen["run_seed"]])
	check(seen["line"] == "Section 1 of 2", "the client's HUD says 'Section 1 of 2': '%s'" % seen["line"])
	var client_id: int = main.all_players()[1].peer_id

	# Barricade0 hurt, the client's player dead.
	var hit: float = (load("res://data/weapons/pistol.tres") as WeaponData).damage
	var barricade: Barricade = main.all_barricades()[0]
	barricade.health.apply_damage(hit * HITS)
	var remote: Player = main.all_players()[1]
	remote.health.apply_damage(LETHAL)
	check(not remote.is_alive() and main.player.is_alive(), "the host killed the client's player and its own lives, expected false/true, got %s/%s" % [remote.is_alive(), main.player.is_alive()])
	go.rpc_id(client_id, "hurt")
	var hurt: bool = await wait_until(func() -> bool: return _reports.has("hurt"), STEP_WAIT)
	check(hurt, "the client reports after the damage")
	if not hurt:
		_stop_client()
		return
	check(not _reports["hurt"]["alive"] and is_equal_approx(_reports["hurt"]["first_health"], barricade.health.max_health - hit * HITS),
		"the client sees its player dead and Barricade0 at %.0f, sees alive=%s, %.0f" % [barricade.health.max_health - hit * HITS, _reports["hurt"]["alive"], _reports["hurt"]["first_health"]])

	# The only living player goes into the safe room and the door is closed.
	_stand_in_room(main, main.player, Vector3.ZERO)
	main.city.safe_room.host_set_closed(true)
	var complete: bool = await wait_until(func() -> bool: return main.section_state == main.SectionState.COMPLETE, 5.0)
	check(complete, "with the only living player in the safe room, its door closed and a dead one at the start, section 1 is complete on the host, state %d" % main.section_state)
	if not complete:
		_stop_client()
		return
	check(Net.section == 0, "the host waits before loading the next section, section %d" % Net.section)
	go.rpc_id(client_id, "complete")
	var told: bool = await wait_until(func() -> bool: return _reports.has("complete"), STEP_WAIT)
	check(told and _reports["complete"]["state"] == main.SectionState.COMPLETE and str(_reports["complete"]["message"]) == "",
		"the client has the section complete and says nothing on screen: '%s'" % str(_reports.get("complete", {}).get("message", "")).replace("\n", " | "))
	if not told:
		_stop_client()
		return

	# The next section, on both machines.
	var next: bool = await wait_until(func() -> bool: return Net.section == 1, main.section_pause + 3.0)
	check(next and main.city.plan.signature() == second_signature,
		"after the pause the host is on section 2, section %d" % (Net.section + 1))
	check(second_signature != first_signature, "section 2's map differs from section 1's: %s against %s" % [second_signature.left(12), first_signature.left(12)])
	go.rpc_id(client_id, "next")
	var arrived: bool = await wait_until(func() -> bool: return _reports.has("next"), STEP_WAIT)
	check(arrived, "the client reports from section 2")
	if not arrived:
		_stop_client()
		return
	seen = _reports["next"]
	check(seen["signature"] == main.city.plan.signature() and seen["signature"] == second_signature,
		"BOTH machines are on the same new map: client %s, host %s" % [str(seen["signature"]).left(12), main.city.plan.signature().left(12)])
	check(seen["section"] == 1 and seen["line"] == "Section 2 of 2", "the client is on section 2 and its HUD says so: section %d, '%s'" % [int(seen["section"]) + 1, seen["line"]])
	check(seen["alive"] and is_equal_approx(seen["health"], seen["max"]),
		"the client's player is alive again with full health, %.0f of %.0f" % [seen["health"], seen["max"]])
	check(seen["in_start"] and seen["on_floor"], "and stands on the ground in the new start square, in_start=%s on_floor=%s" % [seen["in_start"], seen["on_floor"]])
	check(seen["barricades"] == NEXT_BARRICADES and seen["whole"] == NEXT_BARRICADES,
		"the new section's %d barricades are whole on the client: %d of %d" % [NEXT_BARRICADES, seen["whole"], seen["barricades"]])
	check(seen["message"] == "", "and the completion message is gone: '%s'" % seen["message"])
	# The host's copy follows the client's position messages, one physics step
	# behind, and one sent before the client was moved may still arrive.
	var client_copy: Player = main.all_players()[1]
	var seen_start: bool = await wait_until(func() -> bool:
		return main.city.at_start(client_copy.position) and client_copy.is_alive(), 2.0)
	var client_cell: Vector2i = main.city.cell_at(client_copy.position)
	check(seen_start,
		"the host sees the client's player alive in the new start square %s, sees it in %s, alive=%s" % [main.city.plan.start, client_cell, client_copy.is_alive()])

	# Late join: the same client process leaves and joins again.
	go.rpc_id(client_id, "rejoin")
	var gone: bool = await wait_until(func() -> bool: return main.all_players().size() == 1, STEP_WAIT)
	check(gone, "the host sees the client leave, %d players" % main.all_players().size())
	var back: bool = await wait_until(func() -> bool: return main.all_players().size() == 2 and _reports.has("rejoined"), 20.0)
	check(back, "the client joins again, %d players" % main.all_players().size())
	if not back:
		_stop_client()
		return
	seen = _reports["rejoined"]
	client_id = main.all_players()[1].peer_id
	check(seen["signature"] == main.city.plan.signature() and seen["section"] == 1 and seen["count"] == SECTIONS,
		"the late joiner arrives in section 2 of %d on the host's map: section %d of %d, %s" % [SECTIONS, int(seen["section"]) + 1, seen["count"], str(seen["signature"]).left(12)])
	check(seen["alive"] and seen["in_start"] and seen["line"] == "Section 2 of 2",
		"alive in the start square, HUD '%s'" % seen["line"])

	# Both on the finish: the run is over.
	_stand_in_room(main, main.player, Vector3(1.0, 0.0, 0.0))
	go.rpc_id(client_id, "finish")
	var both_in: bool = await wait_until(func() -> bool:
		return main.all_players().size() == 2 and main.city.safe_room.contains(main.all_players()[1].position), STEP_WAIT)
	check(both_in and main.section_state == main.SectionState.PLAYING,
		"both players are in the last safe room and, with the door open, the run goes on, state %d" % main.section_state)
	main.city.safe_room.host_set_closed(true)
	var over: bool = await wait_until(func() -> bool: return main.section_state == main.SectionState.RUN_OVER, STEP_WAIT)
	check(over, "with both players in the last safe room and its door closed the run is over on the host, state %d" % main.section_state)
	check(main.hud.message_label.visible and main.hud.message_label.text.begins_with("Run complete"),
		"the host shows '%s'" % main.hud.message_label.text.replace("\n", " | "))
	var ended: bool = await wait_until(func() -> bool: return _reports.has("over"), STEP_WAIT + main.section_pause)
	check(ended, "the client reports the end of the run")
	if ended:
		seen = _reports["over"]
		check(seen["state"] == main.SectionState.RUN_OVER and str(seen["message"]).begins_with("Run complete"),
			"the run is over on the client too: state %d, '%s'" % [seen["state"], str(seen["message"]).replace("\n", " | ")])
		check(seen["section"] == 1 and Net.section == 1 and main.section_state == main.SectionState.RUN_OVER,
			"and nothing loaded after the pause: client section %d, host section %d" % [int(seen["section"]) + 1, Net.section + 1])

	var exited: bool = await wait_until(func() -> bool: return not OS.is_process_running(_client_pid), 20.0)
	check(exited, "client process exits by itself")
	if not exited:
		_stop_client()
		return
	var code: int = OS.get_process_exit_code(_client_pid)
	check(code == 0, "client half passed, exit status %d" % code)


# --- Client -----------------------------------------------------------------

func _run_client() -> void:
	var main: Node = await _wait_for_level()
	if main == null:
		return
	report.rpc_id(1, "joined", _view(main))

	await _wait_go("hurt")
	var dead: bool = await wait_until(func() -> bool: return not main.player.is_alive(), 5.0)
	check(dead, "the client sees its own player die")
	report.rpc_id(1, "hurt", _view(main))

	await _wait_go("complete")
	var shown: bool = await wait_until(func() -> bool: return main.section_state == main.SectionState.COMPLETE and not main.hud.message_label.visible, 5.0)
	check(shown, "the client has the section complete with no message, not even its own death's: state %d, message shown=%s" % [main.section_state, main.hud.message_label.visible])
	report.rpc_id(1, "complete", _view(main))

	await _wait_go("next")
	var moved: bool = await wait_until(func() -> bool:
		return Net.section == 1 and main.player.is_alive() and main.player.is_on_floor() and main.city.at_start(main.player.position), 5.0)
	check(moved, "the client is on section 2 with its player alive in the start square")
	report.rpc_id(1, "next", _view(main))

	# Leave and join again, as a player arriving late would.
	await _wait_go("rejoin")
	Net.leave()
	var left: bool = await wait_until(func() -> bool: return level() == null, 10.0)
	check(left, "the client left and is back at the menu")
	var error: Error = Net.join("127.0.0.1", PORT)
	check(error == OK, "the client starts joining again, %s" % error_string(error))
	main = await _wait_for_level()
	if main == null:
		return
	check(Net.section == 1 and Net.section_count == SECTIONS, "the welcome said section 2 of %d, got %d of %d" % [SECTIONS, Net.section + 1, Net.section_count])
	report.rpc_id(1, "rejoined", _view(main))

	await _wait_go("finish")
	main.player.reads_input = false
	_stand_in_room(main, main.player, Vector3(-1.0, 0.0, 0.0))
	var over: bool = await wait_until(func() -> bool: return main.section_state == main.SectionState.RUN_OVER, STEP_WAIT)
	check(over and main.hud.message_label.text.begins_with("Run complete"),
		"the client shows the run complete: '%s'" % main.hud.message_label.text.replace("\n", " | "))
	# Past the pause: nothing must load.
	await wait_seconds(main.section_pause + 1.0)
	check(Net.section == 1 and main.section_state == main.SectionState.RUN_OVER, "nothing loads after the last section, section %d" % (Net.section + 1))
	report.rpc_id(1, "over", _view(main))
	await wait_seconds(0.3)


## Waits for the level and this machine's player; null if they never come.
func _wait_for_level() -> Node:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null and level().city != null, 15.0)
	check(loaded, "client joins, loads the city and is given its own player")
	if not loaded:
		return null
	var main: Node = level()
	main.player.reads_input = false
	return main


## Waits until the host's driver has said `phase`.
func _wait_go(phase: String) -> void:
	var arrived: bool = await wait_until(func() -> bool: return _go.has(phase), 25.0)
	check(arrived, "the host said go to '%s'" % phase)
