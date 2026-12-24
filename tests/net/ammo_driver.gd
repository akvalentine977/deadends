extends NetDriver
## Network test of the host's count of a client's ammunition.
##
## Run from the project directory (real time, about 80 s; exit status 0 = pass):
##     godot --headless --path . -- --host --port=24741 --driver=res://tests/net/ammo_driver.gd
## What it does: this one file plays every half. Started with --host it hosts a
## game of two in the test room on UDP port 24741, so the second place is a
## bot. It stops the bot's brain, stands it at BOT_PLACE, leaves its pistol
## and rifle part-empty (BOT_PISTOL_ROUNDS, BOT_RIFLE_ROUNDS), and stands a
## zombie that cannot move or hurt in front of it. Then it starts three
## headless copies of the game, one after the other, each of which joins over
## 127.0.0.1 and takes the bot's place:
##   1. --phase=rifle (the pistol in hand, the rifle carried):
##      f. it is given the bot's magazines, and its spare rounds from the data
##         files, on its own machine and on the host;
##      e. pistol: the rest of its magazine, a reload, a whole magazine, at the
##         zombie; rifle (held trigger): the same. Its counts and the host's are
##         equal, the data files' numbers, nothing refused, no correction, and
##         every hit it saw landed on the host;
##      h. a rifle reload dropped half way by a change of weapon: equal, and
##         the rifle's reload over on both;
##      d. a pistol magazine fired at the sky: the host spends every round;
##      b. the cheat: 20 hit requests, then 10 shot messages each with a hit,
##         all at the zombie, with the host's magazine empty, spaced so the
##         fire-rate bucket would let them through: the zombie loses nothing;
##      c. the cheat: 10 reload requests in one frame and a shot with a hit at
##         once: the shot is refused, the host loads ONE magazine and not
##         before its reload time (less the slack), and the client's own count
##         and HUD line follow the host's when its reload ends.
##   2. --phase=shotgun: six shells, a reload from empty (one shell at a time,
##      the pump) cancelled by a shot after three, a reload to full, six
##      shells: equal, as the data file says, nothing refused.
##   3. --phase=sniper: five rounds, a reload from empty (one at a time, the
##      bolt), five rounds: the same.
## The halves keep step with `go` (host to client) and `report` (client to
## host) messages, sent through this node.
## Side effects: starts those child processes and kills any still running if
## the test overruns; opens the port for the length of the test; prints
## results. Writes no files.

const PORT: int = 24741
const OVERALL_LIMIT: float = 140.0
const PARTY: int = 2
const HOST_SLOT: int = 0
const BOT_SLOT: int = 1
## Where the bot (and so each client) stands, and how far in front of it
## (towards -Z) the zombie stands. A clear line in the test room.
const BOT_PLACE := Vector3(-8.0, 0.05, 10.0)
const ZOMBIE_AHEAD: float = 6.0
## Rounds left in the bot's magazines when the first client takes its place.
const BOT_PISTOL_ROUNDS: int = 5
const BOT_RIFLE_ROUNDS: int = 7
## Hit points of the zombie, so that nothing here kills it.
const ZOMBIE_HEALTH: float = 100000.0
## Metres above a zombie's feet the client aims at.
const AIM_HEIGHT: float = 1.0
## Seconds added to a gun's fire interval between two pulls of its trigger.
const SHOT_GAP: float = 0.06
## Seconds a client waits after its last act before it reports (the host's
## corrections are back by then on one machine).
const SETTLE: float = 0.6
## Seconds a client waits before the cheat, so the last shot's pellets have
## lapsed (Player.SHOT_HITS_STEPS) and the bucket is full again.
const CHEAT_REST: float = 1.6
## The cheat's requests: hits alone, then shot messages each with a hit, and
## reload requests in one frame.
const CHEAT_HITS: int = 20
const CHEAT_SHOTS: int = 10
const CHEAT_RELOADS: int = 10
## Shells loaded before the shotgun's reload is cancelled by a shot.
const SHELLS_BEFORE_SHOT: int = 3
## Seconds given to: a client to start and report, a step, a client's go,
## the host's level to load, a gun to empty or reload.
const JOIN_WAIT: float = 25.0
const STEP_WAIT: float = 40.0
const GO_WAIT: float = 60.0
const LOAD_WAIT: float = 10.0
const GUN_WAIT: float = 15.0
const PHYSICS_FPS: int = 60

var _is_host: bool = false
var _phase: String = ""
var _pids: Dictionary = {}
## Host: what the clients reported, by step name.
var _reports: Dictionary = {}
## Client: the steps the host has said go to.
var _go: Array[String] = []
## Client: hits on a zombie its own shots made, and corrections it was given.
var _hits: int = 0
var _corrected: int = 0


func _ready() -> void:
	var arguments: PackedStringArray = OS.get_cmdline_user_args()
	_is_host = arguments.has("--host")
	for argument: String in arguments:
		if argument.begins_with("--phase="):
			_phase = argument.trim_prefix("--phase=")
	label = "ammo-host" if _is_host else "ammo-%s" % _phase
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


# --- Host -------------------------------------------------------------------

func _start_client(phase: String, primary: String) -> bool:
	var pid: int = OS.create_process(OS.get_executable_path(), PackedStringArray([
		"--headless", "--path", ProjectSettings.globalize_path("res://"), "--",
		"--join=127.0.0.1", "--port=%d" % PORT, "--phase=%s" % phase, "--primary=%s" % primary,
		"--driver=res://tests/net/ammo_driver.gd"]))
	_pids[phase] = pid
	check(pid > 0, "the '%s' client process started, pid %d" % [phase, pid])
	return pid > 0


func _exit_status(phase: String) -> int:
	var pid: int = _pids[phase]
	var exited: bool = await wait_until(func() -> bool: return not OS.is_process_running(pid), JOIN_WAIT)
	check(exited, "the '%s' client process exits by itself, still running=%s" % [phase, OS.is_process_running(pid)])
	if not exited:
		OS.kill(pid)
		return -1
	return OS.get_process_exit_code(pid)


## The bot in the second place, with its brain stopped, once it exists.
func _still_bot(main: Node) -> Player:
	var found: bool = await wait_until(func() -> bool: return main.players_root.get_node_or_null(str(Net.bot_id(BOT_SLOT))) != null, STEP_WAIT)
	if not found:
		return null
	var bot: Player = main.players_root.get_node(str(Net.bot_id(BOT_SLOT)))
	var brain: Node = bot.get_node_or_null("BotBrain")
	if brain != null:
		brain.set_physics_process(false)
	bot.wants_fire = false
	bot.move_intent = Vector2.ZERO
	return bot


## The player of the machine that plays the second place.
func _client_player(main: Node) -> Player:
	return main.players_root.get_node_or_null(str(Net.slot_owner[BOT_SLOT])) as Player


## Sends `step`, waits for its report, and returns it ({} when none came).
func _step(main: Node, step: String) -> Dictionary:
	var remote: Player = _client_player(main)
	if remote == null:
		check(false, "the client's player exists on the host for '%s'" % step)
		return {}
	go.rpc_id(remote.peer_id, step)
	var came: bool = await wait_until(func() -> bool: return _reports.has(step), STEP_WAIT)
	check(came, "the client reports '%s' within %.0f s" % [step, STEP_WAIT])
	return _reports.get(step, {})


## The checks every honest step ends with.
func _check_equal(step: String, remote: Player, seen: Dictionary, refused_before: int, wanted: Array) -> void:
	var host_counts: Array = _counts(remote)
	check(seen.get("counts", []) == host_counts,
		"%s: the client's own counts equal the host's: client %s, host %s ([magazine, spare] per place)" % [step, seen.get("counts", []), host_counts])
	check(host_counts == wanted, "%s: and they are the data files' numbers: host %s, expected %s" % [step, host_counts, wanted])
	check(remote.ammo_refusals == refused_before, "%s: the host refused nothing: %d refusals" % [step, remote.ammo_refusals - refused_before])
	check(int(seen.get("corrected", -1)) == 0, "%s: the client was never corrected: %d corrections" % [step, int(seen.get("corrected", -1))])
	var host_reloading: bool = false
	for one: Weapon in remote.guns:
		host_reloading = host_reloading or one.is_reloading
	check(not host_reloading and not bool(seen.get("reloading", true)), "%s: no reload is left running on either machine, for either weapon: host %s, client %s" % [step, host_reloading, seen.get("reloading", true)])


func _run_host() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, LOAD_WAIT)
	check(loaded, "host loads the level and gets its own player")
	if not loaded:
		return
	var main: Node = level()
	main.spawner.max_alive = 0
	main.player.reads_input = false
	var bot: Player = await _still_bot(main)
	check(bot != null and bot.is_bot(), "the second place is a bot")
	if bot == null:
		return
	bot.position = BOT_PLACE
	bot.rotation.y = 0.0
	bot.guns[Weapons.Carry.SECONDARY].in_magazine = BOT_PISTOL_ROUNDS
	bot.guns[Weapons.Carry.PRIMARY].in_magazine = BOT_RIFLE_ROUNDS
	var zombie: Zombie = main.spawner.spawn_at(BOT_PLACE + Vector3(0.0, -0.05, -ZOMBIE_AHEAD))
	zombie.set_physics_process(false)
	zombie.move_speed = 0.0
	zombie.attack_damage = 0.0
	var health: Health = Health.find_on(zombie)
	health.max_health = ZOMBIE_HEALTH
	health.health = ZOMBIE_HEALTH
	var landed: Array[int] = [0]
	health.damaged.connect(func(_amount: float, _source: Node) -> void: landed[0] += 1)
	await wait_seconds(0.3)
	var pistol: WeaponData = Weapons.data(Weapons.Kind.PISTOL)
	var rifle: WeaponData = Weapons.data(Weapons.Kind.RIFLE)

	# 1. The rifle client: takes the bot's place.
	if not _start_client("rifle", "rifle"):
		return
	var joined: bool = await wait_until(func() -> bool: return _reports.has("rifle_joined"), JOIN_WAIT)
	check(joined, "the rifle client joins and reports")
	if not joined:
		return
	var remote: Player = _client_player(main)
	var seen: Dictionary = _reports["rifle_joined"]
	var taken: Array = [[BOT_PISTOL_ROUNDS, pistol.starting_reserve], [BOT_RIFLE_ROUNDS, rifle.starting_reserve]]
	check(seen["counts"] == taken, "f: the late joiner has the bot's magazines and the data files' spare rounds on its own machine: %s, expected %s" % [seen["counts"], taken])
	check(remote != null and _counts(remote) == taken, "f: and on the host: %s" % [_counts(remote) if remote != null else []])
	check(seen["hud"] == "%s  %d / %d" % [pistol.display_name, BOT_PISTOL_ROUNDS, pistol.starting_reserve], "f: its HUD shows the pistol's count it took over: '%s'" % seen["hud"])

	# e. The pistol, then the rifle.
	var refused: int = remote.ammo_refusals
	landed[0] = 0
	seen = await _step(main, "pistol")
	var spare_p: int = pistol.starting_reserve - pistol.magazine_size
	_check_equal("e pistol", remote, seen, refused, [[0, spare_p], [BOT_RIFLE_ROUNDS, rifle.starting_reserve]])
	check(landed[0] == int(seen.get("hits", -1)), "e pistol: every hit the client saw landed on the host: %d landed, %d seen" % [landed[0], int(seen.get("hits", -1))])
	landed[0] = 0
	seen = await _step(main, "rifle")
	var spare_r: int = rifle.starting_reserve - rifle.magazine_size
	_check_equal("e rifle", remote, seen, refused, [[0, spare_p], [0, spare_r]])
	check(landed[0] == int(seen.get("hits", -1)), "e rifle: every hit the client saw landed on the host: %d landed, %d seen" % [landed[0], int(seen.get("hits", -1))])

	# h. A change of weapon half way through the rifle's reload.
	seen = await _step(main, "switch")
	_check_equal("h", remote, seen, refused, [[0, spare_p], [0, spare_r]])
	check(remote.weapon == remote.guns[Weapons.Carry.SECONDARY] and not remote.guns[Weapons.Carry.PRIMARY].is_reloading,
		"h: the host's copy has the pistol in hand and its rifle's reload dropped")

	# d. A magazine at the sky.
	var before: float = health.health
	seen = await _step(main, "misses")
	var spare_m: int = spare_p - pistol.magazine_size
	_check_equal("d", remote, seen, refused, [[0, spare_m], [0, spare_r]])
	check(health.health == before and int(seen.get("hits", -1)) == 0, "d: none of those shots hit anything, health %.0f (was %.0f), %d hits seen" % [health.health, before, int(seen.get("hits", -1))])

	# b. Hits with the host's magazine empty.
	before = health.health
	seen = await _step(main, "cheat_hits")
	await wait_seconds(SETTLE)
	check(health.health == before, "b: %d hit requests and %d shot messages with hits, the host's magazine empty: the zombie's health is unchanged, %.0f (was %.0f)" % [CHEAT_HITS, CHEAT_SHOTS, health.health, before])
	check(remote.ammo_refusals - refused == CHEAT_HITS + 2 * CHEAT_SHOTS, "b: the host refused every one of them: %d refusals, expected %d" % [remote.ammo_refusals - refused, CHEAT_HITS + 2 * CHEAT_SHOTS])
	check(_counts(remote) == [[0, spare_m], [0, spare_r]], "b: and its count is unchanged: %s" % [_counts(remote)])

	# c. Reload requests in one frame, and a shot at once.
	before = health.health
	var gun: Weapon = remote.guns[Weapons.Carry.SECONDARY]
	var frames: Array[int] = [-1, -1]
	var watch: Callable = func() -> void:
		if frames[0] < 0 and gun.is_reloading:
			frames[0] = Engine.get_physics_frames()
		if frames[1] < 0 and gun.in_magazine > 0:
			frames[1] = Engine.get_physics_frames()
	get_tree().physics_frame.connect(watch)
	seen = await _step(main, "cheat_reload")
	get_tree().physics_frame.disconnect(watch)
	var reload_steps: int = ceili(pistol.reload_time * PHYSICS_FPS - 1e-6)
	check(health.health == before, "c: the shot sent straight after the reload requests did nothing: health %.0f (was %.0f)" % [health.health, before])
	check(frames[0] >= 0 and frames[1] - frames[0] >= reload_steps - Player.RELOAD_SLACK_STEPS - 1,
		"c: the host's reload took its time: rounds came %d steps after it began, the data file's %d less the slack of %d" % [frames[1] - frames[0], reload_steps, Player.RELOAD_SLACK_STEPS])
	var after_c: Array = [[pistol.magazine_size, spare_m - pistol.magazine_size], [0, spare_r]]
	check(_counts(remote) == after_c, "c: %d reload requests in one frame loaded ONE magazine on the host: %s, expected %s" % [CHEAT_RELOADS, _counts(remote), after_c])
	check(seen.get("counts", []) == after_c, "c: the client's own count follows the host's once its reload ended: %s" % [seen.get("counts", [])])
	check(seen.get("hud", "") == "%s  %d / %d" % [pistol.display_name, after_c[0][0], after_c[0][1]], "c: and so does its HUD line: '%s'" % seen.get("hud", ""))
	go.rpc_id(remote.peer_id, "leave")
	var code: int = await _exit_status("rifle")
	check(code == 0, "the rifle client's half passed, exit status %d" % code)

	# 2. and 3. The shotgun and the sniper, each in a client of its own.
	for kind: int in [Weapons.Kind.SHOTGUN, Weapons.Kind.SNIPER]:
		await _one_at_a_time(main, kind, landed)


## A client carrying `kind` takes the place and fires a magazine, reloads one
## round at a time, and fires another (the shotgun's reload is cancelled by a
## shot once first).
func _one_at_a_time(main: Node, kind: int, landed: Array[int]) -> void:
	var name: String = Weapons.NAMES[kind]
	var bot: Player = await _still_bot(main)
	check(bot != null, "a bot holds the place again before the %s client" % name)
	if bot == null or not _start_client(name, name):
		return
	var joined: bool = await wait_until(func() -> bool: return _reports.has("%s_joined" % name), JOIN_WAIT)
	check(joined, "the %s client joins and reports" % name)
	if not joined:
		return
	var remote: Player = _client_player(main)
	var data: WeaponData = Weapons.data(kind)
	var pistol: WeaponData = Weapons.data(Weapons.Kind.PISTOL)
	landed[0] = 0
	var seen: Dictionary = await _step(main, name)
	var spare: int = data.starting_reserve - data.magazine_size
	if kind == Weapons.Kind.SHOTGUN:
		# The shot that cancelled the reload spent one more shell.
		spare -= 1
	# The pistol was the bot's (a fresh bot's: full).
	_check_equal("e %s" % name, remote, seen, remote.ammo_refusals, [[pistol.magazine_size, pistol.starting_reserve], [0, spare]])
	check(remote.ammo_refusals == 0, "e %s: the host refused nothing at all for this client: %d" % [name, remote.ammo_refusals])
	check(landed[0] == int(seen.get("hits", -1)), "e %s: every pellet the client saw hit landed on the host: %d landed, %d seen" % [name, landed[0], int(seen.get("hits", -1))])
	go.rpc_id(remote.peer_id, "leave")
	var code: int = await _exit_status(name)
	check(code == 0, "the %s client's half passed, exit status %d" % [name, code])


# --- Clients ----------------------------------------------------------------

func _wait_go(step: String) -> bool:
	var arrived: bool = await wait_until(func() -> bool: return _go.has(step), GO_WAIT)
	check(arrived, "the host said go to '%s'" % step)
	return arrived


func _view(main: Node) -> Dictionary:
	var me: Player = main.player
	var reloading: bool = false
	for gun: Weapon in me.guns:
		reloading = reloading or gun.is_reloading
	return {"counts": _counts(me), "hits": _hits, "corrected": _corrected, "hud": main.hud.ammo_label.text, "reloading": reloading}


## The zombie this client shoots at (the only one).
func _target(main: Node) -> Zombie:
	return main.spawner.get_node_or_null("Z1") as Zombie


## Points at the zombie, or at the sky when `at_sky`; picked again every shot.
func _aim(main: Node, at_sky: bool) -> void:
	var me: Player = main.player
	var zombie: Zombie = _target(main)
	if at_sky or zombie == null:
		me.aim_at(me.head.global_position + Vector3(0.0, 50.0, -1.0))
	else:
		me.aim_at(zombie.global_position + Vector3.UP * AIM_HEIGHT)


## One pull of the trigger, then the gun's fire interval.
func _pull(main: Node, at_sky: bool = false) -> void:
	var me: Player = main.player
	_aim(main, at_sky)
	me.wants_fire = true
	await get_tree().physics_frame
	await get_tree().physics_frame
	me.wants_fire = false
	await wait_seconds(me.weapon.data.fire_interval + SHOT_GAP)


## Pulls the trigger until the magazine is empty.
func _empty(main: Node, at_sky: bool = false) -> void:
	var me: Player = main.player
	var deadline: int = Time.get_ticks_msec() + int(GUN_WAIT * 1000.0)
	while me.weapon.in_magazine > 0 and Time.get_ticks_msec() < deadline:
		await _pull(main, at_sky)


## Holds an automatic trigger until the magazine is empty, then lets go.
func _hold_empty(main: Node) -> void:
	var me: Player = main.player
	me.wants_fire = true
	var deadline: int = Time.get_ticks_msec() + int(GUN_WAIT * 1000.0)
	while me.weapon.in_magazine > 0 and Time.get_ticks_msec() < deadline:
		_aim(main, false)
		await get_tree().physics_frame
	me.wants_fire = false
	await wait_seconds(me.weapon.data.fire_interval + SHOT_GAP)


## Starts a reload through the intent; then waits until `until` is true.
func _reload(main: Node, until: Callable) -> void:
	var me: Player = main.player
	me.wants_reload = true
	await wait_until(func() -> bool: return me.weapon.is_reloading, GUN_WAIT)
	me.wants_reload = false
	await wait_until(until, GUN_WAIT)


func _reload_full(main: Node) -> void:
	var me: Player = main.player
	await _reload(main, func() -> bool: return not me.weapon.is_reloading)


## Takes the weapon in `carry` in hand and waits until it can fire.
func _take(main: Node, carry: int) -> void:
	var me: Player = main.player
	me.wants_held = carry
	await wait_seconds(Player.SWITCH_TIME + SHOT_GAP)


func _settle_and_report(main: Node, step: String) -> void:
	await wait_seconds(SETTLE)
	report.rpc_id(1, step, _view(main))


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
	me.ammo_corrected.connect(func(_gun: Weapon) -> void: _corrected += 1)
	var seen_zombie: bool = await wait_until(func() -> bool: return _target(main) != null, JOIN_WAIT)
	check(seen_zombie, "client is told about the zombie")
	# A moment for the host's count of the place taken over to arrive.
	await wait_seconds(SETTLE)
	report.rpc_id(1, "%s_joined" % _phase, _view(main))
	_corrected = 0
	match _phase:
		"rifle":
			await _run_rifle_client(main)
		"shotgun":
			await _run_one_at_a_time_client(main, true)
		"sniper":
			await _run_one_at_a_time_client(main, false)
	if await _wait_go("leave"):
		await wait_seconds(0.3)
		Net.leave()
		await wait_seconds(0.2)


func _run_rifle_client(main: Node) -> void:
	var me: Player = main.player
	var spawner: ZombieSpawner = main.spawner
	# e. The pistol: what is left, a reload, a whole magazine.
	if not await _wait_go("pistol"):
		return
	_hits = 0
	await _empty(main)
	await _reload_full(main)
	await _empty(main)
	await _settle_and_report(main, "pistol")
	# e. The rifle, trigger held.
	if not await _wait_go("rifle"):
		return
	_hits = 0
	await _take(main, Weapons.Carry.PRIMARY)
	await _hold_empty(main)
	await _reload_full(main)
	await _hold_empty(main)
	await _settle_and_report(main, "rifle")
	# h. A rifle reload, the pistol taken half way through it.
	if not await _wait_go("switch"):
		return
	me.wants_reload = true
	await wait_until(func() -> bool: return me.weapon.is_reloading, GUN_WAIT)
	me.wants_reload = false
	await wait_seconds(me.weapon.data.reload_time / 2.0)
	await _take(main, Weapons.Carry.SECONDARY)
	await _settle_and_report(main, "switch")
	# d. A pistol magazine at the sky.
	if not await _wait_go("misses"):
		return
	await _reload_full(main)
	_hits = 0
	await _empty(main, true)
	await _settle_and_report(main, "misses")
	# b. A modified client: hits, then shots with hits, the host's magazine empty.
	if not await _wait_go("cheat_hits"):
		return
	await wait_seconds(CHEAT_REST)
	var number: int = int(String(_target(main).name).trim_prefix("Z"))
	var gap: float = me.weapon.data.fire_interval + SHOT_GAP
	for i in CHEAT_HITS:
		spawner._request_hit.rpc_id(1, number)
		await wait_seconds(gap)
	for i in CHEAT_SHOTS:
		me._submit_fired.rpc_id(1)
		spawner._request_hit.rpc_id(1, number)
		await wait_seconds(gap)
	await _settle_and_report(main, "cheat_hits")
	# c. Reload requests in one frame, and a shot with a hit at once.
	if not await _wait_go("cheat_reload"):
		return
	for i in CHEAT_RELOADS:
		me._submit_reload.rpc_id(1)
	me._submit_fired.rpc_id(1)
	spawner._request_hit.rpc_id(1, number)
	await wait_seconds(me.weapon.data.reload_time + SETTLE)
	await _settle_and_report(main, "cheat_reload")


## The shotgun (`cancel` true: its reload is cut short by a shot once) or the sniper.
func _run_one_at_a_time_client(main: Node, cancel: bool) -> void:
	var me: Player = main.player
	if not await _wait_go(_phase):
		return
	_hits = 0
	await _take(main, Weapons.Carry.PRIMARY)
	await _empty(main)
	if cancel:
		await _reload(main, func() -> bool: return me.weapon.in_magazine >= SHELLS_BEFORE_SHOT)
		await _pull(main)
		check(not me.weapon.is_reloading and me.weapon.in_magazine == SHELLS_BEFORE_SHOT - 1,
			"a shot after %d shells cancels the reload: reloading=%s, %d left" % [SHELLS_BEFORE_SHOT, me.weapon.is_reloading, me.weapon.in_magazine])
	await _reload_full(main)
	check(me.weapon.in_magazine == me.weapon.data.magazine_size, "the reload filled the magazine: %d" % me.weapon.in_magazine)
	await _empty(main)
	await _settle_and_report(main, _phase)
