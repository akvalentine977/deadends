extends Node3D
## ZombieModel -- the zombie's look, behind four calls.
##
## Purpose: scenes/models/zombie_model.tscn instances an imported zombie and
## puts this script on its root. Game code (scripts/zombie.gd) calls only
## play_walk(), play_attack(), play_idle() and play_death(); it never names an
## animation or a bone. Replacing the model means replacing that scene and, if
## the new pack names its animations differently, editing the four constants
## below. Each call does nothing (and returns false) if the animation is missing.
## Side effects: plays animations on the AnimationPlayer found inside this scene;
## sets the loop mode of the walk and idle animations (a pack ships them
## unlooped). No files, no network.
## Scope: pure looks. It does not know about health, targets or collisions.

## The names this pack uses (Quaternius Zombie Apocalypse Kit). The only place
## they appear.
const ANIM_WALK: StringName = &"Walk"
const ANIM_ATTACK: StringName = &"Punch"
const ANIM_IDLE: StringName = &"Idle"
const ANIM_DEATH: StringName = &"Death"

## Seconds a cross-fade between two animations lasts.
const BLEND_TIME: float = 0.15
## The death animation is sped up so it is over within this many seconds (the
## corpse is freed shortly after dying).
const DEATH_SECONDS: float = 0.5

var _player: AnimationPlayer = null
var _current: StringName = &""


func _ready() -> void:
	var found: Array[Node] = find_children("*", "AnimationPlayer", true, false)
	if not found.is_empty():
		_player = found[0] as AnimationPlayer
		_player.animation_finished.connect(_on_animation_finished)
		for looping: StringName in [ANIM_WALK, ANIM_IDLE]:
			if _player.has_animation(looping):
				_player.get_animation(looping).loop_mode = Animation.LOOP_LINEAR
	play_idle()


## Loops the walking animation. Does nothing if already walking.
func play_walk() -> bool:
	return _play(ANIM_WALK, true)


## Plays the attack animation once, from its start, then goes back to idle.
func play_attack() -> bool:
	return _play(ANIM_ATTACK, false)


## Loops the standing animation. Does nothing if already idle.
func play_idle() -> bool:
	return _play(ANIM_IDLE, true)


## Plays the death animation once, and holds its last frame. Returns false if
## there is none, so the caller can fall back to something else.
func play_death() -> bool:
	return _play(ANIM_DEATH, false, true)


func _play(animation: StringName, only_if_changed: bool, fit_death: bool = false) -> bool:
	if _player == null or not _player.has_animation(animation):
		return false
	if _current == ANIM_DEATH:
		return true
	if only_if_changed and _current == animation:
		return true
	_current = animation
	var speed: float = 1.0
	if fit_death:
		speed = maxf(1.0, _player.get_animation(animation).length / DEATH_SECONDS)
	_player.play(animation, BLEND_TIME, speed)
	return true


func _on_animation_finished(finished: StringName) -> void:
	if finished == ANIM_ATTACK and _current == ANIM_ATTACK:
		play_idle()
