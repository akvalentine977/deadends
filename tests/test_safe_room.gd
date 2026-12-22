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
	await physics_frames(int(main.SECTION_SETTLE * PHYSICS_FPS) + NOTICE_FRAMES)
	var me: Player = main.player
	check(me != null and main.city != null and main.city.safe_room != null, "the city level has a player and a safe room")
	if me == null or main.city == null or main.city.safe_room == null:
		main.queue_free()
		return
	me.reads_input = false
	var room: SafeRoom = main.city.safe_room
	_check_place(main, room)
	await _check_walk_in(main, room)
	# A second living player at the start, so that nothing below completes
	# the section while the door's rules are being tried.
	main._create_player(OTHER_ID, main.player_spawns[1])
	await _check_door_rules(main, room, me)
	await _check_use_key(main, room, me)
	main._remove_player(OTHER_ID)
	await physics_frames(2)
	await _check_sections_and_rounds(main, room, me)
	main.queue_free()
	await physics_frames(2)
	Net.level = saved_level
	Net.forced_seed = saved_forced
	Net.begin_section(0, 0, Sections.DEFAULT_COUNT)


# --- Where it stands and what is solid ---------------------------------------------

func _check_place(main: Node3D, room: SafeRoom) -> void:
	var city: CityBuilder = main.city
	check(main.get_node_or_null("City/SafeRoom") == room, "the room is the node City/SafeRoom")
	var finish: Vector3 = city.cell_center(city.plan.finish)
	var edge: float = -city.map_size().y / 2.0
	var door: Vector3 = room.door_position()
	check(is_equal_approx(door.x, finish.x) and is_equal_approx(door.z, edge - CityBuilder.EDGE_WALL_THICKNESS / 2.0),
		"the doorway is in the edge wall at the middle of the finish square's north side: door (%.1f, %.1f), expected (%.1f, %.1f)" % [
			door.x, door.z, finish.x, edge - CityBuilder.EDGE_WALL_THICKNESS / 2.0])
	check(room.contains(room.center()) and room.contains(room.center() + Vector3(0.0, 1.5, 0.0)),
		"the middle of the room is inside, at any height")
	check(not room.contains(finish) and not room.contains(door) and not room.contains(city.cell_center(city.plan.start)),
		"the finish square, the doorway and the start are not inside")
	check(room.center().z < edge - CityBuilder.EDGE_WALL_THICKNESS, "the room lies beyond the north edge wall, centre z %.1f, wall from %.1f" % [room.center().z, edge])
	check(not room.is_closed() and (room.get_node("Door") as StaticBody3D).collision_layer == 0
			and (room.get_node("Door/CollisionShape3D") as CollisionShape3D).disabled,
		"the door starts open and not solid, closed=%s" % room.is_closed())
	var from: Vector3 = finish + Vector3(0.0, RAY_HEIGHT, 0.0)
	var into: Vector3 = room.center() + Vector3(0.0, RAY_HEIGHT, -SafeRoom.DEPTH)
	check(_ray_hits(main, from, into) == "WallBack", "a ray from the finish square through the open doorway reaches the room's back wall, hit '%s'" % _ray_hits(main, from, into))
	var beside: Vector3 = Vector3(SafeRoom.DOOR_WIDTH, 0.0, 0.0)
	check(_ray_hits(main, from + beside, into + beside) == "EdgeNorthEast", "a ray beside the doorway hits the edge wall, hit '%s'" % _ray_hits(main, from + beside, into + beside))
	check(_ray_hits(main, from - beside, into - beside) == "EdgeNorthWest", "and on the other side, hit '%s'" % _ray_hits(main, from - beside, into - beside))
	var over := Vector3(0.0, SafeRoom.DOOR_HEIGHT + 0.5 - RAY_HEIGHT, 0.0)
	check(_ray_hits(main, from + over, into + over) == "Lintel", "a ray over the doorway hits the piece above it, hit '%s'" % _ray_hits(main, from + over, into + over))
	room.host_set_closed(true)
	check(_ray_hits(main, from, into) == "Door" and (room.get_node("Door") as StaticBody3D).collision_layer == 1,
		"closed, the door is solid on the world layer and stops the ray, hit '%s'" % _ray_hits(main, from, into))
	check(is_zero_approx((room.get_node("Hinge") as Node3D).rotation.y), "and its panel is swung shut")
	room.host_set_closed(false)
	check(_ray_hits(main, from, into) == "WallBack" and not is_zero_approx((room.get_node("Hinge") as Node3D).rotation.y),
		"opened again, the ray passes and the panel is swung aside, hit '%s'" % _ray_hits(main, from, into))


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
	check(path.size() >= 2 and miss < 1.0, "a path from the start ends in the middle of the room, %d points, %.1f m short" % [path.size(), miss])


# --- Who may work the door -----------------------------------------------------------

func _check_door_rules(main: Node3D, room: SafeRoom, me: Player) -> void:
	# The checks before this one moved the door: let its interval run out.
	await physics_frames(INTERVAL_FRAMES)
	var outside: Vector3 = room.door_position() + Vector3(0.0, 0.0, SafeRoom.USE_RANGE - 0.5)
	var too_far: Vector3 = room.door_position() + Vector3(0.0, 0.0, SafeRoom.USE_RANGE + 0.5)
	check(not room.host_use(me) and not room.is_closed(), "from the start square the door is out of reach")
	_stand(me, too_far)
	check(not room.host_use(me) and not room.is_closed(), "%.1f m from the door is out of reach (reach %.1f m)" % [SafeRoom.USE_RANGE + 0.5, SafeRoom.USE_RANGE])
	_stand(me, outside)
	check(room.host_use(me) and room.is_closed(), "%.1f m from the door a living player closes it" % (SafeRoom.USE_RANGE - 0.5))
	check(not room.host_use(me) and room.is_closed(), "a second use at once is ignored (interval %.1f s)" % SafeRoom.USE_INTERVAL)
	await physics_frames(INTERVAL_FRAMES)
	check(room.host_use(me) and not room.is_closed(), "after the interval the same player opens it from outside")
	await physics_frames(INTERVAL_FRAMES)
	_stand(me, room.door_position())
	check(not room.host_use(me) and not room.is_closed(), "the door does not close on a player standing in the doorway")
	var inside: Vector3 = room.door_position() + Vector3(0.0, 0.0, -(SafeRoom.USE_RANGE - 0.5))
	_stand(me, inside)
	check(room.contains(inside) and room.host_use(me) and room.is_closed(), "it closes from inside the room, %.1f m from the door" % (SafeRoom.USE_RANGE - 0.5))
	await physics_frames(INTERVAL_FRAMES)
	check(room.host_use(me) and not room.is_closed(), "and opens from inside")
	await physics_frames(INTERVAL_FRAMES)
	check(not room.host_use(null) and not room.is_closed(), "no player, no change")
	room.locked = true
	check(not room.host_use(me) and not room.is_closed(), "a locked door does not move")
	room.locked = false
	# A message for another section's door is not for this one.
	room._receive_closed(Net.section + 1, true)
	check(not room.is_closed(), "a door message for section %d does not move section %d's door" % [Net.section + 2, Net.section + 1])
	room._receive_closed(Net.section, true)
	check(room.is_closed(), "a door message for this section does")
	room.host_set_closed(false)
	check(main.section_state == main.SectionState.PLAYING, "with another living player still at the start, none of that ended the section, state %d" % main.section_state)
	await physics_frames(INTERVAL_FRAMES)


# --- The use key ---------------------------------------------------------------------

func _check_use_key(main: Node3D, room: SafeRoom, me: Player) -> void:
	var wait_out: int = int(SafeRoom.USE_INTERVAL * PHYSICS_FPS) + NOTICE_FRAMES
	_stand(me, main.city.cell_center(main.city.plan.finish) + Vector3(0.0, 0.0, 4.0))
	await physics_frames(2)
	check(main.hud.prompt_label.text == "", "out of reach the HUD offers nothing: '%s'" % main.hud.prompt_label.text)
	me.wants_use = true
	await physics_frames(3)
	me.wants_use = false
	check(not room.is_closed(), "and the use key does nothing")
	_stand(me, room.door_position() + Vector3(0.0, 0.0, 2.0))
	await physics_frames(wait_out)
	check(main.hud.prompt_label.text == "E  close the door", "in reach of the open door the HUD says 'E  close the door': '%s'" % main.hud.prompt_label.text)
	var changes: Array[int] = [0]
	room.door_changed.connect(func(_closed: bool) -> void: changes[0] += 1)
	me.wants_use = true
	await physics_frames(wait_out * 2)
	check(room.is_closed() and changes[0] == 1, "holding the use key closes the door once and no more, changes=%d, closed=%s" % [changes[0], room.is_closed()])
	check(main.hud.prompt_label.text == "E  open the door", "the HUD now says 'E  open the door': '%s'" % main.hud.prompt_label.text)
	check(main.section_state == main.SectionState.PLAYING, "a closed door with the living players outside does not end the section, state %d" % main.section_state)
	me.wants_use = false
	await physics_frames(2)
	me.wants_use = true
	await physics_frames(2)
	me.wants_use = false
	check(not room.is_closed() and changes[0] == 2, "letting go and pressing again opens it, changes=%d, closed=%s" % [changes[0], room.is_closed()])
	await physics_frames(wait_out)


# --- Sections and rounds ----------------------------------------------------------------

func _check_sections_and_rounds(main: Node3D, room: SafeRoom, me: Player) -> void:
	# Everyone dead with the door closed: the new round opens it.
	_stand(me, room.door_position() + Vector3(0.0, 0.0, 2.0))
	room.host_set_closed(true)
	me.health.apply_damage(LETHAL)
	await physics_frames(2)
	check(main.hud.prompt_label.text == "", "a dead player is offered nothing: '%s'" % main.hud.prompt_label.text)
	check(not room.host_use(me), "and cannot work the door")
	main.restart_round()
	await physics_frames(2)
	check(not room.is_closed() and me.is_alive() and main.city.safe_room == room, "a restarted round opens the door of the same room, closed=%s" % room.is_closed())

	# In the room with the door closed: complete, and the door is locked.
	await physics_frames(int(main.SECTION_SETTLE * PHYSICS_FPS))
	_stand(me, room.center())
	await physics_frames(NOTICE_FRAMES)
	check(main.section_state == main.SectionState.PLAYING, "in the room with the door open the section goes on, state %d" % main.section_state)
	_stand(me, room.door_position() + Vector3(0.0, 0.0, -2.0))
	me.wants_use = true
	await physics_frames(NOTICE_FRAMES)
	me.wants_use = false
	check(room.is_closed() and main.section_state == main.SectionState.COMPLETE,
		"the player closing the door from inside completes the section, closed=%s, state %d" % [room.is_closed(), main.section_state])
	check(room.locked and not room.host_use(me) and room.is_closed(), "and the door is locked shut during the pause, locked=%s" % room.locked)
	check(main.hud.prompt_label.text == "", "with nothing offered: '%s'" % main.hud.prompt_label.text)

	await physics_frames(int(main.SECTION_PAUSE * PHYSICS_FPS) + LOAD_MARGIN_FRAMES)
	var next_room: SafeRoom = main.city.safe_room
	check(Net.section == 1 and next_room != null and not is_instance_valid(room), "the next section has a new safe room and the old one is gone, section %d" % (Net.section + 1))
	if next_room == null:
		return
	check(not next_room.is_closed() and not next_room.locked and main.get_node_or_null("City/SafeRoom") == next_room,
		"its door is open and unlocked, at the same path: closed=%s, locked=%s" % [next_room.is_closed(), next_room.locked])
	check(not next_room.contains(me.position) and main.city.cell_at(me.position) == main.city.plan.start,
		"and the player is at the new start, not in it")


func _stand(player: Player, at: Vector3) -> void:
	player.position = at + Vector3(0.0, 0.05, 0.0)
	player.velocity = Vector3.ZERO
