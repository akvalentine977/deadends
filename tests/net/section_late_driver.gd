extends NetDriver
## Network test of joining a run late: a fresh client process joins at each of
## three moments a run can be in, and must see the run as the host has it from
## the moment its own player exists.
##
## Run from the project directory (real time, about 12 s; exit status 0 = pass):
##     godot --headless --path . -- --host --port=24681 --driver=res://tests/net/section_late_driver.gd
## What it does: this one file plays every half. Started with --host it hosts
## a city run with a fixed first seed (SEED: both of its sections have two
## barricades) and SECTIONS sections on UDP port 24681. It then starts, one
## after the other, three headless copies of the game with this same file,
## each told by --phase= which moment it is joining at. Each is a new process,
## so nothing can be left over from an earlier section. In order:
##   1. "pause": the host's player completes section 1 alone, and the client
##      joins while the completion message shows. It must be given section 1's
##      map, the completion state and the message; when the pause ends it must
##      arrive on section 2 with the host, alive in its start room.
##   2. "late": in section 2 the host hurts Barricade0 and destroys Barricade1,
##      and only then does the client join. In the very call that puts its own
##      player into the tree it must already be on section 2's map, with
##      Barricade0 hurt and Barricade1 gone, and a second later nothing may
##      have changed.
##   3. "over": the host's player completes the last section alone, and the
##      client joins after the run is over. It must be shown the end of the run
##      and that it waits for the host. The host then starts a new run, and
##      the client must arrive on its first section, playing, with whole
##      barricades.
## The host keeps step with each client by `go` (host to client) and `report`
## (client to host) messages, sent through this node.
## The pause between sections is 4 s, too short to start a process inside
## reliably, so the host holds it (see HOLD) until the client has reported and
## then lets it run out.
## Side effects: starts those three child processes, one at a time, and kills
## one if the test overruns; opens the port for the length of the test; prints
## results. Writes no files.

## Seconds this test holds a completed section before the next loads, so that
## it can act inside the gap (in play there is no wait but the loading).
const TEST_PAUSE: float = 4.0
const PORT: int = 24681
## First seed of the run. Its sections 1 and 2 have 2 and 2 barricades.
const SEED: int = 99
## Sections in the run, as --sections=2.
const SECTIONS: int = 2
## The map seed of section 2 of run SEED, written here on purpose and not
## worked out with Sections.section_seed: ((99 + 1000003) * 48271) mod (2^31 - 1), plus 1.
const SECOND_SEED: int = 1031283409
## Barricades in each section of run SEED, written here on purpose.
const BARRICADES: int = 2
const OVERALL_LIMIT: float = 90.0
## Pistol hits the host takes off Barricade0 in section 2.
const HITS: int = 4
## Damage that destroys a barricade at once.
const DESTROY: float = 1_000_000.0
## Seconds the host holds the pause between sections while a client starts.
const HOLD: float = 600.0
## Seconds of pause left when the host lets it run out.
const RELEASE: float = 0.2
## Seconds a step is given to show up on the other machine.
const STEP_WAIT: float = 15.0
## Seconds a new client process is given to start, join and report.
const JOIN_WAIT: float = 20.0
## Seconds the host's own level is given to load.
const HOST_LOAD_WAIT: float = 10.0
## Seconds a client is given to load the city and be given its player.
const CLIENT_LOAD_WAIT: float = 15.0
## Seconds a change this machine was just told of is given to take effect here.
const CHANGE_WAIT: float = 5.0
## Seconds a client waits for the host's next go: longer than any host step.
const GO_WAIT: float = 30.0
## Seconds the late joiner waits before looking at the world a second time.
const SETTLE: float = 1.0
## Seconds past the pause the host waits to see that nothing loaded.
const PAUSE_MARGIN: float = 1.0
## Seconds a client gives its last report to leave, and its goodbye after it.
const FLUSH: float = 0.3
const GOODBYE: float = 0.2

var _is_host: bool = false
## Client: which moment this process joins at ("pause", "late" or "over").
var _phase: String = ""
var _client_pid: int = -1
## Host: what the clients reported, by report name.
var _reports: Dictionary = {}
## Client: the steps the host has said go to.
var _go: Array[String] = []
## Client: what the world was in the call that put this machine's own player
## into the tree (see _world). Empty until that moment.
var _at_player: Dictionary = {}


func _ready() -> void:
	var arguments: PackedStringArray = OS.get_cmdline_user_args()
	_is_host = arguments.has("--host")
	for argument: String in arguments:
		if argument.begins_with("--phase="):
			_phase = argument.trim_prefix("--phase=")
	label = "late-host" if _is_host else "late-%s" % _phase
	if _is_host:
		# This runs before boot.gd acts on --host, so the run is hosted with these.
		Net.forced_seed = SEED
		Net.forced_sections = SECTIONS
		Net.next_level = Net.Level.CITY
	else:
		# Hooked before anything loads, so the snapshot is taken in the very
		# call that adds this machine's own player to the tree.
		get_tree().node_added.connect(_on_node_added)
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

## What this machine has of the run and the map, without its own player.
func _world(main: Node) -> Dictionary:
	var states: Array[Dictionary] = []
	var whole: int = 0
	for barricade: Barricade in main.all_barricades():
		var shape_off: bool = (barricade.get_node("CollisionShape3D") as CollisionShape3D).disabled
		var planks: bool = (barricade.get_node("Planks") as Node3D).visible
		states.append({
			"health": barricade.health.health,
			"max": barricade.health.max_health,
			"destroyed": barricade.is_destroyed(),
			"layer": barricade.collision_layer,
			"shape_off": shape_off,
			"planks": planks,
		})
		if not barricade.is_destroyed() and is_equal_approx(barricade.health.health, barricade.health.max_health) \
				and barricade.collision_layer == Barricade.LAYER_BIT:
			whole += 1
	return {
		"has_city": main.city != null,
		"signature": main.city.plan.signature() if main.city != null else "",
		"map_seed": Net.map_seed,
		"run_seed": Net.run_seed,
		"section": Net.section,
		"count": Net.section_count,
		"state": int(main.section_state),
		"message": main.hud.message_label.text if main.hud.message_label.visible else "",
		"line": main.hud.section_label.text,
		"barricades": states,
		"whole": whole,
	}


## The same, with this machine's own player.
func _view(main: Node) -> Dictionary:
	var view: Dictionary = _world(main)
	var me: Player = main.player
	view["alive"] = me != null and me.is_alive()
	view["health"] = me.health.health if me != null else -1.0
	view["max"] = me.health.max_health if me != null else -1.0
	view["in_start"] = me != null and main.city != null and main.city.at_start(me.position)
	view["on_floor"] = me != null and me.is_on_floor()
	return view


## Client: runs inside add_child of every node. When it is this machine's own
## player, records the world right then, before anything else can run.
func _on_node_added(node: Node) -> void:
	var one := node as Player
	if not _at_player.is_empty() or one == null or one.peer_id != multiplayer.get_unique_id():
		return
	var main: Node = one.get_parent().get_parent()
	if main == null or not main.has_method("all_barricades"):
		return
	_at_player = _world(main)


## One line about a view, for check messages.
func _where(view: Dictionary) -> String:
	return "section %d of %d, state %d, map %s, at its start=%s, '%s'" % [
		int(view.get("section", -2)) + 1, int(view.get("count", -1)), int(view.get("state", -1)),
		str(view.get("signature", "")).left(12), view.get("in_start", "?"), str(view.get("message", "")).replace("\n", " | ")]


# --- Host -------------------------------------------------------------------

## Starts a client process that joins at `phase`. Returns whether it started.
func _start_client(phase: String) -> bool:
	_client_pid = OS.create_process(OS.get_executable_path(), PackedStringArray([
		"--headless", "--path", ProjectSettings.globalize_path("res://"), "--",
		"--join=127.0.0.1", "--port=%d" % PORT, "--phase=%s" % phase,
		"--driver=res://tests/net/section_late_driver.gd"]))
	check(_client_pid > 0, "the '%s' client process started, pid %d" % [phase, _client_pid])
	return _client_pid > 0


## Waits for the running client to exit by itself with status 0 and for the
## host to have dropped it. Returns whether all of that happened.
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


## Puts the host's own player in the safe room, standing still, and closes
## the door behind it.
func _finish_section(main: Node) -> void:
	main.player.position = main.city.safe_room.center() + Vector3(0.0, 0.05, 0.0)
	main.player.velocity = Vector3.ZERO
	main.city.safe_room.host_set_closed(true)


func _run_host() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, HOST_LOAD_WAIT)
	check(loaded, "host loads the level and gets its own player within %.0f s, level loaded=%s" % [HOST_LOAD_WAIT, level() != null])
	if not loaded:
		return
	var main: Node = level()
	main.spawner.max_alive = 0
	main.section_pause = TEST_PAUSE
	main.player.reads_input = false
	var first_signature: String = CityPlan.generate(SEED).signature()
	var second_signature: String = CityPlan.generate(SECOND_SEED).signature()
	check(main.city != null and Net.map_seed == SEED and Net.section == 0 and Net.section_count == SECTIONS,
		"host plays section 1 of %d on seed %d: section %d of %d, map seed %d" % [SECTIONS, SEED, Net.section + 1, Net.section_count, Net.map_seed])
	if main.city == null:
		return
	if not await _join_during_the_pause(main, first_signature, second_signature):
		return
	if not await _join_after_damage(main, second_signature):
		return
	await _join_after_the_run(main, first_signature)


## Phase "pause". Returns whether the test can go on.
func _join_during_the_pause(main: Node, first_signature: String, second_signature: String) -> bool:
	_finish_section(main)
	var complete: bool = await wait_until(func() -> bool: return main.section_state == main.SectionState.COMPLETE, CHANGE_WAIT)
	check(complete, "alone in the safe room with its door closed, the host completes section 1, state %d" % main.section_state)
	if not complete:
		return false
	# Held, so the client can start and join while the message shows.
	main._section_timer = HOLD
	if not _start_client("pause"):
		return false
	var joined: bool = await wait_until(func() -> bool: return main.all_players().size() == 2 and _reports.has("pause_joined"), JOIN_WAIT)
	check(joined, "the client joins during the pause and reports, %d players" % main.all_players().size())
	if not joined:
		_stop_client()
		return false
	var seen: Dictionary = _reports["pause_joined"]
	check(seen["has_city"] and seen["signature"] == first_signature and seen["section"] == 0 and seen["count"] == SECTIONS and seen["run_seed"] == SEED,
		"when its player appeared the joiner had section 1 of %d of run %d on the host's map: %s, run %d" % [SECTIONS, SEED, _where(seen), int(seen["run_seed"])])
	check(seen["state"] == main.SectionState.COMPLETE and str(seen["message"]) == "",
		"and was already shown the section as complete: %s" % _where(seen))
	check(main.section_state == main.SectionState.COMPLETE and Net.section == 0,
		"the join did not disturb the host's pause: state %d, section %d" % [main.section_state, Net.section + 1])

	main._section_timer = RELEASE
	var next: bool = await wait_until(func() -> bool: return Net.section == 1 and main.section_state == main.SectionState.PLAYING, CHANGE_WAIT)
	check(next and Net.map_seed == SECOND_SEED and main.city.plan.signature() == second_signature,
		"when the pause ends the host is on section 2, map seed %d expected, got section %d, map seed %d" % [SECOND_SEED, Net.section + 1, Net.map_seed])
	check(second_signature != first_signature, "section 2's map is not section 1's: %s and %s" % [second_signature.left(12), first_signature.left(12)])
	if not next:
		_stop_client()
		return false
	go.rpc_id(multiplayer.get_peers()[0], "next")
	var arrived: bool = await wait_until(func() -> bool: return _reports.has("next"), STEP_WAIT)
	check(arrived, "the joiner reports from section 2 within %.0f s, reports so far %s" % [STEP_WAIT, _reports.keys()])
	if not arrived:
		_stop_client()
		return false
	seen = _reports["next"]
	check(seen["signature"] == second_signature and seen["map_seed"] == SECOND_SEED and seen["section"] == 1 and seen["state"] == main.SectionState.PLAYING,
		"the joiner followed the host to section 2: %s, map seed %d" % [_where(seen), int(seen["map_seed"])])
	check(seen["alive"] and is_equal_approx(seen["health"], seen["max"]) and seen["in_start"] and seen["on_floor"],
		"its player is alive with full health on the ground at the new start (its start room): alive=%s, %.0f of %.0f, in_start=%s, on_floor=%s" % [
			seen["alive"], seen["health"], seen["max"], seen["in_start"], seen["on_floor"]])
	check(seen["message"] == "" and seen["line"] == "Section 2 of 2" and seen["whole"] == BARRICADES,
		"the message is gone, the HUD says '%s', and %d of %d barricades are whole" % [seen["line"], seen["whole"], BARRICADES])
	return await _client_passed(main, "pause")


## Phase "late". Returns whether the test can go on.
func _join_after_damage(main: Node, second_signature: String) -> bool:
	var barricades: Array[Barricade] = main.all_barricades()
	check(barricades.size() == BARRICADES, "section 2 has %d barricades on the host, has %d" % [BARRICADES, barricades.size()])
	if barricades.size() != BARRICADES:
		return false
	var hit: float = (load("res://data/weapons/pistol.tres") as WeaponData).damage
	var hurt_health: float = barricades[0].health.max_health - hit * HITS
	barricades[0].health.apply_damage(hit * HITS)
	barricades[1].health.apply_damage(DESTROY)
	check(is_equal_approx(barricades[0].health.health, hurt_health) and barricades[1].is_destroyed(),
		"before anyone joins, the host hurt Barricade0 to %.0f and destroyed Barricade1: %.0f, destroyed=%s" % [
			hurt_health, barricades[0].health.health, barricades[1].is_destroyed()])
	if not _start_client("late"):
		return false
	var joined: bool = await wait_until(func() -> bool: return _reports.has("late_joined"), JOIN_WAIT)
	check(joined, "the client joins in section 2 and reports within %.0f s, reports so far %s" % [JOIN_WAIT, _reports.keys()])
	if not joined:
		_stop_client()
		return false
	for step: String in ["late_joined", "late_settled"]:
		if step == "late_settled":
			var settled: bool = await wait_until(func() -> bool: return _reports.has("late_settled"), STEP_WAIT)
			check(settled, "the client reports again a second later, within %.0f s, reports so far %s" % [STEP_WAIT, _reports.keys()])
			if not settled:
				_stop_client()
				return false
		var seen: Dictionary = _reports[step]
		var when: String = "when its player appeared" if step == "late_joined" else "a second later"
		check(seen["has_city"] and seen["signature"] == second_signature and seen["map_seed"] == SECOND_SEED,
			"%s the late joiner had section 2's map, seed %d: %s, seed %d" % [when, SECOND_SEED, _where(seen), int(seen["map_seed"])])
		check(seen["section"] == 1 and seen["count"] == SECTIONS and seen["run_seed"] == SEED and seen["state"] == main.SectionState.PLAYING
				and seen["message"] == "" and seen["line"] == "Section 2 of 2",
			"%s it was playing section 2 of %d of run %d with no message: %s, run %d, HUD '%s'" % [when, SECTIONS, SEED, _where(seen), int(seen["run_seed"]), seen["line"]])
		var states: Array = seen["barricades"]
		check(states.size() == BARRICADES, "%s it had %d barricades, expected %d" % [when, states.size(), BARRICADES])
		if states.size() != BARRICADES:
			continue
		check(is_equal_approx(states[0]["health"], hurt_health) and not states[0]["destroyed"]
				and states[0]["layer"] == Barricade.LAYER_BIT and not states[0]["shape_off"] and states[0]["planks"],
			"%s Barricade0 was hurt, solid and visible: %.0f of %.0f expected %.0f, layer %d, shape_off=%s, planks=%s" % [
				when, states[0]["health"], states[0]["max"], hurt_health, states[0]["layer"], states[0]["shape_off"], states[0]["planks"]])
		check(states[1]["destroyed"] and states[1]["health"] == 0.0 and states[1]["layer"] == 0 and states[1]["shape_off"] and not states[1]["planks"],
			"%s Barricade1 was destroyed, not solid and hidden: destroyed=%s, health %.0f, layer %d, shape_off=%s, planks=%s" % [
				when, states[1]["destroyed"], states[1]["health"], states[1]["layer"], states[1]["shape_off"], states[1]["planks"]])
	return await _client_passed(main, "late")


## Phase "over".
func _join_after_the_run(main: Node, first_signature: String) -> void:
	_finish_section(main)
	var over: bool = await wait_until(func() -> bool: return main.section_state == main.SectionState.RUN_OVER, CHANGE_WAIT)
	check(over, "alone in the last safe room with its door closed, the host ends the run, state %d" % main.section_state)
	if not over:
		return
	if not _start_client("over"):
		return
	var joined: bool = await wait_until(func() -> bool: return main.all_players().size() == 2 and _reports.has("over_joined"), JOIN_WAIT)
	check(joined, "the client joins after the run is over and reports, %d players" % main.all_players().size())
	if not joined:
		_stop_client()
		return
	var seen: Dictionary = _reports["over_joined"]
	check(seen["state"] == main.SectionState.RUN_OVER and seen["section"] == 1 and seen["count"] == SECTIONS,
		"when its player appeared the joiner knew the run was over: %s" % _where(seen))
	check(str(seen["message"]).begins_with("Run complete") and str(seen["message"]).contains("Waiting for the host"),
		"and was told it waits for the host: '%s'" % str(seen["message"]).replace("\n", " | "))
	# Past the pause a section change would take: nothing must load by itself.
	await wait_seconds(main.section_pause + PAUSE_MARGIN)
	check(main.section_state == main.SectionState.RUN_OVER and Net.section == 1,
		"the join started nothing: after %.0f s the host is still at the end of the run, state %d, section %d" % [
			main.section_pause + PAUSE_MARGIN, main.section_state, Net.section + 1])

	# What Enter does on the host.
	check(main.can_restart(), "the host may start a new run, can_restart=%s, state %d" % [main.can_restart(), main.section_state])
	main.restart_round()
	var again: bool = await wait_until(func() -> bool: return Net.section == 0 and main.section_state == main.SectionState.PLAYING, CHANGE_WAIT)
	check(again and Net.map_seed == SEED and main.city.plan.signature() == first_signature,
		"the host is on section 1 of a new run, map seed %d expected, got section %d, map seed %d" % [SEED, Net.section + 1, Net.map_seed])
	if not again:
		_stop_client()
		return
	go.rpc_id(multiplayer.get_peers()[0], "newrun")
	var arrived: bool = await wait_until(func() -> bool: return _reports.has("newrun"), STEP_WAIT)
	check(arrived, "the joiner reports from the new run within %.0f s, reports so far %s" % [STEP_WAIT, _reports.keys()])
	if not arrived:
		_stop_client()
		return
	seen = _reports["newrun"]
	check(seen["signature"] == first_signature and seen["section"] == 0 and seen["state"] == main.SectionState.PLAYING and seen["message"] == "",
		"the joiner is playing section 1 of the new run with no message: %s" % _where(seen))
	check(seen["alive"] and seen["in_start"] and seen["line"] == "Section 1 of 2" and seen["whole"] == BARRICADES,
		"alive at the section's start, HUD '%s', %d of %d barricades whole" % [seen["line"], seen["whole"], BARRICADES])
	await _client_passed(main, "over")


# --- Client -----------------------------------------------------------------

func _run_client() -> void:
	check(["pause", "late", "over"].has(_phase), "the client was told its phase, '%s'" % _phase)
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null and level().city != null, CLIENT_LOAD_WAIT)
	check(loaded, "client joins, loads the city and is given its own player within %.0f s, level loaded=%s" % [CLIENT_LOAD_WAIT, level() != null])
	if not loaded:
		return
	var main: Node = level()
	main.player.reads_input = false
	check(not _at_player.is_empty(), "the world was recorded as the client's own player entered the tree, %d entries" % _at_player.size())
	if _at_player.is_empty():
		return
	report.rpc_id(1, "%s_joined" % _phase, _at_player)
	match _phase:
		"pause":
			check(_at_player["state"] == main.SectionState.COMPLETE and _at_player["section"] == 0,
				"joined during the pause of section 1: %s" % _where(_at_player))
			await _wait_go("next")
			var moved: bool = await wait_until(func() -> bool:
				return Net.section == 1 and main.section_state == main.SectionState.PLAYING and main.player.is_alive() \
					and main.player.is_on_floor() and main.city.at_start(main.player.position), CHANGE_WAIT)
			check(moved, "followed the host to section 2, alive in its start room: %s" % _where(_view(main)))
			report.rpc_id(1, "next", _view(main))
		"late":
			check(_at_player["section"] == 1 and _at_player["state"] == main.SectionState.PLAYING,
				"joined in section 2: %s" % _where(_at_player))
			# Nothing that arrives afterwards may undo what was there at the start.
			await wait_seconds(SETTLE)
			report.rpc_id(1, "late_settled", _world(main))
		"over":
			check(_at_player["state"] == main.SectionState.RUN_OVER, "joined after the run was over: %s" % _where(_at_player))
			await _wait_go("newrun")
			var began: bool = await wait_until(func() -> bool:
				return Net.section == 0 and main.section_state == main.SectionState.PLAYING and main.player.is_alive() \
					and main.player.is_on_floor() and main.city.at_start(main.player.position), CHANGE_WAIT)
			check(began, "followed the host into the new run, alive at its start (the street, in a first section): %s" % _where(_view(main)))
			report.rpc_id(1, "newrun", _view(main))
	# Time for the last report to leave, then a clean goodbye so the host
	# need not wait for a timeout.
	await wait_seconds(FLUSH)
	Net.leave()
	await wait_seconds(GOODBYE)


## Waits until the host's driver has said `step`.
func _wait_go(step: String) -> void:
	var arrived: bool = await wait_until(func() -> bool: return _go.has(step), GO_WAIT)
	check(arrived, "the host said go to '%s' within %.0f s, said so far %s" % [step, GO_WAIT, _go])
