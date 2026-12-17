extends Node3D
## Main -- the level: a city generated from the map seed (or the one grey
## room the game began with), up to four players, and waves of zombies that
## keep growing until everyone is dead.
##
## Purpose: builds the level in code, creates one Player per person in the
## game, starts the zombie spawner and wires the local player to the HUD.
## Which level is Net.level: CITY makes a CityPlan from the seed and has
## CityBuilder turn it into boxes; ROOM builds the fixed test room (floor,
## four walls, a few crates), which the tests use. It also runs the round: when every
## player is dead the host can press Enter to start again.
## Networking: the host decides who exists. Every machine knows the map seed
## before this scene loads (Net.map_seed, sent in the host's welcome), builds
## the level from it, and only then asks the host for the world
## (request_world); the host answers
## with every player and zombie already there, then tells everyone to create
## the newcomer's player. When a machine leaves, the host removes its player.
## Barricades: a newcomer is sent every barricade's health with the rest of the
## world, and a round restart mends them all on every machine.
## Side effects: adds all of those as child nodes, sends the messages above,
## and returns to the menu scene when the session ends. Writes no files.
## Scope: one level per session, built once. Reaching the city's finish
## square does nothing yet; the rules are still waves until everyone is dead.

const PLAYER_SCENE: PackedScene = preload("res://scenes/player.tscn")
const ZOMBIE_SCENE: PackedScene = preload("res://scenes/zombie.tscn")
const MENU_SCENE_PATH: String = "res://scenes/menu.tscn"

## Inside width and depth of the room, in metres.
const ROOM_SIZE: float = 30.0
const WALL_HEIGHT: float = 4.0
const WALL_THICKNESS: float = 0.5

## Where players start in the test room, one per person, near its middle. Everyone
## starts facing north (-Z); the later ones stand ahead of the first so the
## players can see each other at the start.
const PLAYER_SPAWNS: Array[Vector3] = [
	Vector3(0.0, 0.0, 0.0), Vector3(1.5, 0.0, -2.0),
	Vector3(-1.5, 0.0, -2.0), Vector3(3.0, 0.0, -0.5),
]

## Where zombies appear in the test room: sixteen points round the walls, 2 m
## in from them.
const SPAWN_POINTS: Array[Vector3] = [
	Vector3(-13.0, 0.0, -13.0), Vector3(13.0, 0.0, -13.0),
	Vector3(-13.0, 0.0, 13.0), Vector3(13.0, 0.0, 13.0),
	Vector3(0.0, 0.0, -13.0), Vector3(0.0, 0.0, 13.0),
	Vector3(-13.0, 0.0, 0.0), Vector3(13.0, 0.0, 0.0),
	Vector3(-6.5, 0.0, -13.0), Vector3(6.5, 0.0, -13.0),
	Vector3(-6.5, 0.0, 13.0), Vector3(6.5, 0.0, 13.0),
	Vector3(-13.0, 0.0, -6.5), Vector3(-13.0, 0.0, 6.5),
	Vector3(13.0, 0.0, -6.5), Vector3(13.0, 0.0, 6.5),
]
## Most zombies alive at once. 150 took a third of the time available per
## physics step on `gaming` (measured 2026-12-16); slower PCs need the margin.
const MAX_ZOMBIES: int = 100

## Crates for cover: [centre x, centre z, width, height, depth].
const CRATES: Array[Array] = [
	[4.0, -5.0, 1.4, 1.2, 1.4],
	[-6.0, -3.0, 2.4, 1.0, 1.2],
	[-3.0, 7.0, 1.2, 2.2, 1.2],
	[8.0, 6.0, 3.0, 1.2, 1.2],
	[0.0, -10.0, 1.2, 1.2, 3.0],
]

## The number this level is built from, the same on every machine. The test
## room ignores it.
var map_seed: int = 0
## The generated city, or null in the test room.
var city: CityBuilder
## Where players start in this level, one per person.
var player_spawns: Array[Vector3] = []
## A zombie does not appear within this many metres of a player in the city,
## where streets are long and one appearing close by is in plain view.
const CITY_SPAWN_DISTANCE: float = 20.0
## Nor further than this from the nearest player, when some street square
## is in between: at a zombie's 3.2 m/s, 60 m is under 20 s away in a
## straight line.
const CITY_SPAWN_REACH: float = 60.0
## This machine's own player, once the host has created it. Null until then.
var player: Player
## Parent of every Player node; each is named after its owner's network id.
var players_root: Node3D
var spawner: ZombieSpawner
## Decides when the spawner releases zombies, and how many.
var waves: Waves
var hud: Hud


func _ready() -> void:
	map_seed = Net.map_seed
	add_sky_and_sun()
	var zombie_points: Array[Vector3] = []
	# After the level, the map of where zombies can walk, worked out from it.
	if Net.level == Net.Level.CITY:
		city = CityBuilder.build(self, CityPlan.generate(map_seed))
		player_spawns = city.player_spawns()
		zombie_points = city.zombie_spawn_points()
		LevelNav.bake(self, city.walkable_bounds())
	else:
		build_room()
		player_spawns = PLAYER_SPAWNS.duplicate()
		zombie_points = SPAWN_POINTS.duplicate()
		LevelNav.bake(self)

	players_root = Node3D.new()
	players_root.name = "Players"
	add_child(players_root)

	spawner = ZombieSpawner.new()
	spawner.name = "ZombieSpawner"
	spawner.zombie_scene = ZOMBIE_SCENE
	spawner.spawn_points = zombie_points
	if city != null:
		spawner.min_player_distance = CITY_SPAWN_DISTANCE
		spawner.max_player_distance = CITY_SPAWN_REACH
	spawner.max_alive = MAX_ZOMBIES
	spawner.spawn_jitter = 1.0
	add_child(spawner)

	waves = Waves.new()
	waves.name = "Waves"
	waves.spawner = spawner
	add_child(waves)

	hud = Hud.new()
	hud.name = "Hud"
	add_child(hud)
	hud.set_kills(0)
	spawner.kills_changed.connect(hud.set_kills)
	hud.set_wave(waves.status_text())
	waves.wave_changed.connect(func() -> void: hud.set_wave(waves.status_text()))
	waves.wave_finished.connect(_on_wave_finished)

	Net.peer_left.connect(_on_peer_left)
	Net.session_ended.connect(_on_session_ended)

	if multiplayer.is_server():
		# The host (or a solo player) creates its own player straight away.
		Net.ready_peers = [multiplayer.get_unique_id()]
		_create_player_everywhere(multiplayer.get_unique_id())
	else:
		# Last, so the level is fully built before any world message arrives.
		request_world.rpc_id(1)


## Every Player node in the game, in the order they joined.
func all_players() -> Array[Player]:
	var result: Array[Player] = []
	for child: Node in players_root.get_children():
		var one := child as Player
		if one != null and not one.is_queued_for_deletion():
			result.append(one)
	return result


func anyone_alive() -> bool:
	for one: Player in all_players():
		if one.is_alive():
			return true
	return false


## Every barricade of the city (City/Barricade<n>), in number order; none in
## the test room.
func all_barricades() -> Array[Barricade]:
	var result: Array[Barricade] = []
	var number: int = 0
	while true:
		var one := get_node_or_null("City/Barricade%d" % number) as Barricade
		if one == null:
			break
		result.append(one)
		number += 1
	return result


## Host only: starts a new round. Removes the zombies, zeroes the kills, and
## puts every player back at a start point with full health and ammunition.
func restart_round() -> void:
	if not multiplayer.is_server():
		return
	spawner.reset()
	waves.reset()
	var slot: int = 0
	for one: Player in all_players():
		one.health.reset()
		one.respawn(player_spawns[slot % player_spawns.size()])
		slot += 1
	spawner.enabled = true
	_round_restarted()
	Net.send_ready(self, &"_receive_round_restarted")


## Host only: a wave has been beaten. Anyone who died during it comes back at
## a start point with full health and a full gun, for the next one.
func _on_wave_finished(_finished: int) -> void:
	for one: Player in all_players():
		if not one.is_alive():
			one.health.reset()
			one.respawn(_free_spawn_point())


# --- Players joining and leaving -------------------------------------------

## Runs on the host: a machine has loaded this scene and wants the world.
@rpc("any_peer", "call_remote", "reliable")
func request_world() -> void:
	if not multiplayer.is_server():
		return
	var id: int = multiplayer.get_remote_sender_id()
	if Net.ready_peers.has(id):
		return
	# First what already exists, sent to the newcomer only...
	for one: Player in all_players():
		_receive_player.rpc_id(id, one.peer_id, one.position)
		one.health.send_state_to(id)
	spawner.send_world_to(id)
	waves.send_state_to(id)
	# Barricades too, before the newcomer's own player exists anywhere: the
	# messages share one ordered channel, so on the newcomer a barricade shot
	# down earlier is already gone when its player is created.
	for barricade: Barricade in all_barricades():
		barricade.health.send_state_to(id)
	# ...then the newcomer's own player, created on every machine.
	Net.ready_peers.append(id)
	_create_player_everywhere(id)
	_refresh_round()


## Host only: zombies spawn exactly while somebody is alive. Called whenever
## that can have changed: a death, a join, a player leaving.
func _refresh_round() -> void:
	if multiplayer.is_server():
		spawner.enabled = anyone_alive()


## Host only: creates the player for `id` here and on every ready machine.
func _create_player_everywhere(id: int) -> void:
	var at: Vector3 = _free_spawn_point()
	_create_player(id, at)
	Net.send_ready(self, &"_receive_player", [id, at])


## The first start point with no player standing near it.
func _free_spawn_point() -> Vector3:
	for point: Vector3 in player_spawns:
		var taken: bool = false
		for one: Player in all_players():
			if one.position.distance_to(point) < 1.0:
				taken = true
		if not taken:
			return point
	return player_spawns[all_players().size() % player_spawns.size()]


@rpc("authority", "call_remote", "reliable")
func _receive_player(id: int, at: Vector3) -> void:
	_create_player(id, at)


func _create_player(id: int, at: Vector3) -> void:
	if players_root.has_node(str(id)):
		return
	var one: Player = PLAYER_SCENE.instantiate()
	one.name = str(id)
	one.peer_id = id
	one.position = at
	players_root.add_child(one)
	one.died.connect(_on_any_player_died)
	if one.is_local():
		player = one
		_wire_hud(one)
		if city != null:
			# Look up the street the route takes, not at whatever is north.
			one.rotation.y = city.start_yaw()
	# A dead local player's message depends on whether anyone else is alive.
	_update_death_message()


@rpc("authority", "call_remote", "reliable")
func _receive_player_left(id: int) -> void:
	_remove_player(id)


func _remove_player(id: int) -> void:
	var one: Node = players_root.get_node_or_null(str(id))
	if one != null:
		one.queue_free()
	# The round may now be over, or no longer waiting on that player.
	_refresh_round()
	_update_death_message()


func _on_peer_left(id: int) -> void:
	if multiplayer.is_server():
		_remove_player(id)
		Net.send_ready(self, &"_receive_player_left", [id])


func _on_session_ended(_reason: String) -> void:
	# The host went away, or this player left: back to the menu, which shows why.
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if get_tree().current_scene == self:
		get_tree().change_scene_to_file(MENU_SCENE_PATH)


# --- HUD and the round -------------------------------------------------------

func _wire_hud(local: Player) -> void:
	local.health.health_changed.connect(hud.set_health)
	local.weapon.ammo_changed.connect(hud.set_ammo)
	local.weapon.reload_started.connect(func(_duration: float) -> void: hud.set_reloading(true))
	local.weapon.reload_finished.connect(func() -> void: hud.set_reloading(false))
	# Brought back after a wave, or by a new round: the death message goes.
	local.health.revived.connect(hud.hide_message)
	# The signals above only fire on a change, so show the starting values now.
	hud.set_health(local.health.health, local.health.max_health)
	hud.set_ammo(local.weapon.in_magazine, local.weapon.in_reserve)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("restart") and multiplayer.is_server() \
			and not all_players().is_empty() and not anyone_alive():
		restart_round()


func _on_any_player_died() -> void:
	_refresh_round()
	_update_death_message()


## Shows the right words for a dead local player, or nothing for a live one.
func _update_death_message() -> void:
	if player == null or player.is_alive():
		return
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if anyone_alive():
		hud.show_message("You died\nWaiting for the others to finish the wave")
	elif multiplayer.is_server():
		hud.show_message("You died\nWave %d   Kills: %d\nPress Enter to restart" % [waves.number, spawner.kills])
	else:
		hud.show_message("You died\nWave %d   Kills: %d\nWaiting for the host to restart" % [waves.number, spawner.kills])


@rpc("authority", "call_remote", "reliable")
func _receive_round_restarted() -> void:
	_round_restarted()


func _round_restarted() -> void:
	hud.hide_message()
	hud.set_reloading(false)
	# On the host this resets each barricade's Health, which also tells the
	# other machines; a client mends its own copy as well, so the two messages
	# may arrive in either order.
	for barricade: Barricade in all_barricades():
		barricade.restore()


# --- The level's surroundings, and the test room ----------------------------

## Adds the sky colour and the sun, the same for every level.
func add_sky_and_sun() -> void:
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.45, 0.47, 0.5)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.75, 0.77, 0.8)
	environment.ambient_light_energy = 0.55
	var world_environment := WorldEnvironment.new()
	world_environment.environment = environment
	add_child(world_environment)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55.0, 35.0, 0.0)
	sun.shadow_enabled = true
	add_child(sun)


## Adds the test room's floor, walls and crates.
func build_room() -> void:
	# Floor: a solid slab whose top is at y = 0, with a checked surface so
	# movement is visible against it.
	var floor_body: StaticBody3D = _add_box(
		Vector3(ROOM_SIZE + 2.0, 1.0, ROOM_SIZE + 2.0), Vector3(0.0, -0.5, 0.0), Color(0.4, 0.4, 0.4), false)
	floor_body.name = "Floor"
	var plane := PlaneMesh.new()
	plane.size = Vector2(ROOM_SIZE, ROOM_SIZE)
	plane.material = _checker_material(ROOM_SIZE / 2.0)
	var floor_mesh := MeshInstance3D.new()
	floor_mesh.mesh = plane
	floor_mesh.position = Vector3(0.0, 0.5, 0.0)
	floor_body.add_child(floor_mesh)

	# Walls, each a slightly different grey so the player can tell them apart.
	var half: float = ROOM_SIZE / 2.0 + WALL_THICKNESS / 2.0
	var along := Vector3(ROOM_SIZE + WALL_THICKNESS * 2.0, WALL_HEIGHT, WALL_THICKNESS)
	var across := Vector3(WALL_THICKNESS, WALL_HEIGHT, ROOM_SIZE + WALL_THICKNESS * 2.0)
	_add_box(along, Vector3(0.0, WALL_HEIGHT / 2.0, -half), Color(0.5, 0.5, 0.52)).name = "WallNorth"
	_add_box(along, Vector3(0.0, WALL_HEIGHT / 2.0, half), Color(0.42, 0.42, 0.44)).name = "WallSouth"
	_add_box(across, Vector3(-half, WALL_HEIGHT / 2.0, 0.0), Color(0.46, 0.46, 0.48)).name = "WallWest"
	_add_box(across, Vector3(half, WALL_HEIGHT / 2.0, 0.0), Color(0.54, 0.54, 0.56)).name = "WallEast"

	for crate: Array in CRATES:
		var size := Vector3(crate[2], crate[3], crate[4])
		_add_box(size, Vector3(crate[0], size.y / 2.0, crate[1]), Color(0.55, 0.47, 0.36)).name = "Crate"


## Adds a solid, immovable box on the world layer and returns it.
func _add_box(size: Vector3, at: Vector3, color: Color, with_mesh: bool = true) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := BoxShape3D.new()
	shape.size = size
	var collision := CollisionShape3D.new()
	collision.shape = shape
	body.add_child(collision)
	if with_mesh:
		var material := StandardMaterial3D.new()
		material.albedo_color = color
		var box := BoxMesh.new()
		box.size = size
		box.material = material
		var mesh := MeshInstance3D.new()
		mesh.mesh = box
		body.add_child(mesh)
	body.position = at
	add_child(body, true)
	return body


## A two-tone grey checked material; `repeats` is how many 2x2 blocks span the mesh.
func _checker_material(repeats: float) -> StandardMaterial3D:
	var image := Image.create(2, 2, false, Image.FORMAT_RGB8)
	var light := Color(0.5, 0.5, 0.5)
	var dark := Color(0.4, 0.4, 0.4)
	image.set_pixel(0, 0, light)
	image.set_pixel(1, 1, light)
	image.set_pixel(1, 0, dark)
	image.set_pixel(0, 1, dark)
	var material := StandardMaterial3D.new()
	material.albedo_texture = ImageTexture.create_from_image(image)
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	material.uv1_scale = Vector3(repeats, repeats, 1.0)
	return material
