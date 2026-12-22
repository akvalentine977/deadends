class_name Weapon
extends Node3D
## Weapon -- fires a gun described by a WeaponData resource.
##
## Purpose: tracks ammunition, fire rate and reloading, and resolves each shot
## as an instant ray ("hitscan": the bullet has no travel time) from this node's
## position along its forward direction.
## Side effects: calls Health.request_damage() on whatever the ray hits (the
## host then applies it), and emits signals. It reads no input itself: the
## owner (player or bot) calls try_fire() and start_reload(), so the same code
## serves both. Ammunition is counted on the shooter's own machine only.
## Scope: no recoil here (the owner's view does that, scripts/gun_view.gd), no
## projectile weapons, no sound yet.

## Physics layers a shot can hit: world (layer 1), zombies (layer 3) and
## barricades (layer 4), as a bit mask: 0b1101. Players (layer 2) are not hit.
const HIT_MASK: int = 0b1101

## Emitted for every pellet: where it started, where it ended, and what it hit
## (null for a miss). Used for the shot's network message and tests.
signal shot_fired(from: Vector3, to: Vector3, hit: Object)
## Emitted when the magazine or reserve count changes.
signal ammo_changed(in_magazine: int, in_reserve: int)
signal reload_started(duration: float)
signal reload_finished
## Emitted when the trigger is pulled on an empty magazine and no reload can
## start (nothing in reserve): the "click" of an empty gun. At most once per
## fire interval, so a trigger held or buffered for a moment is not a burst.
signal dry_fired

@export var data: WeaponData

var in_magazine: int = 0
var in_reserve: int = 0
var is_reloading: bool = false

## Seconds until the next shot is allowed.
var _cooldown: float = 0.0
## Seconds of reload left.
var _reload_left: float = 0.0
## Bodies a shot must pass through, normally the shooter itself.
var _excluded: Array[RID] = []
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	if data == null:
		push_error("Weapon has no WeaponData assigned")
		return
	in_magazine = data.magazine_size
	in_reserve = data.starting_reserve
	ammo_changed.emit(in_magazine, in_reserve)


## Stops shots from hitting `body` (the shooter's own collision body).
func exclude_body(body: CollisionObject3D) -> void:
	_excluded.append(body.get_rid())


func _physics_process(delta: float) -> void:
	if _cooldown > 0.0:
		_cooldown -= delta
	if is_reloading:
		_reload_left -= delta
		if _reload_left <= 0.0:
			_finish_reload()


## True when a shot would go off right now.
func can_fire() -> bool:
	return data != null and not is_reloading and _cooldown <= 0.0 and in_magazine > 0


## Fires one shot if allowed. Returns true if a shot went off. With an empty
## magazine it starts a reload instead and returns false; if no reload can start
## (reserve empty) it emits dry_fired and returns false.
func try_fire() -> bool:
	if data == null or is_reloading or _cooldown > 0.0:
		return false
	if in_magazine <= 0:
		if not start_reload():
			dry_fired.emit()
			# Pace the click like a shot, so a held trigger is not one click per frame.
			_cooldown = data.fire_interval
		return false
	in_magazine -= 1
	_cooldown = data.fire_interval
	ammo_changed.emit(in_magazine, in_reserve)
	for i in data.pellets:
		_fire_pellet()
	return true


## Begins a reload if there is room in the magazine and rounds in reserve.
func start_reload() -> bool:
	if data == null or is_reloading:
		return false
	if in_magazine >= data.magazine_size or in_reserve == 0:
		return false
	is_reloading = true
	_reload_left = data.reload_time
	reload_started.emit(data.reload_time)
	return true


func _finish_reload() -> void:
	is_reloading = false
	var wanted: int = data.magazine_size - in_magazine
	# A reserve below zero never runs out (see WeaponData.starting_reserve).
	var moved: int = wanted if in_reserve < 0 else mini(wanted, in_reserve)
	in_magazine += moved
	if in_reserve > 0:
		in_reserve -= moved
	ammo_changed.emit(in_magazine, in_reserve)
	reload_finished.emit()


## Back to a full magazine and the starting reserve, for a new round.
func refill() -> void:
	if data == null:
		return
	var was_reloading: bool = is_reloading
	is_reloading = false
	_cooldown = 0.0
	in_magazine = data.magazine_size
	in_reserve = data.starting_reserve
	ammo_changed.emit(in_magazine, in_reserve)
	if was_reloading:
		reload_finished.emit()


## Casts one ray forward (with random spread) and damages what it hits.
func _fire_pellet() -> void:
	var origin: Vector3 = global_position
	var direction: Vector3 = _spread_direction()
	var target: Vector3 = origin + direction * data.max_range
	var query := PhysicsRayQueryParameters3D.create(origin, target, HIT_MASK, _excluded)
	var result: Dictionary = get_world_3d().direct_space_state.intersect_ray(query)
	if result.is_empty():
		shot_fired.emit(origin, target, null)
		return
	var collider: Object = result["collider"]
	var health: Health = Health.find_on(collider as Node)
	if health != null:
		health.request_damage(data.damage, owner)
	shot_fired.emit(origin, result["position"], collider)


## Forward direction, tilted by a random angle inside the spread cone.
func _spread_direction() -> Vector3:
	var forward: Vector3 = -global_transform.basis.z
	if data.spread_degrees <= 0.0:
		return forward
	var angle: float = deg_to_rad(data.spread_degrees) * sqrt(_rng.randf())
	var around: float = _rng.randf() * TAU
	var right: Vector3 = global_transform.basis.x
	var tilted: Vector3 = forward.rotated(right, angle)
	return tilted.rotated(forward, around).normalized()
