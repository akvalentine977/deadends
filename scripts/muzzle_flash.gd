class_name MuzzleFlash
extends Node3D
## MuzzleFlash -- the brief flash of a shot: a bright star and a short light.
##
## Purpose: one flash per shot. The star is two crossed quads (one facing the
## shooter, one along the barrel) with a procedural star texture, drawn
## additive and unshaded, for about 0.05 s with a random roll and size each
## shot. The light is a warm OmniLight3D of short range for about 0.06 s, which
## lights the gun and the walls nearby. With `light_only` set there is no star:
## that is what the other players' copies of a shooter show.
## Side effects: adds a light and (unless light_only) two meshes as children
## once, at _ready, and shows/hides them. No physics, no network, no files.
## Scope: looks only, owner and remote alike; never created headless.
## Use: add as a child, set its transform (-Z along the barrel), call flash().

## Seconds the star shows, and the light.
const STAR_SECONDS: float = 0.05
const LIGHT_SECONDS: float = 0.06
## Star size (side of the front quad, metres) is random between these.
const STAR_SIZE_MIN: float = 0.14
const STAR_SIZE_MAX: float = 0.22
## The side quad (along the barrel) is this much longer than the front one is
## wide, and this much narrower, and starts this fraction of its length ahead
## of the muzzle.
const SIDE_LENGTH_RATIO: float = 1.8
const SIDE_WIDTH_RATIO: float = 0.45
const SIDE_FORWARD_FRACTION: float = 0.35
## Warm light: colour, strength, and range in metres.
const LIGHT_COLOR: Color = Color(1.0, 0.72, 0.38)
const LIGHT_ENERGY: float = 3.0
const LIGHT_RANGE: float = 4.5
## No shine from the flash light. The generated guns are fully metallic, so the
## light's highlights streaked the whole length of the gun (worst on the rifle,
## whose light is on most of the time in a burst); without them the light still
## brightens the walls, floor and zombies near the shot.
const LIGHT_SPECULAR: float = 0.0
## The star texture's side in pixels, and how sharp its four long arms are
## (higher = thinner), and the glow of its core (higher = smaller).
const TEXTURE_SIDE: int = 64
const ARM_SHARPNESS: float = 18.0
const CORE_SHARPNESS: float = 9.0
## How strong the shorter diagonal arms are against the long ones (0..1).
const DIAGONAL_STRENGTH: float = 0.45

## False: show only the light (the remote copies' flash).
var light_only: bool = false
## How big this flash is, as a multiple of the pistol's (1.0): the star's size
## and the light's strength (WeaponData.flash_scale). Takes effect at the next flash().
var strength: float = 1.0

var _light: OmniLight3D = null
var _front: MeshInstance3D = null
var _side: MeshInstance3D = null
var _star_left: float = 0.0
var _light_left: float = 0.0
var _rng := RandomNumberGenerator.new()

## Shared by every flash: built once.
static var _texture: ImageTexture = null
static var _material: StandardMaterial3D = null


func _ready() -> void:
	_rng.randomize()
	_light = OmniLight3D.new()
	_light.light_color = LIGHT_COLOR
	_light.light_energy = LIGHT_ENERGY
	_light.omni_range = LIGHT_RANGE
	_light.light_specular = LIGHT_SPECULAR
	_light.shadow_enabled = false
	_light.visible = false
	add_child(_light)
	if not light_only:
		_front = _make_quad()
		_side = _make_quad()
		# The side quad lies along the barrel: turned a quarter turn about Y.
		_side.rotation.y = PI * 0.5
		add_child(_front)
		add_child(_side)
	set_process(false)


## Flashes now: a new roll and size, and the timers start again.
func flash() -> void:
	if _light == null:
		return
	if _front != null:
		var size: float = _rng.randf_range(STAR_SIZE_MIN, STAR_SIZE_MAX) * strength
		_front.rotation.z = _rng.randf() * TAU
		(_front.mesh as QuadMesh).size = Vector2(size, size)
		var length: float = size * SIDE_LENGTH_RATIO
		(_side.mesh as QuadMesh).size = Vector2(length, size * SIDE_WIDTH_RATIO)
		# After the quarter turn about Y the quad's X runs along the barrel.
		_side.position = Vector3(0.0, 0.0, -length * SIDE_FORWARD_FRACTION)
		_front.visible = true
		_side.visible = true
		_star_left = STAR_SECONDS
	_light.light_energy = LIGHT_ENERGY * strength
	_light.visible = true
	_light_left = LIGHT_SECONDS
	set_process(true)


## True while the star or the light is still showing.
func is_active() -> bool:
	return _star_left > 0.0 or _light_left > 0.0


func _process(delta: float) -> void:
	_star_left -= delta
	_light_left -= delta
	if _star_left <= 0.0 and _front != null:
		_front.visible = false
		_side.visible = false
	if _light_left <= 0.0:
		_light.visible = false
	if not is_active():
		set_process(false)


func _make_quad() -> MeshInstance3D:
	var quad := MeshInstance3D.new()
	quad.mesh = QuadMesh.new()
	quad.material_override = _shared_material()
	quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	quad.visible = false
	return quad


static func _shared_material() -> StandardMaterial3D:
	if _material == null:
		_material = StandardMaterial3D.new()
		_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		_material.cull_mode = BaseMaterial3D.CULL_DISABLED
		_material.albedo_texture = star_texture()
	return _material


## A glowing core with four long thin arms and four shorter diagonal ones, on
## black (which adds nothing when drawn additively). Built once and shared.
static func star_texture() -> ImageTexture:
	if _texture != null:
		return _texture
	var image := Image.create(TEXTURE_SIDE, TEXTURE_SIDE, false, Image.FORMAT_RGBA8)
	var half: float = TEXTURE_SIDE * 0.5
	for y in TEXTURE_SIDE:
		for x in TEXTURE_SIDE:
			var at := Vector2((x + 0.5 - half) / half, (y + 0.5 - half) / half)
			var radius: float = at.length()
			var angle: float = at.angle()
			var fade: float = clampf(1.0 - radius, 0.0, 1.0)
			var core: float = exp(-radius * radius * CORE_SHARPNESS)
			var arms: float = pow(absf(cos(angle * 2.0)), ARM_SHARPNESS) * fade
			var diagonals: float = pow(absf(sin(angle * 2.0)), ARM_SHARPNESS) * fade * fade * DIAGONAL_STRENGTH
			var value: float = clampf(core + arms + diagonals, 0.0, 1.0)
			image.set_pixel(x, y, Color(value, value * 0.85, value * 0.55, value))
	_texture = ImageTexture.create_from_image(image)
	return _texture
