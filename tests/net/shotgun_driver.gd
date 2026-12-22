extends NetDriver
## Network test of the host-chosen weapon: the host picks the shotgun, a client
## that was given no flag gets it from the welcome, and the host judges the
## client's pellets by the shotgun's data and fire rate.
##
## Run from the project directory (real time, about 25 s; exit status 0 = pass):
##     godot --headless --path . -- --host --port=24721 --driver=res://tests/net/shotgun_driver.gd
## What it does: this one file plays both halves. Started with --host it hosts
## a game on UDP port 24721 with the shotgun as its own gun, set in code (the same
## variable `--weapon=shotgun` sets), and starts a second headless copy of the game,
## with this same file and `--weapon=shotgun`, that joins over 127.0.0.1. In order:
##   1. Both machines' players carry the shotgun's data, and the host's copy of
##      the client's player too (the client's gun reaches the host with its player).
##   2. The host puts a zombie (with 5000 hit points, standing still) in front of
##      the client. The client fires once with no spread: its 8 pellets all hit
##      and the host accepts all 8, each taking the shotgun's 13 (104 in all).
##      A second shot after the fire interval takes 104 more.
##   3. A cheating client, after the bucket has refilled: a generic Health
##      request naming 900 damage, then 10 shots' worth of hits (80 requests) in
##      one frame. The host must refuse the first and let through only the
##      burst allowance of the second (two shots' pellets, 16), never all 80.
##   4. After a pause an honest shot lands in full again (the rate refills).
## The two halves keep step with `go` (host to client) and `report` (client to
## host) messages, sent through this node.
## Side effects: starts that one child process and kills it if the test
## overruns; opens the port for the length of the test; prints results.
## Writes no files.

const PORT: int = 24721
const SEED: int = 424242
const OVERALL_LIMIT: float = 60.0
## The shotgun's numbers, written here on purpose (not read from the file the
## code under test reads).
const PELLETS: int = 8
const PELLET_DAMAGE: float = 13.0
const FIRE_INTERVAL: float = 0.9
## The host's burst allowance for this gun: one shot's pellets plus one more shot's.
const BURST_HITS: int = 16
## Hit points the stand-in zombie has, so that nothing kills it.
const ZOMBIE_HEALTH: float = 5000.0
## Metres between the client's player and the zombie.
const DISTANCE: float = 5.0

var _client_pid: int = -1
## Host: what the client reported, by phase name.
var _reports: Dictionary = {}
## Client: the phases the host has said go to.
var _go: Array[String] = []
## Client: pellets of its own that hit the zombie on its own machine.
var _client_hits: int = 0
## Client: every pellet it fired.
var _client_pellets: int = 0


func _ready() -> void:
	var is_host: bool = OS.get_cmdline_user_args().has("--host")
	label = "shotgun-host" if is_host else "shotgun-client"
	if is_host:
		# This runs before boot.gd acts on --host, so the game is hosted with these.
		Net.forced_seed = SEED
		Net.next_level = Net.Level.ROOM
		Net.wanted_weapon = Weapons.Kind.SHOTGUN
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


## One shot through the player's own trigger (the player's gun is refilled first
## when empty), then a wait a little longer than the fire interval.
func _fire(player: Player) -> void:
	if player.weapon.in_magazine == 0:
		player.weapon.refill()
	player.wants_fire = true
	await get_tree().physics_frame
	await get_tree().physics_frame
	player.wants_fire = false
	await wait_seconds(FIRE_INTERVAL + 0.2)


# --- Host -------------------------------------------------------------------

func _run_host() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, 10.0)
	check(loaded, "host loads the level and gets its own player")
	if not loaded:
		return
	var main: Node = level()
	var spawner: ZombieSpawner = main.spawner
	spawner.max_alive = 0
	check(main.player.weapon_kind == Weapons.Kind.SHOTGUN and main.player.weapon.data.display_name == "Shotgun" and main.player.weapon.data.pellets == PELLETS,
		"the host's own player has the shotgun: %s, %d pellets" % [main.player.weapon.data.display_name, main.player.weapon.data.pellets])

	_client_pid = OS.create_process(OS.get_executable_path(), PackedStringArray([
		"--headless", "--path", ProjectSettings.globalize_path("res://"), "--",
		"--join=127.0.0.1", "--port=%d" % PORT, "--weapon=shotgun", "--driver=res://tests/net/shotgun_driver.gd"]))
	check(_client_pid > 0, "client process started (with --weapon=shotgun), pid %d" % _client_pid)
	if _client_pid <= 0:
		return
	var joined: bool = await wait_until(func() -> bool: return main.all_players().size() == 2, 20.0)
	check(joined, "host sees two players after the client joins, sees %d" % main.all_players().size())
	if not joined:
		_stop_client()
		return
	var remote: Player = main.all_players()[1]
	var seen: Weapon = remote.weapon
	check(seen.data.display_name == "Shotgun" and seen.data.pellets == PELLETS and is_equal_approx(seen.data.damage, PELLET_DAMAGE) \
			and is_equal_approx(seen.data.fire_interval, FIRE_INTERVAL),
		"the host's copy of the client's player has the shotgun's data: %s, %d pellets, %.0f each, every %.1f s" \
			% [seen.data.display_name, seen.data.pellets, seen.data.damage, seen.data.fire_interval])
	var reported: bool = await wait_until(func() -> bool: return _reports.has("data"), 10.0)
	check(reported, "the client reported what it holds")
	if not reported:
		_stop_client()
		return
	var theirs: Dictionary = _reports["data"]
	check(theirs["kind"] == Weapons.Kind.SHOTGUN and theirs["name"] == "Shotgun" and theirs["pellets"] == PELLETS and theirs["magazine"] == 6,
		"the client, given no weapon argument, holds the shotgun from the welcome: %s, %d pellets, %d in the tube, kind %d" \
			% [theirs["name"], theirs["pellets"], theirs["magazine"], theirs["kind"]])

	# A zombie that stands still, 5 m in front of the client, hard to kill.
	var zombie: Zombie = spawner.spawn_at(remote.position + Vector3(DISTANCE, 0.0, 0.0))
	check(zombie != null and zombie.name == "Z1", "host spawns zombie Z1 for the shots")
	if zombie == null:
		_stop_client()
		return
	zombie.set_physics_process(false)
	var health: Health = Health.find_on(zombie)
	health.max_health = ZOMBIE_HEALTH
	health.health = ZOMBIE_HEALTH
	# Summed and listed from the signal, because the amounts are what the host applied.
	var amounts: Array[float] = []
	health.damaged.connect(func(amount: float, _source: Node) -> void: amounts.append(amount))
	var client_id: int = remote.peer_id

	go.rpc_id(client_id, "shot1")
	var first: bool = await wait_until(func() -> bool: return _reports.has("shot1"), 20.0)
	check(first, "the client fired its first shot")
	if not first:
		_stop_client()
		return
	await wait_seconds(0.4)
	check(_reports["shot1"]["pellets"] == PELLETS and _reports["shot1"]["hits"] == PELLETS,
		"all %d pellets of the client's shot hit on its own machine, %d hit of %d" % [PELLETS, _reports["shot1"]["hits"], _reports["shot1"]["pellets"]])
	check(amounts.size() == PELLETS and _all_equal(amounts, PELLET_DAMAGE),
		"the host accepted all %d pellets, %.0f each (the shotgun's, not the pistol's 34): %d hits, %s" % [PELLETS, PELLET_DAMAGE, amounts.size(), amounts])
	check(is_equal_approx(health.health, ZOMBIE_HEALTH - PELLETS * PELLET_DAMAGE),
		"the zombie lost %.0f for one shot, health %.0f" % [PELLETS * PELLET_DAMAGE, health.health])

	go.rpc_id(client_id, "shot2")
	var second: bool = await wait_until(func() -> bool: return _reports.has("shot2"), 20.0)
	check(second, "the client fired its second shot")
	if not second:
		_stop_client()
		return
	await wait_seconds(0.4)
	check(amounts.size() == 2 * PELLETS and is_equal_approx(health.health, ZOMBIE_HEALTH - 2.0 * PELLETS * PELLET_DAMAGE),
		"a second shot one fire interval later also lands in full: %d hits, health %.0f" % [amounts.size(), health.health])

	# The cheat check, after the bucket has refilled (it holds two shots' pellets).
	await wait_seconds(2.5)
	var before: float = health.health
	var hits_before: int = amounts.size()
	go.rpc_id(client_id, "cheat")
	var cheated: bool = await wait_until(func() -> bool: return _reports.has("cheat"), 20.0)
	check(cheated, "the client tried to cheat")
	if not cheated:
		_stop_client()
		return
	await wait_seconds(0.6)
	var landed: int = amounts.size() - hits_before
	check(landed >= PELLETS and landed <= BURST_HITS and is_equal_approx(before - health.health, landed * PELLET_DAMAGE),
		"900 damage in one request and 80 hits (10 shots) in one frame landed only %d hits of %.0f (health %.0f -> %.0f): at least one shot's %d, at most %d" \
			% [landed, PELLET_DAMAGE, before, health.health, PELLETS, BURST_HITS])

	# The rate refills: an honest shot after a pause lands in full.
	await wait_seconds(2.5)
	hits_before = amounts.size()
	go.rpc_id(client_id, "shot3")
	var third: bool = await wait_until(func() -> bool: return _reports.has("shot3"), 20.0)
	check(third, "the client fired a shot after the pause")
	if not third:
		_stop_client()
		return
	await wait_seconds(0.4)
	check(amounts.size() - hits_before == PELLETS, "and all %d pellets land again, %d did" % [PELLETS, amounts.size() - hits_before])

	var gone: bool = await wait_until(func() -> bool: return not OS.is_process_running(_client_pid), 30.0)
	check(gone, "client process exits by itself")
	if not gone:
		_stop_client()
		return
	var code: int = OS.get_process_exit_code(_client_pid)
	check(code == 0, "client half passed, exit status %d" % code)


func _all_equal(values: Array[float], wanted: float) -> bool:
	for one: float in values:
		if not is_equal_approx(one, wanted):
			return false
	return true


# --- Client -----------------------------------------------------------------

func _run_client() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, 15.0)
	check(loaded, "client joins, loads the level and is given its own player")
	if not loaded:
		return
	var main: Node = level()
	var me: Player = main.player
	var spawner: ZombieSpawner = main.spawner
	check(Net.mode == Net.Mode.CLIENT and not Net.is_host(), "this machine is a client")
	check(me.weapon_kind == Weapons.Kind.SHOTGUN, "started with --weapon=shotgun, this machine's own player is of the shotgun kind: kind %d" % me.weapon_kind)
	check(me.weapon.data.display_name == "Shotgun" and me.weapon.in_magazine == 6 and me.weapon.in_reserve == 36,
		"the client's player has the shotgun and a full tube: %s %d/%d" % [me.weapon.data.display_name, me.weapon.in_magazine, me.weapon.in_reserve])
	report.rpc_id(1, "data", {"kind": me.weapon_kind, "name": me.weapon.data.display_name,
			"pellets": me.weapon.data.pellets, "magazine": me.weapon.in_magazine})

	# Its own copy of the data, with no spread, so every pellet of a shot meets the zombie.
	me.reads_input = false
	me.weapon.data = me.weapon.data.duplicate()
	me.weapon.data.spread_degrees = 0.0
	me.weapon.shot_fired.connect(func(_from: Vector3, _to: Vector3, target: Object) -> void:
		_client_pellets += 1
		if target is Zombie:
			_client_hits += 1)

	var appeared: bool = await wait_until(func() -> bool: return spawner.has_node("Z1"), 15.0)
	check(appeared, "client is told about zombie Z1")
	if not appeared:
		return
	var zombie: Zombie = spawner.get_node("Z1")
	await _wait_go("shot1")
	me.aim_at(zombie.global_position + Vector3(0.0, 1.0, 0.0))
	await wait_seconds(0.5)
	_client_hits = 0
	_client_pellets = 0
	await _fire(me)
	await wait_seconds(0.3)
	report.rpc_id(1, "shot1", {"hits": _client_hits, "pellets": _client_pellets})

	await _wait_go("shot2")
	_client_hits = 0
	_client_pellets = 0
	await _fire(me)
	await wait_seconds(0.3)
	report.rpc_id(1, "shot2", {"hits": _client_hits, "pellets": _client_pellets})

	# Cheating: a generic request naming 900 damage, then 80 hits in one frame.
	await _wait_go("cheat")
	Health.find_on(zombie)._request_damage.rpc_id(1, 900.0)
	for i in 10 * PELLETS:
		spawner._request_hit.rpc_id(1, 1)
	await wait_seconds(0.6)
	report.rpc_id(1, "cheat", {})

	await _wait_go("shot3")
	me.weapon.refill()
	_client_hits = 0
	_client_pellets = 0
	await _fire(me)
	await wait_seconds(0.3)
	report.rpc_id(1, "shot3", {"hits": _client_hits, "pellets": _client_pellets})
