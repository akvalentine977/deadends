class_name Zombie
extends CharacterBody3D
## Zombie -- a capsule enemy that chases the nearest living player and hits it.
##
## Purpose: walks to its target round obstacles, following a path from the
## level's navmesh (scripts/level_nav.gd) and walking straight when there is
## none; stops at `attack_range` and damages the target on a timer; dies when
## its Health node dies. A downed player (scripts/health.gd) is still a target,
## counted a little further away than he is, so a standing one about as near
## is chased first (_find_nearest_player).
## Networking: the host runs the real zombie. Other machines hold a "puppet"
## copy (`is_puppet`) that only glides toward the positions the host sends; its
## death arrives through its Health node like any other health change.
## Side effects: moves its own body; calls Health.apply_damage() on its target;
## joins group "zombies" (leaves it on death); on death zeroes its collision
## layer and mask and frees itself after `corpse_time` seconds. Looks: with a
## window it adds the model from MODEL_SCENE_PATH (and frees the grey capsule
## Body), tells it walk / attack / idle / death, and lights it white for 0.1 s
## when hit; headless it keeps the capsule, tints the capsule's own material for
## 0.1 s and tips it over with a Tween on death.
## Shoved: push_back() (host) slides it away for PUSH_TIME and leaves it
## staggered, neither walking nor hitting, until the stagger runs out; its
## wind-up starts again. The puppets follow through the positions sent.
## Scope: zombies do not steer round each other, they only bump; one attack
## type, no sound. The model is reached only through the four play_* calls of
## the scene at MODEL_SCENE_PATH, so replacing the model touches no code here.

## Emitted once, when this zombie's Health dies.
signal killed(zombie: Zombie)

@export var move_speed: float = 3.2
@export var attack_damage: float = 10.0
## Horizontal distance (metres, origin to origin) within which it attacks.
@export var attack_range: float = 1.3
## Seconds between attacks once it is attacking.
@export var attack_interval: float = 1.0
## Radians per second it can turn toward its target.
@export var turn_speed: float = 8.0
## Seconds between re-picking the nearest player.
@export var retarget_interval: float = 0.5
## Seconds the corpse stays before it is freed.
@export var corpse_time: float = 0.6
## Seconds between asking for a fresh path to the target.
@export var repath_interval: float = 0.4

## The zombie's look: replace this scene to change the model. It must offer
## play_walk(), play_attack(), play_idle() and play_death() (see
## scripts/zombie_model.gd), stand with its feet at the origin and face -Z.
const MODEL_SCENE_PATH: String = "res://scenes/models/zombie_model.tscn"

## A path corner counts as reached within this many metres.
const CORNER_REACHED: float = 0.35

## Seconds of wind-up before the first attack after coming into range.
const WINDUP_TIME: float = 0.4
## Seconds a shove's slide lasts (the distance is covered in this time).
const PUSH_TIME: float = 0.25
## Seconds the hit tint lasts.
const FLASH_TIME: float = 0.1

## The player being chased, or null.
var target: Node3D = null
## True on machines other than the host: this copy does no thinking and no
## physics, it only glides toward the position the host last sent. Set before
## the node enters the scene.
var is_puppet: bool = false

## Puppets only: the last position and facing received from the host.
var _net_position: Vector3 = Vector3.ZERO
var _net_yaw: float = 0.0

var _dead: bool = false
## Counts down while in range; the attack lands at zero. Set to the wind-up
## whenever the zombie is out of range or has no target.
var _attack_timer: float = WINDUP_TIME
var _retarget_timer: float = 0.0
## Corner points of the current path to the target; empty means walk straight.
var _path: PackedVector3Array = PackedVector3Array()
## The corner in `_path` being walked to.
var _path_index: int = 0
var _repath_timer: float = 0.0
var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")
var _material: StandardMaterial3D = null
var _base_color: Color = Color.WHITE
var _flash_tween: Tween = null
## The model scene instance, or null (headless, or no model).
var _model: Node3D = null
## Material laid over every mesh of the model while it flashes.
var _flash_overlay: StandardMaterial3D = null
## True once this swing's attack animation has been started.
var _swing_started: bool = false
## Shoved: seconds of slide and of stagger left, and the slide's velocity.
var _push_left: float = 0.0
var _stagger_left: float = 0.0
var _push_velocity: Vector3 = Vector3.ZERO

@onready var _body: MeshInstance3D = $Body
@onready var _health: Health = $Health


func _ready() -> void:
	add_to_group("zombies")
	# Spread the path requests of a horde over time instead of one step.
	_repath_timer = randf() * repath_interval
	_net_position = position
	_net_yaw = rotation.y
	# The mesh and its material come from the shared scene resource; give this
	# zombie its own copy so a hit tint stays on this zombie.
	var shared: StandardMaterial3D = _body.mesh.surface_get_material(0) as StandardMaterial3D
	if shared != null:
		_material = shared.duplicate() as StandardMaterial3D
		_body.material_override = _material
		_base_color = _material.albedo_color
	_health.damaged.connect(_on_damaged)
	_health.died.connect(_on_died)
	_add_model()


func is_alive() -> bool:
	return not _dead and not _health.is_dead


## Puppets only: where the host says this zombie is now.
func set_network_state(at: Vector3, yaw: float) -> void:
	_net_position = at
	_net_yaw = yaw


func _physics_process(delta: float) -> void:
	if _dead:
		return
	if is_puppet:
		var before: Vector3 = position
		# 15 per second closes most of the gap between two host updates.
		var weight: float = 1.0 - exp(-15.0 * delta)
		if position.distance_to(_net_position) > 4.0:
			position = _net_position
		else:
			position = position.lerp(_net_position, weight)
		rotation.y = lerp_angle(rotation.y, _net_yaw, weight)
		# A puppet is not told what the host's zombie is doing: it walks when it moves.
		_show_moving(position.distance_to(before) > 0.4 * move_speed * delta)
		return
	if not is_on_floor():
		velocity.y -= _gravity * delta

	if _stagger_left > 0.0:
		# Shoved: slide back, then stand a moment. No chasing and no blow.
		_stagger_left -= delta
		_push_left -= delta
		velocity.x = _push_velocity.x if _push_left > 0.0 else 0.0
		velocity.z = _push_velocity.z if _push_left > 0.0 else 0.0
		_show_moving(false)
		move_and_slide()
		return

	_retarget_timer -= delta
	if target == null or not _is_target_alive() or _retarget_timer <= 0.0:
		_retarget_timer = retarget_interval
		target = _find_nearest_player()

	if target == null:
		velocity.x = 0.0
		velocity.z = 0.0
		_attack_timer = WINDUP_TIME
		_path = PackedVector3Array()
		_swing_started = false
		_show_moving(false)
	else:
		var to_target: Vector3 = target.global_position - global_position
		to_target.y = 0.0
		var distance: float = to_target.length()
		# In reach, but with a closed safe-room door between: keep pressing
		# toward the target, and hit nothing.
		if distance > attack_range or _door_between(target.global_position):
			var heading: Vector3 = _heading(to_target, delta)
			_turn_toward(heading, delta)
			var step: Vector3 = heading.normalized() * move_speed
			velocity.x = step.x
			velocity.z = step.z
			_attack_timer = WINDUP_TIME
			_swing_started = false
			_show_moving(true)
		else:
			if distance > 0.001:
				_turn_toward(to_target, delta)
			velocity.x = 0.0
			velocity.z = 0.0
			_attack_timer -= delta
			# The wind-up is the swing: the attack animation starts when the
			# last WINDUP_TIME seconds before a hit begin.
			if not _swing_started and _attack_timer <= WINDUP_TIME:
				_swing_started = true
				if _model != null:
					_model.call("play_attack")
			if _attack_timer <= 0.0:
				_attack_timer = attack_interval
				_swing_started = false
				_attack()
	move_and_slide()


## The flat direction to walk in right now: toward the next corner of the path
## round the obstacles, or straight at the target (`to_target`) when there is
## no navmesh, no path, or the path's corners are all behind it. The path is
## asked for again every `repath_interval` seconds because the target moves.
func _heading(to_target: Vector3, delta: float) -> Vector3:
	_repath_timer -= delta
	if _repath_timer <= 0.0:
		_repath_timer = repath_interval
		_path = LevelNav.path(self, global_position, target.global_position)
		# Point 0 is where the zombie stands.
		_path_index = 1
	while _path_index < _path.size():
		var to_corner: Vector3 = _path[_path_index] - global_position
		to_corner.y = 0.0
		if to_corner.length() > CORNER_REACHED:
			return to_corner
		_path_index += 1
	return to_target


## Host: shoves this zombie `distance` metres along the flat `direction`
## (walls and other bodies may stop it short) and staggers it for `stagger`
## seconds, counted from now: it does not walk or hit until then, and its
## wind-up starts again. Does nothing to a dead zombie or a puppet.
func push_back(direction: Vector3, distance: float, stagger: float) -> void:
	if _dead or is_puppet:
		return
	var flat := Vector3(direction.x, 0.0, direction.z)
	if flat.length() < 0.001:
		return
	_push_velocity = flat.normalized() * (distance / PUSH_TIME)
	_push_left = PUSH_TIME
	_stagger_left = maxf(stagger, PUSH_TIME)
	_attack_timer = WINDUP_TIME
	_swing_started = false


## True while a shove's stagger lasts.
func is_staggered() -> bool:
	return _stagger_left > 0.0


func _is_target_alive() -> bool:
	if not is_instance_valid(target):
		return false
	return target.has_method("is_alive") and target.call("is_alive")


## True when a closed safe-room door is between this zombie and `at`.
func _door_between(at: Vector3) -> bool:
	for node: Node in get_tree().get_nodes_in_group(SafeRoom.GROUP):
		var room := node as SafeRoom
		if room != null and room.blocks(global_position, at):
			return true
	return false


## The living player to chase, or null: the nearest by straight-line
## distance, a downed player counted DownRules.zombie_prefers_standing_by
## metres further away than he is. So a standing player about as near (or
## beside the downed one) is chosen, and a downed one is still chased when
## nobody standing is near: being down is never safe.
func _find_nearest_player() -> Node3D:
	var best: Node3D = null
	var best_distance: float = INF
	for node: Node in get_tree().get_nodes_in_group("players"):
		var player := node as Node3D
		if player == null or not player.has_method("is_alive") or not player.call("is_alive"):
			continue
		var distance: float = global_position.distance_to(player.global_position)
		var one := player as Player
		if one != null and one.is_down():
			distance += DownRules.current().zombie_prefers_standing_by
		if distance < best_distance:
			best_distance = distance
			best = player
	return best


## Turns about the vertical axis only, at most turn_speed * delta radians.
func _turn_toward(flat_direction: Vector3, delta: float) -> void:
	var wanted: float = atan2(-flat_direction.x, -flat_direction.z)
	var difference: float = angle_difference(rotation.y, wanted)
	var limit: float = turn_speed * delta
	rotation.y += clampf(difference, -limit, limit)


func _attack() -> void:
	if _dead:
		return
	var health: Health = Health.find_on(target)
	if health != null:
		health.apply_damage(attack_damage, self, Health.KIND_MELEE)


func _on_damaged(_amount: float, _source: Node) -> void:
	if _flash_tween != null:
		_flash_tween.kill()
	if _material != null:
		_material.albedo_color = _base_color.lightened(0.5)
	_set_model_flash(true)
	_flash_tween = create_tween()
	_flash_tween.tween_interval(FLASH_TIME)
	_flash_tween.tween_callback(_end_flash)


func _on_died(_source: Node) -> void:
	if _dead:
		return
	_dead = true
	remove_from_group("zombies")
	collision_layer = 0
	collision_mask = 0
	velocity = Vector3.ZERO
	set_physics_process(false)
	killed.emit(self)
	# With a model that has a death animation it does the falling; without one
	# (headless, or a model with no such animation) the whole body tips over.
	if _model == null or not _model.call("play_death"):
		var tween: Tween = create_tween()
		tween.tween_property(self, "rotation:x", deg_to_rad(90.0), 0.3)
	# process_always false: the corpse timer stops while the game is paused.
	get_tree().create_timer(corpse_time, false).timeout.connect(queue_free)


# --- Looks -------------------------------------------------------------------

## Adds the model scene in place of the capsule. Not done headless (there is no
## renderer to load it for).
func _add_model() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var scene: PackedScene = load(MODEL_SCENE_PATH) as PackedScene
	if scene == null:
		return
	_model = scene.instantiate() as Node3D
	_model.name = "Model"
	add_child(_model)
	_body.queue_free()


## Walk while moving, stand while not. Does nothing without a model.
func _show_moving(moving: bool) -> void:
	if _model == null:
		return
	_model.call("play_walk" if moving else "play_idle")


## Lays a white film over every mesh of the model (or takes it off).
func _set_model_flash(on: bool) -> void:
	if _model == null:
		return
	if _flash_overlay == null:
		_flash_overlay = StandardMaterial3D.new()
		_flash_overlay.albedo_color = Color(1.0, 1.0, 1.0, 0.55)
		_flash_overlay.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_flash_overlay.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	for node: Node in _model.find_children("*", "MeshInstance3D", true, false):
		(node as MeshInstance3D).material_overlay = _flash_overlay if on else null


func _end_flash() -> void:
	if _material != null:
		_material.albedo_color = _base_color
	_set_model_flash(false)
