class_name StatusBoard
extends Node
## StatusBoard -- keeps a PlayerStatus (scripts/player_status.gd) for every
## player on this machine, and carries each player's rounds and med kits from
## the host to every machine.
##
## Purpose: the data behind the status blocks of the other players (the HUD's
## column, scripts/status_block.gd), and later a headset's. Main adds it as
## Main/StatusBoard (the same node path on every machine) and gives it
## `players`, a function returning every Player in the game.
## What is read where: health, maximum, down, dead, the bleed-out left and
## the protection come from each Player's Health, which every machine already
## has (scripts/health.gd); the place's name from Net.slot_name; the weapon
## kinds and the one in hand from the Player (both known everywhere). Rounds
## and med kits: the HOST's copies are the truth (scripts/player.gd), so the
## host reads its own counts (for a client's player: its copy's Weapon nodes,
## READ only, never written: the ammunition bookkeeping is untouched), and
## the owner's machine reads its own instant counts for its own player, as
## the HUD always has. Every other machine is told by the host.
## Networking: the host checks every physics step, for each player, the
## packet [magazine, spare per carried place, med kits]; when it differs
## from the last one sent for that player and at least SEND_STEPS physics
## steps have passed since that send, it sends it to every ready machine but
## the player's owner (_receive_status, reliable, channel 0): so at most one
## message per player per SEND_STEPS, never one per shot, and the last value
## always arrives (reliable delivery, and a change held back by the rate is
## sent as soon as the wait is over, whatever happens next). A late joiner
## is sent every player's packet before its own player is created
## (send_state_to, called by Main on the same ordered channel). A place taken
## over (a person over a bot, a bot over a leaver) is sent at once
## (host_send_now). No client message exists: _receive_status is the host's
## alone and is refused from anyone else.
## Side effects: emits each PlayerStatus's status_changed; sends the message
## above. Writes nothing to any Player.
## Scope: up to four players; the items are med kits only.

## Physics steps (0.25 s at 60 a second) at least between two status messages
## about one player. First guess, cheap to change: a full automatic magazine
## (3 s) then costs about a dozen messages instead of thirty.
const SEND_STEPS: int = 15
## How many numbers a status message carries: magazine and spare for each of
## the two carried places, then the med kits.
const PACKET_SIZE: int = 5
## The most blocks a screen shows (four places, less its own).
const MAX_OTHERS: int = 3

## Returns every Player in the game (Main.all_players). Set by Main.
var players: Callable = Callable()
## Host: how many status messages it has sent about each player, by id (a
## test reads it; one message to several machines counts once).
var sends_of: Dictionary = {}

## Each player's PlayerStatus, by the Player node's instance id.
var _statuses: Dictionary = {}
## Not the host: the last packet the host sent about each player, by id.
var _told: Dictionary = {}
## Host: the last packet sent about each player, and the physics step from
## which the next may go, by id.
var _sent: Dictionary = {}
var _next_send: Dictionary = {}


func _physics_process(_delta: float) -> void:
	for one: Player in _all():
		status_of(one)
		if multiplayer.is_server():
			_send_if_due(one)


## The PlayerStatus of `one`, brought up to date now (status_changed if
## anything changed). Made the first time it is asked for.
func status_of(one: Player) -> PlayerStatus:
	var key: int = one.get_instance_id()
	var status: PlayerStatus = _statuses.get(key)
	if status == null:
		status = PlayerStatus.new()
		_statuses[key] = status
		one.tree_exiting.connect(_forget.bind(key, one.peer_id), CONNECT_ONE_SHOT)
	_fill(status, one)
	status.commit()
	return status


## The statuses of the players other than `own` (the screen's own player, or
## null), in slot order, at most MAX_OTHERS: what the HUD's column shows.
func others_for(own: Player) -> Array[PlayerStatus]:
	var others: Array[Player] = []
	for one: Player in _all():
		if one != own:
			others.append(one)
	others.sort_custom(func(a: Player, b: Player) -> bool: return a.slot < b.slot)
	var result: Array[PlayerStatus] = []
	for one: Player in others.slice(0, MAX_OTHERS):
		result.append(status_of(one))
	return result


## Host: the packet of `one` now, [magazine, spare per carried place, med
## kits], from the host's own counts.
static func packet_of(one: Player) -> PackedInt32Array:
	var packet := PackedInt32Array()
	for gun: Weapon in one.guns:
		packet.append(gun.in_magazine if gun != null else 0)
		packet.append(gun.in_reserve if gun != null else 0)
	packet.append(one.med_kits)
	return packet


## Host: sends every player's packet to machine `peer`, which has just asked
## for the world (before the message that creates its own player).
func send_state_to(peer: int) -> void:
	if not multiplayer.is_server() or peer == multiplayer.get_unique_id():
		return
	for one: Player in _all():
		if one.peer_id != peer:
			_receive_status.rpc_id(peer, one.peer_id, packet_of(one))


## Host: sends `one`'s packet now, whatever the rate (a place just taken over,
## so the others never show the old occupant's numbers for the new one).
func host_send_now(one: Player) -> void:
	if multiplayer.is_server() and one != null and one.is_inside_tree():
		_send(one, packet_of(one))


func _send_if_due(one: Player) -> void:
	var packet: PackedInt32Array = packet_of(one)
	if (_sent.has(one.peer_id) and _sent[one.peer_id] == packet) or Engine.get_physics_frames() < int(_next_send.get(one.peer_id, 0)):
		return
	_send(one, packet)


func _send(one: Player, packet: PackedInt32Array) -> void:
	_sent[one.peer_id] = packet
	_next_send[one.peer_id] = Engine.get_physics_frames() + SEND_STEPS
	sends_of[one.peer_id] = int(sends_of.get(one.peer_id, 0)) + 1
	# The owner counts its own rounds at once and is corrected by the host's
	# own path (Player._receive_ammo): it is not sent this.
	var skip: Array[int] = []
	if not one.is_bot():
		skip.append(one.peer_id)
	Net.send_ready(self, &"_receive_status", [one.peer_id, packet], skip)


## Runs on every machine but the host: the host's rounds and med kits of
## player `id`. Refused from anyone but the host (a client's forged call,
## sent straight or passed on through the host, changes nothing).
@rpc("authority", "call_remote", "reliable")
func _receive_status(id: int, packet: PackedInt32Array) -> void:
	if multiplayer.is_server() or multiplayer.get_remote_sender_id() != 1 or packet.size() != PACKET_SIZE:
		return
	_told[id] = packet


func _all() -> Array[Player]:
	if not players.is_valid():
		return []
	return players.call()


## A player left the tree: its status and what was known of it go, so a
## later player with the same id (a bot back in its place) starts afresh.
func _forget(key: int, id: int) -> void:
	_statuses.erase(key)
	_told.erase(id)
	_sent.erase(id)
	_next_send.erase(id)


func _fill(status: PlayerStatus, one: Player) -> void:
	var health: Health = one.health
	status.peer_id = one.peer_id
	status.slot = one.slot
	status.name = Net.slot_name(one.slot)
	status.health = health.health
	status.max_health = health.max_health
	status.dead = health.is_dead
	status.down = health.is_down and not health.is_dead
	status.protected = health.is_protected()
	if status.dead:
		status.bleed_fraction = 0.0
	elif status.down and health.down_rules != null and health.down_rules.bleed_out_steps() > 0:
		status.bleed_fraction = clampf(float(health.bleed_steps_left) / float(health.down_rules.bleed_out_steps()), 0.0, 1.0)
	else:
		status.bleed_fraction = 1.0
	status.in_hand = one.held
	var own_counts: bool = multiplayer.is_server() or one.is_own()
	var told: PackedInt32Array = _told.get(one.peer_id, PackedInt32Array())
	for carry: int in one.guns.size():
		var gun: Weapon = one.guns[carry]
		status.kinds[carry] = Weapons.kind_of(gun.data) if gun != null else -1
		if gun == null or gun.data == null or gun.data.melee:
			status.magazines[carry] = PlayerStatus.NO_ROUNDS
			status.spares[carry] = PlayerStatus.NO_ROUNDS
		elif own_counts:
			status.magazines[carry] = gun.in_magazine
			status.spares[carry] = gun.in_reserve
		elif told.size() == PACKET_SIZE:
			status.magazines[carry] = told[carry * 2]
			status.spares[carry] = told[carry * 2 + 1]
		else:
			status.magazines[carry] = PlayerStatus.UNKNOWN
			status.spares[carry] = PlayerStatus.UNKNOWN
	if own_counts:
		status.med_kits = one.med_kits
	else:
		status.med_kits = told[PACKET_SIZE - 1] if told.size() == PACKET_SIZE else 0
