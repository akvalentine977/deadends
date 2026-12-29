extends Node
## Net -- autoload that owns the network session: playing alone, hosting, or
## joining someone else's game.
##
## Purpose: one place that opens and closes the connection and says who is in
## the game. The rest of the code never touches ENet (the network library
## Godot ships); it asks Net whether this machine is the host and uses
## send_ready() to reach the other players.
## Model: one player hosts and that machine decides everything about the world
## (zombies, health, kills, restarts). Each machine decides only its own
## player's movement and aim, so moving never waits on the network. Playing
## alone is the same code with nobody else connected.
## Side effects: host() opens a UDP port on this machine (default 24565) for up
## to three other players; join() opens an outgoing connection. leave() closes
## either. Nothing is written to disk and nothing is contacted except the
## address given to join().
## Joining: the host answers a new connection with a welcome carrying the
## level kind, the run's first seed, the section being played, how many
## sections the run has and the difficulty level (`difficulty`); the joiner
## works the map seed (the number every
## machine builds the same map from) out of the first two (Sections.section_seed),
## and only then loads the level. Every joiner is welcomed so, a late one too,
## so the difficulty needs no other message: it never changes in a session.
## Slots: a game has `party_size` places (1 to 4) out of the four named ones
## (SLOT_NAMES): the host's own, then the others in order (`slots_in_play`). `slot_owner` says which machine plays each; 0 is nobody,
## which the level fills with a bot when `bots` is on. The host takes its
## place at once. A joiner is offered the places nobody plays in its welcome,
## picks one (choose_slot; by itself when `auto_slot` is on) and the host
## confirms or offers again; only then does the joiner load the level, where
## it takes over that place's bot. With no place free it is told the game is
## full. A machine that leaves gives its place back.
## Runs and sections: a run is `section_count` sections (scripts/sections.gd).
## This node only holds which section is being played; scripts/main.gd decides
## when one is complete and tells the other machines to load the next.
## Scope: private games by address only. No matchmaking, no dedicated server,
## no cheat protection. The names are fixed placeholders.

const DEFAULT_PORT: int = 24565
const MAX_PLAYERS: int = 4
## Seconds join() waits for the host to answer before giving up.
const JOIN_TIMEOUT: float = 8.0
## Message channels besides the default one. Zombie positions travel on
## channel 1 so a late player update is never thrown away because a zombie
## update overtook it, or the other way round.
const EXTRA_CHANNELS: int = 1
## How long a silent machine is waited for before it counts as gone, in
## milliseconds: ENet's (the network library's) shortest and longest wait.
## Its defaults (5 s and 30 s) left a vanished player standing frozen while
## zombies hit it. A machine that stalls longer than this, for example while
## loading a level, is dropped, so level loading must stay quicker than it.
const PEER_TIMEOUT_MIN_MS: int = 2000
const PEER_TIMEOUT_MAX_MS: int = 3000
## Seconds a refused machine is given to leave by itself before it is cut off.
const REFUSAL_GRACE: float = 2.0
const GAME_FULL_REASON: String = "The game is full"
## The name of each place in a game, by slot number. Placeholders.
const SLOT_NAMES: Array[String] = ["Anthony", "Jeff", "Lynette", "Jessica"]
## In `slot_owner`: nobody plays this place.
const NOBODY: int = 0

enum Mode { NONE, SOLO, HOST, CLIENT }
## Which level a session plays in: the generated city, or the one grey room
## the game began with, which the tests still use.
enum Level { ROOM, CITY }

## Emitted when a game is ready to load its level: at once for solo and host,
## and for a client when the host's welcome (with the map seed) arrives.
signal session_started
## Emitted when the session is over or a join attempt failed. `reason` is a
## sentence for the menu to show; it is empty when the player chose to leave.
signal session_ended(reason: String)
## Another machine joined or left. Emitted on every machine in the game.
signal peer_joined(id: int)
signal peer_left(id: int)
## On a joining machine with `auto_slot` off: the host offers these places
## (slot numbers); answer with choose_slot(). Emitted again, with what is
## left, when the choice had just been taken by someone else.
signal slot_choice_needed(offered: PackedInt32Array)

var mode: Mode = Mode.NONE
## True from join() until the host answers or the attempt fails.
var is_connecting: bool = false
## The sentence from the last session_ended, for the menu to show on return.
var last_end_reason: String = ""
## Host only: the machines whose level has finished loading, this one first.
## Only these are sent world updates, so a machine that is still loading never
## receives a message for a node it has not created yet.
var ready_peers: Array[int] = [1]
## Start-up arguments (--host, --join=...) are acted on once per run.
var launch_arguments_used: bool = false
## The number the level is built from. Every machine in a session holds the
## same one: the host (or solo player) picks it, a client is sent it in the
## welcome before it loads the level. 0 only before a session starts.
var map_seed: int = 0
## When not 0, the next solo or hosted game uses this seed instead of a
## random one (--seed=N, and tests that need the same map every run).
var forced_seed: int = 0
## The level this session plays in, the same on every machine (a client is
## sent it in the welcome). ROOM until a session starts, so a test that loads
## the level scene directly gets the room.
var level: Level = Level.ROOM
## The level the next solo or hosted game uses (--level=room, and tests).
var next_level: Level = Level.CITY
## The seed the run began with (the first section's map seed). The same on
## every machine; map_seed is worked out from it and `section`.
var run_seed: int = 0
## The section being played, 0 for the first. The same on every machine.
var section: int = 0
## How many sections this run has. The host's, sent to everyone in the welcome.
var section_count: int = Sections.DEFAULT_COUNT
## When not 0, the next solo or hosted game has this many sections instead of
## Sections.DEFAULT_COUNT (--sections=N, and tests). Already clamped.
var forced_sections: int = 0
## The difficulty level this session plays (a Difficulties.Level, or
## Difficulties.BASELINE: none named, the game as it was), the same on every
## machine: the host's, sent in the welcome before a joiner loads, and never
## changed while the session lasts (a restart, a new section or run keeps
## it). A client's own --difficulty is not used. BASELINE until a session starts.
var difficulty: int = Difficulties.BASELINE
## The level the next solo or hosted game plays (--difficulty=NAME, and
## tests). BASELINE when none was named, which every network test relies on.
var next_difficulty: int = Difficulties.BASELINE
## Host: the test room (Level.ROOM) lays a med kit and an ammunition pile in
## front of the start (scripts/pickups.gd ROOM_PLACES) when true
## (--room-pickups, tests and looking); false: none, as it always was. The
## city lays the difficulty level's. Joiners are sent the pickups themselves.
var room_pickups: bool = false

## How many places this game has, 1 to MAX_PLAYERS. The host's; a client is
## not told (it only ever needs its own place).
var party_size: int = MAX_PLAYERS
## Host: true when a place nobody plays is filled with a bot.
var bots: bool = false
## The next solo or hosted game has this many places, the empty ones filled
## with bots (the menu's player count, --players=N). 0: four places and no
## bots, which is what the tests and plain --host get.
var next_party_size: int = 0
## The place this machine's own player wants: the host's and solo player's
## choice, and a joiner's when `auto_slot` is on (taken if offered, else the
## first offered).
var wanted_slot: int = 0
## The weapon this machine's own player starts with IN HAND (a
## Weapons.Kind): the launch argument --weapon=NAME, else what scripts/boot.gd
## chooses (the primary; the pistol here, which is what the tests get).
var wanted_weapon: int = 0
## What it carries in each place when that place is not the one in hand:
## --primary=NAME and --secondary=NAME.
var wanted_primary: int = Weapons.Kind.RIFLE
var wanted_secondary: int = Weapons.Kind.PISTOL
## The place this machine's own player has, or -1 before it has one.
var my_slot: int = -1


## What this machine's own player carries in the place that is not in hand.
func wanted_other() -> int:
	var asked: int = wanted_secondary if Weapons.carry_of(wanted_weapon) == Weapons.Carry.PRIMARY else wanted_primary
	return Weapons.other_kind_for(wanted_weapon, asked)
## Host: the slot numbers this game uses, in order; `party_size` of them.
var slots_in_play: Array[int] = [0, 1, 2, 3]
## Host: which machine plays each place, by slot number (NOBODY: none).
var slot_owner: Array[int] = [NOBODY, NOBODY, NOBODY, NOBODY]
## Joining: true picks a place without asking (launch arguments, tests);
## false emits slot_choice_needed and waits for choose_slot() (the menu).
var auto_slot: bool = true
## True on a joining machine between the host's welcome and its place being confirmed.
var is_choosing: bool = false

var _join_time_left: float = 0.0
## Host only: machines turned away because the game was full. They get no
## peer_joined or peer_left, and are cut off shortly after being told.
var _refused: Array[int] = []


func _ready() -> void:
	# Keep counting the join timeout and handling network events while paused.
	process_mode = Node.PROCESS_MODE_ALWAYS
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)


func _process(delta: float) -> void:
	if is_connecting:
		_join_time_left -= delta
		if _join_time_left <= 0.0:
			_end_session("No answer from the host")


## True on the machine that decides the world: the host, or a solo player.
func is_host() -> bool:
	return multiplayer.is_server()


## This machine's id in the session. The host, and a solo player, is always 1.
func local_id() -> int:
	return multiplayer.get_unique_id()


## Starts a game with nobody else in it.
func start_solo() -> void:
	_close_peer()
	mode = Mode.SOLO
	ready_peers = [1]
	_start_party()
	_start_run()
	level = next_level
	difficulty = Difficulties.valid(next_difficulty)
	session_started.emit()


## Starts a game other players can join on `port`. Returns OK, or the error
## (for example when the port is already in use).
func host(port: int = DEFAULT_PORT) -> Error:
	_close_peer()
	var peer := ENetMultiplayerPeer.new()
	# One connection more than the game has room for, so a fifth player is
	# let in far enough to be told why it cannot stay.
	var error: Error = peer.create_server(port, MAX_PLAYERS, EXTRA_CHANNELS)
	if error != OK:
		return error
	multiplayer.multiplayer_peer = peer
	mode = Mode.HOST
	ready_peers = [1]
	_start_party()
	_start_run()
	level = next_level
	difficulty = Difficulties.valid(next_difficulty)
	session_started.emit()
	return OK


## Starts connecting to a host. session_started follows if it answers,
## session_ended if it does not. Returns an error only when the attempt could
## not even begin.
func join(address: String, port: int = DEFAULT_PORT) -> Error:
	_close_peer()
	var peer := ENetMultiplayerPeer.new()
	var error: Error = peer.create_client(address, port, EXTRA_CHANNELS)
	if error != OK:
		return error
	multiplayer.multiplayer_peer = peer
	mode = Mode.CLIENT
	is_connecting = true
	_join_time_left = JOIN_TIMEOUT
	return OK


## The id of the bot that plays place `slot`: below zero, which no machine's
## network id is.
static func bot_id(slot: int) -> int:
	return -(slot + 1)


## The name of place `slot`, or "" when there is no such place.
static func slot_name(slot: int) -> String:
	return SLOT_NAMES[slot] if slot >= 0 and slot < SLOT_NAMES.size() else ""


## The slot number of the place called `name` (any letter case), or -1.
static func slot_named(name: String) -> int:
	for slot: int in SLOT_NAMES.size():
		if SLOT_NAMES[slot].to_lower() == name.strip_edges().to_lower():
			return slot
	return -1


## Host: the place machine `id` plays, or -1.
func slot_of(id: int) -> int:
	return slot_owner.find(id) if id != NOBODY else -1


## Host: the places of this game nobody plays, in order.
func free_slots() -> PackedInt32Array:
	var result := PackedInt32Array()
	for slot: int in slots_in_play:
		if slot_owner[slot] == NOBODY:
			result.append(slot)
	return result


## Joining: asks the host for place `slot`, one of those it offered. The
## level loads when the host confirms; slot_choice_needed comes again if
## someone else had just taken it.
func choose_slot(slot: int) -> void:
	if mode == Mode.CLIENT and is_choosing:
		_request_slot.rpc_id(1, slot)


## Leaves the session by the player's own choice.
func leave() -> void:
	_end_session("")


## Host only. Calls `method` on the same node on every other machine whose
## level is loaded, except the ids in `skip`. It never calls the local node:
## the caller has already done the local work. The method must be an @rpc
## function. Does nothing on a client or when alone.
func send_ready(node: Node, method: StringName, arguments: Array = [], skip: Array[int] = []) -> void:
	if not multiplayer.is_server() or not node.is_inside_tree():
		return
	var me: int = multiplayer.get_unique_id()
	for peer: int in ready_peers:
		if peer == me or skip.has(peer):
			continue
		var call_arguments: Array = [peer, method]
		call_arguments.append_array(arguments)
		node.callv(&"rpc_id", call_arguments)


## Host (or solo) only: a new run from its first section, on a new seed (the
## forced one again under --seed, so the same run comes back). The level
## tells the other machines.
func new_run() -> void:
	begin_section(_pick_seed(), 0, section_count)


## Sets which section of which run is being played, and the map seed that
## follows from them. The host calls it when a section starts; a client when
## the host says so.
func begin_section(first_seed: int, section_number: int, count: int) -> void:
	run_seed = first_seed
	section = maxi(section_number, 0)
	section_count = Sections.clamp_count(count)
	map_seed = Sections.section_seed(run_seed, section)


## Host or solo: the places of a new game, and this machine's own.
func _start_party() -> void:
	bots = next_party_size > 0
	party_size = clampi(next_party_size, 1, MAX_PLAYERS) if bots else MAX_PLAYERS
	slot_owner = [NOBODY, NOBODY, NOBODY, NOBODY]
	my_slot = wanted_slot if wanted_slot >= 0 and wanted_slot < SLOT_NAMES.size() else 0
	slot_owner[my_slot] = multiplayer.get_unique_id()
	# This machine's own place, then the others in order, up to the party's size.
	slots_in_play = [my_slot]
	for slot: int in SLOT_NAMES.size():
		if slot != my_slot and slots_in_play.size() < party_size:
			slots_in_play.append(slot)
	slots_in_play.sort()


func _start_run() -> void:
	begin_section(_pick_seed(), 0, forced_sections if forced_sections != 0 else Sections.DEFAULT_COUNT)


func _close_peer() -> void:
	is_connecting = false
	is_choosing = false
	my_slot = -1
	var peer: MultiplayerPeer = multiplayer.multiplayer_peer
	if peer != null and not (peer is OfflineMultiplayerPeer):
		peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	ready_peers = [1]
	_refused.clear()
	mode = Mode.NONE


func _end_session(reason: String) -> void:
	_close_peer()
	last_end_reason = reason
	session_ended.emit(reason)


## A seed that is never 0, so 0 can mean "none yet".
func _pick_seed() -> int:
	if forced_seed != 0:
		return forced_seed
	return randi_range(1, 2147483647)


## Shortens how long ENet waits on machine `id` before calling it gone.
func _shorten_timeout(id: int) -> void:
	var enet := multiplayer.multiplayer_peer as ENetMultiplayerPeer
	if enet == null:
		return
	var link: ENetPacketPeer = enet.get_peer(id)
	if link != null:
		link.set_timeout(32, PEER_TIMEOUT_MIN_MS, PEER_TIMEOUT_MAX_MS)


func _on_peer_connected(id: int) -> void:
	if not multiplayer.is_server():
		# On a client the only peer is the host, which already counts as joined.
		peer_joined.emit(id)
		return
	_shorten_timeout(id)
	var offered: PackedInt32Array = free_slots()
	if offered.is_empty():
		_refuse(id)
		return
	_receive_welcome.rpc_id(id, run_seed, section, section_count, int(level), offered, difficulty)
	peer_joined.emit(id)


## Host: turns machine `id` away because every place is played.
func _refuse(id: int) -> void:
	if not _refused.has(id):
		_refused.append(id)
	_receive_refusal.rpc_id(id, GAME_FULL_REASON)
	# The refused machine leaves by itself on the message; this is in case
	# it never arrives.
	get_tree().create_timer(REFUSAL_GRACE).timeout.connect(func() -> void:
		if _refused.has(id) and multiplayer.multiplayer_peer is ENetMultiplayerPeer:
			(multiplayer.multiplayer_peer as ENetMultiplayerPeer).disconnect_peer(id))


func _on_peer_disconnected(id: int) -> void:
	if _refused.has(id):
		_refused.erase(id)
		return
	ready_peers.erase(id)
	# Its place is free again. The level, told next, puts a bot back in it.
	var slot: int = slot_of(id)
	if slot >= 0:
		slot_owner[slot] = NOBODY
	peer_left.emit(id)


func _on_connected_to_server() -> void:
	# Still connecting until the host's welcome says which map to build.
	_shorten_timeout(1)


## Runs on a client: the host has let it in and offers the places in
## `offered`. The level loads once one of them is confirmed. `level_difficulty`
## is the host's difficulty level, which this machine plays whatever it was
## started with.
@rpc("authority", "call_remote", "reliable")
func _receive_welcome(first_seed: int, section_number: int, count: int, level_kind: int, offered: PackedInt32Array, level_difficulty: int = Difficulties.BASELINE) -> void:
	if mode != Mode.CLIENT or not is_connecting:
		return
	is_connecting = false
	begin_section(first_seed, section_number, count)
	level = Level.CITY if level_kind == Level.CITY else Level.ROOM
	difficulty = Difficulties.valid(level_difficulty)
	is_choosing = true
	_offer(offered)


## Joining: picks from `offered` by itself, or asks whoever listens.
func _offer(offered: PackedInt32Array) -> void:
	if offered.is_empty():
		_end_session(GAME_FULL_REASON)
	elif auto_slot:
		choose_slot(wanted_slot if offered.has(wanted_slot) else offered[0])
	else:
		slot_choice_needed.emit(offered)


## Runs on the host: a joining machine asks for place `slot`.
@rpc("any_peer", "call_remote", "reliable")
func _request_slot(slot: int) -> void:
	if not multiplayer.is_server():
		return
	var id: int = multiplayer.get_remote_sender_id()
	if _refused.has(id) or slot_of(id) >= 0:
		return
	if slots_in_play.has(slot) and slot_owner[slot] == NOBODY:
		slot_owner[slot] = id
		_receive_slot.rpc_id(id, slot)
		return
	# Taken a moment ago, or never offered: say what is left, if anything.
	var offered: PackedInt32Array = free_slots()
	if offered.is_empty():
		_refuse(id)
	else:
		_receive_slot_refused.rpc_id(id, offered)


## Runs on a client: the host confirms its place. Loads the level from here.
@rpc("authority", "call_remote", "reliable")
func _receive_slot(slot: int) -> void:
	if mode != Mode.CLIENT or not is_choosing:
		return
	is_choosing = false
	my_slot = slot
	session_started.emit()


## Runs on a client: the place it asked for is not to be had; these are.
@rpc("authority", "call_remote", "reliable")
func _receive_slot_refused(offered: PackedInt32Array) -> void:
	if mode == Mode.CLIENT and is_choosing:
		_offer(offered)


## Runs on a client the host turned away.
@rpc("authority", "call_remote", "reliable")
func _receive_refusal(reason: String) -> void:
	if mode == Mode.CLIENT:
		_end_session(reason)


func _on_connection_failed() -> void:
	_end_session("Could not connect to the host")


func _on_server_disconnected() -> void:
	_end_session("The host ended the game")
