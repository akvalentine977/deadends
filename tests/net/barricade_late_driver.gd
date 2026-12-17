extends NetDriver
## Network test: a player who joins after barricades were shot sees them as
## they are, from the moment its own player exists.
##
## Run from the project directory (real time, about 5 s; exit status 0 = pass):
##     godot --headless --path . -- --host --port=24651 --driver=res://tests/net/barricade_late_driver.gd
## What it does: this one file plays both halves. Started with --host it hosts
## a city game with a fixed seed (two barricades) on UDP port 24651, hurts
## Barricade0 by five pistol hits and destroys Barricade1, and only THEN starts
## a second headless copy of the game, with this same file, that joins over
## 127.0.0.1. The client checks, in the very frame its own player appears (so
## before that player could walk anywhere), that Barricade0 has the damaged
## health and still blocks a ray, and that Barricade1 is destroyed, not solid
## and hidden, and that a ray along the street passes where it stood. It
## reports to the host, which also checks that the client's exit status is 0.
## Side effects: starts that one child process and kills it if the test
## overruns; opens the port for the length of the test; prints results.
## Writes no files.

const PORT: int = 24651
const SEED: int = 424242
const OVERALL_LIMIT: float = 15.0
## Pistol hits taken off Barricade0 before the client joins.
const HITS: int = 5

var _is_host: bool = false
var _client_pid: int = -1
## Host: set when the client says it has finished its checks.
var _client_done: bool = false
## Client: every barricade as it was, taken synchronously in the call that put
## this machine's own player into the tree, by barricade name: {health,
## is_dead, destroyed, layer, shape_off, planks}. Empty until that moment.
var _at_player: Dictionary = {}
## Client: set once the snapshot above is taken.
var _player_seen: bool = false


func _ready() -> void:
	_is_host = OS.get_cmdline_user_args().has("--host")
	label = "barr-late-host" if _is_host else "barr-late-client"
	if _is_host:
		# This runs before boot.gd acts on --host, so the game is hosted with these.
		Net.forced_seed = SEED
		Net.next_level = Net.Level.CITY
	_watchdog()
	if not _is_host:
		# Hooked before anything loads, so the snapshot is taken in the very
		# call that adds this machine's own player to the tree.
		get_tree().node_added.connect(_on_node_added)
	if _is_host:
		await _run_host()
	else:
		await _run_client()
	finish()


func _watchdog() -> void:
	await wait_seconds(OVERALL_LIMIT)
	check(false, "test finished inside %.0f s" % OVERALL_LIMIT)
	if _client_pid > 0 and OS.is_process_running(_client_pid):
		OS.kill(_client_pid)
	finish()


## Runs on the host: the client has checked what it sees. Only the expected
## client is believed.
@rpc("any_peer", "call_remote", "reliable")
func report_done() -> void:
	if not from_the_client():
		return
	_client_done = true


## Client: runs inside add_child of every node. When it is this machine's own
## player, records each barricade right then, before anything else can run.
func _on_node_added(node: Node) -> void:
	var one := node as Player
	if _player_seen or one == null or one.peer_id != multiplayer.get_unique_id():
		return
	_player_seen = true
	var main: Node = one.get_parent().get_parent()
	if main == null or not main.has_method("all_barricades"):
		return
	for barricade: Barricade in main.all_barricades():
		_at_player[String(barricade.name)] = {
			"health": barricade.health.health,
			"is_dead": barricade.health.is_dead,
			"destroyed": barricade.is_destroyed(),
			"layer": barricade.collision_layer,
			"shape_off": (barricade.get_node("CollisionShape3D") as CollisionShape3D).disabled,
			"planks": (barricade.get_node("Planks") as Node3D).visible,
		}


## A ray along the street through `barricade`, on the layers a player walks
## into: what it hits, or null.
func _ray_through(main: Node, barricade: Barricade) -> Object:
	var size: Vector3 = ((barricade.get_node("CollisionShape3D") as CollisionShape3D).shape as BoxShape3D).size
	var across: Vector3 = Vector3(0.0, 0.0, 1.0) if size.x > size.z else Vector3(1.0, 0.0, 0.0)
	var up := Vector3(0.0, 1.0, 0.0)
	var query := PhysicsRayQueryParameters3D.create(
		barricade.global_position - across * 3.0 + up, barricade.global_position + across * 3.0 + up, main.player.collision_mask)
	return main.get_world_3d().direct_space_state.intersect_ray(query).get("collider")


func _run_host() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, 10.0)
	check(loaded, "host loads the level and gets its own player")
	if not loaded:
		return
	var main: Node = level()
	main.spawner.max_alive = 0
	var barricades: Array[Barricade] = main.all_barricades()
	check(barricades.size() == 2, "the city has two barricades, has %d" % barricades.size())
	if barricades.size() != 2:
		return
	var hit: float = (load("res://data/weapons/pistol.tres") as WeaponData).damage
	barricades[0].health.apply_damage(hit * HITS)
	barricades[1].health.apply_damage(1_000_000.0)
	check(is_equal_approx(barricades[0].health.health, barricades[0].health.max_health - hit * HITS) and not barricades[0].is_destroyed(),
		"before anyone joins, Barricade0 is hurt by %d hits: %.0f of %.0f" % [HITS, barricades[0].health.health, barricades[0].health.max_health])
	check(barricades[1].is_destroyed() and barricades[1].collision_layer == 0, "and Barricade1 is destroyed")

	_client_pid = OS.create_process(OS.get_executable_path(), PackedStringArray([
		"--headless", "--path", ProjectSettings.globalize_path("res://"), "--",
		"--join=127.0.0.1", "--port=%d" % PORT, "--driver=res://tests/net/barricade_late_driver.gd"]))
	check(_client_pid > 0, "client process started, pid %d" % _client_pid)
	if _client_pid <= 0:
		return
	var told: bool = await wait_until(func() -> bool: return _client_done, 20.0)
	check(told, "the client finished its checks")
	var gone: bool = await wait_until(func() -> bool: return not OS.is_process_running(_client_pid), 10.0)
	check(gone, "client process exits by itself")
	if not gone:
		OS.kill(_client_pid)
		return
	var code: int = OS.get_process_exit_code(_client_pid)
	check(code == 0, "client half passed, exit status %d" % code)


func _run_client() -> void:
	# Look at once when the player appears: no waiting, so nothing that
	# arrives later can make this pass.
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, 15.0)
	check(loaded, "client joins, loads the level and is given its own player")
	if not loaded:
		return
	var main: Node = level()
	var barricades: Array[Barricade] = main.all_barricades()
	check(barricades.size() == 2, "client has two barricades, has %d" % barricades.size())
	if barricades.size() != 2:
		return
	var hit: float = (load("res://data/weapons/pistol.tres") as WeaponData).damage
	var first: Barricade = barricades[0]
	var second: Barricade = barricades[1]
	# The snapshot was taken in the call that created this machine's player.
	check(_player_seen and _at_player.size() == 2, "a snapshot of both barricades was taken as the client's own player entered the tree, snapshotted %d of 2" % _at_player.size())
	var s0: Dictionary = _at_player.get(String(first.name), {})
	var s1: Dictionary = _at_player.get(String(second.name), {})
	if s0.is_empty() or s1.is_empty():
		return
	check(is_equal_approx(s0["health"], first.health.max_health - hit * HITS) and not s0["destroyed"],
		"when its player entered the tree the client already had Barricade0 at %.0f of %.0f" % [s0["health"], first.health.max_health])
	check(s0["layer"] == Barricade.LAYER_BIT and not s0["shape_off"] and s0["planks"],
		"and it was solid and visible then, layer=%d of %d expected, shape_off=%s, planks=%s" % [s0["layer"], Barricade.LAYER_BIT, str(s0["shape_off"]), str(s0["planks"])])
	check(s1["destroyed"] and s1["health"] == 0.0 and s1["is_dead"],
		"when its player entered the tree the client already had Barricade1 destroyed, destroyed=%s, health=%.0f, is_dead=%s" % [str(s1["destroyed"]), s1["health"], str(s1["is_dead"])])
	check(s1["layer"] == 0 and s1["shape_off"] and not s1["planks"],
		"and it was not solid and hidden then, layer=%d, shape_off=%s, planks=%s" % [s1["layer"], str(s1["shape_off"]), str(s1["planks"])])
	check(is_equal_approx(first.health.health, first.health.max_health - hit * HITS) and not first.is_destroyed(),
		"the moment its player exists the client sees Barricade0 at %.0f of %.0f" % [first.health.health, first.health.max_health])
	check(first.collision_layer == Barricade.LAYER_BIT and (first.get_node("Planks") as Node3D).visible,
		"and it is solid and visible")
	check(_ray_through(main, first) == first, "a ray along the street hits it")
	check(second.is_destroyed() and second.health.health == 0.0 and second.health.is_dead,
		"the moment its player exists the client sees Barricade1 destroyed")
	check(second.collision_layer == 0 and (second.get_node("CollisionShape3D") as CollisionShape3D).disabled
			and not (second.get_node("Planks") as Node3D).visible,
		"not solid and hidden")
	check(_ray_through(main, second) == null, "a ray along the street passes where it stood")
	# And it stays so a moment later (nothing arrives afterwards to undo it).
	await wait_seconds(1.0)
	check(is_equal_approx(first.health.health, first.health.max_health - hit * HITS) and second.is_destroyed() and second.collision_layer == 0,
		"a second later nothing has changed")
	report_done.rpc_id(1)
	await wait_seconds(0.3)
