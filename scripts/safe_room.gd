class_name SafeRoom
extends Node3D
## SafeRoom -- the room at the end of a section, with a door players close
## behind them.
##
## Purpose: a section of a run ends when every living player is inside this
## room and its door is closed (scripts/sections.gd has the rule, scripts/main.gd
## applies it). CityBuilder puts one beyond the north edge of the map, behind a
## doorway in the edge wall at the finish square, as City/SafeRoom. Every
## section after the first also BEGINS in one: City/StartRoom, the same room
## turned round, beyond the south edge wall at the start square, with its door
## closed. To the players the two are one room: they shut the door they came
## in by, the next map loads, and they leave by the other door.
## Two doors: the working one in the front wall (below), and a second on the
## back wall that never opens (BackDoor, a panel on a solid wall). In the room
## that ends a section it stands for the way on; in the room that begins one,
## for the door the players came in by.
## Shape, in this node's own axes: the origin is on the ground in the middle of
## the doorway, on the street side of the edge wall, and the room lies toward
## -Z. The edge wall (FRONT thick) is the room's front; behind it are two side
## walls, a back wall, a floor and a roof, all solid boxes on the world physics
## layer, and a lamp. The door is a slab in the doorway.
## The door: open or closed. Closed it is solid on the world layer, so players
## and zombies stop at it, except for a barred window (WINDOW_* below) that
## is a hole in what is solid: bullets pass through it, bodies do not. Open
## it is not solid and its panel is swung aside. Every door starts closed:
## the players open the one they leave by and the one they arrive at.
## Zombies: the walkable-area map is worked out as if every door were open
## (see passable_for_bake), so zombies come in through an open door and walk
## up to a closed one and pile against it. A zombie cannot hit a player on
## the other side of a closed door (blocks(); scripts/zombie.gd asks).
## Networking: only the host changes the door. A player uses it with use():
## the host applies the rules itself, a client sends `_request_use`, with NO
## figures in it but the section number, and the host checks who sent it (a
## standing player: not down, not dead), that it stands within USE_RANGE of the door, that nobody
## living (a downed player included) stands in the doorway when closing, that the door is not locked, and
## that the last change was not a moment ago. Every machine builds its own
## copy at the same path, and `_receive_closed` sets it. The section number
## rides in both messages, because a new section's room takes the old one's
## path: a message meant for the old map must not move the new door. A late
## joiner is sent the door with the rest of the world (send_state_to).
## Side effects: adds its walls, door, lamp and their meshes as children;
## sends the messages above. Writes no files.
## Scope: one working door, nothing inside it yet (no supplies, no health
## packs, no gun rack: those come with the items). Zombies do not break in.

## Every safe room is in this node group, so a zombie can ask each one.
const GROUP: StringName = &"safe_rooms"

## Emitted on every machine when the door opens or closes.
signal door_changed(closed: bool)

## Inside width (across the doorway) and depth (away from the street), metres.
const WIDTH: float = 10.0
const DEPTH: float = 8.0
## Inside height, and the thickness of the side walls, back wall and roof.
const HEIGHT: float = 4.5
const WALL: float = 0.5
const DOOR_WIDTH: float = 2.4
const DOOR_HEIGHT: float = 2.6
const DOOR_THICKNESS: float = 0.2
## The barred window in the door: its width, and the heights of its bottom
## and top edges above the floor. A standing player's gun is inside it.
const WINDOW_WIDTH: float = 1.2
const WINDOW_BOTTOM: float = 1.15
const WINDOW_TOP: float = 2.0
## Its bars: how many, how thick, and their colour. Seen, not solid.
const BAR_COUNT: int = 4
const BAR_THICKNESS: float = 0.05
const BAR_COLOR := Color(0.12, 0.12, 0.13)
## Thickness of the floor slab; its top is at ground level.
const FLOOR_THICKNESS: float = 1.0
## The piece over the doorway is never thinner than this, whatever the front wall's height.
const MIN_LINTEL: float = 0.1
## How far the door that never opens stands out from the back wall, in
## metres, and how much darker it is than the working door (fraction).
const BACK_DOOR_PROUD: float = 0.04
const BACK_DOOR_DARKEN: float = 0.35
## How much darker than the walls the floor and the roof are (fraction).
const FLOOR_DARKEN: float = 0.3
const ROOF_DARKEN: float = 0.2
## A player can work the door from within this many metres of its middle,
## measured flat, from either side.
const USE_RANGE: float = 3.0
## A player's body is this wide from its middle (the capsule in scenes/player.tscn).
const PLAYER_RADIUS: float = 0.4
## The door does not close while a living player's middle is within this many
## metres of the door's plane, between the doorposts: the slab would shut on
## them. Half the slab plus a body, so a player standing clear of the slab on
## either side, however close, does not block it.
const DOORWAY_CLEARANCE: float = DOOR_THICKNESS / 2.0 + PLAYER_RADIUS
## The host ignores a use within this many seconds of the last change, so a
## held key or a flood of requests cannot make the door flap.
const USE_INTERVAL: float = 0.4
const WALL_COLOR := Color(0.33, 0.4, 0.36)
const DOOR_COLOR := Color(0.75, 0.2, 0.16)
## The lamp inside: how far it reaches, in metres, and how high it hangs.
const LAMP_RANGE: float = 14.0
const LAMP_HEIGHT: float = 3.6

## Thickness of the wall the doorway passes through (the map's edge wall).
var front: float = 1.0
## Host only: true once the section is complete, so the door stays shut.
var locked: bool = false

var _closed: bool = false
var _door: StaticBody3D
## The solid pieces of the door, round its window.
var _door_shapes: Array[CollisionShape3D] = []
## The door panel hangs from this, at the doorway's west edge; turning it
## swings the panel into the room.
var _hinge: Node3D
## Seconds of game time since the door last changed (counted in physics
## steps, so it is the same however fast the game runs).
var _since_change: float = USE_INTERVAL


## Makes a room whose doorway passes through a wall `front_thickness` thick,
## `front_height` tall and coloured `front_color`, with its door closed if
## `start_closed`. The caller sets its position (see the header for
## where the origin is) and adds it to the tree.
static func create(front_thickness: float, front_height: float, front_color: Color = WALL_COLOR, start_closed: bool = false) -> SafeRoom:
	var room := SafeRoom.new()
	room.name = "SafeRoom"
	room.add_to_group(GROUP)
	room.front = front_thickness
	var outer_width: float = WIDTH + WALL * 2.0
	var middle_z: float = -(front_thickness + DEPTH / 2.0)
	var slab_z: float = -(front_thickness + (DEPTH + WALL) / 2.0)
	room._add_box("Floor", Vector3(outer_width, FLOOR_THICKNESS, DEPTH + WALL), Vector3(0.0, -FLOOR_THICKNESS / 2.0, slab_z), WALL_COLOR.darkened(FLOOR_DARKEN))
	room._add_box("WallWest", Vector3(WALL, HEIGHT, DEPTH), Vector3(-(WIDTH + WALL) / 2.0, HEIGHT / 2.0, middle_z), WALL_COLOR)
	room._add_box("WallEast", Vector3(WALL, HEIGHT, DEPTH), Vector3((WIDTH + WALL) / 2.0, HEIGHT / 2.0, middle_z), WALL_COLOR)
	room._add_box("WallBack", Vector3(outer_width, HEIGHT, WALL), Vector3(0.0, HEIGHT / 2.0, -(front_thickness + DEPTH + WALL / 2.0)), WALL_COLOR)
	room._add_box("Roof", Vector3(outer_width, WALL, DEPTH + WALL), Vector3(0.0, HEIGHT + WALL / 2.0, slab_z), WALL_COLOR.darkened(ROOF_DARKEN))
	# The piece of the front wall over the doorway.
	var over: float = maxf(front_height - DOOR_HEIGHT, MIN_LINTEL)
	room._add_box("Lintel", Vector3(DOOR_WIDTH, over, front_thickness), Vector3(0.0, DOOR_HEIGHT + over / 2.0, -front_thickness / 2.0), front_color)
	room._add_door()
	room._add_back_door()
	var lamp := OmniLight3D.new()
	lamp.name = "Lamp"
	lamp.omni_range = LAMP_RANGE
	lamp.position = Vector3(0.0, LAMP_HEIGHT, middle_z)
	room.add_child(lamp)
	room._apply(start_closed)
	return room


func _physics_process(delta: float) -> void:
	_since_change += delta


func is_closed() -> bool:
	return _closed


## True when world position `at` is inside the room: past the front wall,
## between the side and back walls. Height is ignored. The doorway itself is
## not inside.
func contains(at: Vector3) -> bool:
	var local: Vector3 = to_local(at)
	return absf(local.x) <= WIDTH / 2.0 and local.z <= -front and local.z >= -(front + DEPTH)


## World position of the middle of the room's floor.
func center() -> Vector3:
	return to_global(Vector3(0.0, 0.0, -(front + DEPTH / 2.0)))


## World position of the middle of the doorway, at ground level.
func door_position() -> Vector3:
	return to_global(Vector3(0.0, 0.0, -front / 2.0))


## True when world position `at` is where the closing door would be.
func in_doorway(at: Vector3) -> bool:
	var local: Vector3 = to_local(at)
	return absf(local.x) <= DOOR_WIDTH / 2.0 and absf(local.z + front / 2.0) <= DOORWAY_CLEARANCE


## True when any safe room's closed door is between `from` and `to` (see
## blocks): nothing reaches across, a zombie's blow, a shove or a blade.
static func any_blocks(tree: SceneTree, from: Vector3, to: Vector3) -> bool:
	for node: Node in tree.get_nodes_in_group(GROUP):
		var room := node as SafeRoom
		if room != null and room.blocks(from, to):
			return true
	return false


## True when the door is closed and the straight line from world position
## `from` to `to` passes through it: nothing reaches across (a zombie's
## blow). Height is ignored, so the window does not count.
func blocks(from: Vector3, to: Vector3) -> bool:
	if not _closed:
		return false
	var a: Vector3 = to_local(from)
	var b: Vector3 = to_local(to)
	var plane: float = -front / 2.0
	if (a.z - plane) * (b.z - plane) >= 0.0:
		return false
	var across: float = lerpf(a.x, b.x, (plane - a.z) / (b.z - a.z))
	return absf(across) <= DOOR_WIDTH / 2.0


## While `on`, the door is not solid whatever its state, so that the
## walkable-area map being worked out runs through the doorway. The caller
## turns it off again straight after.
func passable_for_bake(on: bool) -> void:
	_door.collision_layer = 0 if on or not _closed else 1


## True when a player at world position `at` is close enough to work the door.
func in_use_range(at: Vector3) -> bool:
	var door: Vector3 = door_position()
	return Vector2(at.x - door.x, at.z - door.z).length() <= USE_RANGE


## Any machine: `user`, this machine's own player, works the door. The host
## applies it; a client asks the host.
func use(user: Player) -> void:
	if not is_inside_tree() or user == null:
		return
	if multiplayer.is_server():
		host_use(user)
	else:
		_request_use.rpc_id(1, Net.section)


## Host: `user` works the door, if the rules in the header allow. Returns true
## when the door changed. Public so tests can call it without a network.
func host_use(user: Player) -> bool:
	if not multiplayer.is_server() or locked or user == null or not user.is_standing() or not is_inside_tree():
		return false
	if not in_use_range(user.global_position):
		return false
	if _since_change < USE_INTERVAL:
		return false
	if not _closed and doorway_blocked():
		return false
	host_set_closed(not _closed)
	return true


## Host: sets the door on every machine, with no questions asked (a new round
## opens it this way).
func host_set_closed(value: bool) -> void:
	if not multiplayer.is_server():
		return
	_apply(value)
	Net.send_ready(self, &"_receive_closed", [Net.section, value])


## Host: tells machine `peer` how the door stands now.
func send_state_to(peer: int) -> void:
	if multiplayer.is_server() and is_inside_tree():
		_receive_closed.rpc_id(peer, Net.section, _closed)


## Runs on the host: a client's player wants to work the door of section
## `section`.
@rpc("any_peer", "call_remote", "reliable")
func _request_use(section: int) -> void:
	if not multiplayer.is_server() or section != Net.section:
		return
	host_use(_player_of(multiplayer.get_remote_sender_id()))


## Runs on a client: the host says how the door of section `section` stands.
@rpc("authority", "call_remote", "reliable")
func _receive_closed(section: int, value: bool) -> void:
	if section != Net.section:
		return
	_apply(value)


## The player node of machine `id`, or null.
func _player_of(id: int) -> Player:
	for node: Node in get_tree().get_nodes_in_group("players"):
		var one := node as Player
		if one != null and one.peer_id == id and not one.is_queued_for_deletion():
			return one
	return null


## True when a living player stands where the closing door would be.
func doorway_blocked() -> bool:
	if not is_inside_tree():
		return false
	for node: Node in get_tree().get_nodes_in_group("players"):
		var one := node as Player
		if one != null and one.is_alive() and not one.is_queued_for_deletion() and in_doorway(one.global_position):
			return true
	return false


## Solid and shut, or not solid and swung aside, at once.
func _apply(value: bool) -> void:
	var changed: bool = value != _closed
	_closed = value
	for shape: CollisionShape3D in _door_shapes:
		shape.disabled = not value
	_door.collision_layer = 1 if value else 0
	_hinge.rotation.y = 0.0 if value else PI / 2.0
	if changed:
		_since_change = 0.0
		door_changed.emit(value)


func _add_door() -> void:
	_door = StaticBody3D.new()
	_door.name = "Door"
	_door.collision_mask = 0
	_door.position = Vector3(0.0, 0.0, -front / 2.0)
	add_child(_door)
	_hinge = Node3D.new()
	_hinge.name = "Hinge"
	_hinge.position = Vector3(-DOOR_WIDTH / 2.0, 0.0, -front / 2.0)
	add_child(_hinge)
	var material := StandardMaterial3D.new()
	material.albedo_color = DOOR_COLOR
	# The slab in four pieces round the window: below it, above it, and one
	# on each side. Each is a solid box and a visible one. [middle x, bottom,
	# width, height], x from the door's middle.
	var stile: float = (DOOR_WIDTH - WINDOW_WIDTH) / 2.0
	var side_x: float = (WINDOW_WIDTH + stile) / 2.0
	var pieces: Array[Array] = [
		[0.0, 0.0, DOOR_WIDTH, WINDOW_BOTTOM],
		[0.0, WINDOW_TOP, DOOR_WIDTH, DOOR_HEIGHT - WINDOW_TOP],
		[-side_x, WINDOW_BOTTOM, stile, WINDOW_TOP - WINDOW_BOTTOM],
		[side_x, WINDOW_BOTTOM, stile, WINDOW_TOP - WINDOW_BOTTOM],
	]
	for piece: Array in pieces:
		var size := Vector3(float(piece[2]), float(piece[3]), DOOR_THICKNESS)
		var at := Vector3(float(piece[0]), float(piece[1]) + size.y / 2.0, 0.0)
		var shape := BoxShape3D.new()
		shape.size = size
		var collision := CollisionShape3D.new()
		# The first keeps the plain name, which tests look the door up by.
		collision.name = "CollisionShape3D" if _door_shapes.is_empty() else "CollisionShape3D%d" % (_door_shapes.size() + 1)
		collision.shape = shape
		collision.position = at
		_door.add_child(collision)
		_door_shapes.append(collision)
		_add_panel_box("Panel" if _hinge.get_child_count() == 0 else "Panel%d" % (_hinge.get_child_count() + 1), size, at, material)
	var bar_material := StandardMaterial3D.new()
	bar_material.albedo_color = BAR_COLOR
	for index: int in BAR_COUNT:
		var x: float = -WINDOW_WIDTH / 2.0 + WINDOW_WIDTH * float(index + 1) / float(BAR_COUNT + 1)
		_add_panel_box("Bar%d" % (index + 1), Vector3(BAR_THICKNESS, WINDOW_TOP - WINDOW_BOTTOM, BAR_THICKNESS),
			Vector3(x, (WINDOW_BOTTOM + WINDOW_TOP) / 2.0, 0.0), bar_material)


## A visible box of the door, hung from the hinge so that it swings with it.
## `at` is measured from the middle of the doorway at floor level.
func _add_panel_box(box_name: String, size: Vector3, at: Vector3, material: StandardMaterial3D) -> void:
	var box := BoxMesh.new()
	box.size = size
	box.material = material
	var mesh := MeshInstance3D.new()
	mesh.name = box_name
	mesh.mesh = box
	mesh.position = at + Vector3(DOOR_WIDTH / 2.0, 0.0, 0.0)
	_hinge.add_child(mesh)


## The door that never opens: a panel on the inside of the back wall. The
## wall behind it is what is solid.
func _add_back_door() -> void:
	var material := StandardMaterial3D.new()
	material.albedo_color = DOOR_COLOR.darkened(BACK_DOOR_DARKEN)
	var box := BoxMesh.new()
	box.size = Vector3(DOOR_WIDTH, DOOR_HEIGHT, BACK_DOOR_PROUD * 2.0)
	box.material = material
	var panel := MeshInstance3D.new()
	panel.name = "BackDoor"
	panel.mesh = box
	panel.position = Vector3(0.0, DOOR_HEIGHT / 2.0, -(front + DEPTH))
	add_child(panel)


## Adds a solid, immovable box on the world layer.
func _add_box(box_name: String, size: Vector3, at: Vector3, color: Color) -> void:
	var body := StaticBody3D.new()
	body.name = box_name
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := BoxShape3D.new()
	shape.size = size
	var collision := CollisionShape3D.new()
	collision.shape = shape
	body.add_child(collision)
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	var box := BoxMesh.new()
	box.size = size
	box.material = material
	var mesh := MeshInstance3D.new()
	mesh.mesh = box
	body.add_child(mesh)
	body.position = at
	add_child(body)
