extends NetDriver
## Network test of the other players' status blocks (scripts/status_board.gd,
## scripts/player_status.gd, the HUD's column): the host sends every
## player's rounds and med kits to every machine.
##
## Run from the project directory (real time, about 25 s; exit status 0 = pass):
##     godot --headless --path . -- --host --port=24811 --driver=res://tests/net/status_driver.gd
## What it does: this one file plays every part. Started with --host it hosts
## a game of four in the test room on UDP port 24811 on the normal level (a
## med kit each to start, the pistol's spare endless), as Anthony, so Jeff,
## Lynette and Jessica are bots (their brains stopped). It starts a headless
## copy that joins over 127.0.0.1 and takes Jeff's place ("main"), a second
## that takes Lynette's ("watch"), and later a third that joins late and
## takes Jessica's ("late"). Each client reports to the host every change in
## what its StatusBoard says of every other player's rounds, kits and down
## state ("view"), with the host noting when it arrived. Then (`go` host to
## client, `report` client to host, `ask` host to client answered at once):
##   G4/G5. main takes its rifle and fires a whole magazine on full automatic:
##      the host's status of him and the host's screen's block equal the
##      host's count at once; watch's view reaches the host's count within
##      STATUS_LIMIT of the host's count's last change (measured, printed);
##      the host sent no more status messages about him than one per
##      StatusBoard.SEND_STEPS over the time (counted), fewer than his shots,
##      and the last one sent is the exact count. main's own HUD line is his
##      own count (G9). main reloads: the same.
##   G4 kits: the host takes main's kit away, gives one back, and main uses it
##      on himself (the real held heal): watch sees 0, 1, 0 within the limit.
##   G4 the host's own player fires its rifle, and Jessica's bot fires hers:
##      main's view of each reaches the host's count within the limit.
##   G7. main forges the host's status message FORGED times in one frame,
##      sent to the host and, passed on through the host, to watch, claiming
##      rounds and kits for the host's player and for watch's: nothing
##      changes on the host or on watch.
##   G6/G8/X1. main is put down; Jessica's bot is hurt, helped up by the host
##      (protected for LATE_PROTECT, a value the game never sets) and left
##      with what it fired. late joins and takes Jessica's place: in the very
##      call that adds its own player its StatusBoard already has every
##      other player's rounds and kits as the host has them, main down with
##      the host's bleed-out fraction (within BLEED_TOLERANCE); its column
##      then shows the three others in slot order and no block for itself.
##      On the host the newcomer keeps the bot's health, magazines, kits and
##      the protection's very end step (X1: Health.host_protect in the take-
##      over); watch's block for Jessica's place now shows the newcomer with
##      the bot's health, magazines and kits (the spare is the person's own,
##      by the take-over rule) and its column still lists the same three names.
## Side effects: starts the client processes and kills any still running if
## the test overruns; changes the normal level's protect_seconds in the host
## process and puts it back; opens the port for the length of the test;
## prints results. Writes no files.

const PORT: int = 24811
const OVERALL_LIMIT: float = 140.0
const PARTY: int = 4
const HOST_SLOT: int = 0
const JEFF: int = 1
const LYNETTE: int = 2
const JESSICA: int = 3
## Where everyone stands, apart (no one in another's reach).
const PLACES: Array[Vector3] = [Vector3(8.0, 0.05, 8.0), Vector3(-8.0, 0.05, 8.0), Vector3(-8.0, 0.05, -8.0), Vector3(8.0, 0.05, -8.0)]
## Seconds after the host's count last changed within which another machine's
## view must equal it: the rate's wait (StatusBoard.SEND_STEPS, 0.25 s) and
## the message's travel, with room for a loaded machine. The stated bound.
const STATUS_LIMIT: float = 1.0
## Seconds the host waits after a count settles before it counts messages.
const SETTLE: float = 0.5
## Shots the host's player and the bot fire.
const SHOTS: int = 5
## Hit points taken off a player for the heal, and off the bot.
const HURT: float = 45.0
## Forged messages in one frame, and the numbers they claim.
const FORGED: int = 10
const FORGED_PACKET: Array[int] = [99, 999, 99, 999, 9]
## Seconds of protection given to Jessica's bot (long enough to start a process in).
const LATE_PROTECT: float = 20.0
## Bleed-out fraction two machines may differ by (a second's worth at most,
## of the normal level's 45 s, plus the message's travel).
const BLEED_TOLERANCE: float = 0.03
## Physics steps two end steps of the protection may differ by (none: the
## same machine reads both).
const STEP_TOLERANCE: int = 1
## Seconds given to: the host's level to load, a client to join and report,
## a step, a client's go, a heal, the magazine to empty.
const LOAD_WAIT: float = 10.0
const JOIN_WAIT: float = 25.0
const STEP_WAIT: float = 30.0
const GO_WAIT: float = 90.0
const HEAL_WAIT: float = 12.0
const FIRE_WAIT: float = 10.0

var _is_host: bool = false
var _phase: String = "main"
var _pids: Dictionary = {}
## Host: what the clients reported, by step name; their views, by phase:
## [arrival msec, player id, [magazine, spare, magazine, spare, kits], down].
var _reports: Dictionary = {}
var _views: Dictionary = {"main": [], "watch": [], "late": []}
## Client: the steps the host has said go to; the last view reported of each player.
var _go: Array[String] = []
var _last_view: Dictionary = {}
## Late client: what its StatusBoard said of every other player in the call
## that added its own player.
var _at_player: Array = []
## Host: the player whose count is watched, its last packet, and the msec
## when that last changed (the moment another machine's view is timed from).
var _track: Player = null
var _track_packet: Array = []
var _track_ms: int = 0


func _ready() -> void:
	var arguments: PackedStringArray = OS.get_cmdline_user_args()
	_is_host = arguments.has("--host")
	for argument: String in arguments:
		if argument.begins_with("--phase="):
			_phase = argument.trim_prefix("--phase=")
	label = "status-host" if _is_host else "status-%s" % _phase
	if _is_host:
		# This runs before boot.gd acts on --host, so the game is hosted with these.
		Net.next_level = Net.Level.ROOM
		Net.next_party_size = PARTY
		Net.wanted_slot = HOST_SLOT
		Net.next_difficulty = Difficulties.Level.NORMAL
	else:
		Net.wanted_slot = {"main": JEFF, "watch": LYNETTE, "late": JESSICA}.get(_phase, JEFF)
		get_tree().node_added.connect(_on_node_added)
	_watchdog()
	if _is_host:
		await _run_host()
		_stop_clients()
	elif _phase == "late":
		await _run_late()
	elif _phase == "watch":
		await _run_watch()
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
func report(step: String, seen: Dictionary) -> void:
	if multiplayer.is_server():
		_reports[step] = seen


## Runs on the host: a client's StatusBoard changed what it says of player `id`.
@rpc("any_peer", "call_remote", "reliable")
func view(phase: String, id: int, packet: Array, down: bool) -> void:
	if multiplayer.is_server() and _views.has(phase):
		(_views[phase] as Array).append([Time.get_ticks_msec(), id, packet, down])


## Runs on a client: the host's driver says the next step may begin.
@rpc("authority", "call_remote", "reliable")
func go(step: String) -> void:
	_go.append(step)


## Runs on a client: the host asks what its column shows; answered at once.
@rpc("authority", "call_remote", "reliable")
func ask(step: String) -> void:
	var main: Node = level()
	var names: Array = []
	var packets: Array = []
	if main != null:
		for block: StatusBlock in main.hud.status_blocks:
			names.append(block.status.name if block.status != null else "?")
			packets.append(_packet(block.status) if block.status != null else [])
	report.rpc_id(1, step, {"names": names, "packets": packets})


## What a status says of rounds and kits, in the host's packet's order.
static func _packet(status: PlayerStatus) -> Array:
	return [status.magazines[0], status.spares[0], status.magazines[1], status.spares[1], status.med_kits]


func _host_packet(one: Player) -> Array:
	return Array(StatusBoard.packet_of(one))


# --- Host -------------------------------------------------------------------

## Host: from now on, notes when `one`'s packet changes.
func _watch(one: Player) -> void:
	_track = one
	_track_packet = _host_packet(one)
	_track_ms = Time.get_ticks_msec()


func _track_step() -> void:
	if _track == null or not is_instance_valid(_track):
		return
	var now: Array = _host_packet(_track)
	if now != _track_packet:
		_track_packet = now
		_track_ms = Time.get_ticks_msec()


## Host: the msec when the watched player's count last changed, this very
## step's change counted (a wait may end before this node's own step runs).
func _since() -> int:
	_track_step()
	return _track_ms


func _bot(main: Node, slot: int) -> Player:
	return main.players_root.get_node_or_null(str(Net.bot_id(slot))) as Player


func _person(main: Node, slot: int) -> Player:
	return main.players_root.get_node_or_null(str(Net.slot_owner[slot])) as Player


func _place(one: Player, at: Vector3) -> void:
	one.position = at
	one.velocity = Vector3.ZERO


func _step(peer: int, step: String, wait: float = STEP_WAIT) -> Dictionary:
	go.rpc_id(peer, step)
	var came: bool = await wait_until(func() -> bool: return _reports.has(step), wait)
	check(came, "the client reports '%s' within %.0f s" % [step, wait])
	return _reports.get(step, {})


func _ask(peer: int, step: String) -> Dictionary:
	ask.rpc_id(peer, step)
	await wait_until(func() -> bool: return _reports.has(step), STEP_WAIT)
	return _reports.get(step, {})


## The last view `phase` reported of player `id`, or [].
func _latest(phase: String, id: int) -> Array:
	var views: Array = _views[phase]
	for i in range(views.size() - 1, -1, -1):
		if int(views[i][1]) == id:
			return views[i]
	return []


## Waits until `phase`'s view of `one` equals the host's packet, and returns
## the milliseconds from `since` (when the host's count last changed) to the
## arrival of the view that made it so (0 if it arrived before), or -1.
func _reach(phase: String, one: Player, since: int) -> int:
	var wanted: Array = _host_packet(one)
	var id: int = one.peer_id
	await wait_until(func() -> bool:
		var last: Array = _latest(phase, id)
		return not last.is_empty() and last[2] == wanted, STATUS_LIMIT + STEP_WAIT)
	var last: Array = _latest(phase, id)
	if last.is_empty() or last[2] != wanted:
		return -1
	return maxi(int(last[0]) - since, 0)


func _check_reach(phase: String, one: Player, since: int, what: String) -> void:
	var ms: int = await _reach(phase, one, since)
	check(ms >= 0 and ms <= int(STATUS_LIMIT * 1000.0), "%s: %s's view of %s reaches the host's count %s within %.1f s: %d ms" % [
		what, phase, one.display_name(), _host_packet(one), STATUS_LIMIT, ms])


func _start_client(phase: String) -> bool:
	var pid: int = OS.create_process(OS.get_executable_path(), PackedStringArray([
		"--headless", "--path", ProjectSettings.globalize_path("res://"), "--",
		"--join=127.0.0.1", "--port=%d" % PORT, "--phase=%s" % phase,
		"--driver=res://tests/net/status_driver.gd"]))
	_pids[phase] = pid
	check(pid > 0, "the '%s' client process started, pid %d" % [phase, pid])
	return pid > 0


func _stop_brain(one: Player) -> void:
	var brain: BotBrain = one.get_node_or_null("BotBrain") as BotBrain
	if brain != null:
		brain.release()
		brain.set_physics_process(false)


## `one` (moved by the host) fires `shots` rounds of its rifle. Returns the
## msec when the host's count last changed.
func _fire_rifle(one: Player, shots: int) -> int:
	one.wants_held = Weapons.Carry.PRIMARY
	await wait_seconds(Player.SWITCH_TIME + SETTLE)
	var gun: Weapon = one.guns[Weapons.Carry.PRIMARY]
	var target: int = gun.in_magazine - shots
	_watch(one)
	one.wants_fire = true
	await wait_until(func() -> bool: return gun.in_magazine <= target, FIRE_WAIT)
	one.wants_fire = false
	await wait_seconds(SETTLE)
	return _since()


func _run_host() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, LOAD_WAIT)
	check(loaded, "host loads the level and gets its own player")
	if not loaded:
		return
	var main: Node = level()
	main.spawner.max_alive = 0
	var me: Player = main.player
	me.reads_input = false
	_place(me, PLACES[HOST_SLOT])
	var found: bool = await wait_until(func() -> bool: return _bot(main, JEFF) != null and _bot(main, LYNETTE) != null and _bot(main, JESSICA) != null, STEP_WAIT)
	check(found and Net.difficulty == Difficulties.Level.NORMAL, "Jeff, Lynette and Jessica are bots, on the normal level")
	if not found:
		return
	for slot: int in [JEFF, LYNETTE, JESSICA]:
		_stop_brain(_bot(main, slot))
		_place(_bot(main, slot), PLACES[slot])
	if not _start_client("main"):
		return
	if not await wait_until(func() -> bool: return _reports.has("main_joined"), JOIN_WAIT):
		check(false, "the main client joins and reports")
		return
	if not _start_client("watch"):
		return
	if not await wait_until(func() -> bool: return _reports.has("watch_joined"), JOIN_WAIT):
		check(false, "the watch client joins and reports")
		return
	var remote: Player = _person(main, JEFF)
	var watcher: Player = _person(main, LYNETTE)
	var jessica: Player = _bot(main, JESSICA)
	var peer: int = remote.peer_id
	var rifle: Weapon = remote.guns[Weapons.Carry.PRIMARY]
	await wait_seconds(SETTLE)

	# G4/G5: a whole magazine on full automatic.
	var sends_before: int = int(main.status.sends_of.get(peer, 0))
	var frame_before: int = Engine.get_physics_frames()
	var magazine_before: int = rifle.in_magazine
	_watch(remote)
	var seen: Dictionary = await _step(peer, "fire", GO_WAIT)
	await wait_until(func() -> bool: return rifle.in_magazine == 0, STATUS_LIMIT)
	await wait_seconds(SETTLE)
	var since: int = _since()
	var host_status: PlayerStatus = main.status.status_of(remote)
	check(_packet(host_status) == _host_packet(remote) and rifle.in_magazine == 0,
		"G4 fire: the host's status of the client is the host's count at once: %s, host %s" % [_packet(host_status), _host_packet(remote)])
	var block_packet: Array = []
	for block: StatusBlock in main.hud.status_blocks:
		if block.status != null and block.status.peer_id == peer:
			block_packet = _packet(block.status)
	check(block_packet == _host_packet(remote), "G4 fire: the host's screen's block for him shows it: %s" % [block_packet])
	await _check_reach("watch", remote, since, "G4 fire")
	await wait_seconds(SETTLE)
	var sends: int = int(main.status.sends_of.get(peer, 0)) - sends_before
	var frames: int = Engine.get_physics_frames() - frame_before
	var allowed: int = ceili(float(frames) / float(StatusBoard.SEND_STEPS)) + 1
	check(sends <= allowed and sends < magazine_before, "G5: over %d steps, %d shots, the host sent %d status messages about him (at most %d at one per %d steps)" % [
		frames, magazine_before, sends, allowed, StatusBoard.SEND_STEPS])
	check(main.status._sent.get(peer, PackedInt32Array()) == StatusBoard.packet_of(remote), "G5: the last one sent is the exact count: %s, host %s" % [
		main.status._sent.get(peer, []), _host_packet(remote)])
	check(str(seen.get("hud", "")) == str(seen.get("own_line", "-")), "G9: the client's own HUD line is its own count: '%s' (own '%s')" % [seen.get("hud", ""), seen.get("own_line", "")])

	# G4: a reload.
	_watch(remote)
	seen = await _step(peer, "reload", GO_WAIT)
	await wait_until(func() -> bool: return not rifle.is_reloading and rifle.in_magazine == rifle.data.magazine_size, rifle.data.reload_time + STEP_WAIT)
	await wait_seconds(SETTLE)
	since = _since()
	check(_packet(main.status.status_of(remote)) == _host_packet(remote) and rifle.in_magazine == rifle.data.magazine_size,
		"G4 reload: the host's status of him is the host's count: %s" % [_host_packet(remote)])
	await _check_reach("watch", remote, since, "G4 reload")
	check(str(seen.get("hud", "")) == str(seen.get("own_line", "-")), "G9: after the reload the client's own HUD line is its own count: '%s'" % seen.get("hud", ""))

	# G4: med kits taken, given, used.
	remote.host_set_med_kits(0)
	await _check_reach("watch", remote, Time.get_ticks_msec(), "G4 kit taken")
	remote.host_set_med_kits(1)
	await _check_reach("watch", remote, Time.get_ticks_msec(), "G4 kit given")
	remote.health.apply_damage(HURT)
	_watch(remote)
	go.rpc_id(peer, "heal")
	var spent: bool = await wait_until(func() -> bool: return remote.med_kits == 0, HEAL_WAIT)
	check(spent, "G4 kit used: the client healed itself with its kit (the held heal), host's kits %d, health %.0f" % [remote.med_kits, remote.health.health])
	await _check_reach("watch", remote, _since(), "G4 kit used")
	await wait_until(func() -> bool: return _reports.has("healed"), STEP_WAIT)

	# G4: the host's own player's rounds, and a bot's, reach the client.
	since = await _fire_rifle(me, SHOTS)
	await _check_reach("main", me, since, "G4 the host's player")
	since = await _fire_rifle(jessica, SHOTS)
	await _check_reach("main", jessica, since, "G4 a bot")

	# G7: forged status messages.
	await _step(peer, "forge")
	await wait_seconds(SETTLE)
	var told: Dictionary = main.status._told
	check(told.is_empty() and _packet(main.status.status_of(me)) == _host_packet(me) and _packet(main.status.status_of(watcher)) == _host_packet(watcher),
		"G7: %d forged messages to the host change nothing there: told %s, host's player %s, watch's %s" % [FORGED, told, _packet(main.status.status_of(me)), _packet(main.status.status_of(watcher))])
	var watch_view: Dictionary = await _ask(watcher.peer_id, "after_forge")
	var watch_ok: bool = true
	for packet: Array in watch_view.get("packets", []):
		if packet == FORGED_PACKET:
			watch_ok = false
	var host_seen: Array = _latest("watch", 1)
	check(watch_ok and not host_seen.is_empty() and host_seen[2] == _host_packet(me),
		"G7: nor %d passed on through the host to watch: its blocks %s, its view of the host's player %s (host %s)" % [FORGED, watch_view.get("packets", []), host_seen[2] if not host_seen.is_empty() else [], _host_packet(me)])

	# G6/G8/X1: a late joiner over Jessica's bot, main down.
	var rules: DownRules = DownRules.current()
	rules.protect_seconds = LATE_PROTECT
	jessica.health.apply_damage(HURT)
	jessica.health.host_go_down()
	jessica.health.host_get_up(rules.revive_health)
	jessica.host_set_med_kits(1)
	remote.health.apply_damage(remote.health.health)
	await wait_seconds(SETTLE)
	var bot_health: float = jessica.health.health
	var bot_magazines: Array = [jessica.guns[0].in_magazine, jessica.guns[1].in_magazine]
	var bot_kits: int = jessica.med_kits
	var bot_end: int = jessica.health._protected_until
	check(jessica.is_protected() and remote.is_down(), "G6 setup: Jessica's bot protected (%d steps left), main down" % jessica.health.protect_steps_left())
	await wait_until(func() -> bool:
		var last: Array = _latest("watch", jessica.peer_id)
		return not last.is_empty() and last[2] == _host_packet(jessica), STEP_WAIT)
	if not _start_client("late"):
		return
	var came: bool = await wait_until(func() -> bool: return _reports.has("late_joined"), JOIN_WAIT)
	check(came, "G6: the late client joins and reports")
	if not came:
		return
	seen = _reports["late_joined"]
	var at: Dictionary = seen.get("at", {})
	for one: Player in [me, remote, watcher]:
		var entry: Array = at.get(str(one.peer_id), [])
		check(entry.size() == 3 and entry[0] == _host_packet(one), "G6: in the call that adds its own player the late joiner already has %s's rounds and kits: %s (host %s)" % [
			one.display_name(), entry[0] if entry.size() > 0 else [], _host_packet(one)])
	var main_entry: Array = at.get(str(peer), [])
	var host_fraction: float = float(remote.health.bleed_steps_left) / float(rules.bleed_out_steps())
	check(main_entry.size() == 3 and bool(main_entry[1]) and absf(float(main_entry[2]) - host_fraction) <= BLEED_TOLERANCE,
		"G6: and knows main is down with the host's bleed-out fraction: down %s, %.3f (host %.3f now, tolerance %.2f)" % [
			main_entry[1] if main_entry.size() > 1 else false, float(main_entry[2]) if main_entry.size() > 2 else -1.0, host_fraction, BLEED_TOLERANCE])
	var wanted_names: Array = [Net.slot_name(HOST_SLOT), Net.slot_name(JEFF), Net.slot_name(LYNETTE)]
	check(seen.get("names", []) == wanted_names and seen.get("packets", []) == [_host_packet(me), _host_packet(remote), _host_packet(watcher)],
		"G6/G8: the late joiner's column: %s with %s, no block for itself (expected %s)" % [seen.get("names", []), seen.get("packets", []), wanted_names])
	var newcomer: Player = _person(main, JESSICA)
	check(newcomer != null, "G8: (setup) the late joiner took Jessica's place")
	if newcomer == null:
		return
	check(is_equal_approx(newcomer.health.health, bot_health) and [newcomer.guns[0].in_magazine, newcomer.guns[1].in_magazine] == bot_magazines and newcomer.med_kits == bot_kits,
		"G8: on the host the newcomer keeps the bot's health %.0f, magazines %s and kits %d: %.0f, %s, %d" % [
			bot_health, bot_magazines, bot_kits, newcomer.health.health, [newcomer.guns[0].in_magazine, newcomer.guns[1].in_magazine], newcomer.med_kits])
	check(newcomer.is_protected() and absi(newcomer.health._protected_until - bot_end) <= STEP_TOLERANCE,
		"X1: and the protection the bot had left: protected %s, ends at step %d (the bot's %d)" % [newcomer.is_protected(), newcomer.health._protected_until, bot_end])
	await _check_reach("watch", newcomer, Time.get_ticks_msec(), "G8 take-over")
	var watch_names: Dictionary = await _ask(watcher.peer_id, "after_take_over")
	var watch_packets: Array = watch_names.get("packets", [])
	var for_place: Array = watch_packets[2] if watch_packets.size() > 2 else []
	check(watch_names.get("names", []) == [Net.slot_name(HOST_SLOT), Net.slot_name(JEFF), Net.slot_name(JESSICA)] and for_place.size() == 5
			and [for_place[0], for_place[2]] == bot_magazines and int(for_place[4]) == bot_kits and for_place == _host_packet(newcomer),
		"G8: watch's column keeps Jessica's place with the bot's magazines %s and kits %d, and no stale number of the bot's (the newcomer's own spare, host %s): %s, %s" % [
			bot_magazines, bot_kits, _host_packet(newcomer), watch_names.get("names", []), for_place])
	rules.protect_seconds = Difficulties.data(Difficulties.Level.NORMAL).protect_seconds
	var late_peer: int = newcomer.peer_id
	# One at a time: a machine told of another's leaving while it is itself
	# leaving cannot be sent to (an engine error at teardown, not a fault).
	for pair: Array in [["late", late_peer], ["watch", watcher.peer_id], ["main", peer]]:
		var phase: String = pair[0]
		go.rpc_id(int(pair[1]), "leave")
		var pid: int = _pids[phase]
		var exited: bool = await wait_until(func() -> bool: return not OS.is_process_running(pid), JOIN_WAIT)
		check(exited and OS.get_process_exit_code(pid) == 0, "the '%s' client's half passed, exit status %d" % [phase, OS.get_process_exit_code(pid) if exited else -1])
		await wait_seconds(SETTLE)


# --- Clients ------------------------------------------------------------------

func _wait_go(step: String) -> bool:
	var arrived: bool = await wait_until(func() -> bool: return _go.has(step), GO_WAIT)
	check(arrived, "the host said go to '%s'" % step)
	return arrived


## Every client, each physics step: reports each change in what its
## StatusBoard says of another player's rounds, kits and down state.
func _physics_process(_delta: float) -> void:
	if _is_host:
		_track_step()
		return
	if not multiplayer.has_multiplayer_peer() or multiplayer.get_peers().is_empty():
		return
	var main: Node = level()
	if main == null or main.player == null:
		return
	for one: Player in main.all_players():
		if one == main.player:
			continue
		var status: PlayerStatus = main.status.status_of(one)
		var now: Array = [_packet(status), status.down]
		if _last_view.get(one.peer_id, []) != now:
			_last_view[one.peer_id] = now
			view.rpc_id(1, _phase, one.peer_id, now[0], now[1])


## Late client, in the call that adds its own player: what its StatusBoard
## says of every other player: id -> [packet, down, bleed fraction].
func _on_node_added(node: Node) -> void:
	var one := node as Player
	if _phase != "late" or not _at_player.is_empty() or one == null or one.peer_id != multiplayer.get_unique_id():
		return
	var main: Node = get_tree().current_scene
	if main == null or not main.has_method("all_players"):
		return
	var seen: Dictionary = {}
	for other: Player in main.all_players():
		if other != one:
			var status: PlayerStatus = main.status.status_of(other)
			seen[str(other.peer_id)] = [_packet(status), status.down, status.bleed_fraction]
	_at_player = [seen]


func _leave() -> void:
	if await _wait_go("leave"):
		await wait_seconds(0.3)
		Net.leave()
		await wait_seconds(0.2)


func _joined() -> Node:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, JOIN_WAIT)
	check(loaded, "client joins, loads the level and is given its own player")
	if not loaded:
		return null
	level().player.reads_input = false
	return level()


func _own_line(me: Player) -> String:
	return "%s  %d / %d" % [me.weapon.data.display_name, me.weapon.in_magazine, me.weapon.in_reserve]


func _run_main() -> void:
	var main: Node = await _joined()
	if main == null:
		return
	var me: Player = main.player
	report.rpc_id(1, "main_joined", {})
	if not await _wait_go("fire"):
		return
	me.wants_held = Weapons.Carry.PRIMARY
	await wait_seconds(Player.SWITCH_TIME + SETTLE)
	var rifle: Weapon = me.guns[Weapons.Carry.PRIMARY]
	me.wants_fire = true
	await wait_until(func() -> bool: return rifle.in_magazine == 0, FIRE_WAIT)
	me.wants_fire = false
	await wait_seconds(SETTLE)
	report.rpc_id(1, "fire", {"hud": main.hud.ammo_label.text, "own_line": _own_line(me)})
	if not await _wait_go("reload"):
		return
	me.wants_reload = true
	await get_tree().physics_frame
	await get_tree().physics_frame
	me.wants_reload = false
	await wait_until(func() -> bool: return not rifle.is_reloading and rifle.in_magazine == rifle.data.magazine_size, rifle.data.reload_time + STEP_WAIT)
	await wait_seconds(SETTLE)
	report.rpc_id(1, "reload", {"hud": main.hud.ammo_label.text, "own_line": _own_line(me)})
	if not await _wait_go("heal"):
		return
	await wait_until(func() -> bool: return me.health.health < me.health.max_health and me.med_kits > 0, STEP_WAIT)
	me.wants_use = true
	await wait_until(func() -> bool: return me.med_kits == 0, HEAL_WAIT)
	me.wants_use = false
	report.rpc_id(1, "healed", {"kits": me.med_kits})
	if not await _wait_go("forge"):
		return
	# A modified client: the host's status message, forged, to the host and,
	# passed on through it, to watch, for the host's player and for watch's.
	var watch_id: int = 0
	for one: Player in main.all_players():
		if not one.is_bot() and one.peer_id != 1 and one != me:
			watch_id = one.peer_id
	var fake := PackedInt32Array(FORGED_PACKET)
	for i in FORGED:
		for about: int in [1, watch_id]:
			main.status._receive_status.rpc_id(1, about, fake)
			if watch_id != 0:
				main.status._receive_status.rpc_id(watch_id, about, fake)
	await wait_seconds(SETTLE)
	report.rpc_id(1, "forge", {})
	await _leave()


func _run_watch() -> void:
	var main: Node = await _joined()
	if main == null:
		return
	report.rpc_id(1, "watch_joined", {})
	await _leave()


func _run_late() -> void:
	var main: Node = await _joined()
	if main == null:
		return
	# A few steps, for the column to be laid out.
	await wait_seconds(SETTLE)
	var names: Array = []
	var packets: Array = []
	for block: StatusBlock in main.hud.status_blocks:
		names.append(block.status.name)
		packets.append(_packet(block.status))
	report.rpc_id(1, "late_joined", {"at": _at_player[0] if not _at_player.is_empty() else {}, "names": names, "packets": packets})
	await _leave()
