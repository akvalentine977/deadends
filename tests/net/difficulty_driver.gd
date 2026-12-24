extends NetDriver
## Network test of the difficulty level: the host's level is the one every
## machine plays, a zombie's scaled health is the same everywhere, and the
## pistol's spare rounds are endless or counted by the level, on the host's
## count too.
##
## Run from the project directory (real time, about 80 s; exit status 0 = pass):
##     godot --headless --path . -- --host --port=24761 --driver=res://tests/net/difficulty_driver.gd
## What it does: this one file plays every part. Started with --host it hosts
## three games in the test room on UDP port 24761, one after the other (it
## leaves each and hosts the next; a level never changes inside a game), with
## no bots, and starts headless copies of the game that join over 127.0.0.1,
## each with a --difficulty of its own that must be ignored:
##   1. normal; one client started with --difficulty=legendary:
##      f. it plays normal (it read its own argument, and the host's won), and
##         its HUD names Normal;
##      c. its pistol's spare rounds are endless and its rifle's counted, on
##         its machine and on the host's count; it fires and reloads the
##         pistol (at the sky) and the rifle: the pistol stays endless and the
##         rifle loses one magazine, on both, nothing refused.
##   2. hard; a zombie made before anyone joins, then client A
##      (--difficulty=easy), a second zombie, a hit on the first by the host,
##      then client B (--difficulty=legendary) joins late:
##      d. every zombie has the hard health on the host and on both clients
##         (the late joiner's too: its full health, and the hurt one's
##         current health);
##      f. both play hard; a restart (restart_round) keeps hard on all three,
##         and a zombie made after it is scaled on both clients.
##   3. expert; one client started with --difficulty=normal:
##      c. its pistol's spare rounds are counted on both machines (the level's
##         number); the host's count is then cut to SHORT_SPARE and sent to it
##         the game's own way, and it fires and reloads until nothing is left:
##         the trigger's reload then does nothing, and the host agrees;
##      cheat: it then pretends its pistol is endless (as a modified client
##         on the wrong level would), reloads by its own count and sends ten
##         more reload requests in one frame and a shot: the host refuses
##         them all, its count stays empty, and the client is corrected back
##         to the host's count.
## The parts keep step with `go` (host to client) and `report` (client to
## host) messages, sent through this node.
## Side effects: starts those child processes and kills any still running if
## the test overruns; opens the port for the length of the test; prints
## results. Writes no files.

const PORT: int = 24761
const OVERALL_LIMIT: float = 140.0
## Hit points of a zombie, and of its blow, in the scene (today's numbers,
## written here on purpose: the expected values are not worked out by the
## code under test).
const ZOMBIE_SCENE_HEALTH: float = 100.0
## Hit points the host takes off the first zombie of the hard game.
const HOST_HIT: float = 30.0
## Where the test zombies stand (they are stopped, so they never move or hit).
const ZOMBIE_PLACES: Array[Vector3] = [Vector3(10.0, 0.0, 10.0), Vector3(-10.0, 0.0, 10.0), Vector3(10.0, 0.0, -10.0)]
## Pistol magazines fired and reloaded on normal.
const PISTOL_CYCLES: int = 2
## Seconds added to a gun's fire interval between two pulls of its trigger.
const SHOT_GAP: float = 0.06
## Seconds a client waits after its last act before it reports.
const SETTLE: float = 0.6
## The cheat's reload requests in one frame.
const CHEAT_RELOADS: int = 10
## Expert: the spare rounds the host's count of the client's pistol is set to
## before the client fires until nothing is left (one magazine, so the test
## does not fire the whole counted spare: a limit the game itself never sets).
const SHORT_SPARE: int = 12
## Seconds given to: a client to start and report, a step, a client's go, a
## level to load, a gun to empty or reload.
const JOIN_WAIT: float = 25.0
const STEP_WAIT: float = 45.0
const GO_WAIT: float = 60.0
const LOAD_WAIT: float = 10.0
const GUN_WAIT: float = 15.0
## Seconds the host waits after leaving one game before hosting the next.
const REHOST_GAP: float = 0.5

var _is_host: bool = false
var _phase: String = ""
var _pids: Dictionary = {}
## Host: what the clients reported, by step name.
var _reports: Dictionary = {}
## Client: the steps the host has said go to.
var _go: Array[String] = []
## Client: corrections of its count the host sent.
var _corrected: int = 0


func _ready() -> void:
	var arguments: PackedStringArray = OS.get_cmdline_user_args()
	_is_host = arguments.has("--host")
	for argument: String in arguments:
		if argument.begins_with("--phase="):
			_phase = argument.trim_prefix("--phase=")
	label = "diff-host" if _is_host else "diff-%s" % _phase
	if _is_host:
		# This runs before boot.gd acts on --host, so the game is hosted with these.
		Net.next_level = Net.Level.ROOM
		Net.next_difficulty = Difficulties.Level.NORMAL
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


## Runs on the host: a client's driver says what it sees.
@rpc("any_peer", "call_remote", "reliable")
func report(step: String, view: Dictionary) -> void:
	if multiplayer.is_server():
		_reports[step] = view


## Runs on a client: the host's driver says the next step may begin.
@rpc("authority", "call_remote", "reliable")
func go(step: String) -> void:
	_go.append(step)


## [magazine, spare] of each carried place, in Weapons.Carry order.
static func _counts(one: Player) -> Array:
	var result: Array = []
	for gun: Weapon in one.guns:
		result.append([gun.in_magazine, gun.in_reserve])
	return result


## {zombie name: [health, max health]} of every living zombie here.
static func _zombies(main: Node) -> Dictionary:
	var result: Dictionary = {}
	for child: Node in main.spawner.get_children():
		var zombie := child as Zombie
		if zombie != null and zombie.is_alive():
			var health: Health = Health.find_on(zombie)
			result[String(zombie.name)] = [health.health, health.max_health]
	return result


# --- Host -------------------------------------------------------------------

func _start_client(phase: String, difficulty: String) -> bool:
	var pid: int = OS.create_process(OS.get_executable_path(), PackedStringArray([
		"--headless", "--path", ProjectSettings.globalize_path("res://"), "--",
		"--join=127.0.0.1", "--port=%d" % PORT, "--phase=%s" % phase, "--difficulty=%s" % difficulty,
		"--driver=res://tests/net/difficulty_driver.gd"]))
	_pids[phase] = pid
	check(pid > 0, "the '%s' client process started with --difficulty=%s, pid %d" % [phase, difficulty, pid])
	return pid > 0


func _exit_status(phase: String) -> int:
	var pid: int = _pids[phase]
	var exited: bool = await wait_until(func() -> bool: return not OS.is_process_running(pid), JOIN_WAIT)
	check(exited, "the '%s' client process exits by itself, still running=%s" % [phase, OS.is_process_running(pid)])
	if not exited:
		OS.kill(pid)
		return -1
	return OS.get_process_exit_code(pid)


## Waits for the level and its own player, with spawning held at zero.
func _hosted_level() -> Node:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, LOAD_WAIT)
	check(loaded, "host loads the level and gets its own player")
	if not loaded:
		return null
	var main: Node = level()
	main.spawner.max_alive = 0
	main.player.reads_input = false
	return main


## Host: leaves this game and hosts the next on `difficulty`.
func _rehost(difficulty: int) -> Node:
	Net.leave()
	await wait_until(func() -> bool: return level() == null, LOAD_WAIT)
	await wait_seconds(REHOST_GAP)
	Net.next_difficulty = difficulty
	var error: Error = Net.host(PORT)
	check(error == OK, "the host hosts again on port %d for %s: %s" % [PORT, Difficulties.NAMES[difficulty], error_string(error)])
	if error != OK:
		return null
	return await _hosted_level()


## A zombie made by the host that neither moves nor hits.
func _still_zombie(main: Node, at: Vector3) -> Zombie:
	var zombie: Zombie = main.spawner.spawn_at(at)
	zombie.set_physics_process(false)
	return zombie


## The player of the machine whose phase reported `step`.
func _player_of(main: Node, peer: int) -> Player:
	return main.players_root.get_node_or_null(str(peer)) as Player


func _wait_report(step: String) -> Dictionary:
	var came: bool = await wait_until(func() -> bool: return _reports.has(step), STEP_WAIT)
	check(came, "a client reports '%s' within %.0f s" % [step, STEP_WAIT])
	return _reports.get(step, {})


## Sends `step` to machine `peer`, waits for its report, and returns it.
func _step(peer: int, step: String) -> Dictionary:
	go.rpc_id(peer, step)
	return await _wait_report(step)


func _run_host() -> void:
	var main: Node = await _hosted_level()
	if main == null:
		return
	check(Net.difficulty == Difficulties.Level.NORMAL, "1: the host plays normal: %d" % Net.difficulty)
	await _part_normal(main)
	main = await _rehost(Difficulties.Level.HARD)
	if main == null:
		return
	await _part_hard(main)
	main = await _rehost(Difficulties.Level.EXPERT)
	if main == null:
		return
	await _part_expert(main)


## 1. Normal: the client's own argument loses; the pistol never runs out.
func _part_normal(main: Node) -> void:
	var pistol: WeaponData = Weapons.data(Weapons.Kind.PISTOL)
	var rifle: WeaponData = Weapons.data(Weapons.Kind.RIFLE)
	var normal: DifficultyData = Difficulties.data(Difficulties.Level.NORMAL)
	var rifle_spare: int = roundi(rifle.starting_reserve * normal.rifle_spare_scale)
	if not _start_client("normal", "legendary"):
		return
	var seen: Dictionary = await _wait_report("normal_joined")
	if seen.is_empty():
		return
	var peer: int = int(seen["peer"])
	check(int(seen["asked"]) == Difficulties.Level.LEGENDARY and int(seen["difficulty"]) == Difficulties.Level.NORMAL,
		"f: a client started with --difficulty=legendary read it (%d) and plays the host's normal (%d)" % [int(seen["asked"]), int(seen["difficulty"])])
	check(String(seen["hud"]) == "Difficulty: Normal", "f: its HUD names the host's level: '%s'" % seen["hud"])
	var remote: Player = _player_of(main, peer)
	var wanted: Array = [[pistol.magazine_size, Player.ENDLESS], [rifle.magazine_size, rifle_spare]]
	check(seen["counts"] == wanted, "c normal: the client's pistol spare is endless and its rifle's counted: %s, expected %s" % [seen["counts"], wanted])
	check(remote != null and _counts(remote) == wanted, "c normal: and so on the host's count: %s" % [_counts(remote) if remote != null else []])
	seen = await _step(peer, "normal_ammo")
	var after: Array = [[pistol.magazine_size, Player.ENDLESS], [rifle.magazine_size, rifle_spare - rifle.magazine_size]]
	check(seen.get("counts", []) == after and _counts(remote) == after,
		"c normal: after %d pistol magazines and one rifle magazine, each reloaded, the pistol is still endless and the rifle one magazine down, on both: client %s, host %s, expected %s" % [
			PISTOL_CYCLES, seen.get("counts", []), _counts(remote), after])
	check(int(seen.get("reloads", -1)) == PISTOL_CYCLES + 1, "c normal: the client's reloads all went: %d of %d" % [int(seen.get("reloads", -1)), PISTOL_CYCLES + 1])
	check(remote.ammo_refusals == 0 and int(seen.get("corrected", -1)) == 0, "c normal: the host refused nothing and corrected nothing: %d refusals, %d corrections" % [remote.ammo_refusals, int(seen.get("corrected", -1))])
	go.rpc_id(peer, "leave")
	var code: int = await _exit_status("normal")
	check(code == 0, "the normal client's half passed, exit status %d" % code)


## 2. Hard: zombies' scaled health everywhere, late joiner, restart.
func _part_hard(main: Node) -> void:
	check(Net.difficulty == Difficulties.Level.HARD, "2: the host plays hard: %d" % Net.difficulty)
	var hard: DifficultyData = Difficulties.data(Difficulties.Level.HARD)
	var full: float = ZOMBIE_SCENE_HEALTH * hard.zombie_health_scale
	check(full != ZOMBIE_SCENE_HEALTH, "(setup) hard scales a zombie's health: %.1f" % full)
	var first: Zombie = _still_zombie(main, ZOMBIE_PLACES[0])
	check(Health.find_on(first).max_health == full and Health.find_on(first).health == full,
		"d: the host's zombie on hard has %.1f hit points: %.1f / %.1f" % [full, Health.find_on(first).health, Health.find_on(first).max_health])
	# Client A joins after the first zombie was made.
	if not _start_client("hard_a", "easy"):
		return
	var seen: Dictionary = await _wait_report("hard_a_joined")
	if seen.is_empty():
		return
	var peer_a: int = int(seen["peer"])
	check(int(seen["asked"]) == Difficulties.Level.EASY and int(seen["difficulty"]) == Difficulties.Level.HARD,
		"f: client A, started with --difficulty=easy (%d), plays hard (%d)" % [int(seen["asked"]), int(seen["difficulty"])])
	check(seen["zombies"].get(String(first.name), []) == [full, full], "d: client A, joining after it was made, sees the zombie at %.1f / %.1f: %s" % [full, full, seen["zombies"]])
	# A zombie made while A is there, and a hit on the first.
	var second: Zombie = _still_zombie(main, ZOMBIE_PLACES[1])
	Health.find_on(first).apply_damage(HOST_HIT)
	var hurt: float = full - HOST_HIT
	seen = await _step(peer_a, "hard_a_zombies")
	var wanted: Dictionary = {String(first.name): [hurt, full], String(second.name): [full, full]}
	check(seen.get("zombies", {}) == wanted and _zombies(main) == wanted,
		"d: client A sees a zombie made while it was there at full hard health and the hurt one's health: %s, host %s, expected %s" % [seen.get("zombies", {}), _zombies(main), wanted])
	# Client B joins late.
	if not _start_client("hard_b", "legendary"):
		return
	seen = await _wait_report("hard_b_joined")
	if seen.is_empty():
		return
	var peer_b: int = int(seen["peer"])
	check(int(seen["asked"]) == Difficulties.Level.LEGENDARY and int(seen["difficulty"]) == Difficulties.Level.HARD,
		"f: late joiner B, started with --difficulty=legendary (%d), plays hard (%d)" % [int(seen["asked"]), int(seen["difficulty"])])
	check(seen["zombies"] == wanted, "d: the late joiner sees both zombies as the host has them: %s, expected %s" % [seen["zombies"], wanted])
	check(String(seen["hud"]) == "Difficulty: Hard", "f: the late joiner's HUD names Hard: '%s'" % seen["hud"])
	# A restart keeps the level.
	main.restart_round()
	await wait_seconds(SETTLE)
	check(Net.difficulty == Difficulties.Level.HARD and main.hud.difficulty_label.text == "Difficulty: Hard",
		"f: after a restart the host still plays hard: %d, '%s'" % [Net.difficulty, main.hud.difficulty_label.text])
	var third: Zombie = _still_zombie(main, ZOMBIE_PLACES[2])
	var after: Dictionary = {String(third.name): [full, full]}
	for peer: int in [peer_a, peer_b]:
		var step: String = "hard_restart_%d" % peer
		seen = await _step(peer, step)
		check(int(seen.get("difficulty", -9)) == Difficulties.Level.HARD and seen.get("zombies", {}) == after,
			"f/d: after the restart machine %d plays hard (%d) and sees the new zombie at %.1f: %s" % [peer, int(seen.get("difficulty", -9)), full, seen.get("zombies", {})])
		check(seen.get("pistol", []) == [Weapons.data(Weapons.Kind.PISTOL).magazine_size, Player.ENDLESS],
			"c: and the restart gave it a hard pistol, endless: %s" % [seen.get("pistol", [])])
	for phase: String in ["hard_a", "hard_b"]:
		# One at a time: each leaves while the other is still in the game.
		go.rpc_id(peer_a if phase == "hard_a" else peer_b, "leave")
		var code: int = await _exit_status(phase)
		check(code == 0, "the %s client's half passed, exit status %d" % [phase, code])


## 3. Expert: the pistol's spare rounds are counted, and the host holds to it.
func _part_expert(main: Node) -> void:
	check(Net.difficulty == Difficulties.Level.EXPERT, "3: the host plays expert: %d" % Net.difficulty)
	var pistol: WeaponData = Weapons.data(Weapons.Kind.PISTOL)
	var expert: DifficultyData = Difficulties.data(Difficulties.Level.EXPERT)
	var spare: int = roundi(pistol.starting_reserve * expert.pistol_spare_scale)
	if not _start_client("expert", "normal"):
		return
	var seen: Dictionary = await _wait_report("expert_joined")
	if seen.is_empty():
		return
	var peer: int = int(seen["peer"])
	check(int(seen["asked"]) == Difficulties.Level.NORMAL and int(seen["difficulty"]) == Difficulties.Level.EXPERT,
		"f: a client started with --difficulty=normal (%d) plays expert (%d)" % [int(seen["asked"]), int(seen["difficulty"])])
	var remote: Player = _player_of(main, peer)
	var secondary: int = Weapons.Carry.SECONDARY
	check(seen["counts"][secondary] == [pistol.magazine_size, spare] and remote != null and _counts(remote)[secondary] == [pistol.magazine_size, spare],
		"c expert: the pistol's spare rounds are counted, %d, on the client %s and the host %s" % [spare, seen["counts"][secondary], _counts(remote)[secondary] if remote != null else []])
	# As if most of them were spent already: the host's count, sent to the
	# owner the game's own way, leaves one magazine of spare rounds.
	remote.guns[secondary].set_rounds(pistol.magazine_size, SHORT_SPARE)
	remote.send_all_ammo_to_owner()
	seen = await _step(peer, "expert_exhaust")
	check(seen.get("counts", [[-9, -9]])[secondary] == [0, 0] and _counts(remote)[secondary] == [0, 0],
		"c expert: fired and reloaded until nothing is left, on both: client %s, host %s" % [seen.get("counts", [[-9, -9]])[secondary], _counts(remote)[secondary]])
	check(int(seen.get("reloads", -1)) == ceili(float(SHORT_SPARE) / pistol.magazine_size) and not bool(seen.get("one_more", true)),
		"c expert: %d reloads went, and the reload after them did not start: %d, %s" % [ceili(float(SHORT_SPARE) / pistol.magazine_size), int(seen.get("reloads", -1)), seen.get("one_more", true)])
	check(remote.ammo_refusals == 0, "c expert: the host refused none of the honest requests: %d" % remote.ammo_refusals)
	# The cheat.
	seen = await _step(peer, "expert_cheat")
	await wait_seconds(SETTLE)
	check(_counts(remote)[secondary] == [0, 0], "cheat: a client pretending its pistol is endless gets nothing on the host: %s" % [_counts(remote)[secondary]])
	check(remote.ammo_refusals >= CHEAT_RELOADS + 2, "cheat: the host refused its reloads and its shot: %d refusals, at least %d" % [remote.ammo_refusals, CHEAT_RELOADS + 2])
	check(seen.get("counts", [[-9, -9]])[secondary] == [0, 0] and int(seen.get("corrected", 0)) >= 1,
		"cheat: and the client is corrected back to the host's count: %s after %d corrections" % [seen.get("counts", [[-9, -9]])[secondary], int(seen.get("corrected", 0))])
	go.rpc_id(peer, "leave")
	var code: int = await _exit_status("expert")
	check(code == 0, "the expert client's half passed, exit status %d" % code)


# --- Clients ----------------------------------------------------------------

func _wait_go(step: String) -> bool:
	var arrived: bool = await wait_until(func() -> bool: return _go.has(step), GO_WAIT)
	check(arrived, "the host said go to '%s'" % step)
	return arrived


func _view(main: Node) -> Dictionary:
	var me: Player = main.player
	return {
		"peer": multiplayer.get_unique_id(), "asked": Net.next_difficulty, "difficulty": Net.difficulty,
		"hud": main.hud.difficulty_label.text, "counts": _counts(me), "zombies": _zombies(main),
		"corrected": _corrected, "pistol": [me.guns[Weapons.Carry.SECONDARY].in_magazine, me.guns[Weapons.Carry.SECONDARY].in_reserve],
	}


func _report(main: Node, step: String, extra: Dictionary = {}) -> void:
	await wait_seconds(SETTLE)
	var view: Dictionary = _view(main)
	view.merge(extra, true)
	report.rpc_id(1, step, view)


## Points at the sky, well clear of every zombie.
func _aim_up(main: Node) -> void:
	var me: Player = main.player
	me.aim_at(me.head.global_position + Vector3(0.0, 50.0, -1.0))


## Pulls the trigger (at the sky) until the magazine in hand is empty.
func _empty(main: Node) -> void:
	var me: Player = main.player
	var deadline: int = Time.get_ticks_msec() + int(GUN_WAIT * 1000.0)
	while me.weapon.in_magazine > 0 and Time.get_ticks_msec() < deadline:
		_aim_up(main)
		me.wants_fire = true
		await get_tree().physics_frame
		await get_tree().physics_frame
		me.wants_fire = false
		await wait_seconds(me.weapon.data.fire_interval + SHOT_GAP)


## Asks for a reload through the intent; returns whether one began, after
## waiting for it to end.
func _reload(main: Node) -> bool:
	var me: Player = main.player
	me.wants_reload = true
	var began: bool = await wait_until(func() -> bool: return me.weapon.is_reloading, me.weapon.data.reload_time)
	me.wants_reload = false
	if began:
		await wait_until(func() -> bool: return not me.weapon.is_reloading, GUN_WAIT)
	return began


func _take(main: Node, carry: int) -> void:
	main.player.wants_held = carry
	await wait_seconds(Player.SWITCH_TIME + SHOT_GAP)


func _run_client() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, JOIN_WAIT)
	check(loaded, "client joins, loads the level and is given its own player")
	if not loaded:
		return
	var main: Node = level()
	main.player.reads_input = false
	main.player.ammo_corrected.connect(func(_gun: Weapon) -> void: _corrected += 1)
	# A moment for the zombies and the host's counts to arrive.
	await wait_seconds(SETTLE)
	await _report(main, "%s_joined" % _phase)
	match _phase:
		"normal":
			await _run_normal(main)
		"hard_a":
			if await _wait_go("hard_a_zombies"):
				await _report(main, "hard_a_zombies")
			await _answer_restart(main)
		"hard_b":
			await _answer_restart(main)
		"expert":
			await _run_expert(main)
	if await _wait_go("leave"):
		await wait_seconds(0.3)
		Net.leave()
		await wait_seconds(0.2)


func _answer_restart(main: Node) -> void:
	var step: String = "hard_restart_%d" % multiplayer.get_unique_id()
	if await _wait_go(step):
		await _report(main, step)


func _run_normal(main: Node) -> void:
	if not await _wait_go("normal_ammo"):
		return
	var reloads: int = 0
	for i in PISTOL_CYCLES:
		await _empty(main)
		if await _reload(main):
			reloads += 1
	# The host's copy of the reload ends a moment after this machine's: a change
	# of weapon before then drops it there (see the report's weak points).
	await wait_seconds(SETTLE)
	await _take(main, Weapons.Carry.PRIMARY)
	var me: Player = main.player
	_aim_up(main)
	me.wants_fire = true
	await wait_until(func() -> bool: return me.weapon.in_magazine == 0, GUN_WAIT)
	me.wants_fire = false
	await wait_seconds(me.weapon.data.fire_interval + SHOT_GAP)
	if await _reload(main):
		reloads += 1
	await wait_seconds(SETTLE)
	await _take(main, Weapons.Carry.SECONDARY)
	await _report(main, "normal_ammo", {"reloads": reloads})


func _run_expert(main: Node) -> void:
	var me: Player = main.player
	if not await _wait_go("expert_exhaust"):
		return
	var reloads: int = 0
	var deadline: int = Time.get_ticks_msec() + int(STEP_WAIT * 1000.0)
	while Time.get_ticks_msec() < deadline:
		await _empty(main)
		if me.weapon.in_reserve == 0:
			break
		if await _reload(main):
			reloads += 1
	var one_more: bool = await _reload(main)
	await _report(main, "expert_exhaust", {"reloads": reloads, "one_more": one_more})
	# A modified client that believes its pistol never runs out.
	if not await _wait_go("expert_cheat"):
		return
	_corrected = 0
	me.weapon.in_reserve = Player.ENDLESS
	var began: bool = await _reload(main)
	check(began, "cheat: the pretend-endless pistol reloads on the client's own count")
	for i in CHEAT_RELOADS:
		me._submit_reload.rpc_id(1)
	me._submit_fired.rpc_id(1)
	await wait_seconds(me.weapon.data.reload_time + SETTLE)
	await _report(main, "expert_cheat")
