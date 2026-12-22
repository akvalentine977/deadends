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
## --driver=...): instead of wandering, the player is given a BotBrain child
## (scripts/bot_brain.gd, seat 0), which follows the nearest other living
## player, fights, shoots barricades and works the safe room (see that file for
## the rules). The driver then only prints status lines and asks for restarts.
## With no other living player the brain is removed (queue_free) and the
## player wanders as before; when one exists again the brain is added again.
## Still intent variables and look/aim only. boot.gd ignores the argument;
## this script reads OS.get_cmdline_user_args() itself.
## Wander turning is smooth: the driver keeps a wanted direction (yaw and
## pitch) and every physics frame turns the player toward it with the
## BotBrain static helpers (at most MAX_YAW_RATE / MAX_PITCH_RATE degrees per
## second, through look_by()). It fires only when the view is within
## AIM_TOLERANCE degrees of the wanted direction, and does not walk forward
## while the wanted heading is more than WALK_ANGLE degrees away from where
## the body faces.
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

## Follow mode: the launch argument.
const FOLLOW_ARGUMENT: String = "--follow"
## The aim point of a zombie, metres above its feet.
const ZOMBIE_AIM_HEIGHT: float = 1.0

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

## Follow mode: set once from the launch arguments, and the brain while one is
## attached (null while wandering).
var _follow: bool = false
var _brain: BotBrain = null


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
	_drop_brain()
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
	if _update_brain():
		# The brain drives: it fights, turns, follows and works the doors.
		return
	_tick_combat(delta)
	_tick_fire_hold()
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
		if _brain != null:
			mode_text += "brain  "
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
	_me.wants_fire = false
	_trigger_armed = _target != null
	if _target != null:
		_want_point(_target.global_position + Vector3(0.0, ZOMBIE_AIM_HEIGHT, 0.0))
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
	var best_distance: float = FIGHT_RANGE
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
			_drop_brain()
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
	var wanted: Vector2 = BotBrain.direction_to(_me, target, _want_yaw)
	_want_yaw = wanted.x
	_want_pitch = wanted.y


## Turns the player toward the wanted direction by at most the maximum rates
## for this frame (yaw the short way round), through look_by.
func _turn_toward_wanted(delta: float) -> void:
	BotBrain.turn_toward(_me, _want_yaw, _want_pitch, delta)


## True when the view is within AIM_TOLERANCE of the wanted direction.
func _on_target() -> bool:
	return BotBrain.is_on_target(_me, _want_yaw, _want_pitch)


## No walking forward while the wanted heading is far from where the body faces.
func _hold_walk() -> void:
	_walk_held = false
	if absf(angle_difference(_me.rotation.y, _want_yaw)) > deg_to_rad(BotBrain.WALK_ANGLE) and _me.move_intent.y > 0.0:
		_walk_held = true
		_me.move_intent = Vector2.ZERO
		_me.wants_sprint = false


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


## Follow mode, every frame: attaches the brain while another living player
## exists, removes it (and wanders) while none does. Returns true while the
## brain drives.
func _update_brain() -> bool:
	if not _follow:
		return false
	var other: Player = _nearest_other_player()
	if other != null and _brain == null:
		_brain = BotBrain.new()
		_brain.name = "BotBrain"
		_brain.level = _main
		_brain.seat = 0
		_me.add_child(_brain)
		print("[wander] follow: brain attached; leader is player ", other.peer_id)
	elif other == null and _brain != null:
		_drop_brain()
		_interval_left = 0.0
		print("[wander] follow: no leader any more; wandering")
	return _brain != null


## Removes the brain (if any) and releases every intent.
func _drop_brain() -> void:
	if _brain != null and is_instance_valid(_brain):
		_brain.release()
		_brain.queue_free()
	_brain = null
	if is_instance_valid(_me):
		_release_intents()
