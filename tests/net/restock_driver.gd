extends NetDriver
## Network test of a shot that crosses a restock: a client's shot still on its
## way when the host restocks (a new round) must not spend a round of the new
## magazine, and the owner's word that it has the restock
## (Player._submit_restocked) must let its later shots count as always.
##
## Run from the project directory (real time, about 10 s; exit status 0 = pass):
##     godot --headless --path . -- --host --port=24781 --driver=res://tests/net/restock_driver.gd
## What it does: this one file plays both halves. Started with --host it hosts
## a game in the test room on UDP port 24781 and starts a second headless copy
## of the game with this same file, which joins over 127.0.0.1 with the pistol
## in hand. In order:
##   1. cross: the client sends, in ONE frame, a shove message and then fires
##      one real shot at a zombie. The host's driver restarts the round the
##      moment that shove is judged (Player.shoved on the host's copy), so the
##      shot message (sent before the client had the restart) reaches the host
##      AFTER its restock: the reliable channel keeps the shove ahead of it,
##      and the client cannot answer the restart before both are sent. The
##      host's count and the client's must both be a full magazine, as the
##      data file says, and nothing on its way may be left counted.
##   2. after: one aimed shot at a new zombie: it spends one round on both
##      machines and its hit lands for the pistol's damage on the host.
##   3. cheat: a modified client sends FLOOD restock answers in one frame with
##      no restock to answer, then one aimed shot: the shot still spends its
##      round (the answers opened nothing), and the hit lands once.
##   4. cheat_cross: FLOOD answers in one frame, then a crossing shot as in 1:
##      answers sent before the restock do not let the crossing shot spend a
##      round of the new magazine: both full again.
## The two halves keep step with `go` (host to client) and `report` (client to
## host) messages, sent through this node.
## Side effects: starts that one child process and kills it if the test
## overruns; opens the port for the length of the test; prints results.
## Writes no files.

const PORT: int = 24781
const SEED: int = 424242
const OVERALL_LIMIT: float = 90.0
## Restock answers the cheating client sends in one frame.
const FLOOD: int = 10
## Hit points the stand-in zombie has, so that nothing kills it.
const ZOMBIE_HEALTH: float = 5000.0
## Metres between the client's player and the zombie.
const DISTANCE: float = 3.0
## Metres above a zombie's feet the client aims at.
const AIM_HEIGHT: float = 1.0
## Seconds given for messages and the host's corrections to arrive on one
## machine, and for a shove's wait (the game's is 0.9) to run out between
## phases.
const SETTLE_WAIT: float = 0.8
const SHOVE_WAIT: float = 1.2
## Seconds a step may take before it counts as lost.
const STEP_WAIT: float = 20.0

var _client_pid: int = -1
## Host: what the client reported, by phase name.
var _reports: Dictionary = {}
## Client: the phases the host has said go to.
var _go: Array[String] = []
## Host: true while the next shove judged on the client's player restarts the round.
var _restart_on_shove: bool = false


func _ready() -> void:
	var is_host: bool = OS.get_cmdline_user_args().has("--host")
	label = "restock-host" if is_host else "restock-client"
	if is_host:
		# This runs before boot.gd acts on --host, so the game is hosted with these.
		Net.forced_seed = SEED
		Net.next_level = Net.Level.ROOM
	_watchdog()
	if is_host:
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


## Runs on the host: the client's driver finished a phase and says what it sees.
## Only the expected client is believed.
@rpc("any_peer", "call_remote", "reliable")
func report(phase: String, view: Dictionary) -> void:
	if not from_the_client():
		return
	_reports[phase] = view


## Runs on the client: the host's driver says the next phase may begin.
@rpc("authority", "call_remote", "reliable")
func go(phase: String) -> void:
	_go.append(phase)


func _wait_go(phase: String) -> void:
	await wait_until(func() -> bool: return _go.has(phase), STEP_WAIT)


## Host: tells the client to do `phase` and waits for its report. False when
## none came (the client is then stopped).
func _phase(client_id: int, phase: String) -> bool:
	go.rpc_id(client_id, phase)
	var done: bool = await wait_until(func() -> bool: return _reports.has(phase), STEP_WAIT)
	check(done, "the client reported phase '%s'" % phase)
	if not done:
		_stop_client()
	return done


# --- Host -------------------------------------------------------------------

## A zombie that stands still in front of `who`, hard to kill; its damage is
## added to `amounts`.
func _zombie_before(main: Node, who: Player, amounts: Array[float]) -> Zombie:
	var zombie: Zombie = main.spawner.spawn_at(who.position - who.global_transform.basis.z * DISTANCE)
	if zombie == null:
		return null
	zombie.move_speed = 0.0
	zombie.attack_damage = 0.0
	var health: Health = Health.find_on(zombie)
	health.max_health = ZOMBIE_HEALTH
	health.health = ZOMBIE_HEALTH
	health.damaged.connect(func(amount: float, _source: Node) -> void: amounts.append(amount))
	return zombie


func _counts(gun: Weapon) -> String:
	return "%d / %d" % [gun.in_magazine, gun.in_reserve]


func _run_host() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, 10.0)
	check(loaded, "host loads the level and gets its own player")
	if not loaded:
		return
	var main: Node = level()
	main.spawner.max_alive = 0
	var pistol: WeaponData = Weapons.data(Weapons.Kind.PISTOL)

	_client_pid = OS.create_process(OS.get_executable_path(), PackedStringArray([
		"--headless", "--path", ProjectSettings.globalize_path("res://"), "--",
		"--join=127.0.0.1", "--port=%d" % PORT, "--driver=res://tests/net/restock_driver.gd"]))
	check(_client_pid > 0, "client process started, pid %d" % _client_pid)
	if _client_pid <= 0:
		return
	var joined: bool = await wait_until(func() -> bool: return main.all_players().size() == 2, STEP_WAIT)
	check(joined, "host sees the client's player, %d players" % main.all_players().size())
	if not joined:
		_stop_client()
		return
	var remote: Player = main.all_players()[1]
	var client_id: int = remote.peer_id
	var gun: Weapon = remote.weapon
	check(gun.data == pistol, "(setup) the client's player has the pistol in hand on the host: '%s'" % gun.data.display_name)
	var full: String = "%d / %d" % [pistol.magazine_size, gun.starting_spare()]
	remote.shoved.connect(func(_pushed: int) -> void:
		if _restart_on_shove:
			_restart_on_shove = false
			main.restart_round())

	# 1. A shot crossing the restart.
	var amounts: Array[float] = []
	check(_zombie_before(main, remote, amounts) != null, "(setup) the host stands a zombie in front of the client")
	await wait_seconds(SETTLE_WAIT)
	_restart_on_shove = true
	if not await _phase(client_id, "cross"):
		return
	await wait_seconds(SETTLE_WAIT)
	var seen: Dictionary = _reports["cross"]
	check(not _restart_on_shove and seen.get("restarted", false),
		"(setup) the client's shove restarted the round on the host, and the client had fired before it knew: armed %s, client fired then restarted: %s" % [_restart_on_shove, seen])
	check(_counts(gun) == full and seen.get("counts", "") == full and int(seen.get("pending", -1)) == 0,
		"cross: a shot fired before the restart and judged after it spends nothing of the new magazine: host %s, client %s (expected %s on both), %s requests left pending on the client" % [
			_counts(gun), seen.get("counts", ""), full, seen.get("pending", -1)])
	check(not remote.awaits_restock(), "cross: the client's answer to the restock has arrived on the host")

	# 2. A shot after the restart counts as always.
	amounts.clear()
	check(_zombie_before(main, remote, amounts) != null, "(setup) the host stands a new zombie in front of the client")
	await wait_seconds(SETTLE_WAIT)
	if not await _phase(client_id, "after"):
		return
	await wait_seconds(SETTLE_WAIT)
	var one_less: String = "%d / %d" % [pistol.magazine_size - 1, gun.starting_spare()]
	seen = _reports["after"]
	check(_counts(gun) == one_less and seen.get("counts", "") == one_less and amounts.size() == 1 and is_equal_approx(amounts[0], pistol.damage),
		"after: a shot after the restart spends a round on both and its hit takes the pistol's %.0f on the host: host %s, client %s (expected %s), damage %s" % [
			pistol.damage, _counts(gun), seen.get("counts", ""), one_less, amounts])

	# 3. Restock answers with no restock: they open nothing.
	amounts.clear()
	if not await _phase(client_id, "cheat"):
		return
	await wait_seconds(SETTLE_WAIT)
	var two_less: String = "%d / %d" % [pistol.magazine_size - 2, gun.starting_spare()]
	seen = _reports["cheat"]
	check(_counts(gun) == two_less and seen.get("counts", "") == two_less and amounts.size() == 1,
		"cheat: %d restock answers in one frame with no restock, then a shot: it still spends its round and lands once: host %s, client %s (expected %s), damage %s" % [
			FLOOD, _counts(gun), seen.get("counts", ""), two_less, amounts])

	# 4. Answers sent ahead of a restock do not let a crossing shot through.
	await wait_seconds(SHOVE_WAIT)
	_restart_on_shove = true
	if not await _phase(client_id, "cheat_cross"):
		return
	await wait_seconds(SETTLE_WAIT)
	seen = _reports["cheat_cross"]
	check(not _restart_on_shove and _counts(gun) == full and seen.get("counts", "") == full,
		"cheat_cross: %d answers sent before the restart, then a crossing shot: nothing of the new magazine is spent: host %s, client %s (expected %s)" % [
			FLOOD, _counts(gun), seen.get("counts", ""), full])
	check(not remote.awaits_restock(), "cheat_cross: and the client's real answer has arrived")

	go.rpc_id(client_id, "end")
	var gone: bool = await wait_until(func() -> bool: return not OS.is_process_running(_client_pid), 30.0)
	check(gone, "client process exits by itself")
	if not gone:
		_stop_client()
		return
	var code: int = OS.get_process_exit_code(_client_pid)
	check(code == 0, "client half passed, exit status %d" % code)


# --- Client -----------------------------------------------------------------

## The zombie this machine has a copy of, or null.
func _a_zombie(main: Node) -> Zombie:
	for node: Node in main.spawner.get_children():
		var zombie := node as Zombie
		if zombie != null and zombie.is_alive() and not zombie.is_queued_for_deletion():
			return zombie
	return null


## What the client reports: its pistol's counts and the requests still pending.
func _view(me: Player) -> Dictionary:
	return {"counts": "%d / %d" % [me.weapon.in_magazine, me.weapon.in_reserve], "pending": me.pending_ammo_requests()}


## Aims at the zombie this machine has and fires one real shot (false: none).
func _aim_and_fire(main: Node, me: Player) -> bool:
	var found: bool = await wait_until(func() -> bool: return _a_zombie(main) != null, 10.0)
	check(found, "the client has its copy of the host's zombie")
	if not found:
		return false
	me.aim_at(_a_zombie(main).global_position + Vector3.UP * AIM_HEIGHT)
	await get_tree().physics_frame
	return me.weapon.try_fire()


## A shove message and then one real shot, in the same frame: the host
## restarts the round on the shove, before the shot reaches it.
func _shove_then_fire(main: Node, me: Player) -> Dictionary:
	var found: bool = await wait_until(func() -> bool: return _a_zombie(main) != null, 10.0)
	check(found, "the client has its copy of the host's zombie")
	if found:
		me.aim_at(_a_zombie(main).global_position + Vector3.UP * AIM_HEIGHT)
	await get_tree().physics_frame
	var before: int = me.weapon.in_magazine
	me._submit_shove.rpc_id(1)
	var fired: bool = me.weapon.try_fire()
	var shot_before: bool = fired and me.weapon.in_magazine == before - 1
	var restarted: bool = await wait_until(func() -> bool: return me.weapon.in_magazine == me.weapon.data.magazine_size, STEP_WAIT)
	await wait_seconds(SETTLE_WAIT)
	var view: Dictionary = _view(me)
	view["restarted"] = shot_before and restarted
	return view


func _run_client() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null and level().all_players().size() == 2, 15.0)
	check(loaded, "client joins, loads the level and has both players")
	if not loaded:
		return
	var main: Node = level()
	var me: Player = main.player
	check(Net.mode == Net.Mode.CLIENT and not Net.is_host(), "this machine is a client: mode %d" % Net.mode)
	me.reads_input = false

	await _wait_go("cross")
	var crossed: Dictionary = await _shove_then_fire(main, me)
	check(crossed.get("restarted", false), "cross: the client fired one shot, then the restart arrived and filled its magazine: %s" % crossed)
	report.rpc_id(1, "cross", crossed)

	await _wait_go("after")
	var fired: bool = await _aim_and_fire(main, me)
	check(fired, "after: the client fires one shot after the restart")
	await wait_seconds(SETTLE_WAIT)
	report.rpc_id(1, "after", _view(me))

	await _wait_go("cheat")
	for i in FLOOD:
		me._submit_restocked.rpc_id(1)
	fired = await _aim_and_fire(main, me)
	check(fired, "cheat: the client fires one shot after %d restock answers" % FLOOD)
	await wait_seconds(SETTLE_WAIT)
	report.rpc_id(1, "cheat", _view(me))

	await _wait_go("cheat_cross")
	for i in FLOOD:
		me._submit_restocked.rpc_id(1)
	var again: Dictionary = await _shove_then_fire(main, me)
	check(again.get("restarted", false), "cheat_cross: the client fired one shot, then the restart arrived: %s" % again)
	report.rpc_id(1, "cheat_cross", again)

	await _wait_go("end")
