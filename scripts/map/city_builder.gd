class_name CityBuilder
extends RefCounted
## CityBuilder -- turns a CityPlan into the solid grey boxes of a city map.
##
## Purpose: build() adds, under one new node named "City", a ground slab, a
## wall round the edge of the map, one box per building, a dark panel where a
## building side has doors (a door model with a window, a dark panel headless),
## a pile of boxes where rubble closes a street, a Barricade (scripts/barricade.gd,
## named Barricade0, Barricade1, ... in barricade_edges() order) where the plan
## has one, a safe room (scripts/safe_room.gd, City/SafeRoom) beyond the north edge wall
## behind a doorway at the finish square, and a green pillar of light over it. It also answers where things
## go in the world: cell_center(), player_spawns(), zombie_spawn_points().
## Every machine must end up with the same solid shapes, because each player
## collides with its own copy: nothing here uses the global random numbers,
## only generators seeded from the plan.
## Side effects: adds that node and its children to the level it is given.
## No files, no network.
## Scope: grey boxes, and a door model. Each kind of piece is made by one function below
## (_add_building, _add_doors, _add_rubble, _add_barricade), which is where a real model
## replaces a box later. Doors do not open and no building can be entered.

## The door shown on a building side that has doors: replace this scene to
## change it. Bottom centre at the origin, about 2.4 m wide and tall, lying in
## the XY plane with its front toward +Z. Not loaded headless.
const DOOR_MODEL_PATH: String = "res://scenes/models/door_model.tscn"
## How far the door's middle stands out from the building wall, in metres.
const DOOR_OUT: float = 0.05

## Width of one grid square in metres: a street is this wide, wall to wall.
const CELL_SIZE: float = 16.0
## Height of the wall round the edge of the map.
const EDGE_WALL_HEIGHT: float = 8.0
const EDGE_WALL_THICKNESS: float = 1.0
const EDGE_WALL_COLOR := Color(0.25, 0.25, 0.27)
## Rubble boxes are all taller than a player can jump (about 1.1 m) so a pile
## cannot be climbed.
const RUBBLE_MIN_HEIGHT: float = 2.4
const RUBBLE_MAX_HEIGHT: float = 3.8
const RUBBLE_DEPTH: float = 3.0
## Added to a barricade's number to seed its plank generator. Changing this
## value changes the plank layout of every existing map seed.
const BARRICADE_SEED_SALT: int = 50000
## Where the four players stand, measured from the middle of the start
## square when the route leaves it northwards (-Z).
const PLAYER_OFFSETS: Array[Vector3] = [
	Vector3(0.0, 0.0, 0.0), Vector3(1.5, 0.0, -2.0),
	Vector3(-1.5, 0.0, -2.0), Vector3(3.0, 0.0, -0.5),
]

var plan: CityPlan
## The node everything is added under.
var root: Node3D
## The room that ends the section, north of the finish square.
var safe_room: SafeRoom
## The room the section begins in, south of the start square, or null: the
## first section of a run begins in the street.
var start_room: SafeRoom
## Whether this map is built with a start room (decided before anything is built).
var _with_start_room: bool = false


## Builds `city_plan` under `level` and returns the builder, which then
## answers the where-is questions for that map. `with_start_room`: the
## players begin in a safe room south of the start square (every section of
## a run but the first); every machine must pass the same value.
static func build(level: Node3D, city_plan: CityPlan, with_start_room: bool = false) -> CityBuilder:
	var builder := CityBuilder.new()
	builder.plan = city_plan
	builder._with_start_room = with_start_room
	builder.root = Node3D.new()
	builder.root.name = "City"
	level.add_child(builder.root)
	builder._add_ground()
	builder._add_edge_walls()
	for i in city_plan.lots.size():
		builder._add_building(i)
	for pair: Array in city_plan.rubble_edges():
		var c: Vector2i = pair[0]
		var dir: int = pair[1]
		builder._add_rubble(c, dir)
	var number: int = 0
	for pair: Array in city_plan.barricade_edges():
		builder._add_barricade(pair[0], pair[1], number)
		number += 1
	builder._add_safe_room()
	if with_start_room:
		builder._add_start_room()
	builder._add_finish_marker()
	return builder


## Width and depth of the whole map in metres.
func map_size() -> Vector2:
	return Vector2(plan.width * CELL_SIZE, plan.height * CELL_SIZE)


## World position of the middle of square `c`, at ground level. The map is
## centred on the world origin; north (y = 0 on the grid) is -Z.
func cell_center(c: Vector2i) -> Vector3:
	return center_of(plan, c)


## The same for any plan, without a builder (scripts/pickups.gd plans with it).
static func center_of(city_plan: CityPlan, c: Vector2i) -> Vector3:
	var size := Vector2(city_plan.width * CELL_SIZE, city_plan.height * CELL_SIZE)
	return Vector3((c.x + 0.5) * CELL_SIZE - size.x / 2.0, 0.0, (c.y + 0.5) * CELL_SIZE - size.y / 2.0)


## The grid square containing world position `at` (it may be off the grid).
func cell_at(at: Vector3) -> Vector2i:
	var size: Vector2 = map_size()
	return Vector2i(floori((at.x + size.x / 2.0) / CELL_SIZE), floori((at.z + size.y / 2.0) / CELL_SIZE))


## Four places to stand at the start, one per player, arranged so that the
## later ones stand ahead of the first: in the start room when the map has
## one, facing its door, else in the start square, facing along the route.
func player_spawns() -> Array[Vector3]:
	var result: Array[Vector3] = []
	var middle: Vector3 = start_room.center() if start_room != null else cell_center(plan.start)
	var yaw: float = start_yaw()
	for offset: Vector3 in PLAYER_OFFSETS:
		result.append(middle + offset.rotated(Vector3.UP, yaw))
	return result


## The way a player should face at the start, as a turn about the vertical
## axis in radians: along the first step of the route, not at a wall.
func start_yaw() -> float:
	# In the start room: north, at its door.
	if start_room != null or plan.route.size() < 2:
		return 0.0
	var step: Vector2i = plan.route[1] - plan.route[0]
	return atan2(-float(step.x), -float(step.y))


## True when world position `at` is where players begin this map: inside the
## start room when there is one, else in the start square.
func at_start(at: Vector3) -> bool:
	if start_room != null:
		return start_room.contains(at)
	return cell_at(at) == plan.start


## Places zombies may appear: the middle of every street square except the
## start square. The spawner itself avoids the ones near a player.
func zombie_spawn_points() -> Array[Vector3]:
	var result: Array[Vector3] = []
	for c: Vector2i in plan.road_cells():
		if c != plan.start:
			result.append(cell_center(c))
	return result


## The slice of the world the walkable-area map needs to cover: the whole
## map and the safe rooms north and south of it, from just below the ground
## to above head height. Leaving the roofs out keeps the bake quick.
func walkable_bounds() -> AABB:
	var size: Vector2 = map_size()
	var room: float = EDGE_WALL_THICKNESS + SafeRoom.DEPTH + SafeRoom.WALL
	return AABB(Vector3(-size.x / 2.0 - 2.0, -1.0, -size.y / 2.0 - 2.0 - room), Vector3(size.x + 4.0, 5.0, size.y + 4.0 + room * 2.0))


# --- Pieces ------------------------------------------------------------------

func _add_ground() -> void:
	var size: Vector2 = map_size()
	var body: StaticBody3D = _add_box(Vector3(size.x + 4.0, 1.0, size.y + 4.0), Vector3(0.0, -0.5, 0.0), Color(0.3, 0.3, 0.32), false)
	body.name = "Ground"
	# A checked surface, 4 m to a square, so movement is visible against it.
	var plane := PlaneMesh.new()
	plane.size = size
	plane.material = _checker_material(size / 8.0)
	var mesh := MeshInstance3D.new()
	mesh.mesh = plane
	mesh.position = Vector3(0.0, 0.5, 0.0)
	body.add_child(mesh)


func _add_edge_walls() -> void:
	var size: Vector2 = map_size()
	var t: float = EDGE_WALL_THICKNESS
	var y: float = EDGE_WALL_HEIGHT / 2.0
	var color: Color = EDGE_WALL_COLOR
	# The north wall in two pieces, leaving the safe room's doorway at the
	# finish square; the room adds the piece over the door.
	var west_end: float = -size.x / 2.0 - t
	var east_end: float = size.x / 2.0 + t
	var door_west: float = cell_center(plan.finish).x - SafeRoom.DOOR_WIDTH / 2.0
	var door_east: float = door_west + SafeRoom.DOOR_WIDTH
	_add_box(Vector3(door_west - west_end, EDGE_WALL_HEIGHT, t), Vector3((west_end + door_west) / 2.0, y, -size.y / 2.0 - t / 2.0), color).name = "EdgeNorthWest"
	_add_box(Vector3(east_end - door_east, EDGE_WALL_HEIGHT, t), Vector3((door_east + east_end) / 2.0, y, -size.y / 2.0 - t / 2.0), color).name = "EdgeNorthEast"
	if _with_start_room:
		# The south wall in two pieces too, round the start room's doorway.
		var start_west: float = cell_center(plan.start).x - SafeRoom.DOOR_WIDTH / 2.0
		var start_east: float = start_west + SafeRoom.DOOR_WIDTH
		_add_box(Vector3(start_west - west_end, EDGE_WALL_HEIGHT, t), Vector3((west_end + start_west) / 2.0, y, size.y / 2.0 + t / 2.0), color).name = "EdgeSouthWest"
		_add_box(Vector3(east_end - start_east, EDGE_WALL_HEIGHT, t), Vector3((start_east + east_end) / 2.0, y, size.y / 2.0 + t / 2.0), color).name = "EdgeSouthEast"
	else:
		_add_box(Vector3(size.x + t * 2.0, EDGE_WALL_HEIGHT, t), Vector3(0.0, y, size.y / 2.0 + t / 2.0), color).name = "EdgeSouth"
	_add_box(Vector3(t, EDGE_WALL_HEIGHT, size.y + t * 2.0), Vector3(-size.x / 2.0 - t / 2.0, y, 0.0), color).name = "EdgeWest"
	_add_box(Vector3(t, EDGE_WALL_HEIGHT, size.y + t * 2.0), Vector3(size.x / 2.0 + t / 2.0, y, 0.0), color).name = "EdgeEast"


## One building: a box over all its squares, and a door panel on each side
## the plan says has doors.
func _add_building(lot: int) -> void:
	var rect: Rect2i = plan.lots[lot]
	var tall: float = plan.lot_heights[lot]
	var rng := _piece_rng(1000 + lot)
	# Each building a slightly different grey-brown, so they can be told apart.
	var shade: float = rng.randf_range(0.42, 0.62)
	var color := Color(shade, shade * rng.randf_range(0.92, 1.0), shade * rng.randf_range(0.84, 0.98))
	var near: Vector3 = cell_center(rect.position)
	var far: Vector3 = cell_center(rect.position + rect.size - Vector2i.ONE)
	var middle: Vector3 = (near + far) / 2.0
	var body: StaticBody3D = _add_box(
		Vector3(rect.size.x * CELL_SIZE, tall, rect.size.y * CELL_SIZE), Vector3(middle.x, tall / 2.0, middle.z), color)
	body.name = "Building%d" % lot
	for oy in rect.size.y:
		for ox in rect.size.x:
			var c: Vector2i = rect.position + Vector2i(ox, oy)
			for dir in 4:
				if plan.edge(c, dir) == CityPlan.Edge.DOORS:
					_add_doors(c, dir)


## A double door in the middle of side `dir` of square `c`, facing out. It is
## a picture of a door only: nothing solid, and it does not open. Headless
## there is no renderer, so it is the old dark panel there.
func _add_doors(c: Vector2i, dir: int) -> void:
	var step: Vector2i = CityPlan.DIRS[dir]
	var out := Vector3(step.x, 0.0, step.y)
	var at: Vector3 = cell_center(c) + out * (CELL_SIZE / 2.0 + DOOR_OUT)
	if DisplayServer.get_name() != "headless":
		var scene: PackedScene = load(DOOR_MODEL_PATH) as PackedScene
		if scene != null:
			var door: Node3D = scene.instantiate() as Node3D
			door.name = "Doors"
			door.position = at
			# The model faces +Z; turn it to face out of the building.
			door.rotation.y = atan2(out.x, out.z)
			root.add_child(door, true)
			return
	var size := Vector3(2.4, 2.4, 0.12)
	if step.x != 0:
		size = Vector3(0.12, 2.4, 2.4)
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.16, 0.11, 0.08)
	var box := BoxMesh.new()
	box.size = size
	box.material = material
	var mesh := MeshInstance3D.new()
	mesh.mesh = box
	mesh.name = "Doors"
	mesh.position = at + Vector3(0.0, 1.2, 0.0)
	root.add_child(mesh, true)


## A pile closing the street between square `c` and the one on its `dir`
## side (EAST or SOUTH): a row of uneven boxes from wall to wall.
func _add_rubble(c: Vector2i, dir: int) -> void:
	var rng := _piece_rng(c.y * plan.width * 4 + c.x * 4 + dir)
	var step: Vector2i = CityPlan.DIRS[dir]
	var middle: Vector3 = cell_center(c) + Vector3(step.x, 0.0, step.y) * (CELL_SIZE / 2.0)
	# The pile runs across the street: along Z for an east side, X for a south one.
	var across := Vector3(0.0, 0.0, 1.0) if step.x != 0 else Vector3(1.0, 0.0, 0.0)
	var pile := Node3D.new()
	pile.name = "Rubble"
	root.add_child(pile, true)
	var done: float = 0.0
	while done < CELL_SIZE:
		var wide: float = minf(rng.randf_range(1.6, 3.2), CELL_SIZE - done)
		if CELL_SIZE - done - wide < 0.8:
			# Never leave a sliver at the end that somebody could squeeze past.
			wide = CELL_SIZE - done
		var tall: float = rng.randf_range(RUBBLE_MIN_HEIGHT, RUBBLE_MAX_HEIGHT)
		var deep: float = rng.randf_range(RUBBLE_DEPTH * 0.7, RUBBLE_DEPTH * 1.3)
		var size := Vector3(deep, tall, wide) if step.x != 0 else Vector3(wide, tall, deep)
		var at: Vector3 = middle + across * (done + wide / 2.0 - CELL_SIZE / 2.0) + Vector3(0.0, tall / 2.0, 0.0)
		var shade: float = rng.randf_range(0.3, 0.42)
		var body: StaticBody3D = _add_box(size, at, Color(shade, shade * 0.95, shade * 0.88), true, pile)
		body.name = "Chunk"
		done += wide


## A breakable barricade across the street between square `c` and the one on
## its `dir` side (EAST or SOUTH), wall to wall, named Barricade<number> so its
## path is the same on every machine.
func _add_barricade(c: Vector2i, dir: int, number: int) -> void:
	var step: Vector2i = CityPlan.DIRS[dir]
	# It runs across the street: along Z for an east side, X for a south one.
	var barricade: Barricade = Barricade.create(CELL_SIZE, step.x == 0, _piece_rng(BARRICADE_SEED_SALT + number).randi())
	barricade.name = "Barricade%d" % number
	barricade.position = cell_center(c) + Vector3(step.x, 0.0, step.y) * (CELL_SIZE / 2.0)
	root.add_child(barricade)


## The safe room, beyond the north edge wall, its doorway in the middle of
## the finish square's north side.
func _add_safe_room() -> void:
	safe_room = SafeRoom.create(EDGE_WALL_THICKNESS, EDGE_WALL_HEIGHT, EDGE_WALL_COLOR, true)
	safe_room.position = cell_center(plan.finish) + Vector3(0.0, 0.0, -CELL_SIZE / 2.0)
	root.add_child(safe_room)


## The room the section begins in, beyond the south edge wall, its doorway in
## the middle of the start square's south side. The same room as the one
## that ends a section, turned round, with its door closed.
func _add_start_room() -> void:
	start_room = SafeRoom.create(EDGE_WALL_THICKNESS, EDGE_WALL_HEIGHT, EDGE_WALL_COLOR, true)
	start_room.name = "StartRoom"
	start_room.position = cell_center(plan.start) + Vector3(0.0, 0.0, CELL_SIZE / 2.0)
	start_room.rotation.y = PI
	root.add_child(start_room)


## A tall green light over the safe room, so players can see where to go.
## Nothing solid.
func _add_finish_marker() -> void:
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.2, 0.9, 0.35, 0.55)
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var pillar := CylinderMesh.new()
	pillar.top_radius = 1.0
	pillar.bottom_radius = 1.0
	pillar.height = 40.0
	pillar.material = material
	var mesh := MeshInstance3D.new()
	mesh.mesh = pillar
	mesh.name = "FinishMarker"
	# From the roof up, so it does not stand inside the room.
	mesh.position = safe_room.center() + Vector3(0.0, SafeRoom.HEIGHT + SafeRoom.WALL + pillar.height / 2.0, 0.0)
	root.add_child(mesh)


# --- Helpers -----------------------------------------------------------------

## A random-number generator for one piece, fixed by the map seed and `salt`,
## so the piece comes out the same on every machine whatever else was built.
func _piece_rng(salt: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	# Plain arithmetic, not hash(): it must give the same number on every PC.
	rng.seed = plan.seed_value * 1000003 + salt
	return rng


## Adds a solid, immovable box on the world layer and returns it.
func _add_box(size: Vector3, at: Vector3, color: Color, with_mesh: bool = true, parent: Node3D = null) -> StaticBody3D:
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
	(parent if parent != null else root).add_child(body, true)
	return body


## A two-tone grey checked material; `repeats` is how many 2 x 2 blocks span
## the mesh each way.
func _checker_material(repeats: Vector2) -> StandardMaterial3D:
	var image := Image.create(2, 2, false, Image.FORMAT_RGB8)
	var light := Color(0.36, 0.36, 0.38)
	var dark := Color(0.3, 0.3, 0.32)
	image.set_pixel(0, 0, light)
	image.set_pixel(1, 1, light)
	image.set_pixel(1, 0, dark)
	image.set_pixel(0, 1, dark)
	var material := StandardMaterial3D.new()
	material.albedo_texture = ImageTexture.create_from_image(image)
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	material.uv1_scale = Vector3(repeats.x, repeats.y, 1.0)
	return material
