extends NetDriver
## Network test of going down and being helped up (scripts/health.gd,
## scripts/help_acts.gd, numbers in scripts/down_rules.gd).
##
## Run from the project directory (real time, about 70 s; exit status 0 = pass):
##     godot --headless --path . -- --host --port=24751 --driver=res://tests/net/downed_driver.gd
## What it does: this one file plays both halves. Started with --host it hosts
## a game of three in the test room on UDP port 24751 as Anthony, so Jeff and
## Lynette are bots. It stops both bots' brains, puts Jeff's bot down at
## JEFF_PLACE and Lynette's bot down at LYNETTE_PLACE, stands a zombie that
## cannot move or hurt in front of Jeff, and starts one headless copy of the
## game that joins over 127.0.0.1 with the rifle in hand and takes Jeff's place.
## Then, step by step (`go` host to client, `report` client to host):
##   h. join: the client's own player is down, with Jeff's bleed-out left; it
##      sees Lynette down with the host's bleed-out left (both within
##      BLEED_TOLERANCE steps), and the marker over her says DOWN; its HUD
##      shows its DOWN state; the pistol is in its hand on both machines.
##   b. down: held forward and jump for a second it does not move (its own
##      machine and the host's copy); a change of weapon and a shove do
##      nothing; its pistol fired at every chance fires at the slower rate,
##      and every hit it saw lands on the host; then, a modified client, it
##      sends shot messages with hits at the STANDING rate: the host refuses
##      those beyond the bucket and the slower refill.
##   g. the host's own player (a person) holds the use action beside
##      Lynette's bot and helps it up; then her brain is started and she walks
##      to the downed client and helps it up: on its own machine it stands with
##      DownRules.revive_health and the rifle back in hand; and Lynette, who
##      was down when the client joined, has the rifle in hand on both machines.
##   c. a person helps a bot up over the network: Lynette is put down beside
##      the client, which is offered "Hold E  help Lynette up", holds the use
##      action, sees the progress, and she is up after exactly the revive time
##      on the host; then a hold let go after a second starts again from zero.
##   i. the cheats, each changing nothing: help requests for Lynette lying
##      across the room; fifty help requests in one frame (the act starts, and
##      counts one step per step); the downed client asking to help itself up,
##      fifty times.
##   e. everyone down: the run has failed on both machines (dead, the
##      client's "waiting for the host" message); a restart stands everyone up
##      at full health, the client with its rifle back; and Lynette (the
##      client made to know her as a machine that joined after she died
##      would: holding the pistol, nothing remembered from before she went
##      down) with the rifle in hand on both machines.
## Side effects: starts the client process and kills it if the test overruns;
## opens the port for the length of the test; prints results. Writes no files.

const PORT: int = 24751
const OVERALL_LIMIT: float = 140.0
const PARTY: int = 3
const HOST_SLOT: int = 0
const JEFF: int = 1
const LYNETTE: int = 2
## Where Jeff's bot (and so the client) lies, Lynette's bot lies, and the
## host's own player stands out of the way; how far in front of the client
## (towards -Z) the zombie stands.
const JEFF_PLACE := Vector3(-8.0, 0.05, 10.0)
const LYNETTE_PLACE := Vector3(-2.0, 0.05, 10.0)
const HOST_AWAY := Vector3(10.0, 0.05, 10.0)
const ZOMBIE_AHEAD: float = 6.0
## Metres beside a downed player a helper is put (inside DownRules.help_reach).
const NEAR: float = 1.2
## Metres away the "across the room" cheat puts Lynette.
const ACROSS := Vector3(10.0, 0.0, -12.0)
## Hit points of the zombie, so that nothing here kills it.
const ZOMBIE_HEALTH: float = 100000.0
## Metres above a zombie's feet the client aims at.
const AIM_HEIGHT: float = 1.0
## Physics steps of bleed-out a late joiner's count may differ from the host's
## (the report's travel and a step either side).
const BLEED_TOLERANCE: int = 30
## Metres a downed player may be seen to drift.
const STILL: float = 0.05
## Seconds the client tries to move, then fires, then cheats.
const MOVE_SECONDS: float = 1.0
const FIRE_SECONDS: float = 2.4
## Shot messages of the standing-rate cheat, and rounds the host puts in its
## copy's pistol first so that only the rate can refuse them (a limit the
## game never writes).
const CHEAT_SHOTS: int = 20
const DEEP_MAGAZINE: int = 1000
## The flood: help requests in one frame; seconds it is then left.
const FLOOD: int = 50
const FLOOD_SECONDS: float = 1.0
## Seconds held before letting go in the restart check, and let go for.
const FIRST_HOLD: float = 1.0
const LET_GO: float = 0.3
## Seconds given to: the host's level to load, the client to join and report,
## a step, the client's go, a bot to walk and help, a few steps to settle.
const LOAD_WAIT: float = 10.0
const JOIN_WAIT: float = 25.0
const STEP_WAIT: float = 30.0
const GO_WAIT: float = 60.0
const BOT_HELP_WAIT: float = 20.0
const SETTLE: float = 0.5
const PHYSICS_FPS: int = 60

var _is_host: bool = false
var _pids: Dictionary = {}
## Host: what the client reported, by step name, with the host's own view at
## the moment it arrived (`host_*` keys).
var _reports: Dictionary = {}
## Client: the steps the host has said go to.
var _go: Array[String] = []
## Client: hits on a zombie its own shots made.
var _hits: int = 0
var rules: DownRules = DownRules.current()


func _ready() -> void:
	var arguments: PackedStringArray = OS.get_cmdline_user_args()
	_is_host = arguments.has("--host")
	label = "downed-host" if _is_host else "downed-client"
	if _is_host:
		# This runs before boot.gd acts on --host, so the game is hosted with these.
		Net.next_level = Net.Level.ROOM
		Net.next_party_size = PARTY
		Net.wanted_slot = HOST_SLOT
	_watchdog()
	if _is_host:
		await _run_host()
		_stop_clients()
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


## Runs on the host: the client's driver says what it sees. The host notes
## its own bleed-out counts at the same moment.
@rpc("any_peer", "call_remote", "reliable")
func report(step: String, view: Dictionary) -> void:
	if not multiplayer.is_server():
		return
	var main: Node = level()
	if main != null:
		var remote: Player = _client_player(main)
		var lynette: Player = _bot(main, LYNETTE)
		view["host_own_bleed"] = remote.health.bleed_steps_left if remote != null else -1
		view["host_lynette_bleed"] = lynette.health.bleed_steps_left if lynette != null else -1
	_reports[step] = view


## Runs on a client: the host's driver says the next step may begin.
@rpc("authority", "call_remote", "reliable")
func go(step: String) -> void:
	_go.append(step)


# --- Host -------------------------------------------------------------------

func _bot(main: Node, slot: int) -> Player:
	return main.players_root.get_node_or_null(str(Net.bot_id(slot))) as Player


func _client_player(main: Node) -> Player:
	return main.players_root.get_node_or_null(str(Net.slot_owner[JEFF])) as Player


## Stops a bot's brain (and lets go of its intents) or starts it again.
func _brain(bot: Player, on: bool) -> void:
	var brain: BotBrain = bot.get_node_or_null("BotBrain") as BotBrain
	if brain == null:
		return
	if not on:
		brain.release()
	brain.set_physics_process(on)


func _place(one: Player, at: Vector3) -> void:
	one.position = at
	one.velocity = Vector3.ZERO


func _down(one: Player) -> void:
	one.health.apply_damage(one.health.health)


## Sends `step`, waits for its report, and returns it ({} when none came).
func _step(main: Node, step: String, wait: float = STEP_WAIT) -> Dictionary:
	var remote: Player = _client_player(main)
	if remote == null:
		check(false, "the client's player exists on the host for '%s'" % step)
		return {}
	go.rpc_id(remote.peer_id, step)
	var came: bool = await wait_until(func() -> bool: return _reports.has(step), wait)
	check(came, "the client reports '%s' within %.0f s" % [step, wait])
	return _reports.get(step, {})


func _run_host() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, LOAD_WAIT)
	check(loaded, "host loads the level and gets its own player")
	if not loaded:
		return
	var main: Node = level()
	main.spawner.max_alive = 0
	var me: Player = main.player
	me.reads_input = false
	var found: bool = await wait_until(func() -> bool: return _bot(main, JEFF) != null and _bot(main, LYNETTE) != null, STEP_WAIT)
	check(found, "Jeff and Lynette are bots")
	if not found:
		return
	var jeff: Player = _bot(main, JEFF)
	var lynette: Player = _bot(main, LYNETTE)
	for bot: Player in [jeff, lynette]:
		_brain(bot, false)
	_place(jeff, JEFF_PLACE)
	jeff.rotation.y = 0.0
	_place(lynette, LYNETTE_PLACE)
	_place(me, HOST_AWAY)
	var zombie: Zombie = main.spawner.spawn_at(JEFF_PLACE + Vector3(0.0, -0.05, -ZOMBIE_AHEAD))
	zombie.set_physics_process(false)
	zombie.move_speed = 0.0
	zombie.attack_damage = 0.0
	var zombie_health: Health = Health.find_on(zombie)
	zombie_health.max_health = ZOMBIE_HEALTH
	zombie_health.health = ZOMBIE_HEALTH
	var landed: Array[int] = [0]
	zombie_health.damaged.connect(func(_amount: float, _source: Node) -> void: landed[0] += 1)
	await wait_seconds(0.3)
	_down(jeff)
	_down(lynette)
	await wait_seconds(SETTLE)

	# h. The late joiner takes Jeff's downed place.
	var pid: int = OS.create_process(OS.get_executable_path(), PackedStringArray([
		"--headless", "--path", ProjectSettings.globalize_path("res://"), "--",
		"--join=127.0.0.1", "--port=%d" % PORT, "--weapon=rifle",
		"--driver=res://tests/net/downed_driver.gd"]))
	_pids["client"] = pid
	check(pid > 0, "the client process started, pid %d" % pid)
	var joined: bool = await wait_until(func() -> bool: return _reports.has("joined"), JOIN_WAIT)
	check(joined, "the client joins and reports")
	if not joined:
		return
	var remote: Player = _client_player(main)
	var seen: Dictionary = _reports["joined"]
	check(remote != null and remote.is_down() and _bot(main, JEFF) == null,
		"h: on the host the newcomer took Jeff's place down: down=%s, Jeff's bot gone=%s" % [remote.is_down() if remote != null else false, _bot(main, JEFF) == null])
	check(bool(seen["own_down"]) and absi(int(seen["own_bleed"]) - int(seen["host_own_bleed"])) <= BLEED_TOLERANCE,
		"h: taking over a downed bot, it is down on its own machine with the bot's bleed-out: %d steps, host %d" % [int(seen["own_bleed"]), int(seen["host_own_bleed"])])
	check(bool(seen["lynette_down"]) and absi(int(seen["lynette_bleed"]) - int(seen["host_lynette_bleed"])) <= BLEED_TOLERANCE,
		"h: it sees Lynette down with the host's bleed-out left: %d steps, host %d" % [int(seen["lynette_bleed"]), int(seen["host_lynette_bleed"])])
	check(String(seen["marker"]).begins_with("DOWN"), "h: the world marker over Lynette says so: '%s'" % seen["marker"])
	check(String(seen["hud_down"]).begins_with("DOWN"), "h: its own HUD shows its DOWN state: '%s'" % String(seen["hud_down"]).replace("\n", " | "))
	check(int(seen["kind"]) == Weapons.Kind.PISTOL and remote.weapon_kind == Weapons.Kind.PISTOL,
		"h: the pistol is in its hand on both machines: client %d, host %d" % [int(seen["kind"]), remote.weapon_kind])

	# b. What a downed client can and cannot do.
	var at: Vector3 = remote.position
	var shoves: Array[int] = [0]
	remote.shoved.connect(func(_pushed: int) -> void: shoves[0] += 1)
	seen = await _step(main, "move")
	check(float(seen.get("moved", 99.0)) < STILL and remote.position.distance_to(at) < STILL,
		"b: held forward and jump for %.0f s it does not move: own machine %.3f m, host %.3f m" % [MOVE_SECONDS, float(seen.get("moved", 99.0)), remote.position.distance_to(at)])
	check(int(seen.get("kind", -1)) == Weapons.Kind.PISTOL and remote.weapon_kind == Weapons.Kind.PISTOL and shoves[0] == 0,
		"b: a change of weapon and a shove do nothing: kind client %d, host %d; shoves %d" % [int(seen.get("kind", -1)), remote.weapon_kind, shoves[0]])
	var refused: int = remote.ammo_refusals
	landed[0] = 0
	seen = await _step(main, "fire")
	var pistol: WeaponData = Weapons.data(Weapons.Kind.PISTOL)
	var slow: float = pistol.fire_interval * rules.fire_interval_scale
	var most: int = ceili((FIRE_SECONDS + Player.FIRE_BUFFER) / slow) + 1
	check(int(seen.get("shots", -1)) >= 2 and int(seen.get("shots", 99)) <= most,
		"b: its pistol at every chance fires at the slower rate (%.2f s): %d shots in %.1f s, at most %d" % [slow, int(seen.get("shots", -1)), FIRE_SECONDS, most])
	check(landed[0] == int(seen.get("hits", -1)) and int(seen.get("hits", -1)) == int(seen.get("shots", -2)) and remote.ammo_refusals == refused,
		"b: every shot hit, and every hit it saw landed on the host, nothing refused: %d shots, %d seen, %d landed, %d refused" % [int(seen.get("shots", -1)), int(seen.get("hits", -1)), landed[0], remote.ammo_refusals - refused])
	remote.guns[remote.held].in_magazine = DEEP_MAGAZINE
	landed[0] = 0
	seen = await _step(main, "cheat_rate")
	await wait_seconds(SETTLE)
	var allowed: int = int(HitRules.BURST_EXTRA_SHOTS + 1.0 + CHEAT_SHOTS * pistol.fire_interval / slow) + 1
	check(landed[0] <= allowed and landed[0] < CHEAT_SHOTS and remote.ammo_refusals > refused,
		"b: %d shot messages with hits at the standing rate from a downed client: %d landed, at most %d; %d refused" % [CHEAT_SHOTS, landed[0], allowed, remote.ammo_refusals - refused])

	# g. A person (the host's own player) helps Lynette's bot up, and she then
	# helps the downed client up.
	_place(me, lynette.position + Vector3(0.0, 0.0, NEAR))
	await wait_seconds(0.1)
	me.wants_use = true
	var up: bool = await wait_until(func() -> bool: return lynette.is_standing(), rules.revive_seconds + 2.0)
	me.wants_use = false
	check(up and is_equal_approx(lynette.health.health, rules.revive_health), "g: the host's player holding the use action beside Lynette's bot helps it up: up=%s, health %.0f" % [up, lynette.health.health])
	_place(me, HOST_AWAY)
	_brain(lynette, true)
	var helped: bool = await wait_until(func() -> bool: return remote.is_standing(), BOT_HELP_WAIT)
	check(helped and main.help.target_of(lynette) == null, "g: Lynette's bot walks to the downed client and helps it up: up=%s" % helped)
	seen = await _step(main, "helped_up")
	check(bool(seen.get("standing", false)) and is_equal_approx(float(seen.get("health", 0.0)), rules.revive_health) and int(seen.get("kind", -1)) == Weapons.Kind.RIFLE,
		"g: on its own machine it stands with %.0f health and the rifle back in hand: standing=%s, health %.0f, kind %d" % [
			rules.revive_health, seen.get("standing", false), float(seen.get("health", 0.0)), int(seen.get("kind", -1))])
	# The client joined while Lynette was down (its copy of her was made with
	# the pistol in hand): helped up, she has on its screen what she has on
	# the host's, the rifle.
	check(lynette.weapon_kind == Weapons.Kind.RIFLE and int(seen.get("lynette_kind", -1)) == lynette.weapon_kind,
		"g: Lynette, down when the client joined and helped up since, has the same weapon in hand on both machines: client %d, host %d (the rifle is %d)" % [
			int(seen.get("lynette_kind", -1)), lynette.weapon_kind, Weapons.Kind.RIFLE])
	_brain(lynette, false)

	# c. The client helps Lynette up over the network.
	_place(lynette, remote.position + Vector3(NEAR, 0.0, 0.0))
	_down(lynette)
	var started: Array[int] = [-1]
	var progress: Callable = func(helper: Player, target: Player, fraction: float) -> void:
		if helper == remote and target == lynette and fraction == 0.0 and started[0] < 0 and main.help.target_of(remote) == lynette:
			started[0] = Engine.get_physics_frames()
	main.help.help_progress.connect(progress)
	var up_frame: Array[int] = [-1]
	var on_up: Callable = func() -> void: up_frame[0] = Engine.get_physics_frames()
	lynette.got_up.connect(on_up)
	seen = await _step(main, "help")
	check(String(seen.get("prompt", "")) == main.PROMPT_HELP % [GameInput.action_binding_name("use"), lynette.display_name()],
		"c: in reach of downed Lynette the client is offered: '%s'" % seen.get("prompt", ""))
	check(bool(seen.get("bar", false)) and String(seen.get("line", "")) == main.HELPING_TEXT % lynette.display_name() and float(seen.get("fraction", 0.0)) > 0.0,
		"c: while it holds, its HUD shows the progress: bar=%s, '%s', %.2f" % [seen.get("bar", false), seen.get("line", ""), float(seen.get("fraction", 0.0))])
	check(lynette.is_standing() and up_frame[0] - started[0] >= rules.revive_steps() - 1 and up_frame[0] - started[0] <= rules.revive_steps() + 1,
		"c: Lynette is up after the revive time counted on the host: %d steps (expected %d)" % [up_frame[0] - started[0], rules.revive_steps()])
	check(bool(seen.get("lynette_up", false)), "c: and the client sees her up")
	lynette.got_up.disconnect(on_up)
	main.help.help_progress.disconnect(progress)
	# A hold let go after a second starts again from zero.
	_down(lynette)
	var most_steps: Array[int] = [0]
	var restarted: Array[bool] = [false]
	var watch: Callable = func() -> void:
		var steps: int = main.help.steps_of(remote)
		if steps > most_steps[0]:
			most_steps[0] = steps
		elif steps >= 0 and steps < most_steps[0] - 1:
			restarted[0] = true
	get_tree().physics_frame.connect(watch)
	seen = await _step(main, "let_go")
	get_tree().physics_frame.disconnect(watch)
	check(restarted[0] and lynette.is_standing(), "c: letting go after %.0f s and holding again starts the act from zero, and the full hold then helps her up: restarted=%s, up=%s" % [
		FIRST_HOLD, restarted[0], lynette.is_standing()])

	# i. The cheats.
	_place(lynette, remote.position + ACROSS)
	_down(lynette)
	seen = await _step(main, "cheat_far")
	check(lynette.is_down() and main.help.helper_of(lynette) == null,
		"i: help requests for Lynette %.0f m away for %.1f s change nothing: still down=%s" % [ACROSS.length(), rules.revive_seconds + 1.0, lynette.is_down()])
	_place(lynette, remote.position + Vector3(NEAR, 0.0, 0.0))
	await wait_seconds(0.2)
	seen = await _step(main, "cheat_flood")
	check(lynette.is_down() and main.help.helper_of(lynette) == null,
		"i: %d help requests in one frame, then let go, did not help her up: down=%s" % [FLOOD, lynette.is_down()])
	var flood_steps: int = int(seen.get("steps_seen", -1))
	check(flood_steps >= 1 and flood_steps <= int(FLOOD_SECONDS * PHYSICS_FPS) + BLEED_TOLERANCE,
		"i: the act started and counted one step per step, not %d: %d steps after %.1f s (at least 1, at most %d)" % [FLOOD, flood_steps, FLOOD_SECONDS, int(FLOOD_SECONDS * PHYSICS_FPS) + BLEED_TOLERANCE])
	lynette.health.host_get_up(rules.revive_health)
	_place(lynette, LYNETTE_PLACE)
	_down(remote)
	seen = await _step(main, "cheat_self")
	check(remote.is_down() and main.help.helper_of(remote) == null and not bool(seen.get("standing", true)),
		"i: the downed client asking %d times to help itself up, holding the use action, is still down: host %s, client %s" % [FLOOD, remote.is_down(), not bool(seen.get("standing", true))])

	# e. Everyone down: the run fails; a restart stands everyone up.
	_down(lynette)
	_down(me)
	var failed: bool = await wait_until(func() -> bool: return not me.is_alive() and not remote.is_alive() and not lynette.is_alive(), 2.0)
	check(failed and main.can_restart(), "e: everyone down: the run has failed, everyone dead on the host: %s, can restart=%s" % [failed, main.can_restart()])
	seen = await _step(main, "failed")
	check(not bool(seen.get("alive", true)) and String(seen.get("message", "")).contains("You died") and String(seen.get("message", "")).contains("Waiting for the host to restart"),
		"e: the client sees it as everyone dead: alive=%s, '%s'" % [seen.get("alive", true), String(seen.get("message", "")).replace("\n", " | ")])
	main.restart_round()
	var failed_view: Dictionary = seen
	seen = await _step(main, "restarted")
	check(me.is_standing() and remote.is_standing() and lynette.is_standing() and is_equal_approx(remote.health.health, remote.health.max_health),
		"e: a restart stands everyone up at full health on the host: %s/%s/%s" % [me.is_standing(), remote.is_standing(), lynette.is_standing()])
	check(bool(seen.get("standing", false)) and is_equal_approx(float(seen.get("health", 0.0)), remote.health.max_health) and int(seen.get("kind", -1)) == Weapons.Kind.RIFLE and not bool(seen.get("message_shown", true)),
		"e: and on the client: standing=%s, health %.0f, kind %d, message shown=%s" % [seen.get("standing", false), float(seen.get("health", 0.0)), int(seen.get("kind", -1)), seen.get("message_shown", true)])
	check(int(failed_view.get("lynette_kind", -1)) == Weapons.Kind.PISTOL and lynette.weapon_kind == Weapons.Kind.RIFLE and int(seen.get("lynette_kind", -1)) == lynette.weapon_kind,
		"e: Lynette, dead holding the pistol and known to the client as a later joiner would know her, is back with the same weapon in hand on both machines: client %d (was %d), host %d" % [
			int(seen.get("lynette_kind", -1)), int(failed_view.get("lynette_kind", -1)), lynette.weapon_kind])
	go.rpc_id(remote.peer_id, "leave")
	var exited: bool = await wait_until(func() -> bool: return not OS.is_process_running(pid), JOIN_WAIT)
	check(exited and OS.get_process_exit_code(pid) == 0, "the client's half passed, exit status %d" % (OS.get_process_exit_code(pid) if exited else -1))


# --- Client -----------------------------------------------------------------

func _wait_go(step: String) -> bool:
	var arrived: bool = await wait_until(func() -> bool: return _go.has(step), GO_WAIT)
	check(arrived, "the host said go to '%s'" % step)
	return arrived


func _lynette(main: Node) -> Player:
	return main.players_root.get_node_or_null(str(Net.bot_id(LYNETTE))) as Player


func _run_client() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, JOIN_WAIT)
	check(loaded, "client joins, loads the level and is given its own player")
	if not loaded:
		return
	var main: Node = level()
	var me: Player = main.player
	me.reads_input = false
	for gun: Weapon in me.guns:
		gun.shot_fired.connect(func(_from: Vector3, _to: Vector3, hit: Object) -> void:
			if hit is Zombie:
				_hits += 1)
	var ready: bool = await wait_until(func() -> bool: return me.is_down() and _lynette(main) != null and main.spawner.get_node_or_null("Z1") != null, JOIN_WAIT)
	check(ready, "client is told it is down, and about Lynette and the zombie")
	await wait_seconds(SETTLE)
	var lynette: Player = _lynette(main)
	report.rpc_id(1, "joined", {
		"own_down": me.is_down(), "own_bleed": me.health.bleed_steps_left,
		"lynette_down": lynette.is_down(), "lynette_bleed": lynette.health.bleed_steps_left,
		"marker": lynette.down_marker_text(), "hud_down": main.hud.down_label.text if main.hud.down_label.visible else "",
		"kind": me.weapon_kind})

	# b. Moving, changing weapon, shoving.
	if not await _wait_go("move"):
		return
	var at: Vector3 = me.position
	me.move_intent = Vector2(0.0, 1.0)
	me.wants_jump = true
	me.wants_sprint = true
	me.wants_held = Weapons.Carry.PRIMARY
	me.wants_shove = true
	await wait_seconds(MOVE_SECONDS)
	me.move_intent = Vector2.ZERO
	me.wants_jump = false
	me.wants_sprint = false
	me.wants_shove = false
	await wait_seconds(SETTLE)
	report.rpc_id(1, "move", {"moved": me.position.distance_to(at), "kind": me.weapon_kind})
	# b. The pistol at every chance.
	if not await _wait_go("fire"):
		return
	var zombie: Zombie = main.spawner.get_node_or_null("Z1") as Zombie
	var shots: Array[int] = [0]
	var count: Callable = func() -> void: shots[0] += 1
	me.weapon.fired.connect(count)
	_hits = 0
	var until: int = Time.get_ticks_msec() + int(FIRE_SECONDS * 1000.0)
	var frame: int = 0
	while Time.get_ticks_msec() < until:
		me.aim_at(zombie.global_position + Vector3.UP * AIM_HEIGHT)
		me.wants_fire = frame % 2 == 0
		frame += 1
		await get_tree().physics_frame
	me.wants_fire = false
	# A press remembered by the trigger buffer may still go off: count it too.
	await wait_seconds(SETTLE)
	me.weapon.fired.disconnect(count)
	report.rpc_id(1, "fire", {"shots": shots[0], "hits": _hits})
	# b. A modified client: shots with hits at the standing rate.
	if not await _wait_go("cheat_rate"):
		return
	var number: int = int(String(zombie.name).trim_prefix("Z"))
	var pistol: WeaponData = Weapons.data(Weapons.Kind.PISTOL)
	await wait_seconds(pistol.fire_interval * rules.fire_interval_scale * 3.0)
	for i in CHEAT_SHOTS:
		me._submit_fired.rpc_id(1)
		main.spawner._request_hit.rpc_id(1, number)
		await wait_seconds(pistol.fire_interval)
	await wait_seconds(SETTLE)
	report.rpc_id(1, "cheat_rate", {})

	# g. Helped up by Lynette's bot.
	if not await _wait_go("helped_up"):
		return
	await wait_until(func() -> bool: return me.is_standing(), STEP_WAIT)
	await wait_seconds(SETTLE)
	report.rpc_id(1, "helped_up", {"standing": me.is_standing(), "health": me.health.health, "kind": me.weapon_kind, "lynette_kind": lynette.weapon_kind})

	# c. Helping Lynette up.
	if not await _wait_go("help"):
		return
	await wait_until(func() -> bool: return lynette.is_down() and main.help.candidate_for(me) == lynette, STEP_WAIT)
	await get_tree().physics_frame
	var prompt: String = main.hud.prompt_label.text
	me.wants_use = true
	await wait_seconds(rules.revive_seconds / 2.0)
	var bar: bool = main.hud.help_bar.visible
	var line: String = main.hud.help_label.text
	var fraction: float = float(main.hud.help_bar.value)
	await wait_until(func() -> bool: return lynette.is_standing(), rules.revive_seconds + 2.0)
	me.wants_use = false
	await wait_seconds(SETTLE)
	report.rpc_id(1, "help", {"prompt": prompt, "bar": bar, "line": line, "fraction": fraction, "lynette_up": lynette.is_standing()})
	# c. Let go after a second, hold again.
	if not await _wait_go("let_go"):
		return
	await wait_until(func() -> bool: return lynette.is_down() and main.help.candidate_for(me) == lynette, STEP_WAIT)
	me.wants_use = true
	await wait_seconds(FIRST_HOLD)
	me.wants_use = false
	await wait_seconds(LET_GO)
	me.wants_use = true
	await wait_until(func() -> bool: return lynette.is_standing(), rules.revive_seconds + 2.0)
	me.wants_use = false
	await wait_seconds(SETTLE)
	report.rpc_id(1, "let_go", {})

	# i. Cheats: across the room; fifty in one frame; helping itself.
	var acts: HelpActs = main.help
	if not await _wait_go("cheat_far"):
		return
	await wait_until(func() -> bool: return lynette.is_down(), STEP_WAIT)
	for i in FLOOD:
		acts._submit_help.rpc_id(1, lynette.peer_id)
	await wait_seconds(rules.revive_seconds + 1.0)
	acts._submit_help.rpc_id(1, 0)
	await wait_seconds(SETTLE)
	report.rpc_id(1, "cheat_far", {})
	if not await _wait_go("cheat_flood"):
		return
	await wait_until(func() -> bool: return HelpActs.flat_distance(me, lynette) < DownRules.current().help_reach, STEP_WAIT)
	for i in FLOOD:
		acts._submit_help.rpc_id(1, lynette.peer_id)
	await wait_seconds(FLOOD_SECONDS)
	# The act's progress as the host told it (start) and this machine counted.
	var steps_seen: int = acts.steps_of(me)
	acts._submit_help.rpc_id(1, 0)
	await wait_seconds(SETTLE)
	report.rpc_id(1, "cheat_flood", {"steps_seen": steps_seen})
	if not await _wait_go("cheat_self"):
		return
	await wait_until(func() -> bool: return me.is_down(), STEP_WAIT)
	me.wants_use = true
	for i in FLOOD:
		acts._submit_help.rpc_id(1, me.peer_id)
	await wait_seconds(rules.revive_seconds + 1.0)
	me.wants_use = false
	report.rpc_id(1, "cheat_self", {"standing": me.is_standing()})

	# e. The failed run, and the restart.
	if not await _wait_go("failed"):
		return
	await wait_until(func() -> bool: return not me.is_alive() and main.hud.message_label.visible, STEP_WAIT)
	# From here this machine knows Lynette as a machine that joined after
	# she died would: made with the pistol she died holding, and never having
	# seen what she held before she went down.
	await wait_until(func() -> bool: return not lynette.is_alive(), STEP_WAIT)
	lynette.held_before_down = -1
	report.rpc_id(1, "failed", {"alive": me.is_alive(), "message": main.hud.message_label.text, "lynette_kind": lynette.weapon_kind})
	if not await _wait_go("restarted"):
		return
	await wait_until(func() -> bool: return me.is_standing(), STEP_WAIT)
	await wait_seconds(SETTLE)
	report.rpc_id(1, "restarted", {"standing": me.is_standing(), "health": me.health.health, "kind": me.weapon_kind, "message_shown": main.hud.message_label.visible,
		"lynette_kind": lynette.weapon_kind})
	if await _wait_go("leave"):
		await wait_seconds(0.3)
		Net.leave()
		await wait_seconds(0.2)
