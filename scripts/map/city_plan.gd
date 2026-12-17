class_name CityPlan
extends RefCounted
## CityPlan -- the layout of one generated city map, worked out from a seed.
##
## Purpose: decides, from one number (the seed), which squares of a grid are
## street and which are building lots, how the lots are grouped into buildings
## and how tall each is, what each building side facing a street is (plain
## wall or wall with doors), which streets are closed by rubble, which steps of
## the route are blocked by a breakable barricade, and where the players start
## and finish. The same seed always gives the same plan, on any
## machine: that is what lets every player build the same map from the one
## number the host sends.
## It is data only. scripts/map/city_builder.gd turns a plan into solid boxes.
## Guarantees, checked by tests/test_city_plan.gd over many seeds:
##   - every street square can be walked to from the start, the finish included;
##   - rubble never lies on the route from start to finish;
##   - 0 to 2 barricades, only between two consecutive route squares, never on
##     the first two steps or the last, never on two steps in a row, and only
##     where they truly gate the way: with one blocked (and rubble blocked) the
##     finish cannot be reached; they can be broken, so reachable_from() walks
##     through them;
##   - no four street squares form a 2 x 2 open square;
##   - every 4 x 4 window on the default grid contains a street.
## Side effects: none. No nodes, no files, and it never touches the global
## random numbers (it has its own generator, seeded from `seed_value`).
## Scope: one flat grid. No building interiors, no landmarks, no corner
## pieces yet. New edge types go in the Edge list and in _choose_facades().

enum Cell { ROAD, LOT }
## What lies on one side of a square.
##   OPEN    nothing: street to street, or inside one building
##   WALL    a building side with no doors, or the edge of the map
##   DOORS   a building side with doors (they do not open yet)
##   RUBBLE  a pile closing the street between two street squares for good
##   BARRICADE  a breakable barrier across the street between two street
##           squares; on the route, shot down to get through
## New values go at the end: the numbers are part of signature().
enum Edge { OPEN, WALL, DOORS, RUBBLE, BARRICADE }

## Directions, in the order used everywhere a direction is a number 0 to 3.
## North is up the grid (y gets smaller) and -Z in the world.
const NORTH: int = 0
const EAST: int = 1
const SOUTH: int = 2
const WEST: int = 3
const DIRS: Array[Vector2i] = [Vector2i(0, -1), Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0)]

## 10 x 10 is the smallest size where nearly every map has rubble: 3.2 piles
## a map on average and none in 1 map in 100, against 0.8 and 37 in 100 on
## 6 x 6 (1000 seeds each, measured 2026-12-16).
const DEFAULT_WIDTH: int = 10
const DEFAULT_HEIGHT: int = 10
## Height of one storey in metres; buildings are 2 to 6 storeys.
const STOREY: float = 3.0
## Most barricades on one map.
const MAX_BARRICADES: int = 2
## The first steps of the route that get no barricade: the players must not
## start against one.
const BARRICADE_PROTECTED_FIRST_STEPS: int = 2
## Subtracted from route.size() as the exclusive upper bound of candidate
## steps, so the last step of the route gets no barricade.
const BARRICADE_EXCLUDED_LAST_STEPS: int = 2
## Two barricades must be at least this many route steps apart.
const BARRICADE_MIN_STEPS_APART: int = 2

var seed_value: int = 0
var width: int = 0
var height: int = 0
## One Cell value per square, row by row from the north-west corner.
var cells: PackedByteArray = PackedByteArray()
## For each square, the index into `lots` of its building, or -1 for street.
var lot_ids: PackedInt32Array = PackedInt32Array()
## Each building's squares as a rectangle: 1x1, 2x1, 1x2 or 2x2.
var lots: Array[Rect2i] = []
## Each building's height in metres, same order as `lots`.
var lot_heights: PackedFloat32Array = PackedFloat32Array()
## Square the players start in (south row) and the one they head for (north row).
var start: Vector2i = Vector2i.ZERO
var finish: Vector2i = Vector2i.ZERO
## The guaranteed way through, start first, finish last, each next to the last.
var route: Array[Vector2i] = []

## Building sides with doors: key is square index * 4 + direction.
var _doors: Dictionary[int, bool] = {}
## Rubble between two street squares: key is the index of the western or
## northern square of the pair * 4 + EAST or SOUTH.
var _rubble: Dictionary[int, bool] = {}
## Barricades between two street squares, same key as `_rubble`.
var _barricades: Dictionary[int, bool] = {}
var _rng := RandomNumberGenerator.new()


## Makes the plan for `seed_number` on a grid `grid_width` by `grid_height`
## squares (each at least 3).
static func generate(seed_number: int, grid_width: int = DEFAULT_WIDTH, grid_height: int = DEFAULT_HEIGHT) -> CityPlan:
	var plan := CityPlan.new()
	plan.seed_value = seed_number
	plan.width = maxi(grid_width, 3)
	plan.height = maxi(grid_height, 3)
	plan._rng.seed = seed_number
	plan.cells.resize(plan.width * plan.height)
	plan.cells.fill(Cell.LOT)
	plan._carve_route()
	plan._carve_branches()
	plan._place_rubble()
	plan._group_lots()
	plan._choose_facades()
	# Last, so that the lots and doors of a seed are the same as before
	# barricades existed.
	plan._place_barricades()
	return plan


func in_bounds(c: Vector2i) -> bool:
	return c.x >= 0 and c.y >= 0 and c.x < width and c.y < height


func index_of(c: Vector2i) -> int:
	return c.y * width + c.x


## True for a street square. False for a lot and for anything off the grid.
func is_road(c: Vector2i) -> bool:
	return in_bounds(c) and cells[index_of(c)] == Cell.ROAD


## Every street square, row by row from the north-west corner.
func road_cells() -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for y in height:
		for x in width:
			if cells[y * width + x] == Cell.ROAD:
				result.append(Vector2i(x, y))
	return result


## What lies on side `dir` (NORTH, EAST, SOUTH or WEST) of square `c`.
func edge(c: Vector2i, dir: int) -> Edge:
	var other: Vector2i = c + DIRS[dir]
	if is_road(c):
		if not in_bounds(other):
			return Edge.WALL
		if not is_road(other):
			# Seen from the street: whatever that building shows this way.
			return edge(other, (dir + 2) % 4)
		var key: int = _rubble_key(c, dir)
		if _rubble.has(key):
			return Edge.RUBBLE
		return Edge.BARRICADE if _barricades.has(key) else Edge.OPEN
	if is_road(other):
		return Edge.DOORS if _doors.has(index_of(c) * 4 + dir) else Edge.WALL
	return Edge.OPEN


## Every street square that can be walked to from `from` without crossing
## rubble, `from` included. A barricade can be shot down, so it is walked
## through unless `through_barricades` is false. Empty if `from` is not a
## street square.
func reachable_from(from: Vector2i, through_barricades: bool = true) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	if not is_road(from):
		return result
	var seen: Dictionary[int, bool] = {index_of(from): true}
	result.append(from)
	var next: int = 0
	while next < result.size():
		var c: Vector2i = result[next]
		next += 1
		for dir in 4:
			var other: Vector2i = c + DIRS[dir]
			if not is_road(other) or seen.has(index_of(other)):
				continue
			var kind: Edge = edge(c, dir)
			if kind == Edge.OPEN or (through_barricades and kind == Edge.BARRICADE):
				seen[index_of(other)] = true
				result.append(other)
	return result


## Every rubble pile as [square, direction], the direction being EAST or SOUTH.
func rubble_edges() -> Array[Array]:
	var result: Array[Array] = []
	for y in height:
		for x in width:
			for dir: int in [EAST, SOUTH]:
				if _rubble.has((y * width + x) * 4 + dir):
					result.append([Vector2i(x, y), dir])
	return result


## Every barricade as [square, direction], the direction being EAST or SOUTH,
## in the same order as rubble_edges() (row by row, EAST before SOUTH).
func barricade_edges() -> Array[Array]:
	var result: Array[Array] = []
	for y in height:
		for x in width:
			for dir: int in [EAST, SOUTH]:
				if _barricades.has((y * width + x) * 4 + dir):
					result.append([Vector2i(x, y), dir])
	return result


## A short fixed-length text that is the same for two plans exactly when the
## plans are the same. Used to check two machines built the same map.
func signature() -> String:
	var parts := PackedStringArray()
	parts.append("%d,%d,%d,%s,%s" % [seed_value, width, height, start, finish])
	parts.append(cells.hex_encode())
	for i in lots.size():
		parts.append("%s=%.1f" % [lots[i], lot_heights[i]])
	for y in height:
		for x in width:
			var row := ""
			for dir in 4:
				row += str(int(edge(Vector2i(x, y), dir)))
			parts.append(row)
	for c: Vector2i in route:
		parts.append(str(c))
	return "|".join(parts).sha256_text()


## The plan as text, north at the top, for a person to read:
##   S start, F finish, . street, # building, x street next to rubble,
##   b street next to a barricade (b wins where both apply).
func to_text() -> String:
	var touched: Dictionary[int, bool] = {}
	for pair: Array in rubble_edges():
		var c: Vector2i = pair[0]
		touched[index_of(c)] = true
		touched[index_of(c + DIRS[pair[1]])] = true
	var beside_barricade: Dictionary[int, bool] = {}
	for pair: Array in barricade_edges():
		var at: Vector2i = pair[0]
		beside_barricade[index_of(at)] = true
		beside_barricade[index_of(at + DIRS[pair[1]])] = true
	var lines := PackedStringArray()
	for y in height:
		var line := ""
		for x in width:
			var c := Vector2i(x, y)
			if c == start:
				line += "S"
			elif c == finish:
				line += "F"
			elif not is_road(c):
				line += "#"
			elif beside_barricade.has(index_of(c)):
				line += "b"
			elif touched.has(index_of(c)):
				line += "x"
			else:
				line += "."
		lines.append(line)
	return "\n".join(lines)


# --- Making the plan ---------------------------------------------------------

func _rubble_key(c: Vector2i, dir: int) -> int:
	if dir == EAST or dir == SOUTH:
		return index_of(c) * 4 + dir
	return index_of(c + DIRS[dir]) * 4 + (dir + 2) % 4


func _set_road(c: Vector2i) -> void:
	cells[index_of(c)] = Cell.ROAD


## True if making `c` a street would complete a 2 x 2 block of street.
func _would_make_square(c: Vector2i) -> bool:
	for dx: int in [-1, 0]:
		for dy: int in [-1, 0]:
			var full: bool = true
			for ox in 2:
				for oy in 2:
					var other := Vector2i(c.x + dx + ox, c.y + dy + oy)
					if other != c and not is_road(other):
						full = false
			if full:
				return true
	return false


## The way through: from a square on the south row it goes north, sometimes
## running sideways first, until it reaches the north row.
func _carve_route() -> void:
	start = Vector2i(_rng.randi_range(0, width - 1), height - 1)
	var at: Vector2i = start
	_set_road(at)
	route = [at]
	# A sideways run: its direction, how many squares of it are left, and
	# whether one has just ended (the next step is then north, so that two
	# runs never follow each other along the same row).
	var run_dir: int = EAST
	var run_left: int = 0
	var must_north: bool = false
	while at.y > 0:
		var step: int = NORTH
		if run_left > 0:
			step = run_dir
		elif not must_north and _rng.randi_range(0, 99) < 45:
			run_dir = EAST if _rng.randi_range(0, 1) == 0 else WEST
			run_left = _rng.randi_range(1, 3)
			step = run_dir
		var next: Vector2i = at + DIRS[step]
		if step != NORTH and (not in_bounds(next) or is_road(next) or _would_make_square(next)):
			step = NORTH
			run_left = 0
			next = at + DIRS[NORTH]
		if step == NORTH:
			must_north = false
		else:
			run_left -= 1
			must_north = run_left == 0
		at = next
		_set_road(at)
		route.append(at)
	finish = at


## Side streets: each starts beside an existing street and wanders a few
## squares. One that ends beside another street makes a loop; one that does
## not is a dead end.
func _carve_branches() -> void:
	# More side streets on a bigger grid: 11 to 16 of them on 10 x 10.
	var area: int = width * height
	var wanted: int = _rng.randi_range(area / 9, area / 6)
	var tries: int = 0
	while wanted > 0 and tries < area * 2:
		tries += 1
		var roads: Array[Vector2i] = road_cells()
		var at: Vector2i = roads[_rng.randi_range(0, roads.size() - 1)]
		var dir: int = _rng.randi_range(0, 3)
		var length: int = _rng.randi_range(2, 4)
		var made: int = 0
		for i in length:
			var next: Vector2i = at + DIRS[dir]
			if not in_bounds(next) or is_road(next) or _would_make_square(next):
				break
			_set_road(next)
			made += 1
			at = next
			# One time in three, turn a corner.
			if _rng.randi_range(0, 2) == 0:
				dir = (dir + (1 if _rng.randi_range(0, 1) == 0 else 3)) % 4
		if made > 0:
			wanted -= 1

	# Only add streets, so a covered window stays covered for the rest of the pass.
	for y in range(height - 3):
		for x in range(width - 3):
			_cover_window(Vector2i(x, y))


## Find the shortest straight extension into an empty 4 x 4 window.
func _cover_window(origin: Vector2i) -> void:
	for y in 4:
		for x in 4:
			if is_road(origin + Vector2i(x, y)):
				return

	# Look out from all four sides, nearest streets first. Try the middle
	# squares before the corners, where streets outside can form a 2 x 2.
	for distance in range(1, maxi(width, height)):
		for i: int in [1, 2, 0, 3]:
			# Border squares in DIRS order: north, east, south, west.
			var border: Array[Vector2i] = [Vector2i(i, 0), Vector2i(3, i), Vector2i(i, 3), Vector2i(0, i)]
			for dir in 4:
				if _extend_to(origin + border[dir], DIRS[dir], distance):
					return


func _extend_to(target: Vector2i, outward: Vector2i, distance: int) -> bool:
	var at := target + outward * distance
	if not is_road(at):
		return false
	for step in distance:
		at -= outward
		if _would_make_square(at):
			return false
		_set_road(at)
	return true


## Closes some streets with rubble. A pile only goes where the street has
## another way round, so no square is ever cut off, and never on the route.
func _place_rubble() -> void:
	var on_route: Dictionary[int, bool] = {}
	for i in range(1, route.size()):
		var from: Vector2i = route[i - 1]
		for dir in 4:
			if from + DIRS[dir] == route[i]:
				on_route[_rubble_key(from, dir)] = true
	var total: int = road_cells().size()
	for y in height:
		for x in width:
			var c := Vector2i(x, y)
			for dir: int in [EAST, SOUTH]:
				if not is_road(c) or not is_road(c + DIRS[dir]):
					continue
				var key: int = _rubble_key(c, dir)
				if on_route.has(key) or _rng.randi_range(0, 99) >= 60:
					continue
				_rubble[key] = true
				if reachable_from(start).size() != total:
					_rubble.erase(key)


## Puts 0, 1 or 2 barricades on the route: between two consecutive route
## squares, not on its first two steps (the players must not start against
## one) nor its last, never on two steps in a row, and only on a step that
## truly gates the way (see _gate_steps()), so a barricade can never be walked
## round. A map with fewer such steps than wanted gets fewer barricades. The
## count and the places come from the plan's own generator; the count is drawn
## first, as before, whatever the number of gate steps.
func _place_barricades() -> void:
	var wanted: int = _rng.randi_range(0, MAX_BARRICADES)
	# Step k joins route[k] and route[k + 1].
	var steps: Array[int] = _gate_steps()
	var chosen: Array[int] = []
	while chosen.size() < wanted:
		var free: Array[int] = []
		for k: int in steps:
			var clear: bool = true
			for other: int in chosen:
				if absi(other - k) < BARRICADE_MIN_STEPS_APART:
					clear = false
			if clear:
				free.append(k)
		if free.is_empty():
			break
		chosen.append(free[_rng.randi_range(0, free.size() - 1)])
	for k: int in chosen:
		_barricades[_step_key(k)] = true


## The route steps that may take a barricade, in route order: inside the
## allowed range, an open street (never rubble), and a true gate. A gate is a
## step where, with that one edge blocked and rubble blocked, the finish
## cannot be reached from the start. Other barricades do not matter: they are
## shot down, so they count as passable (and this runs before any is placed,
## so none is in the way). The test is a flood fill per candidate, which is
## cheap on a grid this small. Uses no random numbers.
func _gate_steps() -> Array[int]:
	var result: Array[int] = []
	for k in range(BARRICADE_PROTECTED_FIRST_STEPS, route.size() - BARRICADE_EXCLUDED_LAST_STEPS):
		if _route_step_edge(k) != Edge.OPEN:
			continue
		# Put a barricade on the step for the length of the test only, and
		# walk without breaking it.
		var key: int = _step_key(k)
		_barricades[key] = true
		var bypass: bool = reachable_from(start, false).has(finish)
		_barricades.erase(key)
		if not bypass:
			result.append(k)
	return result


## The `_barricades` / `_rubble` key of the edge between route[k] and route[k + 1].
func _step_key(k: int) -> int:
	for dir in 4:
		if route[k] + DIRS[dir] == route[k + 1]:
			return _rubble_key(route[k], dir)
	return -1


## What lies between route[k] and route[k + 1].
func _route_step_edge(k: int) -> Edge:
	for dir in 4:
		if route[k] + DIRS[dir] == route[k + 1]:
			return edge(route[k], dir)
	return Edge.WALL


## Groups the lot squares into buildings of one, two or four squares and
## gives each a height.
func _group_lots() -> void:
	lot_ids.resize(width * height)
	lot_ids.fill(-1)
	for y in height:
		for x in width:
			var c := Vector2i(x, y)
			if is_road(c) or lot_ids[index_of(c)] != -1:
				continue
			var size := Vector2i(1, 1)
			var roll: int = _rng.randi_range(0, 99)
			if roll < 35 and _lot_free(Rect2i(c, Vector2i(2, 2))):
				size = Vector2i(2, 2)
			elif roll < 60 and _lot_free(Rect2i(c, Vector2i(2, 1))):
				size = Vector2i(2, 1)
			elif roll < 85 and _lot_free(Rect2i(c, Vector2i(1, 2))):
				size = Vector2i(1, 2)
			var rect := Rect2i(c, size)
			for oy in size.y:
				for ox in size.x:
					lot_ids[index_of(c + Vector2i(ox, oy))] = lots.size()
			lots.append(rect)
			lot_heights.append(STOREY * _rng.randi_range(2, 6))


## True if every square of `rect` is on the grid, a lot, and in no building yet.
func _lot_free(rect: Rect2i) -> bool:
	for oy in rect.size.y:
		for ox in rect.size.x:
			var c: Vector2i = rect.position + Vector2i(ox, oy)
			if not in_bounds(c) or is_road(c) or lot_ids[index_of(c)] != -1:
				return false
	return true


## Chooses what each building side facing a street is.
func _choose_facades() -> void:
	for y in height:
		for x in width:
			var c := Vector2i(x, y)
			if is_road(c):
				continue
			for dir in 4:
				if is_road(c + DIRS[dir]) and _rng.randi_range(0, 99) < 35:
					_doors[index_of(c) * 4 + dir] = true
