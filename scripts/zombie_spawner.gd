class_name ZombieSpawner
extends Node3D
## ZombieSpawner -- adds zombies at fixed points on a timer, and keeps every
## machine's copy of them in step.
##
## Purpose: keeps up to `max_alive` zombies in play, spawning one every
## `spawn_interval` seconds at a spawn point away from the players, for as
## long as `budget` allows.
## Networking: only the host spawns and moves zombies. It tells the other
## machines when one appears, sends all their positions in one message 20 times
## a second, and sends the kill count. The other machines hold puppet copies.
## A client's shot at a zombie reaches the host as `_request_hit(number)`, judged
## by host_apply_hit under the rules in hit_rules.gd, as for barricades.
## Side effects: adds Zombie scene instances as its own children (named Z1, Z2,
## ... so every machine uses the same names), counts kills, and sends those
## network messages. Spawn points are treated as world positions.
## Scope: fixed points only. When and how many is decided by whoever sets
## `budget` (scripts/waves.gd in the game). A zombie's hit points and blow are
## its scene's as the difficulty level in play scales them
## (DifficultyData.apply_to_zombie, in _create on every machine).

## Physics steps between position messages: 3 is 20 a second.
const SEND_EVERY: int = 3
## Most zombies in one position message. 50 is about 1000 bytes, under the
## roughly 1400 a single network packet holds.
const BATCH: int = 50

signal zombie_spawned(zombie: Zombie)
## Host only: a zombie this spawner made has died.
signal zombie_killed(zombie: Zombie)
## Every machine: the kill count changed.
signal kills_changed(kills: int)

@export var zombie_scene: PackedScene
@export var spawn_points: Array[Vector3] = []
@export var spawn_interval: float = 2.0
@export var max_alive: int = 12
## A spawn point closer than this to any player is avoided when possible.
@export var min_player_distance: float = 8.0
## When above 0, a spawn point further than this from every player is
## avoided too when possible, so that on a big map zombies do not start a
## minute's walk away. Straight-line distance, not walking distance.
@export var max_player_distance: float = 0.0
@export var enabled: bool = true
## Zombies the timer may still release: each one it spawns takes one off, and
## at 0 it releases nothing. -1 means no limit. Set by scripts/waves.gd.
@export var budget: int = -1
## A zombie appears up to this many metres from its spawn point, in a random
## direction, so a horde does not appear stacked on one spot.
@export var spawn_jitter: float = 0.0

## Zombies killed so far.
var kills: int = 0

var _timer: float = 0.0
var _rng := RandomNumberGenerator.new()
## Number given to the next zombie; its node is named "Z<number>".
var _next_number: int = 1
var _send_countdown: int = 0


func _ready() -> void:
	_rng.randomize()
	_timer = spawn_interval


## Host only: creates a zombie at world position `at` and tells the other
## machines. Returns null if no scene is set or this machine is not the host.
func spawn_at(at: Vector3) -> Zombie:
	if not multiplayer.is_server():
		return null
	var number: int = _next_number
	_next_number += 1
	var zombie: Zombie = _create(number, at, false)
	if zombie == null:
		return null
	zombie.killed.connect(_on_zombie_killed)
	Net.send_ready(self, &"_receive_spawn", [number, at])
	zombie_spawned.emit(zombie)
	return zombie


## Number of living zombies that are children of this spawner.
func alive_count() -> int:
	var count: int = 0
	for child: Node in get_children():
		var zombie := child as Zombie
		if zombie != null and zombie.is_alive() and not zombie.is_queued_for_deletion():
			count += 1
	return count


## Host only: removes every zombie everywhere, sets kills to zero and restarts
## the spawn timer, for a new round.
func reset() -> void:
	if not multiplayer.is_server():
		return
	_clear_here()
	_timer = spawn_interval
	Net.send_ready(self, &"_receive_clear")


## Host only: sends everything that exists to one machine that has just joined.
func send_world_to(peer: int) -> void:
	if not multiplayer.is_server() or peer == multiplayer.get_unique_id():
		return
	for child: Node in get_children():
		var zombie := child as Zombie
		if zombie != null and zombie.is_alive():
			_receive_spawn.rpc_id(peer, int(String(zombie.name).trim_prefix("Z")), zombie.global_position)
			Health.find_on(zombie).send_state_to(peer)
	_receive_kills.rpc_id(peer, kills)


func _physics_process(delta: float) -> void:
	if not multiplayer.is_server():
		return
	_send_countdown -= 1
	if _send_countdown <= 0:
		_send_countdown = SEND_EVERY
		_send_positions()
	if not enabled:
		return
	# A shorter interval set from outside takes effect at once.
	_timer = minf(_timer, spawn_interval) - delta
	if _timer > 0.0:
		return
	_timer = spawn_interval
	if budget == 0 or alive_count() >= max_alive or spawn_points.is_empty():
		return
	var at: Vector3 = _pick_spawn_point()
	if spawn_jitter > 0.0:
		var angle: float = _rng.randf() * TAU
		at += Vector3(cos(angle), 0.0, sin(angle)) * (_rng.randf() * spawn_jitter)
	if spawn_at(at) != null and budget > 0:
		budget -= 1


## Builds one zombie node here. `puppet` is true on machines other than the host.
func _create(number: int, at: Vector3, puppet: bool) -> Zombie:
	if zombie_scene == null:
		push_error("ZombieSpawner has no zombie_scene assigned")
		return null
	var zombie: Zombie = zombie_scene.instantiate() as Zombie
	if zombie == null:
		push_error("ZombieSpawner.zombie_scene is not a Zombie")
		return null
	zombie.name = "Z%d" % number
	zombie.is_puppet = puppet
	zombie.position = at
	# The difficulty level's health and blow, on every machine alike, so a
	# copy matches the host's zombie from the start (a late joiner's copy then
	# takes the host's current health: send_world_to).
	Difficulties.current().apply_to_zombie(zombie)
	add_child(zombie)
	if puppet:
		# A hit made on this machine is reported to the host through the
		# spawner, by the zombie's number.
		Health.find_on(zombie).request_relay = func(_amount: float) -> void:
			_request_hit.rpc_id(1, number)
	if is_inside_tree():
		zombie.global_position = at
		zombie.set_network_state(zombie.position, zombie.rotation.y)
	return zombie


## A random point at least min_player_distance from every player, and no
## more than max_player_distance from the nearest one when that is set and
## some point manages it; if none is far enough, the point whose nearest
## player is farthest away.
func _pick_spawn_point() -> Vector3:
	var players: Array[Node] = get_tree().get_nodes_in_group("players")
	var far_enough: Array[Vector3] = []
	var in_range: Array[Vector3] = []
	var best: Vector3 = spawn_points[0]
	var best_distance: float = -1.0
	for point: Vector3 in spawn_points:
		var nearest: float = INF
		for node: Node in players:
			var player := node as Node3D
			if player != null:
				nearest = minf(nearest, point.distance_to(player.global_position))
		if nearest >= min_player_distance:
			far_enough.append(point)
			if max_player_distance > 0.0 and nearest <= max_player_distance:
				in_range.append(point)
		if nearest > best_distance:
			best_distance = nearest
			best = point
	if not in_range.is_empty():
		return in_range[_rng.randi_range(0, in_range.size() - 1)]
	if not far_enough.is_empty():
		return far_enough[_rng.randi_range(0, far_enough.size() - 1)]
	return best


func _on_zombie_killed(zombie: Zombie) -> void:
	kills += 1
	zombie_killed.emit(zombie)
	kills_changed.emit(kills)
	Net.send_ready(self, &"_receive_kills", [kills])


func _clear_here() -> void:
	for child: Node in get_children():
		var zombie := child as Zombie
		if zombie != null:
			# Freed at the end of the frame; until then it must not act or be counted.
			zombie.set_physics_process(false)
			zombie.remove_from_group("zombies")
			zombie.queue_free()
	kills = 0
	kills_changed.emit(kills)


## Host: every living zombie's number, position and facing, in messages of at
## most BATCH zombies so each fits in one network packet.
func _send_positions() -> void:
	if Net.ready_peers.size() < 2:
		return
	var numbers := PackedInt32Array()
	var positions := PackedVector3Array()
	var yaws := PackedFloat32Array()
	for child: Node in get_children():
		var zombie := child as Zombie
		if zombie != null and zombie.is_alive():
			numbers.append(int(String(zombie.name).trim_prefix("Z")))
			positions.append(zombie.position)
			yaws.append(zombie.rotation.y)
			if numbers.size() >= BATCH:
				Net.send_ready(self, &"_receive_positions", [numbers, positions, yaws])
				numbers = PackedInt32Array()
				positions = PackedVector3Array()
				yaws = PackedFloat32Array()
	if numbers.is_empty():
		return
	Net.send_ready(self, &"_receive_positions", [numbers, positions, yaws])


# --- Messages from the other machines, run on the host ---------------------

## A client's shot hit zombie `number`. Only the fact is sent; the host
## judges it in host_apply_hit. Ignored if that zombie has already gone, which
## happens whenever two players shoot the same one.
@rpc("any_peer", "call_remote", "reliable")
func _request_hit(number: int) -> void:
	if not multiplayer.is_server():
		return
	host_apply_hit(multiplayer.get_remote_sender_id(), number)


## Host: checks one client hit on zombie `number` and applies it. Returns true
## when it was applied. Same rules as Barricade.host_apply_hit: a living
## player node for the sender, a living zombie, the weapon's range (measured
## from the shooter's weapon to the zombie), the sender's shared token bucket
## and, for a gun, a round of the host's count (HitRules.pay_for_hit);
## the damage is that of the weapon the sender has in hand, as a bullet (as
## melee for a blade, whose range is its reach). A hit the zombie's Health
## does not take (Health.takes) is refused, after it has spent its token.
## Public so tests can call it without a network. `now_msec` is the clock the
## rate is judged by (-1: now).
func host_apply_hit(sender: int, number: int, now_msec: int = -1) -> bool:
	if not multiplayer.is_server() or not is_inside_tree():
		return false
	var zombie := get_node_or_null("Z%d" % number) as Zombie
	if zombie == null or not zombie.is_alive() or zombie.is_queued_for_deletion():
		return false
	var shooter: Player = HitRules.shooter_of(get_tree(), sender)
	if shooter == null:
		return false
	var data: WeaponData = shooter.weapon.data
	if shooter.weapon.global_position.distance_to(zombie.global_position) > data.max_range + HitRules.RANGE_SLACK:
		return false
	if not HitRules.pay_for_hit(shooter, Time.get_ticks_msec() if now_msec < 0 else now_msec):
		return false
	# A zombie that does not take this kind of hit refuses it, but the attempt
	# has cost its token (and, for a gun, its round) already: probing costs
	# the same as shooting.
	var kind: StringName = Health.KIND_MELEE if data.melee else Health.KIND_BULLET
	var health: Health = Health.find_on(zombie)
	if not health.takes(kind):
		return false
	health.apply_damage(data.damage, shooter, kind)
	return true


# --- Messages from the host, run on the other machines ---------------------

@rpc("authority", "call_remote", "reliable")
func _receive_spawn(number: int, at: Vector3) -> void:
	if has_node("Z%d" % number):
		return
	var zombie: Zombie = _create(number, at, true)
	if zombie != null:
		zombie_spawned.emit(zombie)


@rpc("authority", "call_remote", "unreliable_ordered", 1)
func _receive_positions(numbers: PackedInt32Array, positions: PackedVector3Array, yaws: PackedFloat32Array) -> void:
	if positions.size() != numbers.size() or yaws.size() != numbers.size():
		return
	for i in numbers.size():
		var zombie := get_node_or_null("Z%d" % numbers[i]) as Zombie
		if zombie != null:
			zombie.set_network_state(positions[i], yaws[i])


@rpc("authority", "call_remote", "reliable")
func _receive_kills(count: int) -> void:
	kills = count
	kills_changed.emit(kills)


@rpc("authority", "call_remote", "reliable")
func _receive_clear() -> void:
	_clear_here()
