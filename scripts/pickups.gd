class_name Pickups
extends Node3D
## Pickups -- the med kits and ammunition boxes lying in the street, which a
## player takes by walking over them.
##
## Purpose: one node, Main/Pickups, the same path on every machine, holding
## every pickup of the section being played: an id, a Kind and a place. Two
## kinds: a MED_KIT (a player carries at most Player.MAX_MED_KITS; using one
## is a help act: scripts/help_acts.gd) and an AMMO_BOX (one kind for every
## gun: it tops up the spare rounds of both carried guns, Player.host_take_box).
## Where they lie (plan_places, pure data from the section's plan and so its
## seed: the same seed lays the same pickups, on every machine and in a test):
## the level's kits_per_section and boxes_per_section (DifficultyData; the
## baseline's are 0) are spread ALONG THE ROUTE: the route's squares after the
## start square (the finish included) are cut into as many equal stretches as
## there are pickups, in route order, and pickup i lies on a square of stretch
## i (when there are more pickups than squares, a stretch is one square and
## squares are shared); the order of kits and boxes along the route is
## shuffled. On its square it takes one of SPOT_OFFSETS (never one taken
## already), at most MAX_OFFSET from the square's middle on each axis, so
## at least EDGE_CLEARANCE from every side: clear of the rubble and
## barricades (which lie across a square's sides), of the buildings (the
## squares round a street), and of the safe room's doorway and door reach
## (on the finish square's north side). Every generator is seeded by plain
## arithmetic on the plan's seed (SEED_MIX, SEED_SALT), never the global one.
## The test room (Net.level ROOM) lays none unless Net.room_pickups is on
## (--room-pickups, for tests and for looking): then ROOM_PLACES.
## Taking (host only, every physics step, from the host's own copies): a
## player takes a pickup when its feet are within REACH of it on the flat
## and within HEIGHT_REACH of its height, and he may: standing (not down, not
## dead); a kit only with fewer than Player.MAX_MED_KITS carried (bots too);
## a box only if not a bot and a counted gun of his is below its starting
## spare rounds (Player.box_would_help; a bot's spare rounds never run out).
## Pickups are tried in id order and players in the level's order, so two
## players reaching one in the same step: the first takes it, and it is gone
## before the second is tried.
## Networking: only the host lays, takes and restores. It sends every machine
## the whole list (`_receive_all`) when a section starts and on a restart,
## and a late joiner the pickups still lying (send_state_to) before its own
## player is created, on the same ordered channel; when one is taken, every
## machine is told (`_receive_taken`, with the taker's id) and removes it.
## Both messages carry the section number: the next section's pickups take
## the same ids. What a player carries is the host's (scripts/player.gd).
## A client has no message here at all: walking over a pickup is decided
## from the host's copy of the player's position, which is the position the
## client reports for itself (the same trust as all movement).
## Looks (stand-ins, plain shapes built in code; the art side replaces them,
## hung on `picked_up`): a kit is a white box with a red cross of two thin
## boxes on its top and on each long side; a box of ammunition an olive box;
## over each a 3D label (LABEL_*), fixed in size on screen so that it reads
## from a street's length and drawn in the world (a headset sees it too).
## Signals for the art side: picked_up (on every machine, when one is taken).
## Side effects: adds and frees its pickups' nodes; sends the messages above;
## on the host, gives kits and rounds through the Player.
## Scope: two kinds; nothing dropped by players; nothing carried but a kit.

enum Kind { MED_KIT, AMMO_BOX }

## Every machine: a pickup was taken: what, by whom (null if that player is
## unknown here), and where it lay.
signal picked_up(kind: int, by: Player, at: Vector3)

## Metres (flat, feet to the pickup's middle) and metres of height within
## which a player walking over a pickup takes it. First guesses.
const REACH: float = 1.2
const HEIGHT_REACH: float = 1.5
## The places on a street square a pickup may take, metres from its middle
## (x, z): a 3 x 3 grid. MAX_OFFSET is the largest. EDGE_CLEARANCE is the
## least room wanted between a pickup and its square's sides: rubble reaches
## under 2 m into a square, a barricade 0.3 m, and the safe room's door is
## worked from 3 m (a test checks MAX_OFFSET leaves that much).
const SPOT_STEP: float = 4.0
const MAX_OFFSET: float = SPOT_STEP
const EDGE_CLEARANCE: float = 4.0
const SPOT_OFFSETS: Array[Vector2] = [
	Vector2(-SPOT_STEP, -SPOT_STEP), Vector2(0.0, -SPOT_STEP), Vector2(SPOT_STEP, -SPOT_STEP),
	Vector2(-SPOT_STEP, 0.0), Vector2(0.0, 0.0), Vector2(SPOT_STEP, 0.0),
	Vector2(-SPOT_STEP, SPOT_STEP), Vector2(0.0, SPOT_STEP), Vector2(SPOT_STEP, SPOT_STEP),
]
## The placement generator's seed: the plan's seed times SEED_MIX plus
## SEED_SALT (plain arithmetic, the same on every PC; CityBuilder's pieces
## use the same mix with salts below 60000).
const SEED_MIX: int = 1000003
const SEED_SALT: int = 70000
## The test room with --room-pickups: [kind, place], in front of the start.
const ROOM_PLACES: Array[Array] = [
	[Kind.MED_KIT, Vector3(-1.5, 0.0, -4.0)],
	[Kind.AMMO_BOX, Vector3(1.5, 0.0, -4.0)],
]
## The stand-in looks. Sizes in metres; the label's height over the ground,
## its font size, outline and on-screen size (fixed_size: pixel_size is per
## pixel at 1 m), and its words and colours.
const KIT_SIZE := Vector3(0.45, 0.22, 0.32)
const KIT_COLOR := Color(0.95, 0.95, 0.95)
const CROSS_COLOR := Color(0.85, 0.08, 0.08)
const CROSS_LONG: float = 0.2
const CROSS_WIDE: float = 0.06
const CROSS_THICK: float = 0.012
const BOX_SIZE := Vector3(0.5, 0.3, 0.3)
const BOX_COLOR := Color(0.33, 0.38, 0.18)
const LABEL_HEIGHT: float = 0.75
const LABEL_FONT_SIZE: int = 40
const LABEL_OUTLINE: int = 10
const LABEL_PIXEL_SIZE: float = 0.0011
const LABEL_TEXTS: Array[String] = ["MED KIT", "AMMO"]
const LABEL_COLORS: Array[Color] = [Color(1.0, 0.85, 0.85), Color(0.95, 0.9, 0.55)]

## The level (scripts/main.gd), set by it before this enters the tree.
var level: Node = null

## Every machine: the pickups lying now, by id: [kind, place].
var _items: Dictionary = {}
## Every machine: their nodes, by id.
var _nodes: Dictionary = {}
## Host: everything laid when the section started, [id, kind, place], which
## a restart puts back.
var _laid: Array = []


## Where `kits` med kits and `boxes` ammunition boxes lie on the map of
## `plan`, as [kind, place] in route order (see the header for the rule).
## Pure: the same plan always gives the same list.
static func plan_places(plan: CityPlan, kits: int, boxes: int) -> Array:
	var result: Array = []
	var total: int = maxi(kits, 0) + maxi(boxes, 0)
	var stretch: int = plan.route.size() - 1
	if total == 0 or stretch <= 0:
		return result
	var rng := RandomNumberGenerator.new()
	rng.seed = plan.seed_value * SEED_MIX + SEED_SALT
	var kinds: Array[int] = []
	for i in maxi(kits, 0):
		kinds.append(Kind.MED_KIT)
	for i in maxi(boxes, 0):
		kinds.append(Kind.AMMO_BOX)
	# Fisher-Yates with the plan's own generator.
	for i in range(kinds.size() - 1, 0, -1):
		var j: int = rng.randi_range(0, i)
		var swap: int = kinds[i]
		kinds[i] = kinds[j]
		kinds[j] = swap
	var used: Dictionary = {}
	for index: int in total:
		var lo: int = 1 + (index * stretch) / total
		var hi: int = maxi(1 + ((index + 1) * stretch) / total, lo + 1)
		var square: Vector2i = plan.route[rng.randi_range(lo, hi - 1)]
		var taken: Array = used.get(square, [])
		var free: Array[int] = []
		for spot: int in SPOT_OFFSETS.size():
			if not taken.has(spot):
				free.append(spot)
		if free.is_empty():
			# More than nine on one square: never with the levels' counts.
			continue
		var chosen: int = free[rng.randi_range(0, free.size() - 1)]
		taken.append(chosen)
		used[square] = taken
		var offset: Vector2 = SPOT_OFFSETS[chosen]
		result.append([kinds[index], CityBuilder.center_of(plan, square) + Vector3(offset.x, 0.0, offset.y)])
	return result


## How many pickups lie now (this machine's view).
func count() -> int:
	return _items.size()


## The pickups lying now, [id, kind, place], by id.
func items() -> Array:
	var result: Array = []
	var ids: Array = _items.keys()
	ids.sort()
	for id: int in ids:
		result.append([id, int(_items[id][0]), _items[id][1] as Vector3])
	return result


## Host: lays the pickups of the section in play (the city's plan, or the
## test room's when asked) and tells every machine. Called when a section
## (or the level) starts.
func host_place_section() -> void:
	if not multiplayer.is_server():
		return
	_laid.clear()
	var places: Array = []
	var city: CityBuilder = level.get("city") as CityBuilder if level != null else null
	if city != null:
		var data: DifficultyData = Difficulties.current()
		places = plan_places(city.plan, data.kits_per_section, data.boxes_per_section)
	elif Net.room_pickups:
		places = ROOM_PLACES.duplicate(true)
	var number: int = 0
	for place: Array in places:
		_laid.append([number, int(place[0]), place[1] as Vector3])
		number += 1
	host_restore()


## Host: every pickup laid when the section started lies again, on every
## machine (a restarted round).
func host_restore() -> void:
	if not multiplayer.is_server():
		return
	_set_all(_laid)
	_send_all(0, true)


## Host: lays one more pickup of `kind` at `at` and tells every machine;
## returns its id. Tests and the room use it; the city lays by plan.
func host_place_at(kind: int, at: Vector3) -> int:
	if not multiplayer.is_server():
		return -1
	var id: int = 0
	for one: Array in _laid:
		id = maxi(id, int(one[0]) + 1)
	for one: int in _items:
		id = maxi(id, one + 1)
	_laid.append([id, kind, at])
	_add(id, kind, at)
	_send_all(0, true)
	return id


## Host: tells machine `peer` (joining) the pickups lying now.
func send_state_to(peer: int) -> void:
	if multiplayer.is_server() and peer != multiplayer.get_unique_id():
		_send_all(peer, false)


## Every machine: removes every pickup (the map is going).
func clear_here() -> void:
	_set_all([])


func _physics_process(_delta: float) -> void:
	if not multiplayer.is_server() or _items.is_empty() or level == null:
		return
	var players: Array = level.call("all_players")
	var ids: Array = _items.keys()
	ids.sort()
	for id: int in ids:
		var kind: int = int(_items[id][0])
		var at: Vector3 = _items[id][1]
		for one: Player in players:
			if _may_take(one, kind, at):
				_host_take(id, one)
				break


## Host: whether `one` takes a pickup of `kind` at `at` now (the header's rules).
func _may_take(one: Player, kind: int, at: Vector3) -> bool:
	if one == null or not is_instance_valid(one) or one.is_queued_for_deletion() or not one.is_standing():
		return false
	var feet: Vector3 = one.global_position
	if Vector2(feet.x - at.x, feet.z - at.z).length() > REACH or absf(feet.y - at.y) > HEIGHT_REACH:
		return false
	match kind:
		Kind.MED_KIT:
			return one.med_kits < Player.MAX_MED_KITS
		Kind.AMMO_BOX:
			return one.box_would_help()
	return false


## Host: `one` takes pickup `id`: its effect, then gone everywhere.
func _host_take(id: int, one: Player) -> void:
	var kind: int = int(_items[id][0])
	var at: Vector3 = _items[id][1]
	match kind:
		Kind.MED_KIT:
			one.host_set_med_kits(one.med_kits + 1)
		Kind.AMMO_BOX:
			one.host_take_box()
	_remove(id)
	picked_up.emit(kind, one, at)
	Net.send_ready(self, &"_receive_taken", [Net.section, id, one.peer_id])


## Host: sends the pickups lying now to `peer`, or (`everyone`) to every
## ready machine.
func _send_all(peer: int, everyone: bool) -> void:
	var ids := PackedInt32Array()
	var kinds := PackedInt32Array()
	var places := PackedVector3Array()
	for one: Array in items():
		ids.append(int(one[0]))
		kinds.append(int(one[1]))
		places.append(one[2] as Vector3)
	if everyone:
		Net.send_ready(self, &"_receive_all", [Net.section, ids, kinds, places])
	else:
		_receive_all.rpc_id(peer, Net.section, ids, kinds, places)


## This machine's pickups become `list` ([id, kind, place] each).
func _set_all(list: Array) -> void:
	for id: int in _items.keys():
		_remove(id)
	for one: Array in list:
		_add(int(one[0]), int(one[1]), one[2] as Vector3)


func _add(id: int, kind: int, at: Vector3) -> void:
	if _items.has(id):
		_remove(id)
	_items[id] = [kind, at]
	var node: Node3D = _make_look(kind)
	node.name = "Pickup%d" % id
	node.position = at
	add_child(node)
	_nodes[id] = node


func _remove(id: int) -> void:
	_items.erase(id)
	var node: Node = _nodes.get(id) as Node
	_nodes.erase(id)
	if node != null and is_instance_valid(node):
		remove_child(node)
		node.queue_free()


## The player node with network id `id`, or null.
func _player(id: int) -> Player:
	if not is_inside_tree():
		return null
	for node: Node in get_tree().get_nodes_in_group("players"):
		var one := node as Player
		if one != null and one.peer_id == id and not one.is_queued_for_deletion():
			return one
	return null


# --- Looks (stand-ins) -------------------------------------------------------

## A pickup's stand-in: its box (and cross) on the ground and its label.
func _make_look(kind: int) -> Node3D:
	var holder := Node3D.new()
	if kind == Kind.MED_KIT:
		_add_mesh(holder, KIT_SIZE, Vector3(0.0, KIT_SIZE.y / 2.0, 0.0), KIT_COLOR)
		# The cross on the top, and on each long side.
		var top: float = KIT_SIZE.y + CROSS_THICK / 2.0
		_add_mesh(holder, Vector3(CROSS_LONG, CROSS_THICK, CROSS_WIDE), Vector3(0.0, top, 0.0), CROSS_COLOR)
		_add_mesh(holder, Vector3(CROSS_WIDE, CROSS_THICK, CROSS_LONG), Vector3(0.0, top, 0.0), CROSS_COLOR)
		for side: float in [-1.0, 1.0]:
			var face: float = side * (KIT_SIZE.z / 2.0 + CROSS_THICK / 2.0)
			var short: float = minf(CROSS_LONG, KIT_SIZE.y * 0.8)
			_add_mesh(holder, Vector3(short, CROSS_WIDE, CROSS_THICK), Vector3(0.0, KIT_SIZE.y / 2.0, face), CROSS_COLOR)
			_add_mesh(holder, Vector3(CROSS_WIDE, short, CROSS_THICK), Vector3(0.0, KIT_SIZE.y / 2.0, face), CROSS_COLOR)
	else:
		_add_mesh(holder, BOX_SIZE, Vector3(0.0, BOX_SIZE.y / 2.0, 0.0), BOX_COLOR)
	var label := Label3D.new()
	label.name = "Label"
	label.text = LABEL_TEXTS[kind]
	label.modulate = LABEL_COLORS[kind]
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.fixed_size = true
	label.font_size = LABEL_FONT_SIZE
	label.outline_size = LABEL_OUTLINE
	label.pixel_size = LABEL_PIXEL_SIZE
	label.position = Vector3(0.0, LABEL_HEIGHT, 0.0)
	holder.add_child(label)
	return holder


func _add_mesh(holder: Node3D, size: Vector3, at: Vector3, color: Color) -> void:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	var box := BoxMesh.new()
	box.size = size
	box.material = material
	var mesh := MeshInstance3D.new()
	mesh.mesh = box
	mesh.position = at
	holder.add_child(mesh)


# --- Network -----------------------------------------------------------------

## Runs on the other machines: the pickups lying now in section `section`.
@rpc("authority", "call_remote", "reliable")
func _receive_all(section: int, ids: PackedInt32Array, kinds: PackedInt32Array, places: PackedVector3Array) -> void:
	if section != Net.section:
		return
	var list: Array = []
	for index: int in mini(ids.size(), mini(kinds.size(), places.size())):
		list.append([ids[index], kinds[index], places[index]])
	_set_all(list)


## Runs on the other machines: pickup `id` of section `section` was taken by
## the player with id `by_id`.
@rpc("authority", "call_remote", "reliable")
func _receive_taken(section: int, id: int, by_id: int) -> void:
	if section != Net.section or not _items.has(id):
		return
	var kind: int = int(_items[id][0])
	var at: Vector3 = _items[id][1]
	_remove(id)
	picked_up.emit(kind, _player(by_id), at)
