class_name Pickups
extends Node3D
## Pickups -- the med kits and ammunition piles lying in the street, which a
## player takes by HOLDING the use action beside them.
##
## Purpose: one node, Main/Pickups, the same path on every machine, holding
## every pickup of the section being played: an id, a Kind and a place. Two
## kinds: a MED_KIT, a single item (taken by one player, then gone; a player
## carries at most Player.MAX_MED_KITS; using one is a help act:
## scripts/help_acts.gd), and an AMMO_PILE (one kind for every gun), which is
## NOT used up: it stays where it lies, and each place in the game (Player.slot,
## so a person taking over a bot's place, or rejoining, does not start again;
## a bot's place counts like anyone's) may use a given pile the level's
## pile_uses_per_player times (DifficultyData; 0: no limit). A use gives what
## a box always gave (Player.host_take_box: each counted gun topped up by the
## level's share, DifficultyData.box_topped_up). Uses are forgotten when a
## round restarts and when a section's pickups are laid (a new section, a new
## run). Walking over a pickup does nothing.
## Where they lie (plan_places, pure data from the section's plan and so its
## seed: the same seed lays the same pickups, on every machine and in a test):
## the level's kits_per_section and boxes_per_section (DifficultyData; the
## field keeps its old name: it is the number of piles; the baseline's are
## 0) are spread ALONG THE ROUTE: the route's squares after the start square
## (the finish included) are cut into as many equal stretches as there are
## pickups, in route order, and pickup i lies on a square of stretch i (when
## there are more pickups than squares, a stretch is one square and squares
## are shared); the order of kits and piles along the route is shuffled. On
## its square it takes one of SPOT_OFFSETS (never one taken already), at most
## MAX_OFFSET from the square's middle on each axis, so at least
## EDGE_CLEARANCE from every side: clear of the rubble and barricades (which
## lie across a square's sides), of the buildings (the squares round a
## street), and of the safe room's doorway and door reach (on the finish
## square's north side). Every generator is seeded by plain arithmetic on the
## plan's seed (SEED_MIX, SEED_SALT), never the global one. The test room
## (Net.level ROOM) lays none unless Net.room_pickups is on (--room-pickups,
## for tests and for looking): then ROOM_PLACES.
## Taking is a timed act of scripts/help_acts.gd (the PICKUP kind: the same
## mechanism as helping a teammate up; it calls choice_for, may_take_now and
## host_take here). A player may take a pickup (refusal_for, this machine's
## copies) when he stands (not down, not dead); a kit only with fewer than
## Player.MAX_MED_KITS carried (bots too); a pile only while his place has
## uses of it left and it would give him something (Player.box_would_help: a
## bot's spare rounds never run out, so a bot gains nothing and never uses
## one). He reaches one (reaches) with his feet within REACH of its middle on
## the flat and within HEIGHT_REACH of its height, and faces it (faces):
## within FACING_HALF_ANGLE either side of where his body faces, on the flat;
## no aim is needed. A use that would give nothing is refused and spends
## nothing.
## Highlight (a look, decided on each machine for the player its screen shows,
## is_own, every physics step): a pickup within HIGHLIGHT_RANGE of him (flat)
## is BRIGHT when he may take it and DULL when he may not (kits full, his
## place's uses of a pile spent, nothing to gain, down), OFF beyond it or when
## he is dead or absent. highlight_of() gives the state; highlight_changed
## tells the art side. Stand-in look: a flat disc of light on the ground
## under the pickup, warm yellow and strong for BRIGHT (with a mild warm glow
## on the pickup itself), a faint cool blue-grey for DULL, none for OFF.
## Networking: only the host lays, takes, counts uses and restores. It sends
## every machine the whole list (`_receive_all`) when a section starts and on
## a restart (marked fresh: each machine forgets which piles its player has
## used up), and a late joiner the pickups still lying (send_state_to), then
## which piles its place has used up (`_receive_used_up`), before its own
## player is created, on the same ordered channel. When a kit is taken every
## machine is told (`_receive_taken`, with the taker's id) and removes it;
## when a pile is used every machine is told (`_receive_pile_used`, for the
## art side's signal) and it stays; the owner of the place that used it is
## sent the piles his place has used up (`_receive_used_up`) when that
## changes. Every message carries the section number: the next section's
## pickups take the same ids. Nothing here is sent by a client: the hold is
## HelpActs' message, which carries nothing.
## Looks (stand-ins, plain shapes built in code; no text; the art side
## replaces them, hung on `picked_up` and `highlight_changed`): a kit is a
## white box with a red cross of two thin boxes on its top and on each long
## side; a pile a heap of PILE_BOXES olive boxes, each a little turned.
## Signals for the art side: picked_up (on every machine, when a kit is taken
## or a pile used), highlight_changed (this machine's highlight of one).
## Side effects: adds and frees its pickups' nodes; sends the messages above;
## on the host, gives kits and rounds through the Player.
## Scope: two kinds; nothing dropped by players; nothing carried but a kit.

enum Kind { MED_KIT, AMMO_PILE }
## Why a player may not take a pickup now (NONE: he may).
enum Refusal { NONE, NOT_STANDING, CARRYING_ONE, ALREADY_USED, NOTHING_TO_GAIN }
## A pickup's highlight on this machine.
enum Highlight { OFF, BRIGHT, DULL }

## Every machine: a kit was taken or a pile used: what, by whom (null if that
## player is unknown here), and where it lies (lay).
signal picked_up(kind: int, by: Player, at: Vector3)
## Every machine: the highlight of pickup `id` on this screen became `state`
## (a Highlight). For the art side: the real look of near and out-of-reach.
signal highlight_changed(id: int, kind: int, state: int)

## Metres (flat, feet to the pickup's middle) and metres of height within
## which a player reaches a pickup. First guesses.
const REACH: float = 1.5
const HEIGHT_REACH: float = 1.5
## A player faces a pickup when its middle is within this many degrees,
## either side, of where his body faces (flat). Rough on purpose: no aim.
## First guess.
const FACING_HALF_ANGLE: float = 60.0
## A pickup nearer than this (metres, flat) counts as faced whatever the
## angle: one under the player's feet.
const FACING_MIN_DISTANCE: float = 0.05
## Metres (flat) within which a pickup is highlighted for the player this
## screen shows. First guess.
const HIGHLIGHT_RANGE: float = 4.0
## What the HUD calls each kind, and says when one may not be taken (by
## Refusal). Words only on the owner's screen, never on the pickup.
const KIND_NAMES: Array[String] = ["med kit", "ammunition"]
const REFUSAL_TEXTS: Array[String] = ["", "Down", "Carrying one", "Already used", "Nothing to gain"]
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
	[Kind.AMMO_PILE, Vector3(1.5, 0.0, -4.0)],
]
## The stand-in looks. Sizes in metres.
const KIT_SIZE := Vector3(0.45, 0.22, 0.32)
const KIT_COLOR := Color(0.95, 0.95, 0.95)
const CROSS_COLOR := Color(0.85, 0.08, 0.08)
const CROSS_LONG: float = 0.2
const CROSS_WIDE: float = 0.06
const CROSS_THICK: float = 0.012
## One olive box of a pile.
const BOX_SIZE := Vector3(0.5, 0.3, 0.3)
const BOX_COLOR := Color(0.33, 0.38, 0.18)
## The heap: each box's middle (x, z; y is its layer, counted from the ground)
## and its turn in degrees about the upright: three, two, one.
const PILE_BOXES: Array[Array] = [
	[Vector3(-0.52, 0.0, 0.02), 4.0], [Vector3(0.0, 0.0, -0.03), -6.0], [Vector3(0.53, 0.0, 0.04), 9.0],
	[Vector3(-0.27, 1.0, 0.0), -8.0], [Vector3(0.28, 1.0, 0.03), 5.0],
	[Vector3(0.02, 2.0, 0.0), 14.0],
]
## The highlight's stand-in: a flat disc of light on the ground under the
## pickup (radius by kind, RING_THICK thick), warm and strong for BRIGHT, a
## faint cool blue-grey for DULL, and for BRIGHT a mild warm glow on the pickup itself
## as well. Colours and sizes are first guesses.
const BRIGHT_GLOW := Color(1.0, 0.85, 0.45)
const BRIGHT_ENERGY: float = 0.35
const BRIGHT_RING := Color(1.0, 0.85, 0.3, 0.6)
const DULL_RING := Color(0.5, 0.62, 0.85, 0.35)
const RING_RADII: Array[float] = [0.5, 0.95]
const RING_THICK: float = 0.01
const RING_NAME: String = "HighlightRing"

## The level (scripts/main.gd), set by it before this enters the tree.
var level: Node = null

## Every machine: the pickups lying now, by id: [kind, place].
var _items: Dictionary = {}
## Every machine: their nodes, by id.
var _nodes: Dictionary = {}
## Host: everything laid when the section started, [id, kind, place], which
## a restart puts back.
var _laid: Array = []
## Host: uses of each pile, by pile id: {slot: uses}.
var _uses: Dictionary = {}
## Every machine but the host: the piles this machine's own player's place has
## used up (the host's word), by id.
var _used_up_here: Dictionary = {}
## Every machine: each pickup's highlight on this screen, by id.
var _highlight: Dictionary = {}


## Where `kits` med kits and `piles` ammunition piles lie on the map of
## `plan`, as [kind, place] in route order (see the header for the rule).
## Pure: the same plan always gives the same list.
static func plan_places(plan: CityPlan, kits: int, piles: int) -> Array:
	var result: Array = []
	var total: int = maxi(kits, 0) + maxi(piles, 0)
	var stretch: int = plan.route.size() - 1
	if total == 0 or stretch <= 0:
		return result
	var rng := RandomNumberGenerator.new()
	rng.seed = plan.seed_value * SEED_MIX + SEED_SALT
	var kinds: Array[int] = []
	for i in maxi(kits, 0):
		kinds.append(Kind.MED_KIT)
	for i in maxi(piles, 0):
		kinds.append(Kind.AMMO_PILE)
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


## True for a kind taken by one player and then gone (a med kit); false for
## a pile, which stays.
static func is_single(kind: int) -> bool:
	return kind != Kind.AMMO_PILE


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


## The kind of pickup `id`, or -1 when none lies with that id.
func kind_of(id: int) -> int:
	return int(_items[id][0]) if _items.has(id) else -1


## Where pickup `id` lies (Vector3.INF when none does).
func place_of(id: int) -> Vector3:
	return _items[id][1] if _items.has(id) else Vector3.INF


# --- The rules (any machine, its own copies) ---------------------------------

## True when `one`'s feet are within REACH (flat) and HEIGHT_REACH of `at`.
static func reaches(one: Player, at: Vector3) -> bool:
	var feet: Vector3 = one.global_position
	return Vector2(feet.x - at.x, feet.z - at.z).length() <= REACH and absf(feet.y - at.y) <= HEIGHT_REACH


## True when `at` is within FACING_HALF_ANGLE of where `one`'s body faces (flat).
static func faces(one: Player, at: Vector3) -> bool:
	var forward: Vector3 = -one.global_transform.basis.z
	var to: Vector3 = at - one.global_position
	var flat_to := Vector2(to.x, to.z)
	if flat_to.length() < FACING_MIN_DISTANCE:
		return true
	return absf(Vector2(forward.x, forward.z).angle_to(flat_to)) <= deg_to_rad(FACING_HALF_ANGLE)


## Why `one` may not take pickup `id` now (a Refusal; NONE: he may), from
## this machine's copies: a client knows its own player's kits, rounds and
## used-up piles, as the host told it.
func refusal_for(one: Player, id: int) -> int:
	if one == null or not one.is_standing():
		return Refusal.NOT_STANDING
	match kind_of(id):
		Kind.MED_KIT:
			return Refusal.CARRYING_ONE if one.med_kits >= Player.MAX_MED_KITS else Refusal.NONE
		Kind.AMMO_PILE:
			if used_up(one, id):
				return Refusal.ALREADY_USED
			return Refusal.NONE if one.box_would_help() else Refusal.NOTHING_TO_GAIN
	return Refusal.NOT_STANDING


## True when `one` reaches pickup `id`, faces it and may take it.
func may_take_now(one: Player, id: int) -> bool:
	if not _items.has(id) or one == null or not is_instance_valid(one):
		return false
	var at: Vector3 = _items[id][1]
	return reaches(one, at) and faces(one, at) and refusal_for(one, id) == Refusal.NONE


## The pickup `one` would take by holding the use action now: the nearest
## (flat) he reaches, faces and may take, leaving out the ids in `busy`
## (single items someone else is taking); -1 when none.
func choice_for(one: Player, busy: Array = []) -> int:
	return _nearest(one, busy, true)


## The nearest pickup `one` reaches and faces, whether or not he may take it
## (the HUD says why not); -1 when none.
func in_reach_of(one: Player) -> int:
	return _nearest(one, [], false)


func _nearest(one: Player, busy: Array, takeable: bool) -> int:
	if one == null or not is_instance_valid(one):
		return -1
	var best: int = -1
	var best_distance: float = INF
	for item: Array in items():
		var id: int = item[0]
		var at: Vector3 = item[2]
		if busy.has(id) or not reaches(one, at) or not faces(one, at):
			continue
		if takeable and refusal_for(one, id) != Refusal.NONE:
			continue
		var distance: float = Vector2(one.global_position.x - at.x, one.global_position.z - at.z).length()
		if distance < best_distance:
			best_distance = distance
			best = id
	return best


## True when the place of `one` has no uses of pile `id` left: on the host
## from its count (by Player.slot); elsewhere only for this machine's own
## player, as the host told it (false for anyone else).
func used_up(one: Player, id: int) -> bool:
	if one == null:
		return false
	if multiplayer.is_server():
		return _spent(one.slot, id)
	return one.is_own() and _used_up_here.has(id)


## Host: how many times place `slot` has used pile `id` since the uses were
## last forgotten.
func uses_of(slot: int, id: int) -> int:
	var by_slot: Dictionary = _uses.get(id, {})
	return int(by_slot.get(slot, 0))


## Host: true when place `slot` has no uses of pile `id` left.
func _spent(slot: int, id: int) -> bool:
	var limit: int = Difficulties.current().pile_uses_per_player
	return limit > 0 and uses_of(slot, id) >= limit


## Host: the piles place `slot` has used up, by id.
func _used_up_ids(slot: int) -> PackedInt32Array:
	var result := PackedInt32Array()
	for item: Array in items():
		if int(item[1]) == Kind.AMMO_PILE and _spent(slot, int(item[0])):
			result.append(int(item[0]))
	return result


## This machine's highlight of pickup `id` (a Highlight).
func highlight_of(id: int) -> int:
	return int(_highlight.get(id, Highlight.OFF))


# --- The host's -----------------------------------------------------------------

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


## Host: every pickup laid when the section started lies again, and every
## place's uses of the piles are forgotten, on every machine (a restarted
## round, a new section).
func host_restore() -> void:
	if not multiplayer.is_server():
		return
	_uses.clear()
	_set_all(_laid)
	_send_all(0, true, true)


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
	_send_all(0, true, false)
	return id


## Host: `one` takes pickup `id` (the end of HelpActs' PICKUP act): a kit is
## his and gone everywhere; a pile gives him its rounds and counts one use
## for his place. Refused (false, nothing changes, nothing spent) when he may
## not take it now (refusal_for) or it is not there.
func host_take(id: int, one: Player) -> bool:
	if not multiplayer.is_server() or not _items.has(id) or refusal_for(one, id) != Refusal.NONE:
		return false
	var kind: int = int(_items[id][0])
	var at: Vector3 = _items[id][1]
	match kind:
		Kind.MED_KIT:
			one.host_set_med_kits(one.med_kits + 1)
			_remove(id)
			picked_up.emit(kind, one, at)
			Net.send_ready(self, &"_receive_taken", [Net.section, id, one.peer_id])
		Kind.AMMO_PILE:
			if not one.host_take_box():
				return false
			var by_slot: Dictionary = _uses.get(id, {})
			by_slot[one.slot] = int(by_slot.get(one.slot, 0)) + 1
			_uses[id] = by_slot
			picked_up.emit(kind, one, at)
			Net.send_ready(self, &"_receive_pile_used", [Net.section, id, one.peer_id])
			_send_used_up(one)
	return true


## Host: tells machine `peer` (joining) the pickups lying now and which piles
## its place has used up.
func send_state_to(peer: int) -> void:
	if multiplayer.is_server() and peer != multiplayer.get_unique_id():
		_send_all(peer, false, true)
		_receive_used_up.rpc_id(peer, Net.section, _used_up_ids(Net.slot_of(peer)))


## Every machine: removes every pickup (the map is going).
func clear_here() -> void:
	_set_all([])
	_used_up_here.clear()


## Host: the owner of `one` (a client's person) is told the piles his place
## has used up.
func _send_used_up(one: Player) -> void:
	if one.is_bot() or one.is_local() or not multiplayer.get_peers().has(one.peer_id) or not Net.ready_peers.has(one.peer_id):
		return
	_receive_used_up.rpc_id(one.peer_id, Net.section, _used_up_ids(one.slot))


## Host: sends the pickups lying now to `peer`, or (`everyone`) to every
## ready machine; `fresh`: the uses were forgotten.
func _send_all(peer: int, everyone: bool, fresh: bool) -> void:
	var ids := PackedInt32Array()
	var kinds := PackedInt32Array()
	var places := PackedVector3Array()
	for one: Array in items():
		ids.append(int(one[0]))
		kinds.append(int(one[1]))
		places.append(one[2] as Vector3)
	if everyone:
		Net.send_ready(self, &"_receive_all", [Net.section, ids, kinds, places, fresh])
	else:
		_receive_all.rpc_id(peer, Net.section, ids, kinds, places, fresh)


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
	_highlight[id] = Highlight.OFF


func _remove(id: int) -> void:
	_items.erase(id)
	_highlight.erase(id)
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


# --- The highlight (every machine, for the player this screen shows) -----------

func _physics_process(_delta: float) -> void:
	if _items.is_empty():
		return
	var own: Player = level.get("player") as Player if level != null else null
	if own != null and (not is_instance_valid(own) or own.is_queued_for_deletion()):
		own = null
	for id: int in _items.keys():
		var state: int = Highlight.OFF
		if own != null and own.is_alive():
			var at: Vector3 = _items[id][1]
			if Vector2(own.global_position.x - at.x, own.global_position.z - at.z).length() <= HIGHLIGHT_RANGE:
				state = Highlight.BRIGHT if refusal_for(own, id) == Refusal.NONE else Highlight.DULL
		if state != highlight_of(id):
			_highlight[id] = state
			_show_highlight(id, state)
			highlight_changed.emit(id, int(_items[id][0]), state)


## The stand-in look of `state` on pickup `id` (none headless): its ring
## shown in the state's colour, and the warm glow on its meshes for BRIGHT.
func _show_highlight(id: int, state: int) -> void:
	var node: Node3D = _nodes.get(id) as Node3D
	if node == null or DisplayServer.get_name() == "headless":
		return
	for mesh: Node in node.get_children():
		var shape := mesh as MeshInstance3D
		var primitive: PrimitiveMesh = shape.mesh as PrimitiveMesh if shape != null else null
		if primitive == null:
			continue
		var material := primitive.material as StandardMaterial3D
		if material == null:
			continue
		if shape.name == RING_NAME:
			shape.visible = state != Highlight.OFF
			material.albedo_color = BRIGHT_RING if state == Highlight.BRIGHT else DULL_RING
			continue
		material.emission_enabled = state == Highlight.BRIGHT
		material.emission = BRIGHT_GLOW
		material.emission_energy_multiplier = BRIGHT_ENERGY


# --- Looks (stand-ins) -------------------------------------------------------

## A pickup's stand-in on the ground: a kit with its crosses, or a heap of
## boxes. No text.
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
		for box: Array in PILE_BOXES:
			var spot: Vector3 = box[0]
			var at := Vector3(spot.x, BOX_SIZE.y * (spot.y + 0.5), spot.z)
			_add_mesh(holder, BOX_SIZE, at, BOX_COLOR, float(box[1]))
	# The highlight's ring, hidden until the highlight is on (unshaded, so it
	# reads the same in any light; no shadow).
	var ring_material := StandardMaterial3D.new()
	ring_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ring_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ring_material.albedo_color = DULL_RING
	var disc := CylinderMesh.new()
	disc.top_radius = RING_RADII[kind]
	disc.bottom_radius = RING_RADII[kind]
	disc.height = RING_THICK
	disc.material = ring_material
	var ring := MeshInstance3D.new()
	ring.name = RING_NAME
	ring.mesh = disc
	ring.position = Vector3(0.0, RING_THICK / 2.0, 0.0)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring.visible = false
	holder.add_child(ring)
	return holder


func _add_mesh(holder: Node3D, size: Vector3, at: Vector3, color: Color, turn_degrees: float = 0.0) -> void:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	var box := BoxMesh.new()
	box.size = size
	box.material = material
	var mesh := MeshInstance3D.new()
	mesh.mesh = box
	mesh.position = at
	mesh.rotation.y = deg_to_rad(turn_degrees)
	holder.add_child(mesh)


# --- Network -----------------------------------------------------------------

## Runs on the other machines: the pickups lying now in section `section`;
## `fresh`: every place's uses were forgotten (a restart, a new section).
@rpc("authority", "call_remote", "reliable")
func _receive_all(section: int, ids: PackedInt32Array, kinds: PackedInt32Array, places: PackedVector3Array, fresh: bool) -> void:
	if section != Net.section:
		return
	var list: Array = []
	for index: int in mini(ids.size(), mini(kinds.size(), places.size())):
		list.append([ids[index], kinds[index], places[index]])
	_set_all(list)
	if fresh:
		_used_up_here.clear()


## Runs on the other machines: med kit `id` of section `section` was taken
## by the player with id `by_id`.
@rpc("authority", "call_remote", "reliable")
func _receive_taken(section: int, id: int, by_id: int) -> void:
	if section != Net.section or not _items.has(id):
		return
	var kind: int = int(_items[id][0])
	var at: Vector3 = _items[id][1]
	_remove(id)
	picked_up.emit(kind, _player(by_id), at)


## Runs on the other machines: pile `id` of section `section` was used by the
## player with id `by_id`. It stays.
@rpc("authority", "call_remote", "reliable")
func _receive_pile_used(section: int, id: int, by_id: int) -> void:
	if section != Net.section or not _items.has(id):
		return
	picked_up.emit(int(_items[id][0]), _player(by_id), _items[id][1] as Vector3)


## Runs on a client: the piles of section `section` its own player's place
## has used up (all of them: the list replaces the last).
@rpc("authority", "call_remote", "reliable")
func _receive_used_up(section: int, ids: PackedInt32Array) -> void:
	if section != Net.section:
		return
	_used_up_here.clear()
	for id: int in ids:
		_used_up_here[id] = true
