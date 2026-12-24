class_name GunModel
extends Node3D
## GunModel -- a gun's moving parts, behind a few calls.
##
## Purpose: scenes/models/pistol_model.tscn and shotgun_model.tscn put this
## script on their root. The imported pistol is cut into named parts (Frame,
## Slide, Magazine) and two marker nodes (Muzzle, Ejection). This script finds
## them by name and animates the slide and the magazine: the kick of a shot, the
## slide locking back on the last round, and the magazine swap of a reload (the
## old magazine drops out and is announced by a signal; a fresh one is brought
## in from off-screen along the path a support hand would take, and pushed in).
## The imported pump shotgun is cut into Frame, Pump (the fore-end), Shell (one
## 12-gauge shell, hidden at rest, 70 mm long, its origin at the head end) and
## the markers Muzzle, Ejection and LoadingPort (the underside of the receiver),
## plus two stand-in cylinders (Barrel, MagTube) hidden inside the pump at rest
## that show in the gap when the pump is back. It animates the pump (back and
## forward after a shot, the spent shell is announced by a signal at full back)
## and the loading of ONE shell (a shell comes in from off-screen along the
## support hand's path to the loading port, is pushed up and in, and vanishes).
## Game code never names a node.
## The imported bolt-action sniper rifle is cut into Frame, Bolt (the bolt
## handle plus a plain steel bolt body hidden inside the action at rest; its origin
## is on the bore axis, level with the handle, so turning it about the bore lifts
## the handle and sliding it toward the stock opens the action), Round (one .308
## cartridge, hidden at rest, 65 mm long, its origin at the case head, the bullet
## toward the muzzle) and the markers Muzzle, Ejection (right side of the action)
## and LoadingPort (top of the action ahead of the bolt). It animates the bolt
## cycle (handle up, bolt back, the spent case announced by shell_ejected at full
## back, bolt forward, handle down: play_bolt_cycle) and the reload through the
## open action: play_bolt_open at the reload's start (the bolt STAYS open),
## play_shell_insert per round (the Round is brought in from off-screen and pressed
## DOWN into the port from above, see `shell_approach`, and vanishes), and
## play_bolt_close at the end. The Round is the "shell" of the loading code: the
## model has a Shell (shotgun) or a Round (sniper), the same calls load either.
## The imported assault rifle is cut into Frame and Magazine (the curved box
## magazine below the magwell, its origin at the top of the cut and its local -Y
## the way it leaves the magwell) and the markers Muzzle and Ejection; it has no
## slide or bolt part, so a reload from empty ends with bolt_released (a signal
## for the whole gun to jolt) instead of a slide snapping forward. Its travel
## (how far the magazine drops, where the new one comes from) is set by the
## wrapper's exports, the pistol's numbers being the defaults.
## Every call does nothing (and returns false) for a part the model does not
## have, so a wrapper with no parts can carry this script too.
## It knows nothing of the player, the camera or input: it is driven by calls
## (a GunView today, a VR hand later), so it works held by anything.
## Side effects: moves the Slide, Magazine, Pump, Bolt and Shell (Round) nodes with
## tweens (the Magazine is also hidden for a moment during a reload; the Shell is
## shown only while it is being loaded); adds one marker, HandTarget, as its own child;
## reparents the Ejection marker under the Slide at start so the port moves with
## it (the shotgun's and the rifle's ports stay on the receiver). Emits
## magazine_dropped, magazine_seated, shell_ejected and bolt_released. No files,
## no network, no physics.
## Scope: looks only. Moving the whole gun (recoil, sway) is scripts/gun_view.gd;
## the dropped magazine that falls to the floor is scripts/dropped_magazine.gd,
## made by whoever listens to magazine_dropped (the GunView, a VR hand later).
## Guarantee: whenever an animation ends or is interrupted by another call or
## by reset(), Slide, Magazine, Pump and Bolt are exactly at the transforms they
## had in _ready(), the Magazine is visible and the Shell (Round) is hidden; the
## exceptions are a slide held back after the last round, which is released by the
## end of the next reload (or by reset()), and a bolt held open for a reload, which
## play_bolt_close (or reset()) ends. A bolt cycle that takes over from a bolt
## still closing (a shot that cancelled a reload) closes it first.
##
## FOR THE FUTURE ARM: get_hand_target() is the Node3D to attach the support
## hand to. On the pistol it sits on the base of the magazine (the middle of its
## bottom face) and follows it, with the magazine's own axes (+Y up the
## magazine, toward the slide), unscaled. is_magazine_in_hand() is true while the
## hand is carrying and pushing the magazine (from where it comes into view to
## the seat); the hand should be shown, and follow HandTarget, only then. On
## the rifle it sits on the base of its magazine, the same way. On
## the shotgun HandTarget sits on the middle of the shell being loaded and
## follows it (the shell's own axes, +Z toward its nose), and is_shell_in_hand()
## says when; the sniper's does the same with its Round. (The pump's own hand grip is not a target yet: the fore-end moves
## with get_pump_offset().)

## Node names in the imported model. The only place they appear.
const NODE_SLIDE: StringName = &"Slide"
const NODE_MAGAZINE: StringName = &"Magazine"
const NODE_MUZZLE: StringName = &"Muzzle"
const NODE_EJECTION: StringName = &"Ejection"
const NODE_PUMP: StringName = &"Pump"
const NODE_SHELL: StringName = &"Shell"
const NODE_LOADING_PORT: StringName = &"LoadingPort"
const NODE_BOLT: StringName = &"Bolt"
const NODE_ROUND: StringName = &"Round"
## The name of the marker this script adds for the support hand.
const NODE_HAND_TARGET: StringName = &"HandTarget"

## How far the slide moves back (+X of its parent, the model's own units, the
## whole gun being 1.0 long: 0.15 is 3 cm of a 20 cm pistol).
const SLIDE_TRAVEL: Vector3 = Vector3(0.15, 0.0, 0.0)
## Seconds the slide takes to go back and to return after a shot: 0.08 in all.
const KICK_BACK_TIME: float = 0.03
const KICK_RETURN_TIME: float = 0.05
## How far the pump slides toward the stock (-Z of its parent: in the shotgun
## model the muzzle is at +Z, the stock at -Z; 0.08 is 8 cm, the model being 1.0
## long = 1.0 m).
const PUMP_TRAVEL: Vector3 = Vector3(0.0, 0.0, -0.08)
## The share of a pump's duration spent going back; the rest is the return.
const PUMP_BACK_FRACTION: float = 0.4
## A pump is never animated shorter than this many seconds.
const MIN_PUMP_SECONDS: float = 0.1
## The bolt, in its parent's space (the model's own units, the sniper being 1.0
## long): it turns about the parent's Z (the bore, +Z toward the stock: a positive
## turn lifts a handle on the right) by BOLT_LIFT_DEGREES, and slides by BOLT_TRAVEL
## toward the stock (0.09 is about 10 cm of the 1.1 m rifle).
const BOLT_LIFT_DEGREES: float = 60.0
const BOLT_TRAVEL: Vector3 = Vector3(0.0, 0.0, 0.09)
## The bolt's opening is one number, u, from 0 (closed) to 1 (open): the handle
## lifts over the first BOLT_TURN_SHARE of it, the slide takes the rest. Closing
## runs it backwards: the slide first, then the handle turns down.
const BOLT_TURN_SHARE: float = 0.4
## A bolt cycle as shares of its duration: opening (up, back), then a pause at full
## back where the case leaves, then closing (forward, down).
const BOLT_OPEN_FRACTION: float = 0.40
const BOLT_HOLD_FRACTION: float = 0.10
## A bolt cycle is never animated shorter than this many seconds.
const MIN_BOLT_SECONDS: float = 0.2
## Closing a bolt that was held open for a reload when no time is given by the
## caller: seconds for the whole way (less from part way).
const BOLT_CLOSE_SECONDS: float = 0.15
## Loading one shell, as fractions of the time given to it (the time until the
## round counts as loaded):
##   0 .. SHELL_CARRY_END      the shell comes in from off-screen on a curve to
##                             just below the loading port, turning to line up
##   .. SHELL_PUSH_START       held there a moment
##   .. 1.0                    pushed up into the port; it vanishes at the end
const SHELL_CARRY_END: float = 0.62
const SHELL_PUSH_START: float = 0.70
## Where the shell comes from, relative to where it sits in the port, in the
## gun's own space (metres; +X right, +Y up, -Z forward): below and to the
## right of the gun, which is lower left in the view while the gun is rolled
## with its loading port toward the player (see GunView's shotgun reload pose).
const SHELL_FETCH_START: Vector3 = Vector3(0.35, -0.40, 0.10)
## How far below the port (metres, along the gun's -Y) the shell is lined up
## before it is pushed in.
const SHELL_LINEUP_DISTANCE: float = 0.06
## The curve's middle control point is this far (metres, along `shell_approach`)
## beyond the lined-up spot.
const SHELL_CARRY_CONTROL_BELOW: float = 0.10
## How much the shell is turned about the gun's up axis (degrees) when it comes
## into view; it is lined up with the gun by the end of the curve.
const SHELL_CARRY_YAW_DEGREES: float = 50.0
## How far the magazine drops out along its own -Y, in model units (0.45 is
## clear of the pistol's grip): the default of `magazine_drop`.
const MAGAZINE_DROP: float = 0.45
## The reload as fractions of its duration:
##   0 .. RELOAD_DROP_END            the old magazine slides out of the grip, and at
##                                   RELOAD_DROP_END it is let go (magazine_dropped)
##   .. RELOAD_CARRY_START           nothing in sight (the hand fetches a new one)
##   .. RELOAD_CARRY_END             the new magazine comes in from off-screen on a curve
##   .. RELOAD_INSERT_START          lined up just below the grip, held there a moment
##   .. RELOAD_INSERT_END            pushed in, a little past home (SEAT_OVERSHOOT),
##                                   then magazine_seated: the bump
##   .. RELOAD_SEAT_END              back to home
##   SLIDE_RELEASE_AT                the slide (only when it was locked back) snaps
##                                   forward, taking SLIDE_SNAP_FRACTION
##   .. 1.0                          the gun settles.
const RELOAD_DROP_END: float = 0.22
const RELOAD_CARRY_START: float = 0.30
const RELOAD_CARRY_END: float = 0.62
const RELOAD_INSERT_START: float = 0.68
const RELOAD_INSERT_END: float = 0.78
const RELOAD_SEAT_END: float = 0.82
const SLIDE_RELEASE_AT: float = 0.88
const SLIDE_SNAP_FRACTION: float = 0.04
## Where the new magazine comes from, relative to its seated spot, in the gun's
## own space (metres; +X right, +Y up, -Z forward): low and to the left, below
## the view while the gun is in its reload pose (a belt pouch on the support side).
## The default of `fetch_start`.
const FETCH_START: Vector3 = Vector3(-0.28, -0.55, 0.10)
## How far below the grip (metres, along the magazine's own -Y) it is lined up
## before it is pushed in: the default of `lineup_distance`.
const LINEUP_DISTANCE: float = 0.05
## The curve's middle control point is this far below the lined-up spot (metres,
## along the magazine's -Y), so the path sweeps in and then rises into the grip's axis.
const CARRY_CONTROL_BELOW: float = 0.14
## How much the magazine is tipped (degrees about the gun's forward axis) when
## it comes into view; it turns upright by the time it is lined up.
const CARRY_TILT_DEGREES: float = 35.0
## How far past home the push goes before it seats, metres: the bump.
const SEAT_OVERSHOOT: float = 0.004
## A reload is never animated shorter than this many seconds.
const MIN_RELOAD_SECONDS: float = 0.2

## The old magazine has slid out and is let go: `magazine` is the Magazine node
## itself, at its fully dropped pose (read its mesh and global transform now;
## it is hidden and moved right after), and `release_velocity` is how fast it was
## sliding out, in the world's directions (m/s, relative to the gun). Whoever
## makes the falling copy (scripts/dropped_magazine.gd) listens to this.
signal magazine_dropped(magazine: Node3D, release_velocity: Vector3)
## The new magazine has been pushed home: the moment of the bump. The whole
## gun may jolt.
signal magazine_seated
## The pump is at the end of its backward stroke with a spent shell to throw
## (play_pump with eject): the spent shell leaves the port now. Whoever makes the
## flying shell (the GunView) listens to this; get_ejection_transform() says where.
signal shell_ejected
## A reload that began with an empty gun reaches the moment the bolt is released
## (SLIDE_RELEASE_AT), on a model with no Slide to snap forward: the whole gun
## should jolt. Never emitted on a model that has a slide (the slide snaps).
signal bolt_released

## Where the muzzle and the ejection port are, in the wrapper's own space
## (metres, -Z forward), used when the model has no such marker. Scenes with a
## different gun set them (the rifle's wrapper does).
@export var fallback_muzzle: Vector3 = Vector3(0.0, 0.05, -0.2)
@export var fallback_ejection: Vector3 = Vector3(0.0, 0.06, -0.05)
## Where the middle of a scope's eyepiece (its rear lens) is, in the wrapper's own
## space (metres): what the owner's view moves to the eye when the scope goes up
## (GunView). Only a gun with a scope (WeaponData.scope_zoom above 1) uses it.
@export var eyepiece: Vector3 = Vector3(0.0, 0.1, 0.0)
## The magazine's travel, set per model (metres or model units as the constants
## above say): how far it slides out (model units), where the new one comes from
## relative to its seat, and how far below the seat it is lined up (metres).
@export var magazine_drop: float = MAGAZINE_DROP
@export var fetch_start: Vector3 = FETCH_START
@export var lineup_distance: float = LINEUP_DISTANCE
## The loaded shell's (or round's) travel: where it comes from relative to the
## port, in the gun's own space (metres; the default is the shotgun's), and the
## direction from the port it is brought from, in the gun's space: DOWN for a
## shotgun (pushed up into its underside), UP for the sniper (pressed down into
## the top of the action).
@export var shell_fetch_start: Vector3 = SHELL_FETCH_START
@export var shell_approach: Vector3 = Vector3.DOWN

var _slide: Node3D = null
var _magazine: Node3D = null
var _pump: Node3D = null
var _shell: Node3D = null
var _bolt: Node3D = null
var _bolt_rest: Transform3D = Transform3D.IDENTITY
var _bolt_tween: Tween = null
## How open the bolt is, 0 (closed) to 1 (open), and whether it is being held
## open for a reload (play_bolt_open until play_bolt_close or reset()).
var _bolt_u: float = 0.0
var _bolt_held_open: bool = false
var _loading_port: Node3D = null
var _muzzle: Node3D = null
var _ejection: Node3D = null
var _slide_rest: Transform3D = Transform3D.IDENTITY
var _magazine_rest: Transform3D = Transform3D.IDENTITY
var _slide_tween: Tween = null
var _magazine_tween: Tween = null
var _locked: bool = false
var _pump_rest: Transform3D = Transform3D.IDENTITY
var _shell_rest: Transform3D = Transform3D.IDENTITY
var _pump_tween: Tween = null
var _shell_tween: Tween = null
var _hand_target: Node3D = null
var _in_hand: bool = false
var _shell_in_hand: bool = false
## The shell's parent's transform in this gun's space (fixed), the shell's pose
## in this gun's space with its middle in the loading port, and the middle of the
## shell's mesh in its own space.
var _shell_parent_in_gun: Transform3D = Transform3D.IDENTITY
var _shell_seated: Transform3D = Transform3D.IDENTITY
var _shell_center_local: Vector3 = Vector3.ZERO
## The magazine's parent's transform in this gun's space (fixed), and the
## magazine's rest pose in this gun's space.
var _parent_in_gun: Transform3D = Transform3D.IDENTITY
var _rest_in_gun: Transform3D = Transform3D.IDENTITY
## The middle of the magazine's bottom face, in the magazine's own space.
var _base_local: Vector3 = Vector3.ZERO


func _ready() -> void:
	_slide = find_child(NODE_SLIDE, true, false) as Node3D
	_magazine = find_child(NODE_MAGAZINE, true, false) as Node3D
	_muzzle = find_child(NODE_MUZZLE, true, false) as Node3D
	_ejection = find_child(NODE_EJECTION, true, false) as Node3D
	_pump = find_child(NODE_PUMP, true, false) as Node3D
	_shell = find_child(NODE_SHELL, true, false) as Node3D
	if _shell == null:
		_shell = find_child(NODE_ROUND, true, false) as Node3D
	_bolt = find_child(NODE_BOLT, true, false) as Node3D
	if _bolt != null:
		_bolt_rest = _bolt.transform
	_loading_port = find_child(NODE_LOADING_PORT, true, false) as Node3D
	if _pump != null:
		_pump_rest = _pump.transform
	if _shell != null:
		_setup_shell()
	if _slide != null:
		_slide_rest = _slide.transform
		if _ejection != null:
			# The port rides on the slide. reparent() keeps its place in the world.
			_ejection.reparent(_slide, true)
	if _magazine != null:
		_magazine_rest = _magazine.transform
		var holder := _magazine.get_parent() as Node3D
		if holder != null and holder.is_inside_tree() and is_inside_tree():
			_parent_in_gun = global_transform.affine_inverse() * holder.global_transform
		_rest_in_gun = _parent_in_gun * _magazine_rest
		_base_local = _magazine_base_local()
	if _magazine != null or _shell != null:
		_hand_target = Node3D.new()
		_hand_target.name = NODE_HAND_TARGET
		add_child(_hand_target)
		_update_hand_target()


## True when the model has a slide, a magazine, a pump, a bolt or a shell to animate.
func has_parts() -> bool:
	return _slide != null or _magazine != null or _pump != null or _shell != null or _bolt != null


## True while the slide is held back (the last round was fired, no reload ended yet).
func is_slide_locked() -> bool:
	return _locked


## The Node3D a support hand attaches to (null without a magazine or a shell):
## on the base of the magazine (or the middle of the shell), following it, in its
## own axes, unscaled.
func get_hand_target() -> Node3D:
	return _hand_target


## True while the hand has the new magazine: from the moment it comes into view
## until it is seated. Show the hand (and have it follow get_hand_target())
## only then.
func is_magazine_in_hand() -> bool:
	return _in_hand


## True while the hand has a shell to load: from the moment it comes into view
## until it has gone into the port.
func is_shell_in_hand() -> bool:
	return _shell_in_hand


## How far the pump is from rest along its stroke, 0 (at rest) to 1 (full
## back); 0 without a pump.
func get_pump_offset() -> float:
	if _pump == null:
		return 0.0
	return clampf((_pump.transform.origin - _pump_rest.origin).dot(PUMP_TRAVEL) / PUMP_TRAVEL.length_squared(), 0.0, 1.0)


## How open the bolt is right now: 0 closed, 1 fully open (handle up, bolt back);
## 0 without a bolt.
func get_bolt_open_amount() -> float:
	return _bolt_u


## True while the bolt is held open for a reload (play_bolt_open was called and
## play_bolt_close or reset() has not been).
func is_bolt_open() -> bool:
	return _bolt_held_open


## The kick of one shot: the slide goes back and returns, in about 0.08 s. With
## `last_round` it stays back (locked) until a reload ends. Interrupts any
## other animation, leaving the parts at rest first. False without a slide.
func play_fire(last_round: bool = false) -> bool:
	if _slide == null:
		return false
	reset()
	_slide_tween = create_tween()
	_slide_tween.tween_property(_slide, "transform", _slide_back(), KICK_BACK_TIME) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	if last_round:
		_locked = true
	else:
		_slide_tween.tween_property(_slide, "transform", _slide_rest, KICK_RETURN_TIME) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN_OUT)
		_slide_tween.tween_callback(_slide_to_rest)
	return true


## The magazine swap, stretched over `duration` seconds: the old magazine slides
## out of the grip and is let go (magazine_dropped); the magazine node is then
## hidden, comes back into view from off-screen, low on the left, travels a
## curve to just below the grip, lines up with its axis, is pushed in with a
## small bump (magazine_seated) and, when the slide was locked back, the slide
## snaps forward near the end. With `from_empty` and no Slide on the model, the
## bolt_released signal comes at the same moment instead. Ends with every part
## at rest. Starting a new reload cancels one in progress. False without a magazine.
func play_reload(duration: float, from_empty: bool = false) -> bool:
	if _magazine == null:
		return false
	var was_locked: bool = _locked
	reset()
	var total: float = maxf(duration, MIN_RELOAD_SECONDS)
	var out: Transform3D = _magazine_out()
	var drop_time: float = total * RELOAD_DROP_END
	_magazine_tween = create_tween()
	_magazine_tween.tween_property(_magazine, "transform", out, drop_time) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	_magazine_tween.tween_callback(_release_magazine.bind(drop_time))
	_magazine_tween.tween_interval(total * (RELOAD_CARRY_START - RELOAD_DROP_END))
	_magazine_tween.tween_callback(_begin_carry)
	_magazine_tween.tween_method(_carry_to, 0.0, 1.0, total * (RELOAD_CARRY_END - RELOAD_CARRY_START)) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_magazine_tween.tween_interval(total * (RELOAD_INSERT_START - RELOAD_CARRY_END))
	var overshoot: float = 1.0 + SEAT_OVERSHOOT / lineup_distance
	_magazine_tween.tween_method(_insert_to, 0.0, overshoot, total * (RELOAD_INSERT_END - RELOAD_INSERT_START)) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	_magazine_tween.tween_callback(magazine_seated.emit)
	_magazine_tween.tween_method(_insert_to, overshoot, 1.0, total * (RELOAD_SEAT_END - RELOAD_INSERT_END)) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_magazine_tween.tween_callback(_end_carry)
	if was_locked and _slide != null:
		_locked = true
		_slide.transform = _slide_back()
		_slide_tween = create_tween()
		_slide_tween.tween_interval(total * SLIDE_RELEASE_AT)
		_slide_tween.tween_property(_slide, "transform", _slide_rest, total * SLIDE_SNAP_FRACTION) \
			.set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	elif from_empty and _slide == null:
		# No slide to snap forward: the whole gun is told to jolt instead.
		_slide_tween = create_tween()
		_slide_tween.tween_interval(total * SLIDE_RELEASE_AT)
		_slide_tween.tween_callback(bolt_released.emit)
	# The end of the reload, whatever else happened: everything at rest, unlocked.
	_magazine_tween.tween_interval(total * (1.0 - RELOAD_SEAT_END))
	_magazine_tween.tween_callback(reset)
	return true


## One pump stroke, stretched over `duration` seconds after `delay` seconds
## (the shot's own kick goes first): the pump slides back by PUMP_TRAVEL, at
## full back it throws the spent shell (shell_ejected; not with `eject` false:
## the pump that chambers a round just loaded has none to throw) and slides
## forward again. Ends with the pump at rest. Interrupts any other animation,
## leaving the parts at rest first. False without a pump.
func play_pump(duration: float, delay: float = 0.0, eject: bool = true) -> bool:
	if _pump == null:
		return false
	reset()
	var total: float = maxf(duration, MIN_PUMP_SECONDS)
	_pump_tween = create_tween()
	if delay > 0.0:
		_pump_tween.tween_interval(delay)
	_pump_tween.tween_property(_pump, "transform", _pump_back(), total * PUMP_BACK_FRACTION) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	if eject:
		_pump_tween.tween_callback(shell_ejected.emit)
	_pump_tween.tween_property(_pump, "transform", _pump_rest, total * (1.0 - PUMP_BACK_FRACTION)) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN_OUT)
	_pump_tween.tween_callback(_pump_to_rest)
	return true


## One bolt cycle, stretched over `duration` seconds after `delay` seconds (the
## shot's own kick goes first): the handle turns up, the bolt slides back by
## BOLT_TRAVEL, at full back the spent case is thrown (shell_ejected; not with
## `eject` false), the bolt slides forward and the handle turns down. Ends with
## the bolt at rest. If the bolt is not closed when this is called (a reload that a
## shot cancelled) it is first closed quickly, within `delay`. Interrupts any other
## animation. False without a bolt.
func play_bolt_cycle(duration: float, delay: float = 0.0, eject: bool = true) -> bool:
	if _bolt == null:
		return false
	var from_u: float = _bolt_u
	_reset_parts(true)
	_kill_bolt_tween()
	_bolt_held_open = false
	var total: float = maxf(duration, MIN_BOLT_SECONDS)
	_bolt_tween = create_tween()
	var wait: float = delay
	if from_u > 0.0:
		var back_time: float = BOLT_CLOSE_SECONDS * from_u
		_bolt_tween.tween_method(_bolt_to, from_u, 0.0, back_time) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN_OUT)
		wait = maxf(delay - back_time, 0.0)
	if wait > 0.0:
		_bolt_tween.tween_interval(wait)
	_bolt_tween.tween_method(_bolt_to, 0.0, 1.0, total * BOLT_OPEN_FRACTION) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	if eject:
		_bolt_tween.tween_callback(shell_ejected.emit)
	_bolt_tween.tween_interval(total * BOLT_HOLD_FRACTION)
	_bolt_tween.tween_method(_bolt_to, 1.0, 0.0, total * (1.0 - BOLT_OPEN_FRACTION - BOLT_HOLD_FRACTION)) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN_OUT)
	_bolt_tween.tween_callback(_bolt_to_rest)
	return true


## Opens the bolt (handle up, bolt back) over `duration` seconds from where it is
## now, and HOLDS it open (is_bolt_open) until play_bolt_close or reset(): a
## reload loads through the open action. Does nothing but hold if it is already
## open. False without a bolt.
func play_bolt_open(duration: float) -> bool:
	if _bolt == null:
		return false
	_kill_bolt_tween()
	_bolt_held_open = true
	if _bolt_u < 1.0:
		_bolt_tween = create_tween()
		_bolt_tween.tween_method(_bolt_to, _bolt_u, 1.0, maxf(duration, MIN_BOLT_SECONDS * 0.5) * (1.0 - _bolt_u)) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	return true


## Closes the bolt (bolt forward, handle down) to rest, taking `duration` seconds
## from full open (less from part way). Everything else is put at rest at once (a
## round still on its way in vanishes). False without a bolt.
func play_bolt_close(duration: float = BOLT_CLOSE_SECONDS) -> bool:
	if _bolt == null:
		return false
	_reset_parts(true)
	_kill_bolt_tween()
	_bolt_held_open = false
	if _bolt_u <= 0.0:
		_bolt_to_rest()
		return true
	_bolt_tween = create_tween()
	_bolt_tween.tween_method(_bolt_to, _bolt_u, 0.0, maxf(duration, 0.05) * _bolt_u) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN_OUT)
	_bolt_tween.tween_callback(_bolt_to_rest)
	return true


## Loads ONE shell, stretched over `duration` seconds (the time until the round
## counts as loaded): the Shell is shown off-screen, low on the support side,
## comes in on a curve to just below the loading port, lines up with the gun,
## is pushed up into the port and vanishes at the end of `duration`. Ends with
## every part at rest (the Shell hidden). Starting another animation, or
## reset(), cancels it. False without a shell and a loading port.
func play_shell_insert(duration: float) -> bool:
	if _shell == null or _loading_port == null:
		return false
	# Everything else at rest; a bolt that is opening or held open stays as it is.
	_reset_parts(true)
	var total: float = maxf(duration, MIN_RELOAD_SECONDS)
	_shell_tween = create_tween()
	_shell_tween.tween_callback(_begin_shell_carry)
	_shell_tween.tween_method(_shell_carry_to, 0.0, 1.0, total * SHELL_CARRY_END) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_shell_tween.tween_interval(total * (SHELL_PUSH_START - SHELL_CARRY_END))
	_shell_tween.tween_method(_shell_insert_to, 0.0, 1.0, total * (1.0 - SHELL_PUSH_START)) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	_shell_tween.tween_callback(_shell_to_rest)
	return true


## Stops every animation and puts the slide and the magazine at their rest
## transforms (the magazine visible); the slide is released; the pump and the bolt
## are at rest and the shell hidden. For the end of a reload, a refill or respawn,
## and anything that interrupts. Safe to call at any time.
func reset() -> void:
	_reset_parts(false)


## reset(), except that with `keep_bolt` the bolt (its animation and its pose)
## is left as it is.
func _reset_parts(keep_bolt: bool) -> void:
	if _slide_tween != null:
		_slide_tween.kill()
		_slide_tween = null
	if _magazine_tween != null:
		_magazine_tween.kill()
		_magazine_tween = null
	if _pump_tween != null:
		_pump_tween.kill()
		_pump_tween = null
	if _shell_tween != null:
		_shell_tween.kill()
		_shell_tween = null
	_locked = false
	_in_hand = false
	if not keep_bolt:
		_kill_bolt_tween()
		_bolt_held_open = false
		_bolt_to_rest()
	_slide_to_rest()
	_pump_to_rest()
	_shell_to_rest()
	if _magazine != null:
		_magazine.visible = true
		_magazine.transform = _magazine_rest
		_update_hand_target()


## Where the muzzle is, in the world. The basis is the wrapper's own, level and
## unscaled (-Z along the barrel, +X to the gun's right, +Y up), whatever the
## marker's own axes are. Falls back to the wrapper's origin offset.
func get_muzzle_transform() -> Transform3D:
	return _marker_transform(_muzzle, fallback_muzzle)


## The same for the ejection port: the shell leaves from here.
func get_ejection_transform() -> Transform3D:
	return _marker_transform(_ejection, fallback_ejection)


func _marker_transform(marker: Node3D, fallback: Vector3) -> Transform3D:
	var basis: Basis = global_transform.basis.orthonormalized()
	if marker != null and marker.is_inside_tree():
		return Transform3D(basis, marker.global_position)
	return Transform3D(basis, global_transform * fallback)


func _pump_back() -> Transform3D:
	var back: Transform3D = _pump_rest
	back.origin += _pump_rest.basis * PUMP_TRAVEL
	return back


func _slide_back() -> Transform3D:
	var back: Transform3D = _slide_rest
	back.origin += _slide_rest.basis * SLIDE_TRAVEL
	return back


## The magazine's fully dropped position: along its own -Y.
func _magazine_out() -> Transform3D:
	var out: Transform3D = _magazine_rest
	out.origin += _magazine_rest.basis.orthonormalized() * Vector3(0.0, -magazine_drop, 0.0)
	return out


## The old magazine is let go: tell the listeners, then take the node out of
## sight and put it where the new one starts.
func _release_magazine(drop_time: float) -> void:
	var down: Vector3 = _magazine.global_transform.basis.orthonormalized() * Vector3.DOWN
	# The ease-in ends at twice the average speed (metres: model units times the parent's scale).
	var speed: float = 2.0 * magazine_drop * _parent_scale() / maxf(drop_time, 0.001)
	magazine_dropped.emit(_magazine, down * speed)
	_magazine.visible = false
	_place_magazine(fetch_start, deg_to_rad(CARRY_TILT_DEGREES))


## The new magazine comes into view, in the hand.
func _begin_carry() -> void:
	_in_hand = true
	_place_magazine(fetch_start, deg_to_rad(CARRY_TILT_DEGREES))
	_magazine.visible = true


func _end_carry() -> void:
	_in_hand = false


## Along the curve, `t` from 0 (off-screen) to 1 (lined up below the grip).
func _carry_to(t: float) -> void:
	var down: Vector3 = _down_in_gun()
	var near: Vector3 = down * lineup_distance
	var control: Vector3 = down * (lineup_distance + CARRY_CONTROL_BELOW)
	var offset: Vector3 = fetch_start.lerp(control, t).lerp(control.lerp(near, t), t)
	var tilt: float = deg_to_rad(CARRY_TILT_DEGREES) * (1.0 - smoothstep(0.4, 1.0, t))
	_place_magazine(offset, tilt)


## Along the grip's axis, `s` from 0 (lined up) to 1 (home); above 1 is past home.
func _insert_to(s: float) -> void:
	_place_magazine(_down_in_gun() * lineup_distance * (1.0 - s), 0.0)


## Puts the magazine at its rest pose moved by `offset` (this gun's space,
## metres) and tipped by `tilt` radians about the gun's forward axis.
func _place_magazine(offset: Vector3, tilt: float) -> void:
	var pose := Transform3D(Basis(Vector3.BACK, tilt) * _rest_in_gun.basis, _rest_in_gun.origin + offset)
	_magazine.transform = _parent_in_gun.affine_inverse() * pose
	_update_hand_target()


## The direction the magazine leaves the grip, in this gun's space (unit).
func _down_in_gun() -> Vector3:
	return (_rest_in_gun.basis.orthonormalized() * Vector3.DOWN).normalized()


## The scale between the magazine's parent space and metres.
func _parent_scale() -> float:
	return _parent_in_gun.basis.get_scale().x


## Moves HandTarget onto the magazine's base.
func _update_hand_target() -> void:
	if _hand_target == null:
		return
	if _magazine == null:
		if _shell != null:
			var shell_pose: Transform3D = _shell_parent_in_gun * _shell.transform
			_hand_target.transform = Transform3D(shell_pose.basis.orthonormalized(), shell_pose * _shell_center_local)
		return
	var pose: Transform3D = _parent_in_gun * _magazine.transform
	_hand_target.transform = Transform3D(pose.basis.orthonormalized(), pose * _base_local)


## The middle of the bottom face of the magazine's mesh, in its own space
## (origin at the top of the body, the body toward -Y).
func _magazine_base_local() -> Vector3:
	var mesh := _magazine as MeshInstance3D
	if mesh == null or mesh.mesh == null:
		return Vector3.ZERO
	var box: AABB = mesh.get_aabb()
	var middle: Vector3 = box.get_center()
	return Vector3(middle.x, box.position.y, middle.z)


## The bolt at u (0 closed .. 1 open): turned about the parent's Z through its own
## origin (on the bore axis), then slid toward the stock.
func _bolt_to(u: float) -> void:
	_bolt_u = u
	var lift: float = clampf(u / BOLT_TURN_SHARE, 0.0, 1.0)
	var slide: float = clampf((u - BOLT_TURN_SHARE) / (1.0 - BOLT_TURN_SHARE), 0.0, 1.0)
	var turned: Basis = Basis(Vector3.BACK, deg_to_rad(BOLT_LIFT_DEGREES) * lift) * _bolt_rest.basis
	_bolt.transform = Transform3D(turned, _bolt_rest.origin + _bolt_rest.basis * BOLT_TRAVEL * slide)


func _bolt_to_rest() -> void:
	_bolt_u = 0.0
	if _bolt != null:
		_bolt.transform = _bolt_rest


func _kill_bolt_tween() -> void:
	if _bolt_tween != null:
		_bolt_tween.kill()
		_bolt_tween = null


func _slide_to_rest() -> void:
	if _slide != null:
		_slide.transform = _slide_rest


func _pump_to_rest() -> void:
	if _pump != null:
		_pump.transform = _pump_rest


## The shell back at rest: hidden.
func _shell_to_rest() -> void:
	_shell_in_hand = false
	if _shell != null:
		_shell.visible = false
		_shell.transform = _shell_rest
		_update_hand_target()


## Works out where the shell sits when it is in the port (its middle on the
## LoadingPort marker, lying as it does at rest) and hides it.
func _setup_shell() -> void:
	_shell_rest = _shell.transform
	var holder := _shell.get_parent() as Node3D
	if holder != null and holder.is_inside_tree() and is_inside_tree():
		_shell_parent_in_gun = global_transform.affine_inverse() * holder.global_transform
	var mesh := _shell as MeshInstance3D
	if mesh != null and mesh.mesh != null:
		_shell_center_local = mesh.get_aabb().get_center()
	var rest_in_gun: Transform3D = _shell_parent_in_gun * _shell_rest
	var port: Vector3 = rest_in_gun.origin
	if _loading_port != null and _loading_port.is_inside_tree() and is_inside_tree():
		port = (global_transform.affine_inverse() * _loading_port.global_transform).origin
	_shell_seated = Transform3D(rest_in_gun.basis, port - rest_in_gun.basis * _shell_center_local)
	_shell.visible = false


func _begin_shell_carry() -> void:
	_shell_in_hand = true
	_place_shell(shell_fetch_start, deg_to_rad(SHELL_CARRY_YAW_DEGREES))
	_shell.visible = true


## Along the curve, `t` from 0 (off-screen) to 1 (lined up below the port).
func _shell_carry_to(t: float) -> void:
	var down: Vector3 = shell_approach.normalized()
	var near: Vector3 = down * SHELL_LINEUP_DISTANCE
	var control: Vector3 = down * (SHELL_LINEUP_DISTANCE + SHELL_CARRY_CONTROL_BELOW)
	var offset: Vector3 = shell_fetch_start.lerp(control, t).lerp(control.lerp(near, t), t)
	var yaw: float = deg_to_rad(SHELL_CARRY_YAW_DEGREES) * (1.0 - smoothstep(0.4, 1.0, t))
	_place_shell(offset, yaw)


## Up the port's axis, `s` from 0 (lined up) to 1 (in).
func _shell_insert_to(s: float) -> void:
	_place_shell(shell_approach.normalized() * SHELL_LINEUP_DISTANCE * (1.0 - s), 0.0)


## Puts the shell with its middle at the port moved by `offset` (this gun's
## space, metres), turned by `yaw` radians about the gun's up axis through its middle.
func _place_shell(offset: Vector3, yaw: float) -> void:
	var basis := Basis(Vector3.UP, yaw) * _shell_seated.basis
	var middle: Vector3 = _shell_seated * _shell_center_local + offset
	var pose := Transform3D(basis, middle - basis * _shell_center_local)
	_shell.transform = _shell_parent_in_gun.affine_inverse() * pose
	_update_hand_target()
