extends NetDriver
## Network test of the generated city: two machines build the same map and
## the same barricades, a client shoots one down through the host, and a new
## round mends them; then a zombie walks the streets.
##
## Run from the project directory (real time, about 25 s; exit status 0 = pass):
##     godot --headless --path . -- --host --port=24641 --driver=res://tests/net/city_driver.gd
## What it does: this one file plays both halves. Started with --host it hosts
## a city game with a fixed seed (it has two barricades) on UDP port 24641 and
## starts a second headless copy of the game, with this same file, that joins
## over 127.0.0.1. In order:
##   1. The client tells the host the signature of the map it built (CityPlan's
##      short text that is equal only for equal plans) and where its barricades
##      stand; both must match the host's.
##   2. The host's own shot at Barricade1 takes exactly one pistol hit off it.
##   3. The client stands before Barricade0 and fires: 5 shots, each taking the
##      host-computed damage and no more, shown on both machines; 12 more
##      (17 in all) leave it standing; the 18th destroys it on both, not solid.
##   4. A cheating client: a generic Health request naming 900 damage, then 50
##      hits in one frame, on Barricade1. The host must refuse the first and
##      let through only the burst allowance of the second.
##   5. The host restarts the round: both barricades are whole and solid on both.
##   6. The host puts a zombie three squares up the route; it must walk the
##      streets to the players and hurt one, and the client must see its copy move.
## The two halves keep step with `go` (host to client) and `report` (client to
## host) messages, sent through this node.
## Side effects: starts that one child process and kills it if the test
## overruns; opens the port for the length of the test; prints results.
## Writes no files.

const PORT: int = 24641
const SEED: int = 424242
const OVERALL_LIMIT: float = 50.0
## How many barricades seed 424242 has, written here on purpose.
const BARRICADES: int = 2
## Shots that take a barricade down (the pistol's damage times this is its health).
const SHOTS_TO_DESTROY: int = 18
## The most hits a flood may land: one weapon's pellets plus the burst allowance.
const FLOOD_MOST_HITS: int = 2

var _is_host: bool = false
var _client_pid: int = -1
## Host: the signature the client reported, "" until it has.
var _client_signature: String = ""
## Host: what the client reported for each phase, by phase name.
var _reports: Dictionary = {}
## Client: the phases the host has said go to.
var _go: Array[String] = []
## Host: every amount Barricade0's Health lost, in order.
var _lost_by_zero: Array[float] = []
## Client: shots that hit a barricade.
var _client_hits: int = 0


func _ready() -> void:
	_is_host = OS.get_cmdline_user_args().has("--host")
	label = "city-host" if _is_host else "city-client"
	if _is_host:
		# This runs before boot.gd acts on --host, so the game is hosted with these.
		Net.forced_seed = SEED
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


## Runs on the host: the client's driver says which map it built. Only the
## expected client is believed.
@rpc("any_peer", "call_remote", "reliable")
func report_signature(text: String) -> void:
	if not from_the_client():
		return
	_client_signature = text


## Runs on the host: the client's driver finished a phase and says what it sees.
## Only the expected client is believed.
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


# --- What both halves look at ----------------------------------------------

## Where the barricades stand on this machine, as text.
func _barricade_text(main: Node) -> String:
	var parts := PackedStringArray()
	for barricade: Barricade in main.all_barricades():
		parts.append("%s@%.2f,%.2f,%.2f" % [barricade.name, barricade.global_position.x, barricade.global_position.y, barricade.global_position.z])
	return "|".join(parts)


## One barricade as this machine sees it.
func _view_of(barricade: Barricade) -> Dictionary:
	return {
		"health": barricade.health.health,
		"max": barricade.health.max_health,
		"destroyed": barricade.is_destroyed(),
		"layer": barricade.collision_layer,
		"shape_off": (barricade.get_node("CollisionShape3D") as CollisionShape3D).disabled,
		"planks": (barricade.get_node("Planks") as Node3D).visible,
	}


## Both barricades, keyed by name.
func _views(main: Node) -> Dictionary:
	var result: Dictionary = {}
	for barricade: Barricade in main.all_barricades():
		result[String(barricade.name)] = _view_of(barricade)
	return result


## True when `view` shows a whole, solid, visible barricade.
func _whole(view: Dictionary) -> bool:
	return not view["destroyed"] and is_equal_approx(view["health"], view["max"]) \
			and view["layer"] == Barricade.LAYER_BIT and not view["shape_off"] and view["planks"]


## True when `view` shows a gone one: zero health, on no layer, no shape, hidden.
func _gone(view: Dictionary) -> bool:
	return view["destroyed"] and view["health"] == 0.0 and view["layer"] == 0 \
			and view["shape_off"] and not view["planks"]


## Puts `player` 4 m before `barricade` on its near side and turns it to face it.
func _stand_before(player: Player, barricade: Barricade) -> void:
	var size: Vector3 = ((barricade.get_node("CollisionShape3D") as CollisionShape3D).shape as BoxShape3D).size
	var across: Vector3 = Vector3(0.0, 0.0, 1.0) if size.x > size.z else Vector3(1.0, 0.0, 0.0)
	player.position = barricade.global_position - across * 4.0 + Vector3(0.0, 0.05, 0.0)
	player.velocity = Vector3.ZERO
	player.aim_at(barricade.global_position + Vector3(0.0, 1.2, 0.0))


## One shot through the player's own trigger, with a full magazine, then the
## wait the pistol needs. An empty magazine is reloaded first, through the
## reload intent and for the data file's time: the host counts the rounds.
func _fire(player: Player) -> void:
	if player.weapon.in_magazine == 0:
		player.wants_reload = true
		await get_tree().physics_frame
		await get_tree().physics_frame
		player.wants_reload = false
		await wait_until(func() -> bool: return not player.weapon.is_reloading, player.weapon.data.reload_time + 2.0)
	player.wants_fire = true
	await get_tree().physics_frame
	await get_tree().physics_frame
	player.wants_fire = false
	await wait_seconds(player.weapon.data.fire_interval + 0.15)


# --- Host -------------------------------------------------------------------

func _run_host() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, 10.0)
	check(loaded, "host loads the level and gets its own player")
	if not loaded:
		return
	var main: Node = level()
	main.spawner.max_alive = 0
	var expected: String = CityPlan.generate(SEED).signature()
	check(main.city != null and Net.level == Net.Level.CITY, "host's level is a city")
	if main.city == null:
		return
	var plan: CityPlan = main.city.plan
	check(plan.signature() == expected, "host built the plan for seed %d" % SEED)
	check(main.city.cell_at(main.player.position) == plan.start, "host's player is in the start square")

	_client_pid = OS.create_process(OS.get_executable_path(), PackedStringArray([
		"--headless", "--path", ProjectSettings.globalize_path("res://"), "--",
		"--join=127.0.0.1", "--port=%d" % PORT, "--driver=res://tests/net/city_driver.gd"]))
	check(_client_pid > 0, "client process started, pid %d" % _client_pid)
	if _client_pid <= 0:
		return
	var joined: bool = await wait_until(func() -> bool: return main.all_players().size() == 2, 20.0)
	check(joined, "host sees two players after the client joins, sees %d" % main.all_players().size())
	if not joined:
		_stop_client()
		return
	var remote: Player = main.all_players()[1]
	check(main.city.cell_at(remote.position) == plan.start, "the client's player is in the start square too")
	var reported: bool = await wait_until(func() -> bool: return _client_signature != "" and _reports.has("map"), 10.0)
	check(reported and _client_signature == expected,
		"the client built the same map: %s against %s" % [_client_signature.left(12), expected.left(12)])

	# Barricades: the same number in the same places on both machines.
	var barricades: Array[Barricade] = main.all_barricades()
	check(barricades.size() == BARRICADES, "host has %d barricades, has %d" % [BARRICADES, barricades.size()])
	if barricades.size() != BARRICADES or not reported:
		_stop_client()
		return
	var theirs: Dictionary = _reports["map"]
	check(theirs["text"] == _barricade_text(main) and int(theirs["count"]) == BARRICADES,
		"the client has the same barricades in the same places: %s" % theirs["text"])
	var zero: Barricade = barricades[0]
	var one: Barricade = barricades[1]
	var hit: float = (load("res://data/weapons/pistol.tres") as WeaponData).damage
	zero.health.damaged.connect(func(amount: float, _source: Node) -> void: _lost_by_zero.append(amount))
	var one_lost: Array[float] = []
	one.health.damaged.connect(func(amount: float, _source: Node) -> void: one_lost.append(amount))
	check(is_equal_approx(zero.health.max_health, hit * SHOTS_TO_DESTROY), "a barricade holds %d pistol hits, %.0f" % [SHOTS_TO_DESTROY, zero.health.max_health])
	var client_id: int = remote.peer_id

	# The host's own shot lands once.
	var host_player: Player = main.player
	host_player.reads_input = false
	_stand_before(host_player, one)
	await wait_seconds(0.3)
	await _fire(host_player)
	check(one_lost.size() == 1 and is_equal_approx(one_lost[0], hit) and is_equal_approx(one.health.health, one.health.max_health - hit),
		"the host's own shot takes %.0f off Barricade1 exactly once: %d hit(s), health %.0f" % [hit, one_lost.size(), one.health.health])

	# The client shoots Barricade0: 5 shots.
	go.rpc_id(client_id, "shoot5")
	var five: bool = await wait_until(func() -> bool: return _reports.has("shot5"), 20.0)
	check(five, "the client fired its first five shots")
	if not five:
		_stop_client()
		return
	await wait_seconds(0.2)
	check(_lost_by_zero.size() == 5 and _all_equal(_lost_by_zero, hit)
			and is_equal_approx(zero.health.health, zero.health.max_health - 5.0 * hit),
		"five client shots took %.0f each off Barricade0 and no more: %d hits, health %.0f" % [hit, _lost_by_zero.size(), zero.health.health])
	var seen: Dictionary = _reports["shot5"]
	check(seen["hits"] == 5, "five of the client's shots hit the barricade on its own machine, %d" % seen["hits"])
	check(is_equal_approx(seen["views"]["Barricade0"]["health"], zero.health.health)
			and is_equal_approx(seen["views"]["Barricade1"]["health"], one.health.health),
		"the client sees the same health on both: %.0f and %.0f" % [seen["views"]["Barricade0"]["health"], seen["views"]["Barricade1"]["health"]])

	# 12 more: 17 in all, still standing.
	go.rpc_id(client_id, "shoot12")
	var seventeen: bool = await wait_until(func() -> bool: return _reports.has("shot17"), 30.0)
	check(seventeen, "the client fired 12 more shots")
	if not seventeen:
		_stop_client()
		return
	await wait_seconds(0.2)
	check(_lost_by_zero.size() == 17 and not zero.is_destroyed() and is_equal_approx(zero.health.health, zero.health.max_health - 17.0 * hit),
		"after 17 hits Barricade0 stands with %.0f of %.0f" % [zero.health.health, zero.health.max_health])
	check(not _reports["shot17"]["views"]["Barricade0"]["destroyed"] and _reports["shot17"]["views"]["Barricade0"]["layer"] == Barricade.LAYER_BIT,
		"the client still sees it standing and solid")

	# The 18th.
	go.rpc_id(client_id, "shoot1")
	var eighteen: bool = await wait_until(func() -> bool: return _reports.has("shot18"), 20.0)
	check(eighteen, "the client fired the 18th shot")
	if not eighteen:
		_stop_client()
		return
	await wait_seconds(0.2)
	check(_lost_by_zero.size() == SHOTS_TO_DESTROY and _gone(_view_of(zero)), "the host sees Barricade0 destroyed and not solid after 18 hits")
	check(_gone(_reports["shot18"]["views"]["Barricade0"]), "the client sees it destroyed and not solid too")
	check(not _reports["shot18"]["views"]["Barricade1"]["destroyed"] and not _whole(_reports["shot18"]["views"]["Barricade1"]),
		"and Barricade1, hit once by the host, is damaged but standing on the client")

	# A cheating client on Barricade1.
	var before: float = one.health.health
	go.rpc_id(client_id, "cheat")
	var cheated: bool = await wait_until(func() -> bool: return _reports.has("cheat"), 20.0)
	check(cheated, "the client tried to cheat")
	if not cheated:
		_stop_client()
		return
	await wait_seconds(0.3)
	var landed: int = roundi((before - one.health.health) / hit)
	check(not one.is_destroyed() and landed >= 1 and landed <= FLOOD_MOST_HITS,
		"900 damage in one request and 50 hits in one frame took only %d hit(s) off Barricade1 (health %.0f -> %.0f), at most %d" % [landed, before, one.health.health, FLOOD_MOST_HITS])
	check(is_equal_approx(_reports["cheat"]["views"]["Barricade1"]["health"], one.health.health), "the client sees the same health on Barricade1 as the host")

	# A new round mends both.
	main.restart_round()
	var views: Dictionary = _views(main)
	check(_whole(views["Barricade0"]) and _whole(views["Barricade1"]), "after the restart both barricades are whole and solid on the host")
	go.rpc_id(client_id, "restart")
	var mended: bool = await wait_until(func() -> bool: return _reports.has("restart"), 20.0)
	check(mended, "the client reports after the restart")
	if not mended:
		_stop_client()
		return
	check(_whole(_reports["restart"]["views"]["Barricade0"]) and _whole(_reports["restart"]["views"]["Barricade1"]),
		"and on the client: both whole, solid and visible")

	# A zombie three squares up the route walks the streets to the players.
	var zombie: Zombie = main.spawner.spawn_at(main.city.cell_center(plan.route[3]))
	check(zombie != null, "host spawns a zombie three squares up the route")
	var hurt: bool = await wait_until(func() -> bool:
		return main.player.health.health < 100.0 or remote.health.health < 100.0, 40.0)
	check(hurt, "the zombie reaches the players and hurts one")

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
	check(Net.level == Net.Level.CITY and main.city != null, "the host's welcome said city, and the client built one")
	check(Net.map_seed == SEED, "the client was sent the seed, got %d" % Net.map_seed)
	if main.city == null:
		return
	var plan: CityPlan = main.city.plan
	report_signature.rpc_id(1, plan.signature())
	report.rpc_id(1, "map", {"text": _barricade_text(main), "count": main.all_barricades().size()})
	await wait_seconds(0.5)
	check(main.player.is_on_floor() and main.city.cell_at(main.player.position) == plan.start,
		"client's player stands on the ground in the start square")
	check(main.all_players().size() == 2, "client sees two players, sees %d" % main.all_players().size())

	var barricades: Array[Barricade] = main.all_barricades()
	check(barricades.size() == BARRICADES, "client has %d barricades, has %d" % [BARRICADES, barricades.size()])
	if barricades.size() != BARRICADES:
		return
	var me: Player = main.player
	me.reads_input = false
	me.weapon.data = me.weapon.data.duplicate()
	me.weapon.data.spread_degrees = 0.0
	me.weapon.shot_fired.connect(func(_from: Vector3, _to: Vector3, target: Object) -> void:
		if target is Barricade:
			_client_hits += 1)

	# Barricade0, shot down in 5 + 12 + 1 shots.
	await _wait_go("shoot5")
	_stand_before(me, barricades[0])
	await wait_seconds(0.6)
	_client_hits = 0
	for i in 5:
		await _fire(me)
	await wait_seconds(0.4)
	report.rpc_id(1, "shot5", {"hits": _client_hits, "views": _views(main)})
	await _wait_go("shoot12")
	for i in 12:
		await _fire(me)
	await wait_seconds(0.4)
	check(not barricades[0].is_destroyed() and _client_hits == 17, "the client's 17th hit leaves Barricade0 standing on its own machine, %d hits" % _client_hits)
	report.rpc_id(1, "shot17", {"hits": _client_hits, "views": _views(main)})
	await _wait_go("shoot1")
	await _fire(me)
	await wait_seconds(0.4)
	check(_client_hits == SHOTS_TO_DESTROY and _gone(_view_of(barricades[0])),
		"the client sees Barricade0 destroyed and not solid after its %d hits" % _client_hits)
	report.rpc_id(1, "shot18", {"hits": _client_hits, "views": _views(main)})

	# Cheating at Barricade1: a generic request naming 900 damage (below the
	# 1000 the host's Health allows a client, and above the barricade's whole
	# health), then 50 hits in one frame.
	await _wait_go("cheat")
	_stand_before(me, barricades[1])
	await wait_seconds(1.0)
	barricades[1].health._request_damage.rpc_id(1, 900.0)
	for i in 50:
		barricades[1]._request_hit.rpc_id(1)
	await wait_seconds(0.6)
	report.rpc_id(1, "cheat", {"hits": _client_hits, "views": _views(main)})

	# The round restarts.
	await _wait_go("restart")
	var mended: bool = await wait_until(func() -> bool:
		var views: Dictionary = _views(main)
		return _whole(views["Barricade0"]) and _whole(views["Barricade1"]), 10.0)
	check(mended, "the client sees both barricades whole, solid and visible after the restart")
	report.rpc_id(1, "restart", {"hits": _client_hits, "views": _views(main)})

	var spawner: ZombieSpawner = main.spawner
	var appeared: bool = await wait_until(func() -> bool: return spawner.get_node_or_null("Z1") != null, 15.0)
	check(appeared, "the host's zombie appears on the client")
	if not appeared:
		return
	var zombie: Zombie = spawner.get_node("Z1")
	var from: Vector3 = zombie.position
	check(main.city.cell_at(from) == plan.route[3], "it appears on the square the host chose")
	var moved: bool = await wait_until(func() -> bool:
		return not is_instance_valid(zombie) or zombie.position.distance_to(from) > 10.0, 20.0)
	check(moved and is_instance_valid(zombie), "the client sees it walk more than 10 m")
	var hurt: bool = await wait_until(func() -> bool:
		for one: Player in main.all_players():
			if one.health.health < 100.0:
				return true
		return false, 40.0)
	check(hurt, "the client sees a player get hurt")


## Waits until the host's driver has said `phase`.
func _wait_go(phase: String) -> void:
	var arrived: bool = await wait_until(func() -> bool: return _go.has(phase), 25.0)
	check(arrived, "the host said go to '%s'" % phase)
