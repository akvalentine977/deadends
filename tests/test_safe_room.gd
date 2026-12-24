extends TestCase
## The safe room (scripts/safe_room.gd) in the game's own level scene: where
## it stands, what is solid, who may work its door and when, what the use key
## does, and what a completed section, a new section and a restarted round do
## to the door. The two-machine side is tests/net/safe_room_driver.gd.

## A run seed whose first two sections both have barricades, as in
## tests/test_sections.gd.
const SEED: int = 99
const PHYSICS_FPS: int = 60
## Physics steps a change is given to be noticed by the level.
const NOTICE_FRAMES: int = 10
## Physics steps beyond the level's pause before the next section must be in.
const LOAD_MARGIN_FRAMES: int = 20
## Physics steps the walkable-area map is given to come into use.
const NAV_FRAMES: int = 240
## Net id given to a second, remote player made inside this test.
const OTHER_ID: int = 2
## Damage that kills anything in the game at once.
const LETHAL: float = 100000.0
## Height rays are cast at, in metres: through the doorway, under its top.
const RAY_HEIGHT: float = 1.0
## Metres inside and outside the door's reach the reach checks stand at.
const REACH_MARGIN: float = 0.5
## Metres from the door's middle a player stands to work it with the key.
const STAND_OFF: float = 2.0
## A key no action has by default: the use action is rebound to it while the
## door's offers are checked, so they must name the binding, not "E".
const REBOUND_USE_KEY: Key = KEY_G
## Metres south of the finish square's middle: out of the door's reach.
const OUT_OF_REACH: float = 4.0
## Metres a path may end from the middle of the room and still count.
const NAV_TOLERANCE: float = 1.0
## Metres above the doorway's top the ray that must hit the lintel passes.
const OVER_DOOR: float = 0.5
## Metres above the floor the "at any height" check looks.
const HEAD_HEIGHT: float = 1.5
## Physics steps a key is held, a tap lasts, and a small change settles in.
const HOLD_FRAMES: int = 3
const TAP_FRAMES: int = 2
const SETTLE_FRAMES: int = 2
## Seconds this test holds a completed section before the next loads, so that
## it can act inside the gap (in play there is no wait but the loading).
const TEST_PAUSE: float = 4.0
## Height above the floor of the ray that must pass through the door's window.
const WINDOW_RAY_HEIGHT: float = 1.6
## Metres from the door's plane the zombie and the player of the blow check stand.
const BLOW_STAND: float = 0.55
## Metres beyond the doorway rule's own clearance a player stands to be clear of it.
const CLEAR_MARGIN: float = 0.1
## Physics steps that outlast the door's interval between uses.
const INTERVAL_FRAMES: int = int(SafeRoom.USE_INTERVAL * PHYSICS_FPS) + 2


func run() -> void:
	var saved_level: Net.Level = Net.level
	var saved_forced: int = Net.forced_seed
	Net.level = Net.Level.CITY
	Net.forced_seed = SEED
	Net.begin_section(SEED, 0, 2)
	var main: Node3D = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	main.spawner.max_alive = 0
	main.section_pause = TEST_PAUSE
	await physics_frames(int(main.SECTION_SETTLE * PHYSICS_FPS) + NOTICE_FRAMES)
	var me: Player = main.player
	check(me != null and main.city != null and main.city.safe_room != null,
		"the city level has a player and a safe room: player=%s, city=%s" % [me != null, main.city != null])
	if me == null or main.city == null or main.city.safe_room == null:
		main.queue_free()
		return
	me.reads_input = false
	var room: SafeRoom = main.city.safe_room
	check(main.city.start_room == null and main.get_node_or_null("City/StartRoom") == null and main.get_node_or_null("City/EdgeSouth") != null,
		"the first section begins in the street: start room=%s, whole south wall=%s" % [main.city.start_room, main.get_node_or_null("City/EdgeSouth") != null])
	_check_place(main, room)
	await _check_walk_in(main, room)
	# A second living player at the start, so that nothing below completes
	# the section while the door's rules are being tried.
	main._create_player(OTHER_ID, main.player_spawns[1])
	await _check_door_rules(main, room, me)
	await _check_use_key(main, room, me)
	main._remove_player(OTHER_ID)
	await physics_frames(SETTLE_FRAMES)
	await _check_sections_and_rounds(main, room, me)
	main.queue_free()
	await physics_frames(SETTLE_FRAMES)
	Net.level = saved_level
	Net.forced_seed = saved_forced
	Net.begin_section(0, 0, Sections.DEFAULT_COUNT)


# --- Where it stands and what is solid ---------------------------------------------

func _check_place(main: Node3D, room: SafeRoom) -> void:
	var city: CityBuilder = main.city
	check(main.get_node_or_null("City/SafeRoom") == room, "the room is the node City/SafeRoom, which is %s" % main.get_node_or_null("City/SafeRoom"))
	var finish: Vector3 = city.cell_center(city.plan.finish)
	var edge: float = -city.map_size().y / 2.0
	var door: Vector3 = room.door_position()
	check(is_equal_approx(door.x, finish.x) and is_equal_approx(door.z, edge - CityBuilder.EDGE_WALL_THICKNESS / 2.0),
		"the doorway is in the edge wall at the middle of the finish square's north side: door (%.1f, %.1f), expected (%.1f, %.1f)" % [
			door.x, door.z, finish.x, edge - CityBuilder.EDGE_WALL_THICKNESS / 2.0])
	var on_floor: bool = room.contains(room.center())
	var at_head: bool = room.contains(room.center() + Vector3(0.0, HEAD_HEIGHT, 0.0))
	check(on_floor and at_head, "the middle of the room is inside, at any height: on the floor %s, %.1f m up %s" % [on_floor, HEAD_HEIGHT, at_head])
	var wrongly: Array[bool] = [room.contains(finish), room.contains(door), room.contains(city.cell_center(city.plan.start))]
	check(not wrongly.has(true), "the finish square, the doorway and the start are not inside: inside=%s" % [wrongly])
	check(room.center().z < edge - CityBuilder.EDGE_WALL_THICKNESS, "the room lies beyond the north edge wall, centre z %.1f, wall from %.1f" % [room.center().z, edge])
	check(room.is_closed() and (room.get_node("Door") as StaticBody3D).collision_layer == 1
			and not (room.get_node("Door/CollisionShape3D") as CollisionShape3D).disabled,
		"the door starts closed and solid, closed=%s, layer %d, shape off=%s" % [room.is_closed(), (room.get_node("Door") as StaticBody3D).collision_layer,
			(room.get_node("Door/CollisionShape3D") as CollisionShape3D).disabled])
	room.host_set_closed(false)
	check(not room.is_closed() and (room.get_node("Door") as StaticBody3D).collision_layer == 0, "opened, it is not solid: closed=%s, layer %d" % [room.is_closed(), (room.get_node("Door") as StaticBody3D).collision_layer])
	var from: Vector3 = finish + Vector3(0.0, RAY_HEIGHT, 0.0)
	var into: Vector3 = room.center() + Vector3(0.0, RAY_HEIGHT, -SafeRoom.DEPTH)
	check(_ray_hits(main, from, into) == "WallBack", "a ray from the finish square through the open doorway reaches the room's back wall, hit '%s'" % _ray_hits(main, from, into))
	var beside: Vector3 = Vector3(SafeRoom.DOOR_WIDTH, 0.0, 0.0)
	check(_ray_hits(main, from + beside, into + beside) == "EdgeNorthEast", "a ray beside the doorway hits the edge wall, hit '%s'" % _ray_hits(main, from + beside, into + beside))
	check(_ray_hits(main, from - beside, into - beside) == "EdgeNorthWest", "and on the other side, hit '%s'" % _ray_hits(main, from - beside, into - beside))
	var over := Vector3(0.0, SafeRoom.DOOR_HEIGHT + OVER_DOOR - RAY_HEIGHT, 0.0)
	check(_ray_hits(main, from + over, into + over) == "Lintel", "a ray over the doorway hits the piece above it, hit '%s'" % _ray_hits(main, from + over, into + over))
	room.host_set_closed(true)
	check(_ray_hits(main, from, into) == "Door" and (room.get_node("Door") as StaticBody3D).collision_layer == 1,
		"closed, the door is solid on the world layer and stops the ray, hit '%s', layer %d" % [_ray_hits(main, from, into), (room.get_node("Door") as StaticBody3D).collision_layer])
	var lift := Vector3(0.0, WINDOW_RAY_HEIGHT - RAY_HEIGHT, 0.0)
	check(_ray_hits(main, from + lift, into + lift) != "Door" and room.get_node_or_null("Hinge/Bar1") != null,
		"but a ray %.1f m up passes through its barred window, hit '%s', bars=%s" % [WINDOW_RAY_HEIGHT, _ray_hits(main, from + lift, into + lift), room.get_node_or_null("Hinge/Bar1") != null])
	var outside: Vector3 = room.door_position() + Vector3(0.0, 0.0, BLOW_STAND)
	var within: Vector3 = room.door_position() + Vector3(0.0, 0.0, -BLOW_STAND)
	check(room.blocks(outside, within) and room.blocks(within, outside) and not room.blocks(outside, outside + Vector3(1.0, 0.0, 0.0)),
		"closed, nothing reaches across it either way: across=%s, back=%s, along the street=%s" % [room.blocks(outside, within), room.blocks(within, outside), room.blocks(outside, outside + Vector3(1.0, 0.0, 0.0))])
	check(is_zero_approx((room.get_node("Hinge") as Node3D).rotation.y), "and its panel is swung shut, turned %.2f rad" % (room.get_node("Hinge") as Node3D).rotation.y)
	room.host_set_closed(false)
	check(not room.blocks(room.door_position() + Vector3(0.0, 0.0, BLOW_STAND), room.door_position() + Vector3(0.0, 0.0, -BLOW_STAND)),
		"open, a blow reaches across the doorway")
	check(_ray_hits(main, from, into) == "WallBack" and not is_zero_approx((room.get_node("Hinge") as Node3D).rotation.y),
		"opened again, the ray passes and the panel is swung aside, hit '%s', turned %.2f rad" % [_ray_hits(main, from, into), (room.get_node("Hinge") as Node3D).rotation.y])


## The name of the solid thing a ray from `from` to `to` hits first, or "".
func _ray_hits(main: Node3D, from: Vector3, to: Vector3) -> String:
	var query := PhysicsRayQueryParameters3D.create(from, to, 1)
	var hit: Dictionary = main.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return ""
	return String((hit["collider"] as Node).name)


## Zombies must be able to follow players in: the walkable-area map reaches
## the middle of the room from the start square.
func _check_walk_in(main: Node3D, room: SafeRoom) -> void:
	var from: Vector3 = main.city.cell_center(main.city.plan.start)
	var path := PackedVector3Array()
	for i in NAV_FRAMES:
		path = LevelNav.path(main, from, room.center())
		if path.size() >= 2:
			break
		await physics_frames(1)
	var miss: float = -1.0
	if path.size() >= 2:
		var last: Vector3 = path[path.size() - 1]
		miss = Vector2(last.x - room.center().x, last.z - room.center().z).length()
	check(path.size() >= 2 and miss < NAV_TOLERANCE, "a path from the start ends within %.1f m of the middle of the room, %d points, %.1f m short" % [NAV_TOLERANCE, path.size(), miss])


# --- Who may work the door -----------------------------------------------------------

func _check_door_rules(main: Node3D, room: SafeRoom, me: Player) -> void:
	# The checks before this one moved the door: let its interval run out.
	await physics_frames(INTERVAL_FRAMES)
	var near: float = SafeRoom.USE_RANGE - REACH_MARGIN
	var far: float = SafeRoom.USE_RANGE + REACH_MARGIN
	_check_use(room, me, false, false, "from the start square the door is out of reach")
	_stand(me, room.door_position() + Vector3(0.0, 0.0, far))
	_check_use(room, me, false, false, "%.1f m from the door is out of reach (reach %.1f m)" % [far, SafeRoom.USE_RANGE])
	_stand(me, room.door_position() + Vector3(0.0, 0.0, near))
	_check_use(room, me, true, true, "%.1f m from the door a living player closes it" % near)
	_check_use(room, me, false, true, "a second use at once is ignored (interval %.1f s)" % SafeRoom.USE_INTERVAL)
	await physics_frames(INTERVAL_FRAMES)
	_check_use(room, me, true, false, "after the interval the same player opens it from outside")
	await physics_frames(INTERVAL_FRAMES)
	_stand(me, room.door_position())
	_check_use(room, me, false, false, "the door does not close on a player standing in the doorway")
	var clear: float = SafeRoom.DOORWAY_CLEARANCE + CLEAR_MARGIN
	_stand(me, room.door_position() + Vector3(SafeRoom.DOOR_WIDTH / 2.0 - SafeRoom.PLAYER_RADIUS, 0.0, clear - CLEAR_MARGIN * 2.0))
	_check_use(room, me, false, false, "nor on one %.1f m from its plane at the doorpost" % (clear - CLEAR_MARGIN * 2.0))
	_stand(me, room.door_position() + Vector3(0.0, 0.0, clear))
	_check_use(room, me, true, true, "%.1f m in front of it, clear of the slab, a player closes it" % clear)
	await physics_frames(INTERVAL_FRAMES)
	_check_use(room, me, true, false, "and opens it again from there")
	await physics_frames(INTERVAL_FRAMES)
	_stand(me, room.door_position() + Vector3(0.0, 0.0, -clear))
	_check_use(room, me, true, true, "%.1f m behind it, clear of the slab, a player closes it" % clear)
	await physics_frames(INTERVAL_FRAMES)
	_check_use(room, me, true, false, "and opens it again from there")
	await physics_frames(INTERVAL_FRAMES)
	var inside: Vector3 = room.door_position() + Vector3(0.0, 0.0, -near)
	_stand(me, inside)
	check(room.contains(inside), "%.1f m behind the door is inside the room, contains=%s" % [near, room.contains(inside)])
	_check_use(room, me, true, true, "it closes from inside the room, %.1f m from the door" % near)
	await physics_frames(INTERVAL_FRAMES)
	_check_use(room, me, true, false, "and opens from inside")
	await physics_frames(INTERVAL_FRAMES)
	_check_use(room, null, false, false, "no player, no change")
	room.locked = true
	_check_use(room, me, false, false, "a locked door does not move")
	room.locked = false
	# A message for another section's door is not for this one.
	room._receive_closed(Net.section + 1, true)
	check(not room.is_closed(), "a door message for section %d does not move section %d's door, closed=%s" % [Net.section + 2, Net.section + 1, room.is_closed()])
	room._receive_closed(Net.section, true)
	check(room.is_closed(), "a door message for this section does, closed=%s" % room.is_closed())
	room.host_set_closed(false)
	check(main.section_state == main.SectionState.PLAYING, "with another living player still at the start, none of that ended the section, state %d" % main.section_state)
	await physics_frames(INTERVAL_FRAMES)


# --- The use key ---------------------------------------------------------------------

## One use of the door by `user` on the host: whether it must change the door
## and how the door must stand afterwards.
func _check_use(room: SafeRoom, user: Player, want_used: bool, want_closed: bool, what: String) -> void:
	var used: bool = room.host_use(user)
	check(used == want_used and room.is_closed() == want_closed,
		"%s: expected used=%s closed=%s, got used=%s closed=%s" % [what, want_used, want_closed, used, room.is_closed()])


func _check_use_key(main: Node3D, room: SafeRoom, me: Player) -> void:
	var wait_out: int = int(SafeRoom.USE_INTERVAL * PHYSICS_FPS) + NOTICE_FRAMES
	_stand(me, main.city.cell_center(main.city.plan.finish) + Vector3(0.0, 0.0, OUT_OF_REACH))
	await physics_frames(SETTLE_FRAMES)
	check(main.hud.prompt_label.text == "", "out of reach the HUD offers nothing: '%s'" % main.hud.prompt_label.text)
	me.wants_use = true
	await physics_frames(HOLD_FRAMES)
	me.wants_use = false
	check(not room.is_closed(), "and the use key does nothing, closed=%s" % room.is_closed())
	# The offers name the use action's current binding (GameInput), not a
	# fixed key: rebound here to one no action has by default.
	check(GameInput.bind("use", GameInput.make_event(Settings.KIND_KEY, REBOUND_USE_KEY)) == "", "(setup) the use action is rebound to a free key")
	var close_text: String = "%s  close the door" % GameInput.action_binding_name("use")
	var open_text: String = "%s  open the door" % GameInput.action_binding_name("use")
	_stand(me, room.door_position() + Vector3(0.0, 0.0, STAND_OFF))
	await physics_frames(wait_out)
	check(main.hud.prompt_label.text == close_text, "in reach of the open door the HUD says '%s' (the use action's binding): '%s'" % [close_text, main.hud.prompt_label.text])
	_stand(me, room.door_position())
	await physics_frames(SETTLE_FRAMES)
	check(main.hud.prompt_label.text == "Someone is standing in the doorway", "standing in the doorway the HUD says why the door will not close: '%s'" % main.hud.prompt_label.text)
	me.wants_use = true
	await physics_frames(HOLD_FRAMES)
	me.wants_use = false
	check(not room.is_closed(), "and the use key does not close it, closed=%s" % room.is_closed())
	_stand(me, room.door_position() + Vector3(0.0, 0.0, STAND_OFF))
	await physics_frames(SETTLE_FRAMES)
	var changes: Array[int] = [0]
	room.door_changed.connect(func(_closed: bool) -> void: changes[0] += 1)
	me.wants_use = true
	await physics_frames(wait_out * 2)
	check(room.is_closed() and changes[0] == 1, "holding the use key closes the door once and no more, changes=%d, closed=%s" % [changes[0], room.is_closed()])
	check(main.hud.prompt_label.text == open_text, "the HUD now says '%s': '%s'" % [open_text, main.hud.prompt_label.text])
	GameInput.reset_action("use")
	check(main.section_state == main.SectionState.PLAYING, "a closed door with the living players outside does not end the section, state %d" % main.section_state)
	me.wants_use = false
	await physics_frames(TAP_FRAMES)
	me.wants_use = true
	await physics_frames(TAP_FRAMES)
	me.wants_use = false
	check(not room.is_closed() and changes[0] == 2, "letting go and pressing again opens it, changes=%d, closed=%s" % [changes[0], room.is_closed()])
	await physics_frames(wait_out)


# --- Sections and rounds ----------------------------------------------------------------

func _check_sections_and_rounds(main: Node3D, room: SafeRoom, me: Player) -> void:
	# Everyone dead with the door closed: the new round opens it.
	_stand(me, room.door_position() + Vector3(0.0, 0.0, STAND_OFF))
	room.host_set_closed(true)
	me.health.apply_damage(LETHAL)
	await physics_frames(SETTLE_FRAMES)
	check(main.hud.prompt_label.text == "", "a dead player is offered nothing: '%s'" % main.hud.prompt_label.text)
	_check_use(room, me, false, true, "and cannot work the door")
	main.restart_round()
	await physics_frames(SETTLE_FRAMES)
	check(room.is_closed() and me.is_alive() and main.city.safe_room == room, "a restarted round shuts the door of the same room, closed=%s, alive=%s, same room=%s" % [room.is_closed(), me.is_alive(), main.city.safe_room == room])

	room.host_set_closed(false)
	# In the room with the door closed: complete, and the door is locked.
	await physics_frames(int(main.SECTION_SETTLE * PHYSICS_FPS))
	_stand(me, room.center())
	await physics_frames(NOTICE_FRAMES)
	check(main.section_state == main.SectionState.PLAYING, "in the room with the door open the section goes on, state %d" % main.section_state)
	_stand(me, room.door_position() + Vector3(0.0, 0.0, -STAND_OFF))
	me.wants_use = true
	await physics_frames(NOTICE_FRAMES)
	me.wants_use = false
	check(room.is_closed() and main.section_state == main.SectionState.COMPLETE,
		"the player closing the door from inside completes the section, closed=%s, state %d" % [room.is_closed(), main.section_state])
	check(room.locked, "and the door is locked during the pause, locked=%s" % room.locked)
	_check_use(room, me, false, true, "so a use leaves it shut")
	check(main.hud.prompt_label.text == "", "with nothing offered: '%s'" % main.hud.prompt_label.text)

	await physics_frames(int(main.section_pause * PHYSICS_FPS) + LOAD_MARGIN_FRAMES)
	var next_room: SafeRoom = main.city.safe_room
	check(Net.section == 1 and next_room != null and not is_instance_valid(room), "the next section has a new safe room and the old one is gone, section %d, new room=%s, old still there=%s" % [Net.section + 1, next_room != null, is_instance_valid(room)])
	if next_room == null:
		return
	check(next_room.is_closed() and not next_room.locked and main.get_node_or_null("City/SafeRoom") == next_room,
		"its door is closed and unlocked, at the same path: closed=%s, locked=%s" % [next_room.is_closed(), next_room.locked])
	await _check_start_room(main, next_room, me)


# --- The room a later section begins in ------------------------------------------------------

func _check_start_room(main: Node3D, end_room: SafeRoom, me: Player) -> void:
	var start: SafeRoom = main.city.start_room
	check(start != null and main.get_node_or_null("City/StartRoom") == start and start != end_room,
		"section 2 has a start room, the node City/StartRoom: %s" % main.get_node_or_null("City/StartRoom"))
	if start == null:
		return
	var city: CityBuilder = main.city
	var south: float = city.map_size().y / 2.0
	var door: Vector3 = start.door_position()
	var start_square: Vector3 = city.cell_center(city.plan.start)
	check(is_equal_approx(door.x, start_square.x) and is_equal_approx(door.z, south + CityBuilder.EDGE_WALL_THICKNESS / 2.0),
		"its doorway is in the south edge wall at the middle of the start square: door (%.1f, %.1f), expected (%.1f, %.1f)" % [
			door.x, door.z, start_square.x, south + CityBuilder.EDGE_WALL_THICKNESS / 2.0])
	check(start.center().z > south + CityBuilder.EDGE_WALL_THICKNESS and main.get_node_or_null("City/EdgeSouth") == null
			and main.get_node_or_null("City/EdgeSouthWest") != null and main.get_node_or_null("City/EdgeSouthEast") != null,
		"the room lies beyond the south wall, which is in two pieces round the doorway: centre z %.1f, wall from %.1f" % [start.center().z, south])
	check(start.is_closed() and (start.get_node("Door") as StaticBody3D).collision_layer == 1 and not start.locked,
		"its door starts closed, solid and not locked: closed=%s, layer %d, locked=%s" % [start.is_closed(), (start.get_node("Door") as StaticBody3D).collision_layer, start.locked])
	check(start.get_node_or_null("BackDoor") != null and end_room.get_node_or_null("BackDoor") != null,
		"each room has a second door that does not open, on its back wall: start room %s, end room %s" % [start.get_node_or_null("BackDoor") != null, end_room.get_node_or_null("BackDoor") != null])
	check(start.contains(me.position) and city.at_start(me.position) and not end_room.contains(me.position),
		"the player begins inside the start room: in it=%s, at_start=%s" % [start.contains(me.position), city.at_start(me.position)])
	var inside: int = 0
	for spawn: Vector3 in main.player_spawns:
		if start.contains(spawn):
			inside += 1
	check(main.player_spawns.size() == 4 and inside == 4, "all four start places are inside the start room, %d of %d" % [inside, main.player_spawns.size()])
	check(is_zero_approx(wrapf(me.rotation.y, -PI, PI)), "facing north, at the door, yaw %.2f" % me.rotation.y)
	var from: Vector3 = start.center() + Vector3(0.0, RAY_HEIGHT, 0.0)
	var out: Vector3 = start_square + Vector3(0.0, RAY_HEIGHT, 0.0)
	check(_ray_hits(main, from, out) == "Door", "a ray from the middle of the room toward the start square stops at the closed door, hit '%s'" % _ray_hits(main, from, out))

	await physics_frames(NAV_FRAMES)
	var path: PackedVector3Array = LevelNav.path(main, end_room.center(), start.center())
	var miss: float = path[path.size() - 1].distance_to(start.center()) if path.size() > 0 else INF
	check(path.size() >= 2 and miss < NAV_TOLERANCE,
		"the walkable-area map runs through the closed door: a path from the end room ends within %.1f m of the middle of the start room, %d points, %.1f m short" % [NAV_TOLERANCE, path.size(), miss])
	check(start.is_closed() and (start.get_node("Door") as StaticBody3D).collision_layer == 1, "and the door is solid again after that map was made, layer %d" % (start.get_node("Door") as StaticBody3D).collision_layer)
	await _check_zombie_at_door(main, start, me)

	# The player opens it with the use key and may walk out.
	await physics_frames(SETTLE_FRAMES)
	check(main.hud.prompt_label.text == "", "from its start place the door is out of reach and nothing is offered: '%s'" % main.hud.prompt_label.text)
	_stand(me, door + Vector3(0.0, 0.0, STAND_OFF))
	await physics_frames(SETTLE_FRAMES)
	var open_text: String = "%s  open the door" % GameInput.action_binding_name("use")
	check(start.contains(me.position) and main.hud.prompt_label.text == open_text,
		"%.1f m inside the door the HUD says '%s': '%s'" % [STAND_OFF, open_text, main.hud.prompt_label.text])
	me.wants_use = true
	await physics_frames(HOLD_FRAMES)
	me.wants_use = false
	check(not start.is_closed() and _ray_hits(main, from, out) == "", "the use key opens it and the way out is clear: closed=%s, ray hit '%s'" % [start.is_closed(), _ray_hits(main, from, out)])
	await physics_frames(INTERVAL_FRAMES)

	# Shutting it again with the player inside is not the end of the section.
	start.host_set_closed(true)
	await physics_frames(NOTICE_FRAMES)
	check(main.section_state == main.SectionState.PLAYING and not main.finish_reached(),
		"everyone inside the START room with its door closed does not complete the section, state %d" % main.section_state)
	start.host_set_closed(false)

	# Everyone dead: the round begins again as the section did.
	end_room.host_set_closed(true)
	_stand(me, start_square)
	me.health.apply_damage(LETHAL)
	await physics_frames(SETTLE_FRAMES)
	main.restart_round()
	await physics_frames(SETTLE_FRAMES)
	check(start.is_closed() and end_room.is_closed() and me.is_alive() and start.contains(me.position),
		"a restarted round shuts both rooms and puts the player back inside the start room: start closed=%s, end closed=%s, inside=%s" % [
			start.is_closed(), end_room.is_closed(), start.contains(me.position)])


func _stand(player: Player, at: Vector3) -> void:
	player.position = at + Vector3(0.0, 0.05, 0.0)
	player.velocity = Vector3.ZERO


## A zombie pressed against the outside of a closed door does not hurt a
## player standing against the inside; with the door open it does.
func _check_zombie_at_door(main: Node3D, room: SafeRoom, me: Player) -> void:
	var door: Vector3 = room.door_position()
	var out: Vector3 = room.to_global(Vector3(0.0, 0.0, -room.front / 2.0 + BLOW_STAND))
	var inside: Vector3 = room.to_global(Vector3(0.0, 0.0, -room.front / 2.0 - BLOW_STAND))
	var zombie: Zombie = main.spawner.spawn_at(out + Vector3(0.0, 0.05, 0.0))
	check(zombie != null, "a zombie is put against the outside of the start room's door, %.2f m from its plane" % BLOW_STAND)
	if zombie == null:
		return
	var before: float = me.health.health
	var wait_frames: int = int((zombie.attack_interval + Zombie.WINDUP_TIME) * PHYSICS_FPS * 3.0)
	for i in wait_frames:
		_stand(me, inside)
		await physics_frames(1)
	var apart: float = zombie.global_position.distance_to(me.global_position)
	check(is_equal_approx(me.health.health, before) and absf(room.to_local(zombie.global_position).z + room.front / 2.0) < zombie.attack_range,
		"through the closed door it does no harm in %d steps: health %.0f of %.0f, zombie %.2f m away (reach %.1f m), still outside=%s" % [
			wait_frames, me.health.health, before, apart, zombie.attack_range, not room.contains(zombie.global_position)])
	check(not room.contains(zombie.global_position) and room.to_local(zombie.global_position).z > -room.front / 2.0,
		"and it is still on the street side of the door, %.2f m from its plane" % (room.to_local(zombie.global_position).z + room.front / 2.0))
	room.host_set_closed(false)
	for i in wait_frames:
		_stand(me, inside + (inside - door).normalized())
		await physics_frames(1)
	check(me.health.health < before, "with the door open it comes through and hurts the player: health %.0f of %.0f" % [me.health.health, before])
	Health.find_on(zombie).apply_damage(LETHAL)
	me.health.reset()
	room.host_set_closed(true)
	_stand(me, main.player_spawns[0])
	await physics_frames(INTERVAL_FRAMES)
