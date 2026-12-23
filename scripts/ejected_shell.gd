class_name EjectedShell
extends Node3D
## EjectedShell -- one spent case flying out of the gun.
##
## Purpose: a small cylinder of one of four kinds, set with `kind` before it is
## added to the tree: a 9 mm brass case (19 mm long, 10 mm across, real size), a
## 12-gauge shotshell (70 mm long, 21 mm across: a red hull with a brass head
## on the back end) or a 5.56 mm rifle case (45 mm long, 9.6 mm across at the
## base: brass, bottlenecked, a body and a narrower neck) or a .308 rifle case
## (51 mm long, 12 mm across at the base: the same bottlenecked shape, larger). It is thrown with a velocity and a spin, falls under gravity for
## about 0.8 s and frees itself. It is moved by code, not by the physics
## engine: no body, no collision, nothing the host or another player can feel.
## One stand-in for the floor: once it falls to `floor_y` it lies still there,
## so it does not sink through the ground before it is freed.
## Side effects: frees itself after LIFETIME seconds. Looks only; never
## created headless. Add it as a child, set top_level = true BEFORE launch() so
## it flies in the world and not with the camera it hangs under.

## The kinds of case (WeaponData.casing is the same index).
enum Kind { BRASS_9MM, SHOTSHELL_12GA, BRASS_556, BRASS_308 }
## Real size of a 9 mm case, metres.
const CASE_LENGTH: float = 0.019
const CASE_DIAMETER: float = 0.010
## Real size of a 12-gauge shell, metres, and the length of its brass head.
const SHELL_LENGTH: float = 0.070
const SHELL_DIAMETER: float = 0.021
const SHELL_HEAD_LENGTH: float = 0.013
## The hull's colour and look (plastic, so not metallic).
const SHELL_HULL_COLOR: Color = Color(0.75, 0.08, 0.06)
const SHELL_HULL_ROUGHNESS: float = 0.55
## Real size of a 5.56 mm case, metres: 45 mm long, 9.6 mm across at the base
## (the body), then a neck 6.4 mm across. The body is BODY_LENGTH long, the
## shoulder (a short cone from the body's width to the neck's) SHOULDER_LENGTH,
## and the neck the rest of the 45 mm.
const RIFLE_CASE_LENGTH: float = 0.045
const RIFLE_CASE_DIAMETER: float = 0.0096
const RIFLE_NECK_DIAMETER: float = 0.0064
const RIFLE_BODY_LENGTH: float = 0.032
const RIFLE_SHOULDER_LENGTH: float = 0.005
## Real size of a .308 case, metres: 51 mm long, 12 mm across at the base (the
## body), a neck 8.6 mm across. Body, shoulder and neck as for the 5.56 mm case.
const RIFLE308_CASE_LENGTH: float = 0.051
const RIFLE308_CASE_DIAMETER: float = 0.012
const RIFLE308_NECK_DIAMETER: float = 0.0086
const RIFLE308_BODY_LENGTH: float = 0.036
const RIFLE308_SHOULDER_LENGTH: float = 0.007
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
## Which case this is. Set before add_child(); changing it later changes nothing.
var kind: Kind = Kind.BRASS_9MM

var _age: float = 0.0
var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity", FALLBACK_GRAVITY)

static var _mesh: CylinderMesh = null
static var _hull_mesh: CylinderMesh = null
static var _head_mesh: CylinderMesh = null
static var _rifle_parts: Array[CylinderMesh] = []
static var _rifle308_parts: Array[CylinderMesh] = []


func _ready() -> void:
	if kind == Kind.SHOTSHELL_12GA:
		_build_shotshell()
		return
	if kind == Kind.BRASS_556 or kind == Kind.BRASS_308:
		_build_rifle_case()
		return
	var instance := MeshInstance3D.new()
	instance.mesh = _shared_mesh()
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(instance)


## The diameter of this kind of case, metres (how high it lies above the floor).
func case_diameter() -> float:
	if kind == Kind.SHOTSHELL_12GA:
		return SHELL_DIAMETER
	if kind == Kind.BRASS_308:
		return RIFLE308_CASE_DIAMETER
	return RIFLE_CASE_DIAMETER if kind == Kind.BRASS_556 else CASE_DIAMETER


## The kind of case for WeaponData.casing (0 9 mm, 1 12 gauge, 2 5.56 mm, 3 .308; any
## other number is the 9 mm).
static func kind_for_casing(casing: int) -> Kind:
	match casing:
		1:
			return Kind.SHOTSHELL_12GA
		2:
			return Kind.BRASS_556
		3:
			return Kind.BRASS_308
	return Kind.BRASS_9MM


## A 5.56 mm or .308 case: the base (-Y end) at the bottom, then the body, the
## shoulder cone and the neck, three shared cylinders stacked along Y, centred on
## the middle of the whole case.
func _build_rifle_case() -> void:
	var big: bool = kind == Kind.BRASS_308
	var parts: Array[CylinderMesh] = _shared_rifle308_parts() if big else _shared_rifle_parts()
	var total: float = RIFLE308_CASE_LENGTH if big else RIFLE_CASE_LENGTH
	var body: float = RIFLE308_BODY_LENGTH if big else RIFLE_BODY_LENGTH
	var shoulder: float = RIFLE308_SHOULDER_LENGTH if big else RIFLE_SHOULDER_LENGTH
	var lengths: Array[float] = [body, shoulder, total - body - shoulder]
	var bottom: float = -total * 0.5
	for i in parts.size():
		var instance := MeshInstance3D.new()
		instance.mesh = parts[i]
		instance.position = Vector3(0.0, bottom + lengths[i] * 0.5, 0.0)
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(instance)
		bottom += lengths[i]


## A shotshell: the hull and, at one end (-Y of the cylinder), the brass head.
func _build_shotshell() -> void:
	var hull := MeshInstance3D.new()
	hull.mesh = _shared_shell_mesh(false)
	hull.position = Vector3(0.0, SHELL_HEAD_LENGTH * 0.5, 0.0)
	hull.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(hull)
	var head := MeshInstance3D.new()
	head.mesh = _shared_shell_mesh(true)
	head.position = Vector3(0.0, -(SHELL_LENGTH - SHELL_HEAD_LENGTH) * 0.5, 0.0)
	head.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(head)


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
	var rest_height: float = case_diameter() * 0.5
	if moved.y <= floor_y + rest_height:
		moved.y = floor_y + rest_height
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


## One part of the shotshell's mesh, built once and shared: the red hull, or
## (`head`) the brass head, as cylinders along Y.
static func _shared_shell_mesh(head: bool) -> CylinderMesh:
	if _hull_mesh == null:
		_hull_mesh = _make_shell_part(SHELL_LENGTH - SHELL_HEAD_LENGTH, SHELL_HULL_COLOR, 0.0, SHELL_HULL_ROUGHNESS)
		_head_mesh = _make_shell_part(SHELL_HEAD_LENGTH, BRASS_COLOR, BRASS_METALLIC, BRASS_ROUGHNESS)
	return _head_mesh if head else _hull_mesh


## The three parts of the 5.56 mm case (body, shoulder, neck), built once and shared.
static func _shared_rifle_parts() -> Array[CylinderMesh]:
	if _rifle_parts.is_empty():
		_rifle_parts = _make_bottleneck_parts(RIFLE_CASE_LENGTH, RIFLE_CASE_DIAMETER, RIFLE_NECK_DIAMETER, RIFLE_BODY_LENGTH, RIFLE_SHOULDER_LENGTH)
	return _rifle_parts


## The same for the .308 case.
static func _shared_rifle308_parts() -> Array[CylinderMesh]:
	if _rifle308_parts.is_empty():
		_rifle308_parts = _make_bottleneck_parts(RIFLE308_CASE_LENGTH, RIFLE308_CASE_DIAMETER, RIFLE308_NECK_DIAMETER, RIFLE308_BODY_LENGTH, RIFLE308_SHOULDER_LENGTH)
	return _rifle308_parts


## Body, shoulder cone and neck of a bottlenecked brass case, as three cylinders.
static func _make_bottleneck_parts(total: float, diameter: float, neck_diameter: float, body_length: float, shoulder_length: float) -> Array[CylinderMesh]:
	var parts: Array[CylinderMesh] = []
	var material := StandardMaterial3D.new()
	material.albedo_color = BRASS_COLOR
	material.metallic = BRASS_METALLIC
	material.roughness = BRASS_ROUGHNESS
	var neck_length: float = total - body_length - shoulder_length
	var sizes: Array[Array] = [
		[diameter, diameter, body_length],
		[neck_diameter, diameter, shoulder_length],
		[neck_diameter, neck_diameter, neck_length],
	]
	for size: Array in sizes:
		var mesh := CylinderMesh.new()
		mesh.top_radius = float(size[0]) * 0.5
		mesh.bottom_radius = float(size[1]) * 0.5
		mesh.height = float(size[2])
		mesh.radial_segments = RADIAL_SEGMENTS
		mesh.rings = 1
		mesh.material = material
		parts.append(mesh)
	return parts


static func _make_shell_part(length: float, color: Color, metallic: float, roughness: float) -> CylinderMesh:
	var mesh := CylinderMesh.new()
	mesh.top_radius = SHELL_DIAMETER * 0.5
	mesh.bottom_radius = SHELL_DIAMETER * 0.5
	mesh.height = length
	mesh.radial_segments = RADIAL_SEGMENTS
	mesh.rings = 1
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.metallic = metallic
	material.roughness = roughness
	mesh.material = material
	return mesh
