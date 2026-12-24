class_name GunModel
extends Node3D
## GunModel -- a gun's moving parts, behind a few calls.
##
## Purpose: scenes/models/pistol_model.tscn puts this script on its root. The
## imported pistol is cut into named parts (Frame, Slide, Magazine) and two
## marker nodes (Muzzle, Ejection). This script finds them by name and animates
## the slide and the magazine: the kick of a shot, the slide locking back on the
## last round, and the magazine swap of a reload (the old magazine drops out and
## is announced by a signal; a fresh one is brought in from off-screen along the
## path a support hand would take, and pushed in). Game code never names a node.
## Every call does nothing (and returns false) for a part the model does not
## have, so a wrapper with no parts (the rifle) can carry this script too.
## It knows nothing of the player, the camera or input: it is driven by calls
## (a GunView today, a VR hand later), so it works held by anything.
## Side effects: moves the Slide and Magazine nodes with tweens (the Magazine is
## also hidden for a moment during a reload); adds one marker, HandTarget, as its
## own child; reparents the Ejection marker under the Slide at start so the port
## moves with it. Emits magazine_dropped and magazine_seated. No files, no
## network, no physics.
## Scope: looks only. Moving the whole gun (recoil, sway) is scripts/gun_view.gd;
## the dropped magazine that falls to the floor is scripts/dropped_magazine.gd,
## made by whoever listens to magazine_dropped (the GunView, a VR hand later).
## Guarantee: whenever an animation ends or is interrupted by another call or
## by reset(), Slide and Magazine are exactly at the transforms they had in
## _ready() and the Magazine is visible; the one exception is a slide held back
## after the last round, which is released by the end of the next reload (or by
## reset()).
##
## FOR THE FUTURE ARM: get_hand_target() is the Node3D to attach the support
## hand to. It sits on the base of the magazine (the middle of its bottom face)
## and follows it, with the magazine's own axes (+Y up the magazine, toward the
## slide), unscaled. is_magazine_in_hand() is true while the hand is carrying
## and pushing the magazine (from where it comes into view to the seat); the
## hand should be shown, and follow HandTarget, only then.

## Node names in the imported model. The only place they appear.
const NODE_SLIDE: StringName = &"Slide"
const NODE_MAGAZINE: StringName = &"Magazine"
const NODE_MUZZLE: StringName = &"Muzzle"
const NODE_EJECTION: StringName = &"Ejection"
## The name of the marker this script adds for the support hand.
const NODE_HAND_TARGET: StringName = &"HandTarget"

## How far the slide moves back (+X of its parent, the model's own units, the
## whole gun being 1.0 long: 0.15 is 3 cm of a 20 cm pistol).
const SLIDE_TRAVEL: Vector3 = Vector3(0.15, 0.0, 0.0)
## Seconds the slide takes to go back and to return after a shot: 0.08 in all.
const KICK_BACK_TIME: float = 0.03
const KICK_RETURN_TIME: float = 0.05
## How far the magazine drops out along its own -Y, in model units (0.45 is
## clear of the grip).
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
const FETCH_START: Vector3 = Vector3(-0.28, -0.55, 0.10)
## How far below the grip (metres, along the magazine's own -Y) it is lined up
## before it is pushed in.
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

## Where the muzzle and the ejection port are, in the wrapper's own space
## (metres, -Z forward), used when the model has no such marker. Scenes with a
## different gun set them (the rifle's wrapper does).
@export var fallback_muzzle: Vector3 = Vector3(0.0, 0.05, -0.2)
@export var fallback_ejection: Vector3 = Vector3(0.0, 0.06, -0.05)

var _slide: Node3D = null
var _magazine: Node3D = null
var _muzzle: Node3D = null
var _ejection: Node3D = null
var _slide_rest: Transform3D = Transform3D.IDENTITY
var _magazine_rest: Transform3D = Transform3D.IDENTITY
var _slide_tween: Tween = null
var _magazine_tween: Tween = null
var _locked: bool = false
var _hand_target: Node3D = null
var _in_hand: bool = false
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
		_hand_target = Node3D.new()
		_hand_target.name = NODE_HAND_TARGET
		add_child(_hand_target)
		_update_hand_target()


## True when the model has a slide or a magazine to animate.
func has_parts() -> bool:
	return _slide != null or _magazine != null


## True while the slide is held back (the last round was fired, no reload ended yet).
func is_slide_locked() -> bool:
	return _locked


## The Node3D a support hand attaches to (null without a magazine): on the
## base of the magazine, following it, in the magazine's axes, unscaled.
func get_hand_target() -> Node3D:
	return _hand_target


## True while the hand has the new magazine: from the moment it comes into view
## until it is seated. Show the hand (and have it follow get_hand_target())
## only then.
func is_magazine_in_hand() -> bool:
	return _in_hand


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
## snaps forward near the end. Ends with every part at rest. Starting a new
## reload cancels one in progress. False without a magazine.
func play_reload(duration: float) -> bool:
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
	var overshoot: float = 1.0 + SEAT_OVERSHOOT / LINEUP_DISTANCE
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
	# The end of the reload, whatever else happened: everything at rest, unlocked.
	_magazine_tween.tween_interval(total * (1.0 - RELOAD_SEAT_END))
	_magazine_tween.tween_callback(reset)
	return true


## Stops every animation and puts the slide and the magazine at their rest
## transforms (the magazine visible); the slide is released. For the end of a
## reload, a refill or respawn, and anything that interrupts. Safe to call at
## any time.
func reset() -> void:
	if _slide_tween != null:
		_slide_tween.kill()
		_slide_tween = null
	if _magazine_tween != null:
		_magazine_tween.kill()
		_magazine_tween = null
	_locked = false
	_in_hand = false
	_slide_to_rest()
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


func _slide_back() -> Transform3D:
	var back: Transform3D = _slide_rest
	back.origin += _slide_rest.basis * SLIDE_TRAVEL
	return back


## The magazine's fully dropped position: along its own -Y.
func _magazine_out() -> Transform3D:
	var out: Transform3D = _magazine_rest
	out.origin += _magazine_rest.basis.orthonormalized() * Vector3(0.0, -MAGAZINE_DROP, 0.0)
	return out


## The old magazine is let go: tell the listeners, then take the node out of
## sight and put it where the new one starts.
func _release_magazine(drop_time: float) -> void:
	var down: Vector3 = _magazine.global_transform.basis.orthonormalized() * Vector3.DOWN
	# The ease-in ends at twice the average speed (metres: model units times the parent's scale).
	var speed: float = 2.0 * MAGAZINE_DROP * _parent_scale() / maxf(drop_time, 0.001)
	magazine_dropped.emit(_magazine, down * speed)
	_magazine.visible = false
	_place_magazine(FETCH_START, deg_to_rad(CARRY_TILT_DEGREES))


## The new magazine comes into view, in the hand.
func _begin_carry() -> void:
	_in_hand = true
	_place_magazine(FETCH_START, deg_to_rad(CARRY_TILT_DEGREES))
	_magazine.visible = true


func _end_carry() -> void:
	_in_hand = false


## Along the curve, `t` from 0 (off-screen) to 1 (lined up below the grip).
func _carry_to(t: float) -> void:
	var down: Vector3 = _down_in_gun()
	var near: Vector3 = down * LINEUP_DISTANCE
	var control: Vector3 = down * (LINEUP_DISTANCE + CARRY_CONTROL_BELOW)
	var offset: Vector3 = FETCH_START.lerp(control, t).lerp(control.lerp(near, t), t)
	var tilt: float = deg_to_rad(CARRY_TILT_DEGREES) * (1.0 - smoothstep(0.4, 1.0, t))
	_place_magazine(offset, tilt)


## Along the grip's axis, `s` from 0 (lined up) to 1 (home); above 1 is past home.
func _insert_to(s: float) -> void:
	_place_magazine(_down_in_gun() * LINEUP_DISTANCE * (1.0 - s), 0.0)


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
	if _hand_target == null or _magazine == null:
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


func _slide_to_rest() -> void:
	if _slide != null:
		_slide.transform = _slide_rest
