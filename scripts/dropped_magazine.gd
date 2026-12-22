class_name DroppedMagazine
extends Node3D
## DroppedMagazine -- the old magazine of a reload, falling to the floor and staying there.
##
## Purpose: a copy of the gun's magazine mesh, let go with the gun's motion and
## the player's velocity. It falls under gravity, spinning a little, onto the
## real surface below it (a ray straight down on the world layer; the player's
## foot height when nothing is hit), bounces once, and settles lying on its side
## (its long axis horizontal, its thin axis up) with a random heading. It then
## stops processing and stays until clear_all() is called.
## Moved by code, not by the physics engine: no body, no collision in flight
## (like EjectedShell), and it is never below the surface it lands on.
## Side effects: joins the group GROUP; one ray cast per physics frame while it
## moves. Owner's machine only, looks only: never created headless, never sent
## over the network. Unlike the held gun it casts a shadow, being a world object.
## Lifetime: until the end of the map section. Main calls clear_all() when a
## section's map is torn down (_load_section_here) and when a round restarts
## (_round_restarted). MAX_DROPPED_MAGAZINES can cap the count later.
## Scope: add as a child of the level, call build_from() and then launch().

## The group every dropped magazine is in.
const GROUP: StringName = &"dropped_magazines"
## Most magazines kept at once; the oldest is freed first. 0 = no cap (the
## operator's choice for now; set a number here if it ever costs frames).
const MAX_DROPPED_MAGAZINES: int = 0
## World physics layer (bit value 1 = layer 1) the landing ray looks for.
const WORLD_MASK: int = 1
## The ray starts this far above the magazine's centre and reaches this far down, metres.
const RAY_LIFT: float = 0.15
const RAY_DEPTH: float = 60.0
## How fast it may tumble when let go, radians per second about each axis.
const DROP_SPIN: float = 3.0
## First impact: the share of the fall speed that comes back as a bounce, the
## share of the sideways speed and of the spin that survive, and the slowest
## impact (m/s) that still bounces.
const BOUNCE_RESTITUTION: float = 0.28
const BOUNCE_SLIDE_KEEP: float = 0.45
const BOUNCE_SPIN_KEEP: float = 0.5
const MIN_BOUNCE_SPEED: float = 0.8
## After the bounce lands it turns flat in this many seconds, while its sideways
## speed dies away at SLIDE_DAMPING (1/s).
const SETTLE_SECONDS: float = 0.22
const SLIDE_DAMPING: float = 12.0
## Longest frame time integrated (a hitch must not throw it through the floor).
const MAX_FRAME: float = 0.05
## Gravity in m/s^2 when the project setting cannot be read.
const FALLBACK_GRAVITY: float = 9.8

enum State { FALLING, SETTLING, RESTING }

var velocity: Vector3 = Vector3.ZERO
## Spin in radians per second about the world's axes.
var spin: Vector3 = Vector3.ZERO
## Height of the surface under it, as last found.
var surface_y: float = 0.0

var _state: State = State.FALLING
var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity", FALLBACK_GRAVITY)
var _rng := RandomNumberGenerator.new()
## Half the size of the mesh's box along the mesh's own X, Y, Z, in metres.
var _half: Vector3 = Vector3.ZERO
## Index of the long axis and of the thin axis (the third is the other one).
var _long: int = 1
var _thin: int = 2
var _fallback_y: float = 0.0
var _bounced: bool = false
var _quat: Quaternion = Quaternion.IDENTITY
var _settle_age: float = 0.0
var _settle_from: Quaternion = Quaternion.IDENTITY
var _settle_to: Quaternion = Quaternion.IDENTITY


## Frees every dropped magazine now (they leave the group at once, the nodes at
## the end of the frame). The hook for the end of a map section and for a round restart.
static func clear_all(tree: SceneTree) -> void:
	for node: Node in tree.get_nodes_in_group(GROUP):
		node.remove_from_group(GROUP)
		node.queue_free()


## How many dropped magazines exist.
static func count(tree: SceneTree) -> int:
	return tree.get_nodes_in_group(GROUP).size()


func _ready() -> void:
	top_level = true
	_rng.randomize()
	add_to_group(GROUP)
	if MAX_DROPPED_MAGAZINES > 0:
		var all: Array[Node] = get_tree().get_nodes_in_group(GROUP)
		while all.size() > MAX_DROPPED_MAGAZINES:
			var oldest: Node = all.pop_front()
			oldest.remove_from_group(GROUP)
			oldest.queue_free()


## Copies `source`'s mesh at its place in the world (this node and the source
## must be in the tree). The copy casts shadows. False when there is no mesh.
func build_from(source: MeshInstance3D) -> bool:
	if source == null or source.mesh == null:
		return false
	var world: Transform3D = source.global_transform
	var scale_in_world: Vector3 = world.basis.get_scale().abs()
	var box: AABB = source.get_aabb()
	_half = box.size * scale_in_world * 0.5
	_long = _half.max_axis_index()
	_thin = 0 if _long != 0 else 1
	for axis: int in 3:
		if axis != _long and _half[axis] < _half[_thin]:
			_thin = axis
	var copy := MeshInstance3D.new()
	copy.mesh = source.mesh
	copy.material_override = source.material_override
	for surface: int in source.mesh.get_surface_count():
		copy.set_surface_override_material(surface, source.get_surface_override_material(surface))
	copy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	# This node is the middle of the mesh's box and carries no scale.
	var middle: Vector3 = box.get_center()
	copy.transform = Transform3D(Basis.from_scale(scale_in_world), -(scale_in_world * middle))
	add_child(copy)
	_quat = world.basis.orthonormalized().get_rotation_quaternion()
	global_transform = Transform3D(Basis(_quat), world * middle)
	return true


## Lets it go with `start_velocity` (m/s, world) and a random spin; `lies_at` is
## the height it lies at when nothing is found below it (the player's feet).
func launch(start_velocity: Vector3, lies_at: float) -> void:
	velocity = start_velocity
	spin = Vector3(_rng.randf_range(-1.0, 1.0), _rng.randf_range(-1.0, 1.0), _rng.randf_range(-1.0, 1.0)) * DROP_SPIN
	_fallback_y = lies_at
	surface_y = lies_at
	_find_surface()


## True once it lies still.
func is_resting() -> bool:
	return _state == State.RESTING


func _physics_process(_delta: float) -> void:
	_find_surface()


## One ray straight down from just above the magazine on the world layer.
func _find_surface() -> void:
	if not is_inside_tree():
		return
	var from: Vector3 = global_position + Vector3.UP * RAY_LIFT
	var query := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * RAY_DEPTH, WORLD_MASK)
	var hit: Dictionary = get_world_3d().direct_space_state.intersect_ray(query)
	surface_y = (hit["position"] as Vector3).y if not hit.is_empty() else _fallback_y


func _process(delta: float) -> void:
	var step: float = minf(delta, MAX_FRAME)
	if step <= 0.0 or _state == State.RESTING:
		return
	var at: Vector3 = global_position
	if _state == State.FALLING:
		velocity.y -= _gravity * step
		at += velocity * step
		if spin != Vector3.ZERO:
			_quat = (Quaternion(spin.normalized(), spin.length() * step) * _quat).normalized()
		var height: float = _support_height(_quat)
		if at.y - height <= surface_y:
			at.y = surface_y + height
			_land()
	else:
		_settle_age += step
		var k: float = clampf(_settle_age / SETTLE_SECONDS, 0.0, 1.0)
		_quat = _settle_from.slerp(_settle_to, smoothstep(0.0, 1.0, k))
		velocity.x *= exp(-SLIDE_DAMPING * step)
		velocity.z *= exp(-SLIDE_DAMPING * step)
		at += Vector3(velocity.x, 0.0, velocity.z) * step
		at.y = surface_y + _support_height(_quat)
		if k >= 1.0:
			_quat = _settle_to
			at.y = surface_y + _half[_thin]
			_state = State.RESTING
			velocity = Vector3.ZERO
			spin = Vector3.ZERO
			set_process(false)
			set_physics_process(false)
	global_transform = Transform3D(Basis(_quat), at)


## It touched the surface: bounce once if the impact is hard enough, else settle.
func _land() -> void:
	var impact: float = -velocity.y
	if not _bounced and impact > MIN_BOUNCE_SPEED:
		_bounced = true
		velocity = Vector3(velocity.x * BOUNCE_SLIDE_KEEP, impact * BOUNCE_RESTITUTION, velocity.z * BOUNCE_SLIDE_KEEP)
		spin *= BOUNCE_SPIN_KEEP
		return
	velocity.y = 0.0
	_state = State.SETTLING
	_settle_age = 0.0
	_settle_from = _quat
	_settle_to = _lying_rotation()


## How high the lowest corner of the box is below its centre, for rotation `q`.
func _support_height(q: Quaternion) -> float:
	var basis := Basis(q)
	return absf(basis.x.y) * _half.x + absf(basis.y.y) * _half.y + absf(basis.z.y) * _half.z


## The lying rotation closest to the current one: thin axis up (or down), long
## axis horizontal, along a random heading (or its opposite).
func _lying_rotation() -> Quaternion:
	var heading: Vector3 = Basis(Vector3.UP, _rng.randf_range(0.0, TAU)) * Vector3.RIGHT
	var best: Quaternion = _quat
	var best_angle: float = INF
	for along: float in [1.0, -1.0]:
		for up: float in [1.0, -1.0]:
			var columns: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
			var third: int = 3 - _long - _thin
			columns[_long] = heading * along
			columns[_thin] = Vector3.UP * up
			columns[third] = columns[_long].cross(columns[_thin])
			var candidate_basis := Basis(columns[0], columns[1], columns[2])
			if candidate_basis.determinant() < 0.0:
				columns[third] = -columns[third]
				candidate_basis = Basis(columns[0], columns[1], columns[2])
			var candidate: Quaternion = candidate_basis.get_rotation_quaternion()
			var angle: float = candidate.angle_to(_quat)
			if angle < best_angle:
				best_angle = angle
				best = candidate
	return best
