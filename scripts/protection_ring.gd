class_name ProtectionRing
extends MeshInstance3D
## ProtectionRing -- the stand-in look of the short protection after being
## helped up: a glowing flat ring round a player's feet.
##
## Purpose: shows, in the world (so a headset shows it the same way, and the
## player himself sees it round his own feet), that a player takes no damage
## for now (Player.is_protected, scripts/health.gd). It is shown while the
## player's `protection_changed` says true and hidden when it says false.
## The art side replaces it by hanging a real look on
## Player.protection_changed and leaving this out (Player._ready adds it).
## Networking: none. It only follows the signal, which every machine emits.
## Side effects: none beyond its own visibility. Player adds it only with a
## window: headless runs never make one.
## Scope: looks only, a plain shape.

## The ring's size (metres): the middle of its band from the feet's centre,
## and the band's half width; how high above the feet it floats; its colour
## (see-through) and how strongly it glows. A stand-in, cheap to change.
const RADIUS: float = 0.6
const BAND: float = 0.05
const HEIGHT: float = 0.05
const COLOR: Color = Color(0.45, 0.85, 1.0, 0.6)
const GLOW: float = 1.5


## Makes a ring, adds it to `player` and ties it to the player's
## protection_changed. Returns it.
static func attach(player: Player) -> ProtectionRing:
	var ring := ProtectionRing.new()
	ring.name = "ProtectionRing"
	player.add_child(ring)
	ring.visible = player.is_protected()
	player.protection_changed.connect(ring._on_protection_changed)
	return ring


func _init() -> void:
	var torus := TorusMesh.new()
	torus.inner_radius = RADIUS - BAND
	torus.outer_radius = RADIUS + BAND
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = COLOR
	material.emission_enabled = true
	material.emission = Color(COLOR.r, COLOR.g, COLOR.b)
	material.emission_energy_multiplier = GLOW
	torus.material = material
	mesh = torus
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	position = Vector3(0.0, HEIGHT, 0.0)
	visible = false


func _on_protection_changed(protected: bool) -> void:
	visible = protected
