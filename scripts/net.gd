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
## level kind, the weapon kind, the run's first seed, the section being played and how many
## sections the run has; the joiner works the map seed (the number every
## machine builds the same map from) out of the first two (Sections.section_seed),
## and only then loads the level. A fifth player is told the game is full.
## Runs and sections: a run is `section_count` sections (scripts/sections.gd).
## This node only holds which section is being played; scripts/main.gd decides
## when one is complete and tells the other machines to load the next.
## Scope: private games by address only. No matchmaking, no dedicated server,
## no cheat protection, no player names yet.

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
const GAME_FULL_REASON: String = "The game is full"

enum Mode { NONE, SOLO, HOST, CLIENT }
## Which level a session plays in: the generated city, or the one grey room
## the game began with, which the tests still use.
enum Level { ROOM, CITY }
## Which gun every player in a session carries (no inventory yet: one setting
## the host chooses, D17 in the plan is still open). Index = WEAPON_PATHS index.
enum WeaponKind { PISTOL, SHOTGUN }
## The WeaponData file of each WeaponKind.
const WEAPON_PATHS: Array[String] = [
	"res://data/weapons/pistol.tres",
	"res://data/weapons/shotgun.tres",
]

## Emitted when a game is ready to load its level: at once for solo and host,
## and for a client when the host's welcome (with the map seed) arrives.
signal session_started
## Emitted when the session is over or a join attempt failed. `reason` is a
## sentence for the menu to show; it is empty when the player chose to leave.
signal session_ended(reason: String)
## Another machine joined or left. Emitted on every machine in the game.
signal peer_joined(id: int)
signal peer_left(id: int)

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
## The gun this session gives every player, the same on every machine (a client
## is sent it in the welcome). PISTOL until a session starts, so a test that
## loads the level scene directly gets the pistol.
var weapon_kind: WeaponKind = WeaponKind.PISTOL
## The gun the next solo or hosted game uses (--weapon=shotgun, and tests).
var next_weapon_kind: WeaponKind = WeaponKind.PISTOL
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
	_start_run()
	level = next_level
	weapon_kind = next_weapon_kind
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
	_start_run()
	level = next_level
	weapon_kind = next_weapon_kind
	session_started.emit()
	return OK


## The WeaponData every player carries in this session (the Player node gives it
## to its Weapon when it enters the tree). Loaded files are shared, as the
## scene's own pistol resource is.
func weapon_data() -> WeaponData:
	return load(WEAPON_PATHS[weapon_kind]) as WeaponData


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


func _start_run() -> void:
	begin_section(_pick_seed(), 0, forced_sections if forced_sections != 0 else Sections.DEFAULT_COUNT)


func _close_peer() -> void:
	is_connecting = false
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
	var playing: int = multiplayer.get_peers().size() - _refused.size()
	if playing > MAX_PLAYERS - 1:
		_refused.append(id)
		_receive_refusal.rpc_id(id, GAME_FULL_REASON)
		# The refused machine leaves by itself on the message; this is in case
		# it never arrives.
		get_tree().create_timer(2.0).timeout.connect(func() -> void:
			if _refused.has(id) and multiplayer.multiplayer_peer is ENetMultiplayerPeer:
				(multiplayer.multiplayer_peer as ENetMultiplayerPeer).disconnect_peer(id))
		return
	_receive_welcome.rpc_id(id, run_seed, section, section_count, int(level), int(weapon_kind))
	peer_joined.emit(id)


func _on_peer_disconnected(id: int) -> void:
	if _refused.has(id):
		_refused.erase(id)
		return
	ready_peers.erase(id)
	peer_left.emit(id)


func _on_connected_to_server() -> void:
	# Still connecting until the host's welcome says which map to build.
	_shorten_timeout(1)


## Runs on a client: the host has let it in. Loads the level from here.
@rpc("authority", "call_remote", "reliable")
func _receive_welcome(first_seed: int, section_number: int, count: int, level_kind: int, weapon_kind_index: int) -> void:
	if mode != Mode.CLIENT or not is_connecting:
		return
	is_connecting = false
	begin_section(first_seed, section_number, count)
	level = Level.CITY if level_kind == Level.CITY else Level.ROOM
	# An index this build does not know falls back to the pistol.
	weapon_kind = WeaponKind.SHOTGUN if weapon_kind_index == WeaponKind.SHOTGUN else WeaponKind.PISTOL
	session_started.emit()


## Runs on a client the host turned away.
@rpc("authority", "call_remote", "reliable")
func _receive_refusal(reason: String) -> void:
	if mode == Mode.CLIENT:
		_end_session(reason)


func _on_connection_failed() -> void:
	_end_session("Could not connect to the host")


func _on_server_disconnected() -> void:
	_end_session("The host ended the game")
