extends NetDriver
## Network test of the two carried weapons, the machete and the shove: what a
## client has in hand reaches the host and decides its hits there, a late
## joiner is told what everyone holds, and the host alone decides a shove.
##
## Run from the project directory (real time, about 20 s; exit status 0 = pass):
##     godot --headless --path . -- --host --port=24731 --driver=res://tests/net/loadout_driver.gd
## What it does: this one file plays both halves. Started with --host it hosts
## a game on UDP port 24731, takes its own rifle in hand BEFORE anyone joins,
## and starts a second headless copy of the game with this same file,
## `--weapon=rifle` and `--secondary=machete`, that joins over 127.0.0.1. In order:
##   1. Each machine's copy of the other's player has the right two weapons and
##      the right one in hand (the client joined after the host changed).
##   2. The host puts a zombie (5000 hit points, standing still) in front of
##      the client. One rifle round from the client takes the rifle's 26.
##   3. The client takes its machete in hand and swings: the host's copy of it
##      holds the machete and the swing takes the machete's 60.
##   4. The client takes the rifle again and shoves: on the host the zombie
##      slides away, staggered and unhurt.
##   5. A cheating client, after the wait: ten shove messages in one frame move
##      the zombie once, and a message naming a place that does not exist
##      changes nothing.
## The two halves keep step with `go` (host to client) and `report` (client to
## host) messages, sent through this node.
## Side effects: starts that one child process and kills it if the test
## overruns; opens the port for the length of the test; prints results.
## Writes no files.

const PORT: int = 24731
const SEED: int = 424242
const OVERALL_LIMIT: float = 60.0
## The weapons' numbers, written here on purpose (not read from the files the
## code under test reads).
const RIFLE_DAMAGE: float = 26.0
const MACHETE_DAMAGE: float = 60.0
## The shove's push, in metres, and how much of it must be seen.
const SHOVE_DISTANCE: float = 3.0
const SHOVE_SEEN: float = 2.0
## Seconds the test waits for a shove's wait to run out (the game's is 0.9).
const SHOVE_WAIT: float = 1.3
## Seconds after a change of weapon before the trigger is pulled (the game
## allows a shot after 0.4).
const SWITCH_WAIT: float = 0.6
## Shove messages the cheating client sends in one frame.
const FLOOD: int = 10
## A place no player has.
const NO_SUCH_PLACE: int = 7
## Hit points the stand-in zombie has, so that nothing kills it.
const ZOMBIE_HEALTH: float = 5000.0
## Metres between the client's player and the zombie.
const DISTANCE: float = 1.5
## Metres above a zombie's feet the client aims at.
const AIM_HEIGHT: float = 1.0

var _client_pid: int = -1
## Host: what the client reported, by phase name.
var _reports: Dictionary = {}
## Client: the phases the host has said go to.
var _go: Array[String] = []


func _ready() -> void:
	var is_host: bool = OS.get_cmdline_user_args().has("--host")
	label = "loadout-host" if is_host else "loadout-client"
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
	await wait_until(func() -> bool: return _go.has(phase), 40.0)


## Host: tells the client to do `phase` and waits for its report. False when
## none came (the client is then stopped).
func _phase(client_id: int, phase: String) -> bool:
	go.rpc_id(client_id, phase)
	var done: bool = await wait_until(func() -> bool: return _reports.has(phase), 20.0)
	check(done, "the client reported phase '%s'" % phase)
	if not done:
		_stop_client()
	return done


# --- Host -------------------------------------------------------------------

func _run_host() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, 10.0)
	check(loaded, "host loads the level and gets its own player")
	if not loaded:
		return
	var main: Node = level()
	var spawner: ZombieSpawner = main.spawner
	spawner.max_alive = 0
	var mine: Player = main.player
	check(mine.weapon.data.display_name == "Pistol" and mine.guns[Weapons.Carry.PRIMARY].data.display_name == "Assault rifle",
		"a driven host starts with the pistol in hand and carries the rifle: '%s' and '%s'" % [mine.weapon.data.display_name, mine.guns[Weapons.Carry.PRIMARY].data.display_name])
	mine.wants_held = Weapons.Carry.PRIMARY
	await wait_seconds(0.2)
	check(mine.weapon.data.display_name == "Assault rifle", "the host takes its rifle in hand before anyone joins: '%s'" % mine.weapon.data.display_name)

	_client_pid = OS.create_process(OS.get_executable_path(), PackedStringArray([
		"--headless", "--path", ProjectSettings.globalize_path("res://"), "--",
		"--join=127.0.0.1", "--port=%d" % PORT, "--weapon=rifle", "--secondary=machete", "--driver=res://tests/net/loadout_driver.gd"]))
	check(_client_pid > 0, "client process started (with --weapon=rifle --secondary=machete), pid %d" % _client_pid)
	if _client_pid <= 0:
		return
	var joined: bool = await wait_until(func() -> bool: return main.all_players().size() == 2, 20.0)
	check(joined, "host sees two players after the client joins, sees %d" % main.all_players().size())
	if not joined:
		_stop_client()
		return
	var remote: Player = main.all_players()[1]
	var client_id: int = remote.peer_id
	check(remote.weapon.data.display_name == "Assault rifle" and remote.guns[Weapons.Carry.SECONDARY].data.display_name == "Machete" and remote.held == Weapons.Carry.PRIMARY,
		"the host's copy of the client's player has the rifle in hand and carries the machete: '%s' and '%s', place %d" % [
			remote.weapon.data.display_name, remote.guns[Weapons.Carry.SECONDARY].data.display_name, remote.held])
	if not await _phase(client_id, "start"):
		return
	var start: Dictionary = _reports["start"]
	check(start["mine"] == "Assault rifle" and start["mine_other"] == "Machete" and start["host"] == "Assault rifle" and start["host_other"] == "Pistol",
		"the client, joining after the host changed, sees the host with the rifle in hand and the pistol carried, and itself with rifle and machete: host '%s' / '%s', itself '%s' / '%s'" % [
			start["host"], start["host_other"], start["mine"], start["mine_other"]])

	# A zombie that stands still, in front of the client, hard to kill.
	var stood: Vector3 = remote.position - remote.global_transform.basis.z * DISTANCE
	var zombie: Zombie = spawner.spawn_at(stood)
	check(zombie != null and zombie.name == "Z1", "host spawns zombie Z1 in front of the client")
	if zombie == null:
		_stop_client()
		return
	zombie.move_speed = 0.0
	zombie.attack_damage = 0.0
	var health: Health = Health.find_on(zombie)
	health.max_health = ZOMBIE_HEALTH
	health.health = ZOMBIE_HEALTH
	var amounts: Array[float] = []
	health.damaged.connect(func(amount: float, _source: Node) -> void: amounts.append(amount))
	var shoves: Array[int] = []
	remote.shoved.connect(func(pushed: int) -> void: shoves.append(pushed))

	if not await _phase(client_id, "rifle"):
		return
	await wait_seconds(0.4)
	check(amounts.size() == 1 and is_equal_approx(amounts[0], RIFLE_DAMAGE), "one rifle round from the client takes the rifle's %.0f on the host: %s" % [RIFLE_DAMAGE, amounts])

	if not await _phase(client_id, "blade"):
		return
	await wait_seconds(0.4)
	check(remote.held == Weapons.Carry.SECONDARY and remote.weapon.data.melee and remote.weapon_kind == Weapons.Kind.MACHETE and remote.other_kind == Weapons.Kind.RIFLE,
		"the host's copy of the client's player now holds the machete: '%s', place %d, kinds %d and %d" % [remote.weapon.data.display_name, remote.held, remote.weapon_kind, remote.other_kind])
	check(amounts.size() == 2 and is_equal_approx(amounts[1], MACHETE_DAMAGE) and _reports["blade"]["swings"] == [1],
		"one swing from the client takes the machete's %.0f on the host: amounts %s, the client's swing reached %s" % [MACHETE_DAMAGE, amounts, _reports["blade"]["swings"]])

	var before: Vector3 = zombie.position
	var health_before: float = health.health
	if not await _phase(client_id, "shove"):
		return
	await wait_seconds(0.5)
	var moved: float = zombie.position.distance_to(before)
	check(shoves == [1] and moved > SHOVE_SEEN and moved < SHOVE_DISTANCE + 0.5 and is_equal_approx(health.health, health_before) and remote.held == Weapons.Carry.PRIMARY,
		"the client, rifle in hand again, shoves: on the host the zombie slid %.2f m (expected about %.1f) unhurt (%.0f), shoves %s" % [moved, SHOVE_DISTANCE, health.health, shoves])
	check(_reports["shove"]["seen_moved"] > SHOVE_SEEN, "and the client saw it go: %.2f m" % _reports["shove"]["seen_moved"])

	# The cheat: the zombie back in front, the wait run out, then a flood.
	await wait_seconds(SHOVE_WAIT)
	zombie.position = stood
	await wait_seconds(0.3)
	shoves.clear()
	if not await _phase(client_id, "cheat"):
		return
	await wait_seconds(0.6)
	check(shoves == [1] and remote.held == Weapons.Carry.PRIMARY,
		"%d shove messages in one frame are one shove on the host, and a change to place %d is refused: shoves %s, place in hand %d" % [FLOOD, NO_SUCH_PLACE, shoves, remote.held])

	go.rpc_id(client_id, "end")
	var gone: bool = await wait_until(func() -> bool: return not OS.is_process_running(_client_pid), 30.0)
	check(gone, "client process exits by itself")
	if not gone:
		_stop_client()
		return
	var code: int = OS.get_process_exit_code(_client_pid)
	check(code == 0, "client half passed, exit status %d" % code)


# --- Client -----------------------------------------------------------------

func _run_client() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null and level().all_players().size() == 2, 15.0)
	check(loaded, "client joins, loads the level and has both players")
	if not loaded:
		return
	var main: Node = level()
	var me: Player = main.player
	var host_player: Player = null
	for one: Player in main.all_players():
		if one != me:
			host_player = one
	check(Net.mode == Net.Mode.CLIENT and not Net.is_host(), "this machine is a client: mode %d" % Net.mode)
	me.reads_input = false

	await _wait_go("start")
	report.rpc_id(1, "start", {
		"mine": me.weapon.data.display_name, "mine_other": me.guns[Weapons.other_carry(me.held)].data.display_name,
		"host": host_player.weapon.data.display_name, "host_other": host_player.guns[Weapons.other_carry(host_player.held)].data.display_name})

	await _wait_go("rifle")
	var found: bool = await wait_until(func() -> bool: return main.spawner.get_node_or_null("Z1") != null, 10.0)
	check(found, "the client has its copy of zombie Z1")
	if not found:
		return
	var zombie: Zombie = main.spawner.get_node("Z1")
	me.aim_at(zombie.global_position + Vector3.UP * AIM_HEIGHT)
	await wait_seconds(0.2)
	var rounds: int = me.weapon.in_magazine
	me.weapon.try_fire()
	check(me.weapon.in_magazine == rounds - 1, "the client fires one rifle round: %d rounds, was %d" % [me.weapon.in_magazine, rounds])
	report.rpc_id(1, "rifle", {})

	await _wait_go("blade")
	me.wants_held = Weapons.Carry.SECONDARY
	await wait_seconds(SWITCH_WAIT)
	var swings: Array[int] = []
	me.weapon.swung.connect(func(hits: int) -> void: swings.append(hits))
	var swung: bool = me.weapon.try_fire()
	check(me.weapon.data.melee and swung and swings == [1], "the client takes the machete in hand and its swing reaches the zombie: '%s', swung=%s, reached %s" % [me.weapon.data.display_name, swung, swings])
	report.rpc_id(1, "blade", {"swings": swings})

	await _wait_go("shove")
	me.wants_held = Weapons.Carry.PRIMARY
	await wait_seconds(SWITCH_WAIT)
	var before: Vector3 = zombie.position
	var mine_shoved: Array[int] = []
	me.shoved.connect(func(pushed: int) -> void: mine_shoved.append(pushed))
	me.wants_shove = true
	await get_tree().physics_frame
	await get_tree().physics_frame
	me.wants_shove = false
	await wait_seconds(0.6)
	var seen_moved: float = zombie.position.distance_to(before)
	check(mine_shoved.size() == 1 and seen_moved > SHOVE_SEEN, "the client's shove shows at once on its own machine and its copy of the zombie slides away: %d shown, %.2f m" % [mine_shoved.size(), seen_moved])
	report.rpc_id(1, "shove", {"seen_moved": seen_moved})

	await _wait_go("cheat")
	for i in FLOOD:
		me._submit_shove.rpc_id(1)
	me._submit_held.rpc_id(1, NO_SUCH_PLACE)
	report.rpc_id(1, "cheat", {})

	await _wait_go("end")
