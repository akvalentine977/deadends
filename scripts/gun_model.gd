class_name GunModel
extends Node3D
## GunModel -- a gun's moving parts, behind a few calls.
##
## Purpose: scenes/models/pistol_model.tscn puts this script on its root. The
## imported pistol is cut into named parts (Frame, Slide, Magazine) and two
## marker nodes (Muzzle, Ejection). This script finds them by name and animates
## the slide and the magazine: the kick of a shot, the slide locking back on the
## last round, and the magazine swap of a reload. Game code never names a node.
## Every call does nothing (and returns false) for a part the model does not
## have, so a wrapper with no parts (the rifle) can carry this script too.
## It knows nothing of the player, the camera or input: it is driven by calls
## (a GunView today, a VR hand later), so it works held by anything.
## Side effects: moves the Slide and Magazine nodes (and only those) with
## tweens; reparents the Ejection marker under the Slide at start so the port
## moves with it. No files, no network.
## Scope: looks only. Moving the whole gun (recoil, sway) is scripts/gun_view.gd.
## Guarantee: whenever an animation ends or is interrupted by another call or
## by reset(), Slide and Magazine are exactly at the transforms they had in
## _ready(); the one exception is a slide held back after the last round,
## which is released by the end of the next reload (or by reset()).

## Node names in the imported model. The only place they appear.
const NODE_SLIDE: StringName = &"Slide"
const NODE_MAGAZINE: StringName = &"Magazine"
const NODE_MUZZLE: StringName = &"Muzzle"
const NODE_EJECTION: StringName = &"Ejection"

## How far the slide moves back (+X of its parent, the model's own units, the
## whole gun being 1.0 long: 0.15 is 3 cm of a 20 cm pistol).
const SLIDE_TRAVEL: Vector3 = Vector3(0.15, 0.0, 0.0)
## Seconds the slide takes to go back and to return after a shot: 0.08 in all.
const KICK_BACK_TIME: float = 0.03
const KICK_RETURN_TIME: float = 0.05
## How far the magazine drops out along its own -Y, in model units (0.45 is
## clear of the grip).
const MAGAZINE_DROP: float = 0.45
## The reload as fractions of its duration: the magazine has dropped out by
## DROP_END, stays out until INSERT_START, is back in by INSERT_END; the slide
## (only when it was locked back) snaps forward from SLIDE_RELEASE_AT, taking
## SLIDE_SNAP_FRACTION of the duration; the rest of the time is the gun settling.
const RELOAD_DROP_END: float = 0.22
const RELOAD_INSERT_START: float = 0.50
const RELOAD_INSERT_END: float = 0.80
const SLIDE_RELEASE_AT: float = 0.88
const SLIDE_SNAP_FRACTION: float = 0.04
## A reload is never animated shorter than this many seconds.
const MIN_RELOAD_SECONDS: float = 0.2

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


## True when the model has a slide or a magazine to animate.
func has_parts() -> bool:
	return _slide != null or _magazine != null


## True while the slide is held back (the last round was fired, no reload ended yet).
func is_slide_locked() -> bool:
	return _locked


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


## The magazine swap, stretched over `duration` seconds: the magazine drops out
## along its own -Y, a fresh one rises back in, and when the slide was locked
## back it snaps forward near the end. Ends with every part at rest. Starting
## a new reload cancels one in progress. False without a magazine.
func play_reload(duration: float) -> bool:
	if _magazine == null:
		return false
	var was_locked: bool = _locked
	reset()
	var total: float = maxf(duration, MIN_RELOAD_SECONDS)
	var out: Transform3D = _magazine_out()
	_magazine_tween = create_tween()
	_magazine_tween.tween_property(_magazine, "transform", out, total * RELOAD_DROP_END) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	_magazine_tween.tween_interval(total * (RELOAD_INSERT_START - RELOAD_DROP_END))
	_magazine_tween.tween_property(_magazine, "transform", _magazine_rest, total * (RELOAD_INSERT_END - RELOAD_INSERT_START)) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	if was_locked and _slide != null:
		_locked = true
		_slide.transform = _slide_back()
		_slide_tween = create_tween()
		_slide_tween.tween_interval(total * SLIDE_RELEASE_AT)
		_slide_tween.tween_property(_slide, "transform", _slide_rest, total * SLIDE_SNAP_FRACTION) \
			.set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	# The end of the reload, whatever else happened: everything at rest, unlocked.
	_magazine_tween.tween_interval(total * (1.0 - RELOAD_INSERT_END))
	_magazine_tween.tween_callback(reset)
	return true


## Stops every animation and puts the slide and the magazine at their rest
## transforms; the slide is released. For the end of a reload, a refill or
## respawn, and anything that interrupts. Safe to call at any time.
func reset() -> void:
	if _slide_tween != null:
		_slide_tween.kill()
		_slide_tween = null
	if _magazine_tween != null:
		_magazine_tween.kill()
		_magazine_tween = null
	_locked = false
	_slide_to_rest()
	if _magazine != null:
		_magazine.transform = _magazine_rest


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


func _slide_to_rest() -> void:
	if _slide != null:
		_slide.transform = _slide_rest
