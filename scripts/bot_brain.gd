class_name BotBrain
extends Node
## BotBrain -- the host-side brain that plays one Player by itself.
##
## Purpose: a child node of a Player, named "BotBrain". It follows the nearest
## other living person (else the nearest other living player of any kind)
## along the navmesh (LevelNav.path, recomputed twice a second; straight at the
## leader while there is no navmesh), sprints when far, stands near the leader
## looking the way the leader looks, steps away when too close, fights the
## nearest living zombie within FIGHT_RANGE, shoots down a standing barricade
## that lies ahead on its way, and in the city makes for the safe room and
## works its door (see the safe-room rule below). With no other living player
## it stands still and keeps fighting. Turning is smooth: it keeps a wanted
## direction and turns the player toward it by at most MAX_YAW_RATE /
## MAX_PITCH_RATE degrees per second through look_by(); it fires only when the
## view is within AIM_TOLERANCE degrees and does not walk forward while the
## wanted heading is more than WALK_ANGLE degrees away from where the body
## faces. The safe-room rule: once the leader is inside the room, or the bot is
## within SAFE_ROOM_PULL of its door, the bot makes for a place just inside the
## door (side and depth by `seat`), shooting only zombies nearer than
## SAFE_ROOM_FIGHT; outside a closed door in reach it opens it with a use
## press; standing at its place it closes the door with a use press only when
## every OTHER living player is inside and nobody is in the doorway.
## Going down (scripts/health.gd): a standing bot with a downed teammate
## within DownRules.bot_help_range that nobody else is helping goes to him
## before anything else (it still shoots zombies on the way, as always) and,
## within reach, stands and holds the use intent until he is up (the level
## turns that hold into the help act: scripts/help_acts.gd); being hit does not
## stop it. Clear first (the level's DownRules; off on the baseline): while a
## living zombie is within bot_clear_range (flat) of him it does not begin
## the hold, and while holding it lets go when one comes within
## bot_break_range, and fights instead: it shoots the zombie nearest HIM
## that it sees (one within CLEAR_SELF_DEFENCE of the bot itself first),
## standing beside him where it would hold from (zombies prefer a standing
## player, so there it draws them off him: standing off at a distance let
## them finish him, measured with tests/dev/revive_measure_driver.gd); with
## bot_rush_seconds of his bleed-out left or fewer it helps regardless. Two
## bots never wait on each other: each fights, and the first to hold gets
## him. A safe room's shut door between it and him, in its reach, it
## opens with a use press on the way (_closed_door_between). It never makes for the safe room while any teammate is down, and
## follows only a standing leader. A downed bot cannot move: it turns to the
## nearest zombie it can see and fires its pistol (the player allows only the
## pistol, at the slower rate), reloading when empty.
## Med kits (scripts/help_acts.gd, scripts/pickups.gd), after helping a
## downed teammate up and before anything else (_tick_kit): a bot carrying
## a kit goes to the nearest standing teammate below HEAL_OTHER_BELOW health
## within HEAL_OTHER_RANGE that nobody else is helping, faces him and holds
## the use intent until he is healed; else, below SELF_HEAL_BELOW of its own
## health with no living zombie within SELF_HEAL_SAFE_RANGE, it stands and
## holds the use intent to heal itself. Never with a safe room's door in
## reach (the use intent would work the door). It holds the use intent for a
## kit only while the level's use_choice (the same order as anyone's) means
## the heal it wants: to heal itself it first turns away from a hurt
## teammate in front of it; going to a teammate, it walks on up to him while
## another hurt one is nearer in front of it. A bot carrying none goes to
## a med kit lying within KIT_RANGE of it when no teammate who carries none
## is nearer to that kit and, in reach, stands, turns to it and holds the
## use intent until it has it (_fetch: the PICKUP help act; walking over it
## does nothing), letting go while a living zombie is within
## SELF_HEAL_SAFE_RANGE (it fights instead); it gives a kit up after
## KIT_GIVE_UP_SECONDS and the level's pickup_seconds, for the rest of that
## life. Bots never use ammunition piles (their spare rounds never run out:
## Pickups refuses, with nothing to gain).
## Networking: runs only where player.is_local() is true (on the host, for a
## bot). It sets the player's intent variables and calls look_by(); the player
## and the level do the rest. It never calls SafeRoom.use itself: the level
## turns a bot's fresh wants_use press into a door use.
## Side effects: sets player.reads_input = false; writes the intent variables;
## prints short "[bot]" notes on entering the safe-room rule and on each door
## press. It never teleports and never reads the mouse, keyboard or camera.
## Scope: one player, the pistol, med kits; deterministic apart from the physics.

## The level (scripts/main.gd instance) and which bot this is among the bots
## (0..3): set by the creator before add_child().
var level: Node = null
var seat: int = 0

## Fight: every this many seconds, look for a target and hold the trigger.
const COMBAT_INTERVAL: float = 0.5
## How close a zombie must be before the bot fights it.
const FIGHT_RANGE: float = 25.0
## Stuck check: moved less than this over the last window while walking.
const STUCK_WINDOW: float = 1.5
const STUCK_DISTANCE: float = 0.5

## Follow: the distances (metres) it works by.
const SPRINT_DISTANCE: float = 12.0
const STOP_DISTANCE: float = 3.0
## After standing, walk again only beyond STOP_DISTANCE plus this (stops
## flip-flopping at the stop distance).
const RESUME_MARGIN: float = 0.5
## Each seat stands this much further from the leader than the one before.
const SEAT_SPREAD: float = 0.8
const TOO_CLOSE: float = 1.5
## Seconds between two path requests.
const REPATH_INTERVAL: float = 0.5
## A path corner nearer than this (flat) counts as reached.
const CORNER_REACHED: float = 0.5
## A barricade this close ahead is shot down; its middle is aimed at this high.
const BARRICADE_RANGE: float = 6.0
const BARRICADE_AIM_HEIGHT: float = 1.2
## A barricade is also shot when it is this much further than BARRICADE_RANGE
## from the bot but in front of the leader.
const BARRICADE_EXTRA: float = 4.0
## Near a barricade being shot the bot stands still within this distance.
const BARRICADE_STAND: float = 4.0
## Physics layer bit of barricades (Barricade.LAYER_BIT).
const BARRICADE_MASK: int = 8
## "Hopelessly separated": beyond this for longer than this many seconds.
const FAR_DISTANCE: float = 60.0
const FAR_SECONDS: float = 20.0
## After a stuck turn, walk straight ahead this long before pathing again.
const UNSTICK_SECONDS: float = 0.7
## A stuck turn is a random angle in this range (degrees), either way.
const UNSTICK_TURN_MIN: float = 90.0
const UNSTICK_TURN_MAX: float = 180.0
## The aim point of a zombie, metres above its feet.
const ZOMBIE_AIM_HEIGHT: float = 1.0
## How far ahead of itself the bot looks while standing beside its leader.
const LOOK_AHEAD: float = 10.0
## Physics steps from releasing the trigger to pressing it again (the pistol is
## semi-automatic: it needs a release before each press).
const FIRE_RELEASE_FRAMES: int = 2

## The safe room. Within this many metres of its door the bot goes in by itself.
const SAFE_ROOM_PULL: float = 25.0
## On its way in it fights only zombies nearer than this.
const SAFE_ROOM_FIGHT: float = 6.0
## Where it stands inside, in the room's own axes: metres to the side of the
## doorway's middle, and metres behind the inner face of the front wall.
const SAFE_ROOM_SIDE: float = 1.8
const SAFE_ROOM_BEHIND: float = 1.2
## Each pair of seats stands this many metres further back than the pair before.
const SAFE_ROOM_ROW: float = 1.2
## Within this many metres of that place it has arrived.
const SAFE_ROOM_ARRIVED: float = 0.6
## Physics steps the use intent is held for one press, and released after it.
const USE_HOLD_FRAMES: int = 4
const USE_REST_FRAMES: int = 40

## Smooth turning: the fastest the view may turn (degrees per second), how close
## (degrees, yaw and pitch) the view must be to the wanted direction before
## the trigger is pressed, and the heading error (degrees) beyond which the
## bot does not walk forward.
const MAX_YAW_RATE: float = 240.0
const MAX_PITCH_RATE: float = 120.0
const AIM_TOLERANCE: float = 4.0
const WALK_ANGLE: float = 60.0
## The pitch limit of the player (look_by clamps to it), degrees.
const PITCH_LIMIT: float = 89.0
## Physics layer bit of the world (walls, closed doors): what blocks a downed
## bot's view of a zombie.
const WORLD_MASK: int = 1
## Helping a downed teammate up: the bot walks until it is this many metres
## inside the reach (DownRules.help_reach) before it holds the use intent,
## and keeps holding while it is at least this much inside (so it never
## flickers at the edge).
const HELP_START_MARGIN: float = 0.6
const HELP_KEEP_MARGIN: float = 0.15
## While clearing, a zombie within this many metres of the bot itself is
## shot first (it is hitting the bot, or about to), before the one nearest
## the downed teammate. First guess, cheap to change.
const CLEAR_SELF_DEFENCE: float = 3.0
## Med kits (see the header): the share of its full health under which a bot
## heals itself, and the metres within which no living zombie may be; the
## health under which a teammate is healed, and how far (metres) a bot goes
## to him; how far (metres) a bot walks to a kit lying in the street. First
## guesses, cheap to change.
const SELF_HEAL_BELOW: float = 0.5
const SELF_HEAL_SAFE_RANGE: float = 8.0
const HEAL_OTHER_BELOW: float = 40.0
const HEAL_OTHER_RANGE: float = 20.0
const KIT_RANGE: float = 10.0
## Seconds a bot walks toward one kit before it gives that kit up (it may be
## out of reach: behind a barricade); it is not tried again this life.
const KIT_GIVE_UP_SECONDS: float = 6.0

var _player: Player = null
## The wanted direction (radians): body yaw and head pitch.
var _want_yaw: float = 0.0
var _want_pitch: float = 0.0
## True while walking forward is held back because the body still faces away.
var _walk_held: bool = false
## True from a combat tick that found a target until the next one.
var _trigger_armed: bool = false
## What the bot does now: "walk", "sprint" or "stand".
var _mode: String = "stand"
var _stuck_left: float = STUCK_WINDOW
var _stuck_from: Vector3 = Vector3.ZERO
var _combat_left: float = 0.0
## The zombie or barricade being aimed at this half second, if any.
var _target: Node3D = null
var _fire_hold: int = 0
var _leader: Player = null
var _path: PackedVector3Array = PackedVector3Array()
var _path_left: float = 0.0
## Where the bot is walking to this frame (next corner, else the leader).
var _next_point: Vector3 = Vector3.ZERO
## Standing near the leader (with the hysteresis of RESUME_MARGIN).
var _standing: bool = false
var _far_left: float = FAR_SECONDS
var _far_noted: bool = false
var _unstick_left: float = 0.0
## True while the bot is making for, or standing in, the safe room.
var _to_safe_room: bool = false
## Physics steps left of the current use press (above zero) or of the rest
## after it (below zero).
var _use_frames: int = 0
## True while the player is dead (to start fresh when it comes back).
var _was_dead: bool = false
## True while the player is down (the same, when it gets up).
var _was_down: bool = false
## The downed teammate this bot is going to, or helping up, or null.
var _helping: Player = null
## True while the use intent is held on `_helping` (within reach).
var _holding_help: bool = false
## True while the bot holds back from helping `_helping` up to clear the
## zombies round him first (_must_clear).
var _clearing: bool = false
## True while the use intent is held to use a med kit (_tick_kit).
var _kit_holding: bool = false
## True while the use intent is held to take a med kit lying in the street.
var _taking: bool = false
## The kit being walked to (Vector3.INF: none), the seconds left before it
## is given up, and the places of kits given up.
var _kit_goal: Vector3 = Vector3.INF
var _kit_left: float = 0.0
var _kits_given_up: Array[Vector3] = []


func _ready() -> void:
	_player = get_parent() as Player
	assert(_player != null, "BotBrain must be a child of a Player")
	if _player == null:
		return
	_player.reads_input = false
	process_physics_priority = -1
	_reset()


## Zeroes every intent variable.
func release() -> void:
	if _player == null:
		return
	_player.move_intent = Vector2.ZERO
	_player.wants_fire = false
	_player.wants_jump = false
	_player.wants_sprint = false
	_player.wants_reload = false
	_player.wants_use = false
	_player.wants_aim = false
	_player.wants_shove = false
	_player.wants_held = -1
	_fire_hold = 0
	_trigger_armed = false


func _physics_process(delta: float) -> void:
	if _player == null or not is_instance_valid(_player) or not _player.is_local():
		return
	if not _player.is_alive():
		if not _was_dead:
			_was_dead = true
			release()
		return
	if _player.is_down():
		if not _was_down:
			_was_down = true
			release()
		_tick_downed(delta)
		return
	if _was_dead or _was_down:
		_was_dead = false
		_was_down = false
		_reset()
	_leader = _choose_leader()
	_tick_combat(delta)
	_tick_fire_hold()
	if not _tick_help(delta) and not _tick_kit(delta):
		_tick_follow(delta)
	_tick_stuck(delta)
	_hold_walk()
	_turn_toward_wanted(delta)
	_player.wants_reload = _player.weapon != null and _player.weapon.in_magazine <= 0
	# A zombie within reach in front: shove it. The press is let go as soon
	# as the shove has gone off (can_shove turns false), so each is a fresh press.
	_player.wants_shove = _player.can_shove() and not _player.shove_targets().is_empty()


## Forgets everything (new life, or taking over): stands where it is.
func _reset() -> void:
	_leader = null
	_target = null
	_path = PackedVector3Array()
	_path_left = 0.0
	_standing = false
	_far_left = FAR_SECONDS
	_far_noted = false
	_unstick_left = 0.0
	_to_safe_room = false
	_use_frames = 0
	_helping = null
	_holding_help = false
	_clearing = false
	_kit_holding = false
	_taking = false
	_kit_goal = Vector3.INF
	_kits_given_up.clear()
	_combat_left = 0.0
	_mode = "stand"
	_stuck_left = STUCK_WINDOW
	_stuck_from = _player.position
	release()
	_want_yaw = _player.rotation.y
	_want_pitch = _player.head.rotation.x


# --- Choosing -----------------------------------------------------------------

## The nearest other standing player that is not a bot, else the nearest other
## standing player of any kind, else null. A downed one is not followed (he
## is helped up: _tick_help).
func _choose_leader() -> Player:
	if level == null or not level.has_method("all_players"):
		return null
	var best_person: Player = null
	var best_person_distance: float = INF
	var best_any: Player = null
	var best_any_distance: float = INF
	for one: Player in level.call("all_players"):
		if one == _player or not is_instance_valid(one) or not one.is_standing():
			continue
		var distance: float = one.global_position.distance_to(_player.global_position)
		if distance < best_any_distance:
			best_any_distance = distance
			best_any = one
		if not one.is_bot() and distance < best_person_distance:
			best_person_distance = distance
			best_person = one
	return best_person if best_person != null else best_any


## The distance at which this seat stops near its leader.
func _stop_distance() -> float:
	return STOP_DISTANCE + SEAT_SPREAD * float(seat)


# --- Combat -------------------------------------------------------------------

## Every 0.5 s: the nearest living zombie within range is aimed at and the
## trigger held for that half second; otherwise released. The pistol is
## semi-automatic, so the hold begins with released frames.
func _tick_combat(delta: float) -> void:
	_combat_left -= delta
	if _combat_left > 0.0:
		return
	_combat_left += COMBAT_INTERVAL
	# Down, it shoots only what it can see: it cannot move to get a line.
	# Clearing round a downed teammate, the zombie nearest HIM comes first.
	var clearing: bool = _clearing and _helping != null and is_instance_valid(_helping) and not _player.is_down()
	_target = _clear_target() if clearing else _nearest_zombie(_player.is_down())
	if _target == null and _leader != null:
		_target = _barricade_ahead()
	_player.wants_fire = false
	_trigger_armed = _target != null
	if _target != null:
		_want_point(_aim_point(_target))
		_fire_hold = FIRE_RELEASE_FRAMES


## Presses the trigger a frame after the combat tick released it.
func _tick_fire_hold() -> void:
	if _fire_hold > 0:
		_fire_hold -= 1
		if _fire_hold > 0:
			return
	if _fire_hold == 0 and _trigger_armed:
		# Fire only while the view is on the wanted direction.
		_player.wants_fire = _target != null and is_instance_valid(_target) and _on_target()


## The nearest living node of group "zombies" within range, else null. With
## `in_view`, only one with nothing of the world between the bot's eye and it.
func _nearest_zombie(in_view: bool = false) -> Node3D:
	var best: Node3D = null
	var best_distance: float = SAFE_ROOM_FIGHT if _to_safe_room else FIGHT_RANGE
	for node: Node in get_tree().get_nodes_in_group("zombies"):
		var zombie := node as Node3D
		if zombie == null or not is_instance_valid(zombie):
			continue
		if not zombie.has_method("is_alive") or not bool(zombie.call("is_alive")):
			continue
		var distance: float = zombie.global_position.distance_to(_player.global_position)
		if distance < best_distance and (not in_view or _sees(zombie)):
			best_distance = distance
			best = zombie
	return best


## True when nothing of the world (layer 1) is between the bot's eye and the
## point it would aim at on `node`.
func _sees(node: Node3D) -> bool:
	var query := PhysicsRayQueryParameters3D.create(_player.head.global_position, _aim_point(node), WORLD_MASK)
	return _player.get_world_3d().direct_space_state.intersect_ray(query).is_empty()


## The point to shoot at: a barricade's middle, else a zombie 1 m up.
func _aim_point(node: Node3D) -> Vector3:
	var height: float = BARRICADE_AIM_HEIGHT if node is Barricade else ZOMBIE_AIM_HEIGHT
	return node.global_position + Vector3(0.0, height, 0.0)


## True while the aim target is still worth shooting.
func _target_is_live(node: Node3D) -> bool:
	var barricade := node as Barricade
	if barricade != null:
		return not barricade.is_destroyed()
	return node.has_method("is_alive") and bool(node.call("is_alive"))


## A standing barricade ahead, else null: within BARRICADE_RANGE on the way to
## the next path corner or to the leader, or in front of the leader and not
## over BARRICADE_RANGE + BARRICADE_EXTRA from this bot. Level rays at 1.2 m
## height against the barricade layer.
func _barricade_ahead() -> Barricade:
	if _leader == null or not is_instance_valid(_leader):
		return null
	var space: PhysicsDirectSpaceState3D = _player.get_world_3d().direct_space_state
	var here: Vector3 = _player.global_position + Vector3(0.0, BARRICADE_AIM_HEIGHT, 0.0)
	var lead: Vector3 = _leader.global_position + Vector3(0.0, BARRICADE_AIM_HEIGHT, 0.0)
	var leader_way: Vector3 = -_leader.global_transform.basis.z
	var rays: Array[Array] = [
		[here, _next_point - here, BARRICADE_RANGE],
		[here, _leader.global_position - here, minf(BARRICADE_RANGE, _leader.global_position.distance_to(_player.global_position))],
		[lead, leader_way, BARRICADE_RANGE],
	]
	for ray: Array in rays:
		var origin: Vector3 = ray[0]
		var way: Vector3 = ray[1]
		way.y = 0.0
		if way.length() < 0.1:
			continue
		var query := PhysicsRayQueryParameters3D.create(origin, origin + way.normalized() * float(ray[2]), BARRICADE_MASK)
		var hit: Dictionary = space.intersect_ray(query)
		var barricade := hit.get("collider") as Barricade
		if barricade != null and not barricade.is_destroyed() \
				and _flat_distance(barricade.global_position) <= BARRICADE_RANGE + BARRICADE_EXTRA:
			return barricade
	return null


# --- Following ----------------------------------------------------------------

## One physics frame of following (or of standing, with no leader).
func _tick_follow(delta: float) -> void:
	var aim_target: bool = _target != null and is_instance_valid(_target) and _target_is_live(_target)
	if _leader == null:
		_to_safe_room = false
		_mode = "stand"
		_player.move_intent = Vector2.ZERO
		_player.wants_sprint = false
		_player.wants_use = false
		_use_frames = 0
		if aim_target:
			_want_point(_aim_point(_target))
		return
	if _tick_safe_room(delta):
		return
	var to_leader: Vector3 = _leader.global_position - _player.global_position
	var distance: float = to_leader.length()
	_tick_far(delta, distance)

	# Where to: the next path corner, else straight at the leader.
	_path_left -= delta
	if _path_left <= 0.0:
		_path_left = REPATH_INTERVAL
		_path = LevelNav.path(_player, _player.global_position, _leader.global_position)
	_next_point = _next_corner(_leader.global_position)

	var flat_to_leader := Vector3(to_leader.x, 0.0, to_leader.z)
	var blocking: bool = aim_target and _target is Barricade \
			and _flat_distance(_target.global_position) < BARRICADE_STAND
	var stop: float = _stop_distance()
	if distance < stop:
		_standing = true
	elif distance > stop + RESUME_MARGIN:
		_standing = false

	if aim_target:
		_want_point(_aim_point(_target))
	if _unstick_left > 0.0:
		_unstick_left -= delta
		_mode = "walk"
		_player.move_intent = Vector2(0.0, 1.0)
		_player.wants_sprint = false
		return
	if distance < TOO_CLOSE:
		# In the leader's way: step straight away from them.
		_mode = "walk"
		if not aim_target:
			_want_point(_leader.global_position + Vector3(0.0, ZOMBIE_AIM_HEIGHT, 0.0))
		_walk_world(-flat_to_leader, false)
	elif blocking or _standing:
		_mode = "stand"
		_player.move_intent = Vector2.ZERO
		_player.wants_sprint = false
		if not aim_target:
			var ahead: Vector3 = -_leader.global_transform.basis.z
			ahead.y = 0.0
			if ahead.length() < 0.1:
				ahead = flat_to_leader
			_want_point(_player.head.global_position + ahead.normalized() * LOOK_AHEAD)
	else:
		_mode = "sprint" if distance > SPRINT_DISTANCE else "walk"
		var heading: Vector3 = _next_point - _player.global_position
		if not aim_target:
			_want_point(Vector3(_next_point.x, _player.head.global_position.y, _next_point.z))
		_walk_world(heading, _mode == "sprint")


## If the player tried to walk but moved less than STUCK_DISTANCE over the last
## STUCK_WINDOW, turn by a random angle and walk off that way for a moment.
func _tick_stuck(delta: float) -> void:
	_stuck_left -= delta
	if _stuck_left > 0.0:
		return
	var moved: float = _player.position.distance_to(_stuck_from)
	_stuck_from = _player.position
	_stuck_left += STUCK_WINDOW
	if _mode != "stand" and not _walk_held and moved < STUCK_DISTANCE:
		var turn: float = deg_to_rad(randf_range(UNSTICK_TURN_MIN, UNSTICK_TURN_MAX))
		if randf() < 0.5:
			turn = -turn
		_want_yaw = wrapf(_player.rotation.y + turn, -PI, PI)
		_unstick_left = UNSTICK_SECONDS
		_path_left = 0.0


## Counts the seconds spent beyond FAR_DISTANCE and says so once; nothing else
## changes (no teleport: the bot just keeps pathing).
func _tick_far(delta: float, distance: float) -> void:
	if distance <= FAR_DISTANCE:
		_far_left = FAR_SECONDS
		_far_noted = false
		return
	_far_left -= delta
	if _far_left <= 0.0 and not _far_noted:
		_far_noted = true
		print("[bot] ", _player.name, ": %.0f m from the leader for over %.0f s; still pathing" % [distance, FAR_SECONDS])


## The first path corner not yet reached (flat distance), else `leader_at`.
func _next_corner(leader_at: Vector3) -> Vector3:
	for index: int in range(1, _path.size()):
		var corner: Vector3 = _path[index]
		if _flat_distance(corner) > CORNER_REACHED:
			return corner
	return leader_at


func _flat_distance(point: Vector3) -> float:
	var here: Vector3 = _player.global_position
	return Vector2(point.x - here.x, point.z - here.z).length()


## Sets move_intent so that the player walks in world direction `heading`
## whichever way its body faces (so it can look at a target and still go).
func _walk_world(heading: Vector3, sprint: bool) -> void:
	heading.y = 0.0
	if heading.length() < 0.01:
		_player.move_intent = Vector2.ZERO
		_player.wants_sprint = false
		return
	var wish: Vector3 = heading.normalized()
	var basis: Basis = _player.global_transform.basis
	_player.move_intent = Vector2(wish.dot(basis.x), wish.dot(-basis.z))
	_player.wants_sprint = sprint


# --- Going down and helping up --------------------------------------------------

## One physics step while this bot is down: it cannot move; it turns to the
## nearest zombie in view and fires its pistol at it (the player fires only
## the pistol, at the slower rate, and nothing at all with no pistol), and
## reloads when empty.
func _tick_downed(delta: float) -> void:
	_leader = null
	_to_safe_room = false
	_player.move_intent = Vector2.ZERO
	_player.wants_sprint = false
	_player.wants_jump = false
	_player.wants_use = false
	_player.wants_shove = false
	_tick_combat(delta)
	_tick_fire_hold()
	_turn_toward_wanted(delta)
	_player.wants_reload = _player.weapon != null and _player.weapon.in_magazine <= 0


## The downed teammate this bot should help: the nearest within
## DownRules.bot_help_range that nobody else is helping up, or null.
func _downed_teammate() -> Player:
	if level == null or not level.has_method("all_players"):
		return null
	var acts: HelpActs = level.get("help") as HelpActs
	var best: Player = null
	var best_distance: float = DownRules.current().bot_help_range
	for one: Player in level.call("all_players"):
		if one == _player or not is_instance_valid(one) or not one.is_down():
			continue
		var helper: Player = acts.helper_of(one) if acts != null else null
		if helper != null and helper != _player:
			continue
		var distance: float = one.global_position.distance_to(_player.global_position)
		if distance < best_distance:
			best_distance = distance
			best = one
	return best


## The safe room (the end room or the start room) whose door is shut, in
## this bot's use reach, and between it and `target` (one of them inside,
## the other not), or null.
func _closed_door_between(target: Player) -> SafeRoom:
	var city: CityBuilder = level.get("city") as CityBuilder if level != null else null
	if city == null or target == null:
		return null
	for room: SafeRoom in [city.safe_room, city.start_room]:
		if room == null or not room.is_closed() or not room.in_use_range(_player.global_position):
			continue
		if room.contains(target.global_position) != room.contains(_player.global_position):
			return room
	return null


## True while any other player is down: the bot then never makes for the
## safe room (_tick_safe_room).
func _anyone_down() -> bool:
	if level == null or not level.has_method("all_players"):
		return false
	for one: Player in level.call("all_players"):
		if one != _player and is_instance_valid(one) and one.is_down():
			return true
	return false


## One physics step of helping a downed teammate up, before anything else the
## bot would do: it goes to him (shooting zombies on the way, as always) and,
## within reach, stands and holds the use intent until he is up; it keeps on
## even while being hit. Clear first (_must_clear): while a living zombie is
## near him it does not begin the hold, and lets go of one under way, and
## fights instead, from the place it would hold from. Returns false when
## there is nobody to help.
func _tick_help(delta: float) -> bool:
	var target: Player = _downed_teammate()
	if target != _helping:
		_helping = target
		_holding_help = false
		_clearing = false
		_path_left = 0.0
		_player.wants_use = false
		_use_frames = 0
	if target == null:
		return false
	var rules: DownRules = DownRules.current()
	var reach: float = rules.help_reach
	var distance: float = HelpActs.flat_distance(_player, target)
	var was_clearing: bool = _clearing
	_clearing = _must_clear(target, rules)
	if _clearing and not was_clearing:
		# Pick the zombie nearest him at once, not at the next combat tick.
		_combat_left = 0.0
	if not _clearing and (distance <= reach - HELP_START_MARGIN or (_holding_help and distance <= reach - HELP_KEEP_MARGIN)):
		_holding_help = true
		_mode = "stand"
		_player.move_intent = Vector2.ZERO
		_player.wants_sprint = false
		_player.wants_use = true
		# It cannot fire while helping: it watches him.
		_want_point(target.global_position)
		return true
	# Not holding (or letting go: the act ends and its progress is lost).
	var was_holding: bool = _holding_help
	_holding_help = false
	# A safe room's door shut between it and him, in its reach: a use press
	# opens it (the level makes a fresh press the door's use, as anyone's,
	# when no downed teammate is in reach); otherwise the use intent is let go.
	_tick_press(_closed_door_between(target) != null, "opening the safe room's door to reach a downed teammate")
	var aim_target: bool = _target != null and is_instance_valid(_target) and _target_is_live(_target)
	# Clearing: it comes up beside him as for the hold (zombies prefer a
	# standing player, so there it draws them off him) and stands there
	# shooting, the use intent let go.
	if _clearing and (distance <= reach - HELP_START_MARGIN or (was_holding and distance <= reach - HELP_KEEP_MARGIN)):
		_mode = "stand"
		_player.move_intent = Vector2.ZERO
		_player.wants_sprint = false
		_want_point(_aim_point(_target) if aim_target else target.global_position)
		return true
	_path_left -= delta
	if _path_left <= 0.0:
		_path_left = REPATH_INTERVAL
		_path = LevelNav.path(_player, _player.global_position, target.global_position)
	_next_point = _next_corner(target.global_position)
	_mode = "sprint" if distance > SPRINT_DISTANCE else "walk"
	if aim_target:
		_want_point(_aim_point(_target))
	else:
		_want_point(Vector3(_next_point.x, _player.head.global_position.y, _next_point.z))
	_walk_world(_next_point - _player.global_position, _mode == "sprint")
	return true


## True while the bot must clear the zombies round downed `target` before
## helping him up (DownRules): clear-first is on, more than bot_rush_seconds
## of his bleed-out are left (at or under it the bot helps regardless), and
## a living zombie is within bot_clear_range of him, flat, with nothing of
## the world between them (bot_break_range while the bot already holds the
## help, so it does not flap).
func _must_clear(target: Player, rules: DownRules) -> bool:
	if not rules.clears_first():
		return false
	if target.health.bleed_seconds_left() <= rules.bot_rush_seconds:
		return false
	var range: float = rules.bot_break_range if _holding_help else rules.bot_clear_range
	return _zombie_near(target, range) != null


## The nearest living zombie within `range` metres (flat) of `target` with
## nothing of the world (a wall, a closed door, a roof) between the two at
## ZOMBIE_AIM_HEIGHT, or null: one on the other side of a wall is not on him.
## With `in_view`, only one the bot sees (_sees) and within FIGHT_RANGE of
## the bot.
func _zombie_near(target: Node3D, range: float, in_view: bool = false) -> Node3D:
	var best: Node3D = null
	var best_distance: float = range
	for node: Node in get_tree().get_nodes_in_group("zombies"):
		var zombie := node as Node3D
		if zombie == null or not is_instance_valid(zombie) or not zombie.has_method("is_alive") or not bool(zombie.call("is_alive")):
			continue
		var distance: float = HelpActs.flat_distance(zombie, target)
		if distance >= best_distance or not _open_between(target, zombie):
			continue
		if in_view and (zombie.global_position.distance_to(_player.global_position) > FIGHT_RANGE or not _sees(zombie)):
			continue
		best_distance = distance
		best = zombie
	return best


## True when nothing of the world lies between `a` and `b`, each taken
## ZOMBIE_AIM_HEIGHT above its feet.
func _open_between(a: Node3D, b: Node3D) -> bool:
	var lift := Vector3(0.0, ZOMBIE_AIM_HEIGHT, 0.0)
	var query := PhysicsRayQueryParameters3D.create(a.global_position + lift, b.global_position + lift, WORLD_MASK)
	return _player.get_world_3d().direct_space_state.intersect_ray(query).is_empty()


## While clearing round `_helping`: a zombie within CLEAR_SELF_DEFENCE of the
## bot first (the nearest: one hitting it), else the zombie nearest HIM within
## bot_clear_range that the bot sees, else the nearest to the bot as always.
func _clear_target() -> Node3D:
	var on_me: Node3D = _nearest_zombie()
	if on_me != null and _flat_distance(on_me.global_position) <= CLEAR_SELF_DEFENCE:
		return on_me
	var near_him: Node3D = _zombie_near(_helping, DownRules.current().bot_clear_range, true)
	return near_him if near_him != null else on_me


# --- Med kits -------------------------------------------------------------------

## One physics step of the med-kit rules (see the header). Returns false
## when none applies, and the caller follows its leader as usual.
func _tick_kit(delta: float) -> bool:
	if level == null or not level.has_method("use_choice"):
		return _let_go_of_kit()
	var door_near: bool = level.call("_door_in_reach", _player) != null
	if _player.med_kits > 0 and not door_near:
		var mate: Player = _badly_hurt_teammate()
		if mate != null:
			return _go_heal(mate, delta)
		var acts: HelpActs = level.get("help") as HelpActs
		var low: bool = _player.health.health < _player.health.max_health * SELF_HEAL_BELOW
		var someone_on_me: bool = acts != null and acts.helper_of(_player) != null and acts.helper_of(_player) != _player
		if low and not someone_on_me and not _zombie_within(SELF_HEAL_SAFE_RANGE):
			_heal_self()
			return true
	_let_go_of_kit()
	if _player.med_kits < Player.MAX_MED_KITS:
		var kit_at: Vector3 = _kit_to_fetch()
		if kit_at != _kit_goal:
			_kit_goal = kit_at
			# The walk, and the hold that takes it.
			_kit_left = KIT_GIVE_UP_SECONDS + Difficulties.current().pickup_seconds
			_path_left = 0.0
		if kit_at != Vector3.INF:
			_kit_left -= delta
			if _kit_left <= 0.0:
				_kits_given_up.append(kit_at)
				_kit_goal = Vector3.INF
				_let_go_of_take()
				return false
			return _fetch(kit_at, delta)
	_let_go_of_take()
	return false


## Goes to the kit lying at `at` and, in reach (Pickups.REACH less
## HELP_START_MARGIN; kept to HELP_KEEP_MARGIN once holding), stands, turns
## to it and holds the use intent while the level's use_choice means taking
## a pickup (the hold is the PICKUP help act: walking over it does nothing),
## but never while a living zombie is within SELF_HEAL_SAFE_RANGE: then it
## lets go and stands fighting (the combat tick aims). Returns true.
func _fetch(at: Vector3, delta: float) -> bool:
	var distance: float = _flat_distance(at)
	if distance <= Pickups.REACH - HELP_START_MARGIN or (_taking and distance <= Pickups.REACH - HELP_KEEP_MARGIN):
		_mode = "stand"
		_player.move_intent = Vector2.ZERO
		_player.wants_sprint = false
		var aim_target: bool = _target != null and is_instance_valid(_target) and _target_is_live(_target)
		if _zombie_within(SELF_HEAL_SAFE_RANGE):
			_let_go_of_take()
			if aim_target:
				_want_point(_aim_point(_target))
			return true
		_want_point(at)
		var acts: HelpActs = level.get("help") as HelpActs
		# Only while the use action means taking it (pickup_for: no downed
		# teammate first, standing, and a pickup it may take in reach and
		# faced): turning toward it, it holds nothing yet.
		var meant: bool = acts != null and acts.pickup_for(_player) >= 0
		_taking = meant
		_player.wants_use = meant
		return true
	_let_go_of_take()
	_walk_to(at, delta)
	return true


## Lets go of a use intent held to take a pickup, if one is.
func _let_go_of_take() -> void:
	if _taking:
		_taking = false
		_player.wants_use = false


## Lets go of a use intent held for a kit, if one is. Returns false.
func _let_go_of_kit() -> bool:
	if _kit_holding:
		_kit_holding = false
		_player.wants_use = false
	return false


## Stands still and holds the use intent (the level makes it the kit's heal).
func _stand_holding() -> void:
	_kit_holding = true
	_mode = "stand"
	_player.move_intent = Vector2.ZERO
	_player.wants_sprint = false
	_player.wants_use = true


## The player the use action would act on for this bot now (the level's
## use_choice, the same order as anyone's), or null.
func _use_target() -> Player:
	var choice: Array = level.call("use_choice", _player)
	return choice[1] as Player


## Heals itself: stands still and holds the use intent only while the use
## action means a heal on itself. While it means a hurt teammate in front
## (who comes first in its order, and would get the kit), it turns away
## from him and holds nothing.
func _heal_self() -> void:
	var meant: Player = _use_target()
	if meant == _player:
		_stand_holding()
		return
	_let_go_of_kit()
	_player.wants_use = false
	_mode = "stand"
	_player.move_intent = Vector2.ZERO
	_player.wants_sprint = false
	if meant != null:
		var away: Vector3 = _player.global_position * 2.0 - meant.global_position
		_want_point(Vector3(away.x, _player.head.global_position.y, away.z))


## The nearest other standing player below HEAL_OTHER_BELOW health within
## HEAL_OTHER_RANGE that nobody else is helping, or null.
func _badly_hurt_teammate() -> Player:
	var acts: HelpActs = level.get("help") as HelpActs
	var best: Player = null
	var best_distance: float = HEAL_OTHER_RANGE
	for one: Player in level.call("all_players"):
		if one == _player or not is_instance_valid(one) or not one.is_standing() or one.health.health >= HEAL_OTHER_BELOW:
			continue
		var helper: Player = acts.helper_of(one) if acts != null else null
		if helper != null and helper != _player:
			continue
		var distance: float = HelpActs.flat_distance(_player, one)
		if distance < best_distance:
			best_distance = distance
			best = one
	return best


## Goes to `mate` and, within reach and facing him, holds the use intent,
## but only while the use action means him (another hurt teammate nearer
## and in front would get the kit): until then it keeps walking up to him.
func _go_heal(mate: Player, delta: float) -> bool:
	var reach: float = DownRules.current().help_reach
	var distance: float = HelpActs.flat_distance(_player, mate)
	_want_point(mate.global_position + Vector3(0.0, ZOMBIE_AIM_HEIGHT, 0.0))
	if distance <= reach - HELP_START_MARGIN or (_kit_holding and distance <= reach - HELP_KEEP_MARGIN):
		var meant: bool = HelpActs.faces(_player, mate) and _use_target() == mate
		if meant or not HelpActs.faces(_player, mate):
			_mode = "stand"
			_player.move_intent = Vector2.ZERO
			_player.wants_sprint = false
			# Only once it faces him: held on anything else it would heal itself.
			_kit_holding = meant
			_player.wants_use = _kit_holding
			return true
	_let_go_of_kit()
	_walk_to(mate.global_position, delta, false)
	return true


## True when a living zombie is within `range` metres.
func _zombie_within(range: float) -> bool:
	for node: Node in get_tree().get_nodes_in_group("zombies"):
		var zombie := node as Node3D
		if zombie == null or not zombie.has_method("is_alive") or not bool(zombie.call("is_alive")):
			continue
		if zombie.global_position.distance_to(_player.global_position) < range:
			return true
	return false


## Where the med kit this bot should walk to lies, or Vector3.INF: the
## nearest within KIT_RANGE that no other standing teammate carrying none
## is nearer to.
func _kit_to_fetch() -> Vector3:
	var pickups: Pickups = level.get("pickups") as Pickups
	if pickups == null:
		return Vector3.INF
	var best: Vector3 = Vector3.INF
	var best_distance: float = KIT_RANGE
	for item: Array in pickups.items():
		if int(item[1]) != Pickups.Kind.MED_KIT:
			continue
		var at: Vector3 = item[2]
		var mine: float = _flat_distance(at)
		if mine > best_distance or _kits_given_up.has(at) or _someone_nearer_needs(at, mine):
			continue
		best_distance = mine
		best = at
	return best


func _someone_nearer_needs(at: Vector3, mine: float) -> bool:
	for one: Player in level.call("all_players"):
		if one == _player or not is_instance_valid(one) or not one.is_standing() or one.med_kits >= Player.MAX_MED_KITS:
			continue
		var theirs: float = Vector2(one.global_position.x - at.x, one.global_position.z - at.z).length()
		if theirs < mine:
			return true
	return false


## Walks toward `at` along the walkable-area map (shooting on the way, as
## always), looking where it goes unless it has a target.
func _walk_to(at: Vector3, delta: float, look: bool = true) -> void:
	_path_left -= delta
	if _path_left <= 0.0:
		_path_left = REPATH_INTERVAL
		_path = LevelNav.path(_player, _player.global_position, at)
	_next_point = _next_corner(at)
	_mode = "walk"
	var aim_target: bool = _target != null and is_instance_valid(_target) and _target_is_live(_target)
	if aim_target:
		_want_point(_aim_point(_target))
	elif look:
		_want_point(Vector3(_next_point.x, _player.head.global_position.y, _next_point.z))
	_walk_world(_next_point - _player.global_position, false)


# --- The safe room ------------------------------------------------------------

## The room that ends this section, or null (the test room has none).
func _safe_room() -> SafeRoom:
	var city: CityBuilder = level.get("city") as CityBuilder if level != null else null
	return city.safe_room if city != null else null


## True when every living player but this one is inside `room` (and there is one).
func _others_inside(room: SafeRoom) -> bool:
	var others: int = 0
	for one: Player in level.call("all_players"):
		if one == _player or not is_instance_valid(one) or not one.is_alive():
			continue
		if not room.contains(one.global_position):
			return false
		others += 1
	return others > 0


## Where this seat stands inside `room`: the side by even/odd seat, the depth
## by pair of seats.
func _safe_place(room: SafeRoom) -> Vector3:
	var side: float = SAFE_ROOM_SIDE if seat % 2 == 0 else -SAFE_ROOM_SIDE
	var behind: float = SAFE_ROOM_BEHIND + SAFE_ROOM_ROW * floorf(seat / 2.0)
	return room.to_global(Vector3(side, 0.0, -(room.front + behind)))


## One physics frame of the safe-room rule. Returns false when it does not
## apply, and the caller follows its leader as usual.
func _tick_safe_room(delta: float) -> bool:
	var room: SafeRoom = _safe_room()
	# Never while a teammate is down: he may still be saved.
	var wanted: bool = room != null and not _anyone_down() and (room.contains(_leader.global_position) or room.contains(_player.global_position)
			or _flat_distance(room.door_position()) < SAFE_ROOM_PULL)
	if wanted != _to_safe_room:
		_to_safe_room = wanted
		_path_left = 0.0
		_use_frames = 0
		_player.wants_use = false
		if wanted:
			print("[bot] ", _player.name, ": making for the safe room")
	if not wanted:
		return false
	var place: Vector3 = _safe_place(room)
	var aim_target: bool = _target != null and is_instance_valid(_target) and _target_is_live(_target)
	if aim_target:
		_want_point(_aim_point(_target))
	if _unstick_left > 0.0:
		_unstick_left -= delta
		_mode = "walk"
		_player.move_intent = Vector2(0.0, 1.0)
		_player.wants_sprint = false
		return true
	if room.contains(_player.global_position) and _flat_distance(place) < SAFE_ROOM_ARRIVED:
		# Arrived: stand, watch the doorway, and shut the door when all are in.
		_mode = "stand"
		_player.move_intent = Vector2.ZERO
		_player.wants_sprint = false
		if not aim_target:
			var door: Vector3 = room.door_position()
			_want_point(Vector3(door.x, _player.head.global_position.y, door.z))
		_tick_close(room)
		return true
	# Still outside, the door shut and in reach: open it to get in.
	_tick_press(not room.contains(_player.global_position) and room.is_closed() and room.in_use_range(_player.global_position),
			"opening the safe room's door to get in")
	_path_left -= delta
	if _path_left <= 0.0:
		_path_left = REPATH_INTERVAL
		_path = LevelNav.path(_player, _player.global_position, place)
	_next_point = _next_corner(place)
	_mode = "sprint"
	if not aim_target:
		_want_point(Vector3(_next_point.x, _player.head.global_position.y, _next_point.z))
	_walk_world(_next_point - _player.global_position, _flat_distance(place) > _stop_distance())
	return true


## Standing inside: shuts the door when it is open, every other living player
## is inside and nobody stands in the doorway.
func _tick_close(room: SafeRoom) -> void:
	_tick_press(not room.is_closed() and not room.doorway_blocked() and _others_inside(room) and room.in_use_range(_player.global_position),
			"everyone is in; closing the safe room's door")


## The use intent: one short press when `wanted`, then a rest, so that a door
## cannot flap. Call every frame while a door is being dealt with.
func _tick_press(wanted: bool, what: String) -> void:
	if _use_frames > 0:
		_use_frames -= 1
		_player.wants_use = _use_frames > 0
		if _use_frames == 0:
			_use_frames = -USE_REST_FRAMES
		return
	_player.wants_use = false
	if _use_frames < 0:
		_use_frames += 1
		return
	if not wanted:
		return
	_use_frames = USE_HOLD_FRAMES
	_player.wants_use = true
	print("[bot] ", _player.name, ": ", what)


# --- Smooth turning -----------------------------------------------------------

## The wanted (yaw, pitch) in radians for `player` to look at world position
## `target`: the yaw is `current_yaw` when the target is straight above or below.
static func direction_to(player: Player, target: Vector3, current_yaw: float) -> Vector2:
	var to_target: Vector3 = target - player.head.global_position
	var flat := Vector2(to_target.x, to_target.z)
	var yaw: float = current_yaw
	if flat.length() > 0.001:
		yaw = atan2(-to_target.x, -to_target.z)
	var pitch: float = clampf(atan2(to_target.y, flat.length()), deg_to_rad(-PITCH_LIMIT), deg_to_rad(PITCH_LIMIT))
	return Vector2(yaw, pitch)


## Turns `player` toward (want_yaw, want_pitch) by at most the maximum rates for
## a frame of `delta` seconds (yaw the short way round), through look_by().
static func turn_toward(player: Player, want_yaw: float, want_pitch: float, delta: float) -> void:
	var yaw_step: float = deg_to_rad(MAX_YAW_RATE) * delta
	var pitch_step: float = deg_to_rad(MAX_PITCH_RATE) * delta
	var yaw_error: float = angle_difference(player.rotation.y, want_yaw)
	var pitch_error: float = clampf(want_pitch, deg_to_rad(-PITCH_LIMIT), deg_to_rad(PITCH_LIMIT)) - player.head.rotation.x
	player.look_by(clampf(yaw_error, -yaw_step, yaw_step), clampf(pitch_error, -pitch_step, pitch_step))


## True when the view of `player` is within AIM_TOLERANCE of the wanted direction.
static func is_on_target(player: Player, want_yaw: float, want_pitch: float) -> bool:
	var yaw_error: float = absf(angle_difference(player.rotation.y, want_yaw))
	var pitch_error: float = absf(want_pitch - player.head.rotation.x)
	return yaw_error <= deg_to_rad(AIM_TOLERANCE) and pitch_error <= deg_to_rad(AIM_TOLERANCE)


## Wants to look at a world position (without turning yet).
func _want_point(target: Vector3) -> void:
	var wanted: Vector2 = direction_to(_player, target, _want_yaw)
	_want_yaw = wanted.x
	_want_pitch = wanted.y


func _turn_toward_wanted(delta: float) -> void:
	turn_toward(_player, _want_yaw, _want_pitch, delta)


func _on_target() -> bool:
	return is_on_target(_player, _want_yaw, _want_pitch)


## No walking forward while the wanted heading is far from where the body faces.
func _hold_walk() -> void:
	_walk_held = false
	if absf(angle_difference(_player.rotation.y, _want_yaw)) > deg_to_rad(WALK_ANGLE) and _player.move_intent.y > 0.0:
		_walk_held = true
		_player.move_intent = Vector2.ZERO
		_player.wants_sprint = false
