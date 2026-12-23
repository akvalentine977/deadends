class_name GunView
extends Node3D
## GunView -- the owner's view of the gun: all the code-driven "feel".
##
## Purpose: the holder the player puts under the camera, with the gun wrapper
## scene (pistol or rifle, a GunModel or any Node3D) as its child. It moves the
## whole gun every frame from a few layered effects, the same for every gun:
##   recoil       a shot kicks the gun back and its muzzle up; springs home;
##                the camera is kicked up a little too (looks only: the
##                shot's direction comes from the Weapon node, not the camera)
##   sway         the gun lags behind the HEAD turning (yaw and pitch change
##                per frame, read from the player's body and head nodes)
##   walk bob     a sway with the player's horizontal speed, on the floor only
##   sprint pose  lowered and turned while the player sprints forward; a shot
##                brings the gun up out of it for SPRINT_FIRE_HOLD seconds
##   equip        the gun rises into view on spawn, respawn and refill
##   reload       the whole gun dips and tilts so the magazine shows, scaled to
##                the reload time (works for a gun with no moving parts; the
##                pose is the weapon data's reload_offset and reload_turn_degrees,
##                the rifle turning its magwell toward the player); a
##                one-round-at-a-time gun (the shotgun, the sniper) holds that
##                pose (its own, from the data) for as long as the reload lasts,
##                so its loading port faces the player
##   dry click    a small twitch when the trigger is pulled on an empty gun
## and it shows the visuals of a shot: the muzzle flash and the ejected shell.
## Everything is driven by the weapon's signals and by the player's intent and
## head state (move_intent, wants_sprint, velocity, head rotation), never by
## the mouse or keyboard, so a VR hand can reuse the same weapon-side code.
##   pump gun     after each shot the pump is worked (GunModel.play_pump) and the
##                spent shell is thrown when it is full back, not by the shot
##   bolt gun     the same with the bolt (GunModel.play_bolt_cycle: handle up, back,
##                the case thrown, forward, down). Its reload (one round at a
##                time) opens the bolt at the start and holds it open while the
##                rounds go in through the top; reload_finished closes it, quickly
##                (also when a shot cancelled the reload: the shot's own cycle then
##                takes over). The chamber step after an empty start closes the
##                bolt (that chambers the first round); the next round's loading
##                opens it again.
##   reload parts the old magazine falls to the floor (a DroppedMagazine, a
##                world object that stays until the end of the map section) and
##                the whole gun jolts up when the new one seats
##   raise to eye a gun with a scope (WeaponData.scope_zoom above 1) answers the
##                player's scope_changed: scope up, the gun moves from its held pose
##                to the eye pose (the scope's eyepiece, GunModel.eyepiece, centred
##                on the camera EYE_DISTANCE in front of it, the gun level) in
##                RAISE_SECONDS, then THIS VIEW hides itself (visible = false; it
##                does not rely on the player's own hide); scope down, it shows
##                again at once and lowers in LOWER_SECONDS. Sway, bob, sprint and
##                reload poses fade out as it rises (the recoil stays). A gun that
##                is not in hand (its view hidden) or has no scope ignores the
##                signal, so two views on one player never both raise.
##                A shot with the view hidden still lights the scene: a light-only
##                MuzzleFlash beside the view (the flash star would be drawn on a
##                hidden gun).
## Recoil, camera kick and the flash are scaled by the weapon data's recoil_scale
## and flash_scale; the shell thrown is the data's casing. An automatic gun
## kicks once per shot, so the kicks pile up on the springs while the trigger is
## held (each is scaled down by recoil_scale to keep a burst steady). A model with
## no slide (the rifle) jolts the whole gun when a reload from empty releases its bolt.
## Side effects: adds a MuzzleFlash and, per shot, an EjectedShell as children;
## adds a DroppedMagazine to the level (the topmost ancestor below the tree
## root) per reload; moves itself (position and rotation) every frame; calls
## GunModel's animation methods. No network or file effects; the only physics is
## the DroppedMagazine's ray cast down.
## Scope: looks only. Owner's machine, with a window, only (never headless).

## --- Held position -------------------------------------------------------
## Where the gun rests in the camera's space is `held_position`; every effect
## below is an offset from it.

## --- Recoil ---------------------------------------------------------------
## One shot: the gun jumps this far back (toward the player, +Z, metres) and
## its muzzle up by this many degrees, with a little random sideways and
## roll variation (+-), then a spring brings it home.
## Doubled and more after the operator's first playtest ("too light and barely
## noticeable"): was 0.035 m and 3.5 deg.
const RECOIL_BACK: float = 0.07
const RECOIL_PITCH_DEGREES: float = 9.0
const RECOIL_SIDE: float = 0.008
const RECOIL_ROLL_DEGREES: float = 2.5
## The camera's kick per shot: its view tilts up this many degrees (with a
## little random yaw, +-) and springs back. Looks only, aim is unchanged.
## A VR build must switch this off (a moving view in a headset sickens).
const CAMERA_KICK_PITCH_DEGREES: float = 1.4
const CAMERA_KICK_YAW_DEGREES: float = 0.35
## An automatic gun's muzzle also climbs while the trigger is held: each shot
## adds this many degrees (times recoil_scale) to a slow climb that is added to
## the gun's pitch, up to the cap (times recoil_scale), and which sinks back at
## AUTO_CLIMB_DECAY (1/s) when the shots stop. The springs alone leave a burst
## as steady shaking with no climb at all (their kicks die within 0.2 s). Only a
## WeaponData.automatic gun climbs, and the camera does not (its kick is the
## spring's only). The aim never moves.
const AUTO_CLIMB_PER_SHOT_DEGREES: float = 0.3
const AUTO_CLIMB_MAX_DEGREES: float = 2.5
const AUTO_CLIMB_DECAY: float = 1.5
## The spring: stiffness (1/s^2) and damping (1/s). ~ 22 rad/s, damping ratio ~0.55.
const SPRING_STIFFNESS: float = 480.0
const SPRING_DAMPING: float = 24.0
## Longest step the spring is integrated in at once, seconds.
const SPRING_MAX_STEP: float = 1.0 / 120.0

## --- Pump gun -------------------------------------------------------------
## After a shot the pump starts this many seconds later (the kick goes first; it
## is never later than a quarter of the fire interval), takes at most
## PUMP_MAX_SECONDS, and is done PUMP_END_MARGIN seconds before the next shot is
## allowed (the fire interval includes the pump).
const PUMP_START_DELAY: float = 0.2
const PUMP_MAX_SECONDS: float = 0.5
const PUMP_END_MARGIN: float = 0.05

## A bolt cycle takes at most this long (it is otherwise as long as the fire
## interval allows, like the pump: it starts PUMP_START_DELAY after the shot and
## is done PUMP_END_MARGIN before the next shot is allowed). A reload's bolt opens
## in BOLT_OPEN_SECONDS; closing it again takes GunModel.BOLT_CLOSE_SECONDS, which
## must not be more than PUMP_START_DELAY so a shot that cancels a reload finds the
## bolt closed before its own cycle starts.
const BOLT_MAX_SECONDS: float = 1.0
const BOLT_OPEN_SECONDS: float = 0.3

## --- Dry click ------------------------------------------------------------
const DRY_BACK: float = 0.010
const DRY_PITCH_DEGREES: float = -2.0

## --- Sway -----------------------------------------------------------------
## Head turn rate (rad/s) to gun offset (metres per rad/s) and tilt (radians per
## rad/s); sideways for yaw, vertical for pitch. The offset is capped.
const SWAY_POSITION_PER_RATE: float = 0.012
const SWAY_ROTATION_PER_RATE: float = 0.018
const SWAY_MAX_OFFSET: float = 0.05
const SWAY_MAX_ROTATION_DEGREES: float = 6.0
## How quickly the sway follows its target (1/s): the lag.
const SWAY_FOLLOW_RATE: float = 10.0

## --- Walk bob -------------------------------------------------------------
## Bob phase advance per metre walked (radians), sideways and vertical
## amplitude (metres) at walking speed, and the most the amplitude grows when
## faster (sprinting).
const BOB_RADIANS_PER_METRE: float = 2.6
const BOB_SIDE: float = 0.006
const BOB_UP: float = 0.007
const BOB_MAX_SPEED_FACTOR: float = 1.4
const BOB_FOLLOW_RATE: float = 8.0

## --- Sprint pose ----------------------------------------------------------
## Offset (camera space, metres) and turn (degrees about X, Y, Z) at full
## sprint: lowered, brought toward the middle, muzzle down and turned in.
## About 55 % of the first try, which the operator found "a bit too much".
const SPRINT_OFFSET: Vector3 = Vector3(-0.03, -0.04, 0.015)
const SPRINT_TURN_DEGREES: Vector3 = Vector3(-8.0, 20.0, -5.0)
## After a shot the gun stays out of the sprint pose this long (seconds),
## so firing while sprinting points the gun forward.
const SPRINT_FIRE_HOLD: float = 0.6
## The player counts as sprinting forward above this speed (m/s).
const SPRINT_MIN_SPEED: float = 3.0
const SPRINT_FOLLOW_RATE: float = 9.0

## --- Equip ----------------------------------------------------------------
## The gun starts lowered and tipped by this much and rises in this many seconds.
const EQUIP_SECONDS: float = 0.5
const EQUIP_OFFSET: Vector3 = Vector3(0.05, -0.28, 0.06)
const EQUIP_TURN_DEGREES: Vector3 = Vector3(-40.0, 0.0, 12.0)

## --- Reload motion --------------------------------------------------------
## The pistol's pose, used when there is no weapon data (WeaponData.reload_offset
## and reload_turn_degrees have the same defaults and are what a gun uses).
## Offset and turn at the middle of a reload: the gun dips, comes toward the
## middle and rolls its top to the left, with the muzzle up, so the magazine
## drops into view. It eases in over the first RELOAD_EASE share of the reload
## time and out over the last.
const RELOAD_OFFSET: Vector3 = Vector3(-0.06, 0.08, 0.0)
const RELOAD_TURN_DEGREES: Vector3 = Vector3(10.0, -55.0, 12.0)
const RELOAD_EASE: float = 0.2
const RELOAD_FOLLOW_RATE: float = 18.0

## --- One-round-at-a-time reload pose ----------------------------------------
## While a one-round-at-a-time reload lasts the gun holds the weapon data's
## reload_offset and reload_turn_degrees (the shotgun: rolled onto its left side so
## the loading port on its underside turns toward the player, its muzzle swung to
## the left across the body and tipped up; the sniper: tipped back so the top of
## the action faces the player). It follows the reload (weight toward 1 while
## reloading, toward 0 when it ends or a shot cancels it) at RELOAD_FOLLOW_RATE.
## A round going in jolts the gun a little (the magazine's seat jolt is bigger).
const SHELL_JOLT_PITCH_DEGREES: float = 1.0
const SHELL_JOLT_LIFT: float = 0.005

## --- Raise to eye ---------------------------------------------------------
## Seconds the gun takes to come up to the eye: the same as the camera's zoom
## easing (Player.SCOPE_TIME, which a test keeps equal), and to go back down.
const RAISE_SECONDS: float = 0.12
const LOWER_SECONDS: float = 0.15
## How far in front of the camera the eyepiece's middle stops (metres): eye
## relief, a little past the camera's near plane (0.05) so the lens is not cut.
const EYE_DISTANCE: float = 0.07
## The raise counts as "at the eye" from this share of the way.
const AT_EYE_SHARE: float = 0.999

## --- Magazine swap --------------------------------------------------------
## The gun jolts when the new magazine seats: its muzzle rises this many
## degrees and the gun lifts this many metres, then the spring brings it home.
const SEAT_JOLT_PITCH_DEGREES: float = 2.5
const SEAT_JOLT_LIFT: float = 0.012
## A reload from empty on a gun with no slide ends with the bolt released: a short
## sharp kick of the whole gun, this far back (metres) and this many degrees of
## muzzle-up (bigger than the seat jolt's lift, over in about 0.15 s).
const BOLT_JOLT_BACK: float = 0.022
const BOLT_JOLT_PITCH_DEGREES: float = 1.8
## The dropped magazine takes the gun's motion (relative to the camera) plus
## the player's velocity; the gun's own part is capped at this speed (m/s) so a
## hitch cannot throw it.
const MAX_GUN_VELOCITY: float = 4.0

## --- Shot visuals ---------------------------------------------------------
## The shell leaves toward the gun's right (+X), up (+Y) and a little back
## (+Z), speeds in m/s, random between the two; spin in rad/s per axis.
const SHELL_RIGHT_SPEED: Vector2 = Vector2(1.6, 2.4)
const SHELL_UP_SPEED: Vector2 = Vector2(1.2, 2.0)
const SHELL_BACK_SPEED: Vector2 = Vector2(0.2, 0.9)
const SHELL_SPIN: float = 30.0
## Most shells in flight at once; the oldest is freed first.
const MAX_SHELLS: int = 12
## Longest frame time the effects integrate (a hitch must not throw the gun).
const MAX_FRAME: float = 0.05

## Where the gun rests in the camera's space. Set by the player.
var held_position: Vector3 = Vector3.ZERO

var _player: Player = null
var _weapon: Weapon = null
var _model: GunModel = null
var _flash: MuzzleFlash = null
var _shells: Array[EjectedShell] = []
var _rng := RandomNumberGenerator.new()
## Recoil spring: offset and velocity of the back kick (Z, metres), side (X),
## muzzle pitch and roll (radians).
var _kick_back: float = 0.0
var _kick_back_speed: float = 0.0
var _kick_side: float = 0.0
var _kick_side_speed: float = 0.0
var _kick_pitch: float = 0.0
var _kick_pitch_speed: float = 0.0
var _kick_roll: float = 0.0
var _kick_roll_speed: float = 0.0
## The seat jolt's lift (Y, metres) and its speed.
var _kick_lift: float = 0.0
var _kick_lift_speed: float = 0.0
## How the gun moves relative to the camera, in world directions (m/s), and
## where it was in the camera's space last frame.
var _gun_velocity: Vector3 = Vector3.ZERO
var _last_gun_local: Vector3 = Vector3.ZERO
var _has_last_gun: bool = false
## The camera's kick: pitch and yaw (radians) and their speeds.
var _cam_pitch: float = 0.0
var _cam_pitch_speed: float = 0.0
var _cam_yaw: float = 0.0
var _cam_yaw_speed: float = 0.0
## The automatic gun's muzzle climb, radians.
var _climb: float = 0.0
## Seconds since the last shot (large: none yet).
var _since_shot: float = 1000.0
var _last_yaw: float = 0.0
var _last_pitch: float = 0.0
var _sway_move: Vector2 = Vector2.ZERO
var _sway_turn: Vector2 = Vector2.ZERO
var _bob_phase: float = 0.0
var _bob_amount: float = 0.0
var _sprint: float = 0.0
var _equip_age: float = EQUIP_SECONDS
var _reload_weight: float = 0.0
var _reload_age: float = 0.0
var _reload_seconds: float = 0.0
var _reloading: bool = false
var _last_shot_frame: int = -1
## True from the scope going up (accepted by this view) until it goes down;
## how far the gun is raised, 0 (held) to 1 (at the eye), moved in time.
var _scope_active: bool = false
var _raise: float = 0.0
## The light-only flash used while this view is hidden (made at the first such shot).
var _hidden_flash: MuzzleFlash = null


## Takes `gun` (the wrapper scene's root, already instanced) as its child, holds
## it at `held_at`, and listens to `weapon`. `player` supplies the head turn
## and the walking state. Starts with the equip raise.
func setup(player: Player, weapon: Weapon, gun: Node3D, held_at: Vector3) -> void:
	_player = player
	_weapon = weapon
	_model = gun as GunModel
	held_position = held_at
	position = held_at
	_rng.randomize()
	add_child(gun)
	_flash = MuzzleFlash.new()
	_flash.name = "MuzzleFlash"
	add_child(_flash)
	weapon.shot_fired.connect(_on_shot_fired)
	weapon.reload_started.connect(_on_reload_started)
	weapon.reload_finished.connect(_on_reload_finished)
	weapon.dry_fired.connect(_on_dry_fired)
	weapon.round_loading.connect(_on_round_loading)
	weapon.round_loaded.connect(_on_round_loaded)
	weapon.chambering.connect(_on_chambering)
	player.scope_changed.connect(_on_scope_changed)
	if _model != null:
		_model.magazine_dropped.connect(_on_magazine_dropped)
		_model.magazine_seated.connect(_on_magazine_seated)
		_model.bolt_released.connect(_on_bolt_released)
		_model.shell_ejected.connect(_eject_shell)
	_last_yaw = player.rotation.y
	_last_pitch = player.head.rotation.x
	equip()


## The gun rises into view: for spawn, respawn and refill. Cancels a reload,
## the kick and every part animation, so the gun is whole when it appears.
func equip() -> void:
	_equip_age = 0.0
	_reloading = false
	_reload_weight = 0.0
	_kick_back = 0.0
	_kick_back_speed = 0.0
	_kick_side = 0.0
	_kick_side_speed = 0.0
	_kick_pitch = 0.0
	_kick_pitch_speed = 0.0
	_kick_roll = 0.0
	_kick_roll_speed = 0.0
	_kick_lift = 0.0
	_kick_lift_speed = 0.0
	_cam_pitch = 0.0
	_cam_pitch_speed = 0.0
	_cam_yaw = 0.0
	_cam_yaw_speed = 0.0
	_climb = 0.0
	# Put away or taken out: not at the eye. Without this a gun put away while
	# scoped would show itself again when the scope then goes down.
	_scope_active = false
	_raise = 0.0
	_apply_camera_kick()
	if _model != null:
		_model.reset()


## Where the muzzle is in the world (the basis is level and unscaled, -Z along
## the barrel). The muzzle flash is placed here.
func muzzle_transform() -> Transform3D:
	if _model != null:
		return _model.get_muzzle_transform()
	return global_transform * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, -0.2))


## How far an automatic gun's muzzle has climbed in the burst so far, in degrees (for tests).
func climb_degrees() -> float:
	return rad_to_deg(_climb)


## How far the gun is from its held position right now (metres), for tests.
func pose_offset() -> Vector3:
	return position - held_position


## How far the gun is raised to the eye, 0 (held) to 1 (at the eye); moves
## linearly in time (the pose eases it). For tests and for the HUD.
func raise_amount() -> float:
	return _raise


## True when the gun has come all the way up to the eye (the scope is up).
func is_at_eye() -> bool:
	return _scope_active and _raise >= AT_EYE_SHARE


## True while this view answers the scope (it was accepted and not yet lowered).
func is_scope_raised() -> bool:
	return _scope_active


## Where the gun rests when it is at the eye, in the camera's space: the
## eyepiece's middle on the camera's axis EYE_DISTANCE in front, the gun level.
func eye_position() -> Vector3:
	var eyepiece: Vector3 = _model.transform * _model.eyepiece if _model != null else Vector3(0.0, 0.1, 0.0)
	return Vector3(0.0, 0.0, -EYE_DISTANCE) - eyepiece


## The scope went up or down. Only a gun that has a scope and is in hand
## (this view visible) goes up; the lowering is answered only if this view
## went up. Hides this view when it is up at the eye (in _process).
func _on_scope_changed(scoped: bool) -> void:
	if scoped:
		if _scope_active or not visible or _weapon == null or _weapon.data == null or _weapon.data.scope_zoom <= 1.0:
			return
		_scope_active = true
	else:
		if not _scope_active:
			return
		_scope_active = false
		visible = true


func _process(delta: float) -> void:
	if _player == null:
		return
	var step: float = minf(delta, MAX_FRAME)
	if step <= 0.0:
		return
	_step_kick(step)
	_climb *= exp(-AUTO_CLIMB_DECAY * step)
	_since_shot += step
	_apply_camera_kick()
	var offset: Vector3 = Vector3.ZERO
	var turn: Vector3 = Vector3.ZERO

	# Recoil.
	offset += Vector3(_kick_side, _kick_lift, _kick_back)
	turn += Vector3(_kick_pitch + _climb, 0.0, _kick_roll)
	# What follows (sway, bob, sprint, reload, equip) fades out as the gun comes to the eye.
	var kick_offset: Vector3 = offset
	var kick_turn: Vector3 = turn

	# Sway: the gun lags behind the head turning.
	var yaw: float = _player.rotation.y
	var pitch: float = _player.head.rotation.x
	var yaw_rate: float = wrapf(yaw - _last_yaw, -PI, PI) / step
	var pitch_rate: float = (pitch - _last_pitch) / step
	_last_yaw = yaw
	_last_pitch = pitch
	var follow: float = 1.0 - exp(-SWAY_FOLLOW_RATE * step)
	# Turning left (yaw grows) swings the gun to the right in the view and
	# points it a little right of where the head points; looking up drops it.
	var move_target := Vector2(yaw_rate, -pitch_rate) * SWAY_POSITION_PER_RATE
	var turn_target := Vector2(-pitch_rate, -yaw_rate) * SWAY_ROTATION_PER_RATE
	_sway_move = _sway_move.lerp(move_target.limit_length(SWAY_MAX_OFFSET), follow)
	var max_turn: float = deg_to_rad(SWAY_MAX_ROTATION_DEGREES)
	_sway_turn = _sway_turn.lerp(turn_target.limit_length(max_turn), follow)
	offset += Vector3(_sway_move.x, _sway_move.y, 0.0)
	turn += Vector3(_sway_turn.x, _sway_turn.y, 0.0)

	# Walk bob: only on the floor, by the horizontal speed.
	var speed: float = Vector2(_player.velocity.x, _player.velocity.z).length()
	var on_floor: bool = _player.is_on_floor()
	var bob_target: float = 0.0
	if on_floor and speed > 0.1:
		bob_target = clampf(speed / _player.walk_speed, 0.0, BOB_MAX_SPEED_FACTOR)
		_bob_phase = fposmod(_bob_phase + speed * BOB_RADIANS_PER_METRE * step, TAU * 4.0)
	_bob_amount = lerpf(_bob_amount, bob_target, 1.0 - exp(-BOB_FOLLOW_RATE * step))
	offset += Vector3(sin(_bob_phase) * BOB_SIDE, sin(_bob_phase * 2.0) * BOB_UP, 0.0) * _bob_amount

	# Sprint pose: sprint intent, forward, and really moving fast on the floor.
	var sprinting: bool = _player.wants_sprint and _player.move_intent.y > 0.0 \
			and on_floor and speed > SPRINT_MIN_SPEED and _since_shot >= SPRINT_FIRE_HOLD
	_sprint = lerpf(_sprint, 1.0 if sprinting else 0.0, 1.0 - exp(-SPRINT_FOLLOW_RATE * step))
	offset += SPRINT_OFFSET * _sprint
	turn += _radians(SPRINT_TURN_DEGREES) * _sprint

	# Reload: the whole gun dips and tilts, over the time the reload takes.
	var reload_target: float = 0.0
	var rolled: bool = _loads_one_at_a_time()
	if _reloading:
		_reload_age += step
		if rolled:
			# As long as the loading lasts, no more.
			reload_target = 1.0
		else:
			var progress: float = clampf(_reload_age / maxf(_reload_seconds, 0.01), 0.0, 1.0)
			reload_target = smoothstep(0.0, RELOAD_EASE, progress) * (1.0 - smoothstep(1.0 - RELOAD_EASE, 1.0, progress))
	_reload_weight = lerpf(_reload_weight, reload_target, 1.0 - exp(-RELOAD_FOLLOW_RATE * step))
	var swap_offset: Vector3 = RELOAD_OFFSET
	var swap_turn: Vector3 = RELOAD_TURN_DEGREES
	if _weapon != null and _weapon.data != null:
		swap_offset = _weapon.data.reload_offset
		swap_turn = _weapon.data.reload_turn_degrees
	offset += swap_offset * _reload_weight
	turn += _radians(swap_turn) * _reload_weight

	# Equip: starts lowered, rises with an ease-out.
	if _equip_age < EQUIP_SECONDS:
		_equip_age += step
		var rise: float = clampf(_equip_age / EQUIP_SECONDS, 0.0, 1.0)
		var lowered: float = pow(1.0 - rise, 2.0)
		offset += EQUIP_OFFSET * lowered
		turn += _radians(EQUIP_TURN_DEGREES) * lowered

	# Raise to eye: toward the eye pose while the scope is up, back to the held pose
	# after; hides this view once it is there, shows it the moment it comes down.
	var raise_goal: float = 1.0 if _scope_active else 0.0
	_raise = move_toward(_raise, raise_goal, step / (RAISE_SECONDS if _scope_active else LOWER_SECONDS))
	if _scope_active and _raise >= AT_EYE_SHARE:
		visible = false
	var eased: float = smoothstep(0.0, 1.0, _raise)
	offset = kick_offset + (offset - kick_offset) * (1.0 - eased) + (eye_position() - held_position) * eased
	turn = kick_turn + (turn - kick_turn) * (1.0 - eased)

	position = held_position + offset
	rotation = turn
	if _flash != null and _flash.is_active() and _model != null:
		_flash.global_transform = muzzle_transform()
	_track_gun_motion(step)


func _on_shot_fired(_from: Vector3, _to: Vector3, _hit: Object) -> void:
	# A shotgun emits one signal per pellet: only the first of a physics step is a shot.
	var frame: int = Engine.get_physics_frames()
	if frame == _last_shot_frame:
		return
	_last_shot_frame = frame
	var data: WeaponData = _weapon.data
	var recoil: float = data.recoil_scale if data != null else 1.0
	if _model != null:
		_model.play_fire(_weapon.in_magazine <= 0)
	_kick(RECOIL_BACK * recoil, deg_to_rad(RECOIL_PITCH_DEGREES) * recoil, true, recoil)
	_cam_pitch += deg_to_rad(CAMERA_KICK_PITCH_DEGREES) * recoil
	if data != null and data.automatic:
		_climb = minf(_climb + deg_to_rad(AUTO_CLIMB_PER_SHOT_DEGREES) * recoil, deg_to_rad(AUTO_CLIMB_MAX_DEGREES) * recoil)
	_cam_yaw += deg_to_rad(_rng.randf_range(-CAMERA_KICK_YAW_DEGREES, CAMERA_KICK_YAW_DEGREES)) * recoil
	_since_shot = 0.0
	_flash.strength = data.flash_scale if data != null else 1.0
	_flash.global_transform = muzzle_transform()
	_flash.flash()
	if is_inside_tree() and not is_visible_in_tree():
		_light_while_hidden()
	if data != null and data.pump_action:
		# The pump throws the shell, a moment later (GunModel.shell_ejected).
		if _model != null:
			var delay: float = minf(PUMP_START_DELAY, data.fire_interval * 0.25)
			var span: float = clampf(data.fire_interval - delay - PUMP_END_MARGIN, GunModel.MIN_PUMP_SECONDS, PUMP_MAX_SECONDS)
			_model.play_pump(span, delay, true)
	elif data != null and data.bolt_action:
		# The bolt cycle throws the case at full back (GunModel.shell_ejected).
		if _model != null:
			var delay: float = minf(PUMP_START_DELAY, data.fire_interval * 0.25)
			var span: float = clampf(data.fire_interval - delay - PUMP_END_MARGIN, GunModel.MIN_BOLT_SECONDS, BOLT_MAX_SECONDS)
			_model.play_bolt_cycle(span, delay, true)
	else:
		_eject_shell()


## A shot while this view is hidden (the scope is up, or the player hid it): the
## star would be drawn on a hidden gun and a hidden light gives no light, so the
## flash's LIGHT is made by a light-only copy beside this view.
func _light_while_hidden() -> void:
	var parent: Node = get_parent()
	if parent == null:
		return
	if _hidden_flash == null:
		_hidden_flash = MuzzleFlash.new()
		_hidden_flash.name = "HiddenMuzzleLight"
		_hidden_flash.light_only = true
		parent.add_child(_hidden_flash)
	_hidden_flash.strength = _flash.strength
	_hidden_flash.global_transform = muzzle_transform()
	_hidden_flash.flash()


func _exit_tree() -> void:
	if _hidden_flash != null and is_instance_valid(_hidden_flash):
		_hidden_flash.queue_free()
	_hidden_flash = null


func _on_reload_started(duration: float) -> void:
	_reloading = true
	_reload_age = 0.0
	_reload_seconds = duration
	if _model != null and not _loads_one_at_a_time():
		_model.play_reload(duration, _weapon.in_magazine <= 0)
	elif _model != null and _is_bolt_gun():
		_model.play_bolt_open(BOLT_OPEN_SECONDS)


## A one-round-at-a-time reload loads its next round: the shell comes in, to
## arrive when the round counts as loaded (`duration` from now).
func _on_round_loading(duration: float) -> void:
	if _model != null:
		if _is_bolt_gun():
			# Opens the bolt again after a chamber step closed it; a no-op when it is open.
			_model.play_bolt_open(BOLT_OPEN_SECONDS)
		_model.play_shell_insert(duration)


## A round went in: the gun jolts a little.
func _on_round_loaded(_in_magazine: int) -> void:
	_kick_pitch += deg_to_rad(SHELL_JOLT_PITCH_DEGREES)
	_kick_lift += SHELL_JOLT_LIFT


## The first round of a reload from empty is in: the pump that chambers it.
func _on_chambering(duration: float) -> void:
	if _model != null:
		if _is_bolt_gun():
			_model.play_bolt_close(duration)
		else:
			_model.play_pump(duration, 0.0, false)


## True when the weapon is worked by a bolt (WeaponData.bolt_action).
func _is_bolt_gun() -> bool:
	return _weapon != null and _weapon.data != null and _weapon.data.bolt_action


## True when the weapon's reload loads one round at a time.
func _loads_one_at_a_time() -> bool:
	return _weapon != null and _weapon.data != null and _weapon.data.reload_one_at_a_time


## The old magazine has left the grip: a copy of it falls to the floor, with the
## gun's motion (relative to the camera), the player's velocity and the speed it
## slid out at.
func _on_magazine_dropped(magazine: Node3D, release_velocity: Vector3) -> void:
	var source := magazine as MeshInstance3D
	if _player == null or source == null or not is_inside_tree():
		return
	var dropped := DroppedMagazine.new()
	dropped.name = "DroppedMagazine"
	_level_root().add_child(dropped)
	if not dropped.build_from(source):
		dropped.queue_free()
		return
	dropped.launch(release_velocity + _gun_velocity + _player.velocity, _player.global_position.y)


## The new magazine is home: the whole gun jolts up a little.
func _on_magazine_seated() -> void:
	_kick_pitch += deg_to_rad(SEAT_JOLT_PITCH_DEGREES)
	_kick_lift += SEAT_JOLT_LIFT


## A reload from empty has released the bolt (a model with no slide): the whole
## gun jolts, sharply.
func _on_bolt_released() -> void:
	_kick_back += BOLT_JOLT_BACK
	_kick_pitch += deg_to_rad(BOLT_JOLT_PITCH_DEGREES)


## The node dropped magazines are added to: the topmost ancestor below the tree
## root (the level in the game), so they are not carried with the camera or
## listed among the players.
func _level_root() -> Node:
	var top: Node = self
	while top.get_parent() != null and top.get_parent() != get_tree().root:
		top = top.get_parent()
	return top


## Works out how fast the gun moves relative to the camera (in world
## directions), from where it is in the camera's space now and last frame.
func _track_gun_motion(step: float) -> void:
	var camera := get_parent() as Camera3D
	if camera == null or _model == null:
		return
	var local: Vector3 = camera.global_transform.affine_inverse() * _model.global_position
	if _has_last_gun:
		var in_camera: Vector3 = (local - _last_gun_local) / step
		_gun_velocity = (camera.global_transform.basis * in_camera).limit_length(MAX_GUN_VELOCITY)
	_last_gun_local = local
	_has_last_gun = true


func _on_reload_finished() -> void:
	_reloading = false
	if _model != null:
		if _model.is_bolt_open():
			# The bolt was held open for the loading: close it (a round still on its
			# way in vanishes); a shot that cancelled the reload follows at once.
			_model.play_bolt_close(GunModel.BOLT_CLOSE_SECONDS)
		else:
			_model.reset()


func _on_dry_fired() -> void:
	_kick(DRY_BACK, deg_to_rad(DRY_PITCH_DEGREES), false)


## Jumps the spring: `back` metres toward the player and `pitch` radians
## (positive: muzzle up), with a random side and roll when `random` (times `amount`).
func _kick(back: float, pitch: float, random: bool, amount: float = 1.0) -> void:
	_kick_back += back
	_kick_pitch += pitch
	if random:
		_kick_side += _rng.randf_range(-RECOIL_SIDE, RECOIL_SIDE) * amount
		_kick_roll += deg_to_rad(_rng.randf_range(-RECOIL_ROLL_DEGREES, RECOIL_ROLL_DEGREES)) * amount


## Integrates the springs (all with the same stiffness and damping).
func _step_kick(delta: float) -> void:
	var left: float = delta
	while left > 0.0:
		var h: float = minf(left, SPRING_MAX_STEP)
		left -= h
		_kick_back_speed += (-SPRING_STIFFNESS * _kick_back - SPRING_DAMPING * _kick_back_speed) * h
		_kick_back += _kick_back_speed * h
		_kick_side_speed += (-SPRING_STIFFNESS * _kick_side - SPRING_DAMPING * _kick_side_speed) * h
		_kick_side += _kick_side_speed * h
		_kick_pitch_speed += (-SPRING_STIFFNESS * _kick_pitch - SPRING_DAMPING * _kick_pitch_speed) * h
		_kick_pitch += _kick_pitch_speed * h
		_kick_roll_speed += (-SPRING_STIFFNESS * _kick_roll - SPRING_DAMPING * _kick_roll_speed) * h
		_kick_roll += _kick_roll_speed * h
		_kick_lift_speed += (-SPRING_STIFFNESS * _kick_lift - SPRING_DAMPING * _kick_lift_speed) * h
		_kick_lift += _kick_lift_speed * h
		_cam_pitch_speed += (-SPRING_STIFFNESS * _cam_pitch - SPRING_DAMPING * _cam_pitch_speed) * h
		_cam_pitch += _cam_pitch_speed * h
		_cam_yaw_speed += (-SPRING_STIFFNESS * _cam_yaw - SPRING_DAMPING * _cam_yaw_speed) * h
		_cam_yaw += _cam_yaw_speed * h


## Throws one shell from the ejection port: to the gun's right and up, plus
## the shooter's own velocity, spinning. Frees the oldest when too many fly.
func _eject_shell() -> void:
	# Shells free themselves; forget the ones that already have.
	var alive: Array[EjectedShell] = []
	for old: Variant in _shells:
		if is_instance_valid(old):
			alive.append(old as EjectedShell)
	_shells = alive
	while _shells.size() >= MAX_SHELLS:
		_shells.pop_front().queue_free()
	var port: Transform3D = _model.get_ejection_transform() if _model != null \
			else global_transform
	var shell := EjectedShell.new()
	shell.kind = EjectedShell.kind_for_casing(_weapon.data.casing)
	shell.top_level = true
	add_child(shell)
	var local_velocity := Vector3(
		_rng.randf_range(SHELL_RIGHT_SPEED.x, SHELL_RIGHT_SPEED.y),
		_rng.randf_range(SHELL_UP_SPEED.x, SHELL_UP_SPEED.y),
		_rng.randf_range(SHELL_BACK_SPEED.x, SHELL_BACK_SPEED.y))
	var spin := Vector3(_rng.randf_range(-1.0, 1.0), _rng.randf_range(-1.0, 1.0), _rng.randf_range(-1.0, 1.0)) * SHELL_SPIN
	shell.launch(port, port.basis * local_velocity + _player.velocity, spin, _player.global_position.y)
	_shells.append(shell)


## Sets the camera's kick (its own rotation under the head; the head, and so
## the Weapon and the aim, are not touched). This holder is the camera's child.
func _apply_camera_kick() -> void:
	var camera := get_parent() as Camera3D
	if camera != null:
		camera.rotation = Vector3(_cam_pitch, _cam_yaw, 0.0)


## Degrees (x, y, z) to radians.
func _radians(degrees: Vector3) -> Vector3:
	return Vector3(deg_to_rad(degrees.x), deg_to_rad(degrees.y), deg_to_rad(degrees.z))
