class_name EjectedShell
extends Node3D
## EjectedShell -- one spent brass case flying out of the gun.
##
## Purpose: a small brass cylinder (a 9 mm case: 19 mm long, 10 mm across, real
## size) that is thrown with a velocity and a spin, falls under gravity for
## about 0.8 s and frees itself. It is moved by code, not by the physics
## engine: no body, no collision, nothing the host or another player can feel.
## One stand-in for the floor: once it falls to `floor_y` it lies still there,
## so it does not sink through the ground before it is freed.
## Side effects: frees itself after LIFETIME seconds. Looks only; never
## created headless. Add it as a child, set top_level = true BEFORE launch() so
## it flies in the world and not with the camera it hangs under.

## Real size of a 9 mm case, metres.
const CASE_LENGTH: float = 0.019
const CASE_DIAMETER: float = 0.010
## Seconds until it is freed.
const LIFETIME: float = 0.8
## Gravity in m/s^2 (the project's own setting is used when it can be read).
const FALLBACK_GRAVITY: float = 9.8
const BRASS_COLOR: Color = Color(0.85, 0.62, 0.22)
const BRASS_METALLIC: float = 0.9
const BRASS_ROUGHNESS: float = 0.35
## Sides of the cylinder: a case is far too small to need more.
const RADIAL_SEGMENTS: int = 8

var velocity: Vector3 = Vector3.ZERO
## Spin in radians per second, about the world's axes.
var spin: Vector3 = Vector3.ZERO
## World height where it lies still (the shooter's feet).
var floor_y: float = -INF

var _age: float = 0.0
var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity", FALLBACK_GRAVITY)

static var _mesh: CylinderMesh = null


func _ready() -> void:
	var instance := MeshInstance3D.new()
	instance.mesh = _shared_mesh()
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(instance)


## Starts the flight from `at` (position and orientation) with the given
## velocity (m/s, world) and spin (rad/s). Call after adding to the tree.
func launch(at: Transform3D, start_velocity: Vector3, start_spin: Vector3, lies_at: float) -> void:
	global_transform = Transform3D(at.basis.orthonormalized(), at.origin)
	velocity = start_velocity
	spin = start_spin
	floor_y = lies_at


func _process(delta: float) -> void:
	_age += delta
	if _age >= LIFETIME:
		queue_free()
		return
	if velocity == Vector3.ZERO and spin == Vector3.ZERO:
		return
	velocity.y -= _gravity * delta
	var moved: Vector3 = global_position + velocity * delta
	var angle: float = spin.length() * delta
	if angle > 0.0:
		global_transform.basis = Basis(spin.normalized(), angle) * global_transform.basis
	if moved.y <= floor_y + CASE_DIAMETER * 0.5:
		moved.y = floor_y + CASE_DIAMETER * 0.5
		velocity = Vector3.ZERO
		spin = Vector3.ZERO
	global_position = moved


static func _shared_mesh() -> CylinderMesh:
	if _mesh == null:
		_mesh = CylinderMesh.new()
		_mesh.top_radius = CASE_DIAMETER * 0.5
		_mesh.bottom_radius = CASE_DIAMETER * 0.5
		_mesh.height = CASE_LENGTH
		_mesh.radial_segments = RADIAL_SEGMENTS
		_mesh.rings = 1
		var material := StandardMaterial3D.new()
		material.albedo_color = BRASS_COLOR
		material.metallic = BRASS_METALLIC
		material.roughness = BRASS_ROUGHNESS
		_mesh.material = material
	return _mesh
