extends NetDriver
## WanderDriver -- a development aid: makes this machine's player wander and
## shoot by itself, so one person can test a two-PC game alone.
##
## Purpose: started on the second PC WITH a window, like this:
##     godot --path . -- --join=ADDRESS --driver=res://tests/dev/wander_driver.gd
## (also works with --solo or --host in place of --join=...). It waits, with no
## time limit, until the level and this machine's player exist, takes the
## player over (reads_input = false) and drives it through the intent variables
## and the look/aim functions only -- never the mouse, keyboard or camera. It
## wanders (new heading every 1.5 to 4 s, sometimes standing still or sprinting,
## jumping every 6 to 12 s, turning away when stuck), fights the nearest living
## zombie within 25 m, reloads when the magazine is empty, and prints one line
## every 10 s. When the player dies it releases every intent and waits for the
## round to bring it back; when the level goes away and comes back (a new
## session) it starts again from the top. A new section keeps the same level
## and player, so it simply carries on there; alone or hosting, it starts a
## new run itself once a run is over (nothing presses Enter for it).
##
## Follow mode (launch argument `--follow`, after the bare `--`, next to
## --driver=...): instead of wandering, the player follows the nearest OTHER
## living player along the navmesh (LevelNav.path, recomputed twice a second;
## straight at the leader while there is no navmesh): sprints beyond 12 m, stands
## inside 3 m looking the way the leader looks, steps away when closer than
## 1.5 m, and shoots down a standing barricade (about 1.2 m up its middle) that
## lies within 6 m ahead on its way. Zombies within 25 m still come first. With
## no other living player it wanders as before until one exists. It never
## teleports; an intact barricade blocks it like any player. Still intent
## variables and look/aim only. boot.gd ignores the argument; this script reads
## OS.get_cmdline_user_args() itself.
## The safe room (follow mode, city only): once its leader is inside the room
## that ends the section, or the bot itself is within SAFE_ROOM_PULL of its
## door, the bot stops following and sprints for a place just inside the
## door, to one side of the doorway (zombies are shot only when closer than
## SAFE_ROOM_FIGHT on the way). Standing there, it closes the door with the
## use intent, but only when every OTHER living player is inside the room and
## nobody stands in the doorway. Arriving outside a closed door it opens it
## to get in; it opens no other door.
## Turning is smooth: the driver never snaps the view. It keeps a wanted
## direction (yaw and pitch) and every physics frame turns the player toward it
## by at most MAX_YAW_RATE / MAX_PITCH_RATE degrees per second (yaw the short
## way round) through look_by() with a small step. It fires only when the view
## is within AIM_TOLERANCE degrees of the wanted direction in both yaw and
## pitch, and does not walk forward while the wanted heading is more than
## WALK_ANGLE degrees away from where the body faces.
## Side effects: prints "[wander]" lines to standard output and moves and shoots
## the player on this machine only. It never calls finish() and never quits the
## game; the test driver machinery of NetDriver is not used beyond level().
## Scope: one player, the pistol; not repeatable (its own RandomNumberGenerator,
## randomised at start).

## Seconds between two new headings (picked at random inside the range).
const HEADING_MIN: float = 1.5
const HEADING_MAX: float = 4.0
## One time in five: stand still for the whole interval instead of walking.
const STAND_EVERY: int = 5
## One time in six: sprint for the whole interval.
const SPRINT_EVERY: int = 6
## Jump once every this many seconds (random inside the range).
const JUMP_MIN: float = 6.0
const JUMP_MAX: float = 12.0
## Stuck check: moved less than this over the last window while walking.
const STUCK_WINDOW: float = 1.5
const STUCK_DISTANCE: float = 0.5
## Fight: every this many seconds, look for a target and hold the trigger.
const COMBAT_INTERVAL: float = 0.5
## How close a zombie must be before the bot fights it.
const FIGHT_RANGE: float = 25.0
## Seconds between two restart requests while dead (alone, nothing presses
## Enter, so the driver asks the level for a new round itself).
const RESTART_EVERY: float = 5.0
## Status line every this many seconds.
const STATUS_INTERVAL: float = 10.0

## Follow mode: the launch argument, and the distances (metres) it works by.
const FOLLOW_ARGUMENT: String = "--follow"
const SPRINT_DISTANCE: float = 12.0
const STOP_DISTANCE: float = 3.0
## After standing, walk again only beyond this (stops flip-flopping at 3 m).
const RESUME_DISTANCE: float = 3.5
const TOO_CLOSE: float = 1.5
## Seconds between two path requests.
const REPATH_INTERVAL: float = 0.5
## A path corner nearer than this (flat) counts as reached.
const CORNER_REACHED: float = 0.5
## A barricade this close ahead is shot down; its middle is aimed at this high.
const BARRICADE_RANGE: float = 6.0
const BARRICADE_AIM_HEIGHT: float = 1.2
## Near a barricade being shot the bot stands still within this distance.
const BARRICADE_STAND: float = 4.0
## Physics layer bit of barricades (Barricade.LAYER_BIT).
const BARRICADE_MASK: int = 8
## "Hopelessly separated": beyond this for longer than this many seconds.
const FAR_DISTANCE: float = 60.0
const FAR_SECONDS: float = 20.0
## After a stuck turn, walk straight ahead this long before pathing again.
const UNSTICK_SECONDS: float = 0.7

## The safe room. Within this many metres of its door the bot goes in by itself.
const SAFE_ROOM_PULL: float = 25.0
## On its way in it fights only zombies nearer than this.
const SAFE_ROOM_FIGHT: float = 6.0
## Where it stands inside, in the room's own axes: metres to the side of the
## doorway's middle, and metres behind the inner face of the front wall.
const SAFE_ROOM_SIDE: float = 1.8
const SAFE_ROOM_BEHIND: float = 1.2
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

## The wanted direction (radians): body yaw and head pitch.
var _want_yaw: float = 0.0
var _want_pitch: float = 0.0
## True while walking forward is held back because the body still faces away.
var _walk_held: bool = false
## True from a combat tick that found a target until the next one.
var _trigger_armed: bool = false

## This script's own random numbers, randomised at start.
var _rng := RandomNumberGenerator.new()

## The player being driven, and the level it belongs to; null while waiting.
var _me: Player = null
var _main: Node = null
## True between taking over and letting go (death or a new session).
var _driving: bool = false
## True once the death line has been printed for the current death.
var _death_printed: bool = false

## Countdown to the next heading / movement decision.
var _interval_left: float = 0.0
## What the current interval does: "walk", "stand" or "sprint".
var _mode: String = "walk"
## Countdown to the next jump.
var _jump_left: float = 0.0
## Frames left with wants_jump held (one press, a few frames).
var _jump_hold: int = 0
## Stuck watch: position at the start of the window and time left in it.
var _stuck_left: float = STUCK_WINDOW
var _stuck_from: Vector3 = Vector3.ZERO
## Countdown to the next combat decision.
var _combat_left: float = 0.0
## The zombie being aimed at this half second, if any.
var _target: Node3D = null
## Frames left before the trigger is pressed again for this half second (the
## pistol is semi-automatic: it needs a release before each press).
var _fire_hold: int = 0
## Countdown to the next status line.
var _status_left: float = STATUS_INTERVAL
## Countdown to the next "may I start a new round?" ask while dead.
var _restart_left: float = 0.0

## Follow mode: set once from the launch arguments.
var _follow: bool = false
## True while a leader exists and the follow rules (not the wandering) drive.
var _following: bool = false
var _leader: Player = null
var _path: PackedVector3Array = PackedVector3Array()
var _path_left: float = 0.0
## Where the bot is walking to this frame (next corner, else the leader).
var _next_point: Vector3 = Vector3.ZERO
## Standing near the leader (with the hysteresis of RESUME_DISTANCE).
var _standing: bool = false
var _far_left: float = FAR_SECONDS
var _far_noted: bool = false
var _unstick_left: float = 0.0
## True while the bot is making for, or standing in, the safe room.
var _to_safe_room: bool = false
## Physics steps left of the current use press (above zero) or of the rest
## after it (below zero).
var _use_frames: int = 0


func _ready() -> void:
	_rng.randomize()
	_follow = OS.get_cmdline_user_args().has(FOLLOW_ARGUMENT)
	# Endless: waits for the level, drives the player, starts again on a new
	# session. Never finishes, never quits.
	_run()


## The whole life of the driver: wait for a session, drive, repeat.
func _run() -> void:
	while true:
		await _wait_for_player()
		_take_over()
		await _drive()


## Waits, with no time limit, until the level is loaded and this machine's own
## player exists. Re-checks every physics frame, so a level that goes away and
## comes back is simply waited for again.
func _wait_for_player() -> void:
	while true:
		var main: Node = level()
		if main != null and main.get("player") != null:
			var candidate: Player = main.get("player") as Player
			if candidate != null and is_instance_valid(candidate):
				_main = main
				_me = candidate
				return
		await get_tree().physics_frame


## Takes the player over: all control goes through the intent variables and the
## look/aim functions from here on.
func _take_over() -> void:
	_me.reads_input = false
	_driving = true
	_death_printed = false
	_interval_left = 0.0
	_jump_left = _rng.randf_range(JUMP_MIN, JUMP_MAX)
	_jump_hold = 0
	_stuck_left = STUCK_WINDOW
	_stuck_from = _me.position
	_combat_left = 0.0
	_target = null
	_status_left = STATUS_INTERVAL
	_restart_left = RESTART_EVERY
	_reset_follow()
	_release_intents()
	_want_current()
	print("[wander] took over the player at ", _rounded_position())


## Lets go of the player (death or a new session): every intent released.
func _release_player() -> void:
	_driving = false
	_target = null
	_release_intents()


## Zeroes every intent variable.
func _release_intents() -> void:
	_me.move_intent = Vector2.ZERO
	_me.wants_fire = false
	_me.wants_jump = false
	_me.wants_sprint = false
	_me.wants_reload = false
	_me.wants_use = false
	_fire_hold = 0
	_trigger_armed = false


## Drives the player until it dies or the level goes away. Called right after
## _take_over(); the caller waits for the level again afterwards.
func _drive() -> void:
	while _driving:
		var main: Node = level()
		if main != _main or not is_instance_valid(_me):
			# The level went away (or this player with it): start again.
			_driving = false
			return
		if not _me.is_alive():
			await _wait_for_respawn()
			continue
		# A run that has ended leaves everyone standing: start the next one.
		_ask_for_restart()
		_step(get_physics_process_delta_time())
		await get_tree().physics_frame


## One physics frame of driving: timers, movement decisions, combat, status.
func _step(delta: float) -> void:
	# Death is checked by the caller; here the player is alive.
	_tick_status(delta)
	_tick_combat(delta)
	_tick_fire_hold()
	if not (_follow and _tick_follow(delta)):
		_tick_interval(delta)
	_tick_jump(delta)
	_tick_stuck(delta)
	_hold_walk()
	_turn_toward_wanted(delta)
	# Empty magazine: the reload intent exists and the weapon says so.
	if _me.weapon != null and _me.weapon.in_magazine <= 0:
		_me.wants_reload = true
	else:
		_me.wants_reload = false


## Counts down to the next status line and prints it: position, health, kills
## (when the level's spawner has them) and how many zombies are alive.
func _tick_status(delta: float) -> void:
	_status_left -= delta
	if _status_left > 0.0:
		return
	_status_left += STATUS_INTERVAL
	var kills: int = -1
	if _main != null and _main.get("spawner") != null:
		var spawner_node: Node = _main.get("spawner") as Node
		if spawner_node != null and "kills" in spawner_node:
			kills = int(spawner_node.get("kills"))
	var kills_text: String = "kills %d" % kills if kills >= 0 else "kills ?"
	var mode_text: String = ""
	if _follow:
		mode_text = "follow  "
		if _following and is_instance_valid(_leader):
			mode_text += "leader %.1f m  " % _leader.global_position.distance_to(_me.global_position)
		else:
			mode_text += "no leader  "
	print("[wander] ", mode_text, _rounded_position(), "  health ", int(_me.health.health),
			"  ", kills_text, "  zombies alive ", _alive_zombies())


func _rounded_position() -> String:
	var p: Vector3 = _me.position
	return "(%.1f, %.1f, %.1f)" % [snappedf(p.x, 0.1), snappedf(p.y, 0.1), snappedf(p.z, 0.1)]


## Every 0.5 s: the nearest living zombie within 25 m is aimed at (its position
## plus 1 m up) and the trigger held for that half second; otherwise released.
## The pistol is semi-automatic (one shot per press), so the hold begins with
## one released frame: the trigger is let go and pressed again, which is what
## makes the shot count.
func _tick_combat(delta: float) -> void:
	_combat_left -= delta
	if _combat_left > 0.0:
		return
	_combat_left += COMBAT_INTERVAL
	_target = _nearest_zombie()
	if _target == null and _following:
		_target = _barricade_ahead()
	_me.wants_fire = false
	_trigger_armed = _target != null
	if _target != null:
		_want_point(_aim_point(_target))
		_fire_hold = 2


## Presses the trigger one frame after the combat tick released it: the
## semi-automatic pistol counts one shot per press, so a held trigger would
## fire only the first time. The press is held for the rest of the half second.
func _tick_fire_hold() -> void:
	if _fire_hold > 0:
		_fire_hold -= 1
		if _fire_hold > 0:
			return
	if _fire_hold == 0 and _trigger_armed:
		# Fire only while the view is on the wanted direction; releasing the
		# trigger while turning also gives the pistol its release between shots.
		_me.wants_fire = _target != null and is_instance_valid(_target) and _on_target()


## The nearest living node of group "zombies" within FIGHT_RANGE, else null.
func _nearest_zombie() -> Node3D:
	var best: Node3D = null
	var best_distance: float = SAFE_ROOM_FIGHT if _to_safe_room else FIGHT_RANGE
	for node: Node in get_tree().get_nodes_in_group("zombies"):
		var zombie := node as Node3D
		if zombie == null or not is_instance_valid(zombie):
			continue
		if not zombie.has_method("is_alive") or not bool(zombie.call("is_alive")):
			continue
		var distance: float = zombie.global_position.distance_to(_me.global_position)
		if distance < best_distance:
			best_distance = distance
			best = zombie
	return best


func _alive_zombies() -> int:
	var count: int = 0
	for node: Node in get_tree().get_nodes_in_group("zombies"):
		if node != null and is_instance_valid(node) and node.has_method("is_alive") \
				and bool(node.call("is_alive")):
			count += 1
	return count


## Every 1.5 to 4 s: a new heading (a random yaw turn, or aim at a random point
## 10 m away at eye height) and walk forward -- or, one time in five, stand
## still; one time in six, sprint.
func _tick_interval(delta: float) -> void:
	_interval_left -= delta
	if _interval_left > 0.0:
		return
	_interval_left = _rng.randf_range(HEADING_MIN, HEADING_MAX)
	# One time in five stands still; of the rest, one time in six sprints.
	if _rng.randf() < 1.0 / STAND_EVERY:
		_mode = "stand"
	elif _rng.randf() < 1.0 / SPRINT_EVERY:
		_mode = "sprint"
	else:
		_mode = "walk"
	if _mode == "stand":
		_me.move_intent = Vector2.ZERO
		_me.wants_sprint = false
		return
	_new_heading()
	_me.move_intent = Vector2(0.0, 1.0)
	_me.wants_sprint = _mode == "sprint"


## Turns the player: either a random yaw, or aim at a random point 10 m away
## at eye height (half the chance of each).
func _new_heading() -> void:
	if _rng.randf() < 0.5:
		_want_yaw = wrapf(_me.rotation.y + _rng.randf_range(-PI, PI), -PI, PI)
	else:
		var angle: float = _rng.randf_range(-PI, PI)
		var point: Vector3 = _me.global_position + Vector3(cos(angle), 0.0, sin(angle)) * 10.0
		point.y = _me.head.global_position.y
		_want_point(point)


## Jump once every 6 to 12 seconds: wants_jump held for a few frames.
func _tick_jump(delta: float) -> void:
	if _jump_hold > 0:
		_jump_hold -= 1
		_me.wants_jump = _jump_hold > 0
		return
	_jump_left -= delta
	if _jump_left <= 0.0:
		_jump_left = _rng.randf_range(JUMP_MIN, JUMP_MAX)
		_jump_hold = 3
		_me.wants_jump = true


## If the player tried to walk but moved less than 0.5 m over the last 1.5 s,
## turn by a random angle between 90 and 180 degrees and carry on.
func _tick_stuck(delta: float) -> void:
	_stuck_left -= delta
	if _stuck_left > 0.0:
		return
	var moved: float = _me.position.distance_to(_stuck_from)
	_stuck_from = _me.position
	_stuck_left += STUCK_WINDOW
	# Standing still while turning on the spot is not being stuck.
	if _mode != "stand" and not _walk_held and moved < STUCK_DISTANCE:
		var turn: float = deg_to_rad(_rng.randf_range(90.0, 180.0))
		if _rng.randf() < 0.5:
			turn = -turn
		_want_yaw = wrapf(_me.rotation.y + turn, -PI, PI)
		if _following:
			# Walk off in the new direction for a moment, then path again.
			_unstick_left = UNSTICK_SECONDS
			_path_left = 0.0


## The player is dead: release every intent, print once, and wait (without a
## time limit) until it is alive again. While dead and alone (or hosting) and
## nobody is alive, it also asks the level for a new round every few seconds:
## alone, nothing presses Enter, and without a restart the wait would never
## end. This is a development aid, so keeping the show running is the point;
## on a client it never restarts anything, it only waits for the host.
func _wait_for_respawn() -> void:
	if not _death_printed:
		_death_printed = true
		_release_player()
		print("[wander] the player died; waiting for the round to bring it back")
	while is_instance_valid(_me):
		if _me.is_alive():
			_death_printed = false
			_driving = true
			# A new round: fresh decisions, and the stuck watch starts over.
			_interval_left = 0.0
			_jump_left = _rng.randf_range(JUMP_MIN, JUMP_MAX)
			_jump_hold = 0
			_stuck_left = STUCK_WINDOW
			_stuck_from = _me.position
			_combat_left = 0.0
			_target = null
			_reset_follow()
			_want_current()
			print("[wander] the player is back at ", _rounded_position())
			return
		_release_intents()
		_ask_for_restart()
		await get_tree().physics_frame


## Dead, alone (or hosting), and nobody alive, or the run is over: ask the
## level for a new round (a new run, after the last section). The level's own
## can_restart() decides, as it does for the host's Enter key, so asking is
## always safe; a client never asks at all.
func _ask_for_restart() -> void:
	_restart_left -= get_physics_process_delta_time()
	if _restart_left > 0.0:
		return
	_restart_left = RESTART_EVERY
	if not multiplayer.is_server():
		return
	if _main == null or not _main.has_method("can_restart"):
		return
	if not bool(_main.call("can_restart")):
		return
	_main.call("restart_round")

# --- Smooth turning -----------------------------------------------------------

## The wanted direction becomes the way the player faces now.
func _want_current() -> void:
	_want_yaw = _me.rotation.y
	_want_pitch = _me.head.rotation.x


## Wants to look at a world position (what aim_at would face, without turning).
func _want_point(target: Vector3) -> void:
	var to_target: Vector3 = target - _me.head.global_position
	var flat := Vector2(to_target.x, to_target.z)
	if flat.length() > 0.001:
		_want_yaw = atan2(-to_target.x, -to_target.z)
	_want_pitch = clampf(atan2(to_target.y, flat.length()), deg_to_rad(-PITCH_LIMIT), deg_to_rad(PITCH_LIMIT))


## Turns the player toward the wanted direction by at most the maximum rates
## for this frame (yaw the short way round), through look_by.
func _turn_toward_wanted(delta: float) -> void:
	var yaw_step: float = deg_to_rad(MAX_YAW_RATE) * delta
	var pitch_step: float = deg_to_rad(MAX_PITCH_RATE) * delta
	var yaw_error: float = angle_difference(_me.rotation.y, _want_yaw)
	var pitch_error: float = clampf(_want_pitch, deg_to_rad(-PITCH_LIMIT), deg_to_rad(PITCH_LIMIT)) - _me.head.rotation.x
	_me.look_by(clampf(yaw_error, -yaw_step, yaw_step), clampf(pitch_error, -pitch_step, pitch_step))


## True when the view is within AIM_TOLERANCE of the wanted direction.
func _on_target() -> bool:
	var yaw_error: float = absf(angle_difference(_me.rotation.y, _want_yaw))
	var pitch_error: float = absf(_want_pitch - _me.head.rotation.x)
	return yaw_error <= deg_to_rad(AIM_TOLERANCE) and pitch_error <= deg_to_rad(AIM_TOLERANCE)


## No walking forward while the wanted heading is far from where the body faces.
func _hold_walk() -> void:
	_walk_held = false
	if absf(angle_difference(_me.rotation.y, _want_yaw)) > deg_to_rad(WALK_ANGLE) and _me.move_intent.y > 0.0:
		_walk_held = true
		_me.move_intent = Vector2.ZERO
		_me.wants_sprint = false

# --- Follow mode --------------------------------------------------------------

## Forgets everything follow mode knew (new session, new life).
func _reset_follow() -> void:
	_following = false
	_leader = null
	_path = PackedVector3Array()
	_path_left = 0.0
	_standing = false
	_far_left = FAR_SECONDS
	_far_noted = false
	_unstick_left = 0.0
	_to_safe_room = false
	_use_frames = 0


## The nearest living player that is not this machine's own, else null.
func _nearest_other_player() -> Player:
	if _main == null or not _main.has_method("all_players"):
		return null
	var best: Player = null
	var best_distance: float = INF
	for one: Player in _main.call("all_players"):
		if one == _me or not is_instance_valid(one) or not one.is_alive():
			continue
		var distance: float = one.global_position.distance_to(_me.global_position)
		if distance < best_distance:
			best_distance = distance
			best = one
	return best


## One physics frame of following. Returns false when there is no leader, in
## which case the caller wanders as usual.
func _tick_follow(delta: float) -> bool:
	var leader: Player = _nearest_other_player()
	if leader == null:
		if _following:
			_following = false
			_leader = null
			_interval_left = 0.0
			_release_intents()
			print("[wander] follow: no leader any more; wandering")
		return false
	if not _following or leader != _leader:
		print("[wander] follow: leader is player ", leader.peer_id)
		if not _following:
			_release_intents()
			_path_left = 0.0
	_following = true
	_leader = leader
	if _tick_safe_room(delta):
		return true
	var to_leader: Vector3 = leader.global_position - _me.global_position
	var distance: float = to_leader.length()
	_tick_far(delta, distance)

	# Where to: the next path corner, else straight at the leader.
	_path_left -= delta
	if _path_left <= 0.0:
		_path_left = REPATH_INTERVAL
		_path = LevelNav.path(_me, _me.global_position, leader.global_position)
	_next_point = _next_corner(leader.global_position)

	# What to look at: a target (zombie or barricade) first, else the way we go.
	var aim_target: bool = _target != null and is_instance_valid(_target) and _target_is_live(_target)
	var flat_to_leader := Vector3(to_leader.x, 0.0, to_leader.z)
	var blocking: bool = aim_target and _target is Barricade \
			and _flat_distance(_target.global_position) < BARRICADE_STAND

	if distance < STOP_DISTANCE:
		_standing = true
	elif distance > RESUME_DISTANCE:
		_standing = false

	if aim_target:
		_want_point(_aim_point(_target))
	if _unstick_left > 0.0:
		_unstick_left -= delta
		_mode = "walk"
		_me.move_intent = Vector2(0.0, 1.0)
		_me.wants_sprint = false
		return true
	if distance < TOO_CLOSE:
		# In the leader's way: step straight away from them.
		_mode = "walk"
		if not aim_target:
			_want_point(leader.global_position + Vector3(0.0, 1.0, 0.0))
		_walk_world(-flat_to_leader, false)
	elif blocking or _standing:
		_mode = "stand"
		_me.move_intent = Vector2.ZERO
		_me.wants_sprint = false
		if not aim_target:
			var ahead: Vector3 = -leader.global_transform.basis.z
			ahead.y = 0.0
			if ahead.length() < 0.1:
				ahead = flat_to_leader
			_want_point(_me.head.global_position + ahead.normalized() * 10.0)
	else:
		_mode = "sprint" if distance > SPRINT_DISTANCE else "walk"
		var heading: Vector3 = _next_point - _me.global_position
		if not aim_target:
			_want_point(Vector3(_next_point.x, _me.head.global_position.y, _next_point.z))
		_walk_world(heading, _mode == "sprint")
	return true


## The room that ends this section, or null (the test room has none).
func _safe_room() -> SafeRoom:
	var city: CityBuilder = _main.get("city") as CityBuilder if _main != null else null
	return city.safe_room if city != null else null


## True when every living player but this one is inside `room` (and there is one).
func _others_inside(room: SafeRoom) -> bool:
	var others: int = 0
	for one: Player in _main.call("all_players"):
		if one == _me or not is_instance_valid(one) or not one.is_alive():
			continue
		if not room.contains(one.global_position):
			return false
		others += 1
	return others > 0


## One physics frame of the safe-room rule (see the header). Returns false
## when it does not apply, and the caller follows its leader as usual.
func _tick_safe_room(delta: float) -> bool:
	var room: SafeRoom = _safe_room()
	var wanted: bool = room != null and (room.contains(_leader.global_position) or room.contains(_me.global_position)
			or _flat_distance(room.door_position()) < SAFE_ROOM_PULL)
	if wanted != _to_safe_room:
		_to_safe_room = wanted
		_path_left = 0.0
		_use_frames = 0
		_me.wants_use = false
		if wanted:
			print("[wander] follow: making for the safe room")
	if not wanted:
		return false
	# The place to stand: just inside, beside the doorway, on the side nearer now.
	var side: float = SAFE_ROOM_SIDE if room.to_local(_me.global_position).x >= 0.0 else -SAFE_ROOM_SIDE
	var place: Vector3 = room.to_global(Vector3(side, 0.0, -(room.front + SAFE_ROOM_BEHIND)))
	var aim_target: bool = _target != null and is_instance_valid(_target) and _target_is_live(_target)
	if aim_target:
		_want_point(_aim_point(_target))
	if _unstick_left > 0.0:
		_unstick_left -= delta
		_mode = "walk"
		_me.move_intent = Vector2(0.0, 1.0)
		_me.wants_sprint = false
		return true
	if room.contains(_me.global_position) and _flat_distance(place) < SAFE_ROOM_ARRIVED:
		# Arrived: stand, watch the doorway, and shut the door when all are in.
		_mode = "stand"
		_me.move_intent = Vector2.ZERO
		_me.wants_sprint = false
		if not aim_target:
			var door: Vector3 = room.door_position()
			_want_point(Vector3(door.x, _me.head.global_position.y, door.z))
		_tick_close(room)
		return true
	# Still outside, the door shut and in reach: open it to get in.
	_tick_press(not room.contains(_me.global_position) and room.is_closed() and room.in_use_range(_me.global_position), "opening the safe room's door to get in")
	_path_left -= delta
	if _path_left <= 0.0:
		_path_left = REPATH_INTERVAL
		_path = LevelNav.path(_me, _me.global_position, place)
	_next_point = _next_corner(place)
	_mode = "sprint"
	if not aim_target:
		_want_point(Vector3(_next_point.x, _me.head.global_position.y, _next_point.z))
	_walk_world(_next_point - _me.global_position, _flat_distance(place) > STOP_DISTANCE)
	return true


## Standing inside: shuts the door when it is open, every other living player
## is inside and nobody stands in the doorway.
func _tick_close(room: SafeRoom) -> void:
	_tick_press(not room.is_closed() and not room.doorway_blocked() and _others_inside(room) and room.in_use_range(_me.global_position),
		"everyone is in; closing the safe room's door")


## The use intent: one short press when `wanted`, then a rest, so that a door
## cannot flap. Call every frame while a door is being dealt with.
func _tick_press(wanted: bool, what: String) -> void:
	if _use_frames > 0:
		_use_frames -= 1
		_me.wants_use = _use_frames > 0
		if _use_frames == 0:
			_use_frames = -USE_REST_FRAMES
		return
	_me.wants_use = false
	if _use_frames < 0:
		_use_frames += 1
		return
	if not wanted:
		return
	_use_frames = USE_HOLD_FRAMES
	_me.wants_use = true
	print("[wander] follow: ", what)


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
		print("[wander] follow: %.0f m from the leader for over %.0f s; still pathing" % [distance, FAR_SECONDS])


## The first path corner not yet reached (flat distance), else the leader.
func _next_corner(leader_at: Vector3) -> Vector3:
	for index: int in range(1, _path.size()):
		var corner: Vector3 = _path[index]
		if _flat_distance(corner) > CORNER_REACHED:
			return corner
	return leader_at


func _flat_distance(point: Vector3) -> float:
	var here: Vector3 = _me.global_position
	return Vector2(point.x - here.x, point.z - here.z).length()


## Sets move_intent so that the player walks in world direction `heading`
## whichever way its body faces (so it can look at a target and still go).
func _walk_world(heading: Vector3, sprint: bool) -> void:
	heading.y = 0.0
	if heading.length() < 0.01:
		_me.move_intent = Vector2.ZERO
		_me.wants_sprint = false
		return
	var wish: Vector3 = heading.normalized()
	var basis: Basis = _me.global_transform.basis
	_me.move_intent = Vector2(wish.dot(basis.x), wish.dot(-basis.z))
	_me.wants_sprint = sprint


## The point to shoot at: a barricade's middle, else a zombie 1 m up.
func _aim_point(node: Node3D) -> Vector3:
	var height: float = BARRICADE_AIM_HEIGHT if node is Barricade else 1.0
	return node.global_position + Vector3(0.0, height, 0.0)


## True while the aim target is still worth shooting.
func _target_is_live(node: Node3D) -> bool:
	var barricade := node as Barricade
	if barricade != null:
		return not barricade.is_destroyed()
	return node.has_method("is_alive") and bool(node.call("is_alive"))


## A standing barricade ahead, else null: within BARRICADE_RANGE on the way to
## the next path corner or to the leader, or in front of the leader (who has
## stopped at it, perhaps with this bot behind them) and not over
## BARRICADE_RANGE + 4 m from this bot. Level rays at 1.2 m height against the
## barricade layer.
func _barricade_ahead() -> Barricade:
	if _leader == null or not is_instance_valid(_leader):
		return null
	var space: PhysicsDirectSpaceState3D = _me.get_world_3d().direct_space_state
	var here: Vector3 = _me.global_position + Vector3(0.0, BARRICADE_AIM_HEIGHT, 0.0)
	var lead: Vector3 = _leader.global_position + Vector3(0.0, BARRICADE_AIM_HEIGHT, 0.0)
	var leader_way: Vector3 = -_leader.global_transform.basis.z
	var rays: Array[Array] = [
		[here, _next_point - here, BARRICADE_RANGE],
		[here, _leader.global_position - here, minf(BARRICADE_RANGE, _leader.global_position.distance_to(_me.global_position))],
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
				and _flat_distance(barricade.global_position) <= BARRICADE_RANGE + 4.0:
			return barricade
	return null
