class_name Barricade
extends StaticBody3D
## Barricade -- a wall of planks across a street that players shoot down.
##
## Purpose: blocks the way for players and for bullets until its Health runs
## out, then vanishes. Zombies ignore it: it sits on physics layer 4
## ("barricades"), which no zombie mask contains and the navmesh bake does not
## read, so zombies walk straight through and their paths ignore it.
## Looks: upright brown planks with gaps under 0.15 m, from a generator seeded
## by the caller, so every machine builds the same ones. The solid part is one
## box over the whole width, so a shot never slips through a gap. A hit flashes
## the planks, and they darken as health falls.
## Health: a child node named "Health", maximum = the pistol's damage x
## SHOTS_TO_DESTROY (read from PISTOL_DATA_PATH unless a damage is given).
## Side effects: at zero health collision and planks go at once, `destroyed` is
## emitted. restore() brings it all back. It adds the planks as children and
## a 0.08 s timer per hit; nothing else, no files.
## Networking: only the host changes Health (see health.gd). Every machine
## builds its own copy at the same path (City/Barricade<n>), and the signals of
## Health drive the looks, so a health value that arrives from the host
## breaks or darkens the copy as well. A client's own shots do not reach the
## host yet: CHUNK 2 in _on_client_hit().
## Scope: one kind of barricade, bullets only for now (Health.accepts is
## empty); no burning or blowing up yet.

## Emitted once when health first reaches zero.
signal destroyed

## Layer 4 as a bit mask (the 4th bit).
const LAYER_BIT: int = 8
## Pistol shots that take it down.
const SHOTS_TO_DESTROY: int = 18
const PISTOL_DATA_PATH: String = "res://data/weapons/pistol.tres"
## Used when the pistol file cannot be read.
const FALLBACK_DAMAGE: float = 25.0
const HEIGHT: float = 2.6
const DEPTH: float = 0.6
## Planks are this wide, and the gap after each is between these.
const PLANK_MIN_WIDTH: float = 0.28
const PLANK_MAX_WIDTH: float = 0.5
const GAP_MIN: float = 0.03
const GAP_MAX: float = 0.12
const FLASH_TIME: float = 0.08

var health: Health
var _destroyed: bool = false
var _planks: Node3D
var _shape: CollisionShape3D
var _materials: Array[StandardMaterial3D] = []
var _base_colors: Array[Color] = []
## Counts hits so an old flash timer does not end a newer flash.
var _flash_serial: int = 0


## Makes one barricade that spans `width` metres. `along_x` true: it runs along
## X (it closes a street that runs north-south); false: along Z. `plank_seed`
## fixes the look. `hit_damage` is the damage of one hit it is built to take
## SHOTS_TO_DESTROY of; 0 or less means the pistol's.
static func create(width: float, along_x: bool, plank_seed: int, hit_damage: float = 0.0) -> Barricade:
	var barricade := Barricade.new()
	barricade.collision_layer = LAYER_BIT
	barricade.collision_mask = 0
	var size := Vector3(width, HEIGHT, DEPTH) if along_x else Vector3(DEPTH, HEIGHT, width)
	# The collision shape is the first child (tests read it so).
	var shape := BoxShape3D.new()
	shape.size = size
	barricade._shape = CollisionShape3D.new()
	barricade._shape.name = "CollisionShape3D"
	barricade._shape.shape = shape
	barricade._shape.position = Vector3(0.0, HEIGHT / 2.0, 0.0)
	barricade.add_child(barricade._shape)

	barricade.health = Health.new()
	barricade.health.name = "Health"
	barricade.health.max_health = (hit_damage if hit_damage > 0.0 else _pistol_damage()) * SHOTS_TO_DESTROY
	barricade.health.request_relay = barricade._on_client_hit
	barricade.add_child(barricade.health)
	barricade.health.damaged.connect(barricade._on_damaged)
	barricade.health.died.connect(barricade._on_died)
	barricade.health.revived.connect(barricade._on_revived)

	barricade._build_planks(width, along_x, plank_seed)
	return barricade


## The damage of one pistol shot, from the weapon's own data file.
static func _pistol_damage() -> float:
	var data: WeaponData = load(PISTOL_DATA_PATH) as WeaponData
	if data == null:
		push_error("Barricade: cannot read %s" % PISTOL_DATA_PATH)
		return FALLBACK_DAMAGE
	return data.damage


func is_destroyed() -> bool:
	return _destroyed


## Back to full health, solid and visible again, on this machine. On the host
## it goes through Health.reset(), which also tells the other machines.
func restore() -> void:
	if multiplayer.is_server():
		health.reset()
	else:
		health.health = health.max_health
		health.is_dead = false
		health.health_changed.emit(health.health, health.max_health)
	_set_solid(true)


## A client's own shot arrived here instead of the host's Health node.
## CHUNK 2: send the hit to the host (an any_peer rpc on this node or on
## Main that checks the sender and the range, then calls
## health.apply_damage on the host). Until then a client's shot does nothing.
func _on_client_hit(_amount: float) -> void:
	pass


func _on_damaged(_amount: float, _source: Node) -> void:
	if _destroyed:
		return
	_flash_serial += 1
	var serial: int = _flash_serial
	_apply_looks(true)
	if is_inside_tree():
		get_tree().create_timer(FLASH_TIME, false).timeout.connect(func() -> void:
			if serial == _flash_serial and not _destroyed:
				_apply_looks(false))


func _on_died(_source: Node) -> void:
	if _destroyed:
		return
	_set_solid(false)
	destroyed.emit()


func _on_revived() -> void:
	_set_solid(true)


## Solid and visible, or neither, at once.
func _set_solid(solid: bool) -> void:
	_destroyed = not solid
	_shape.disabled = not solid
	collision_layer = LAYER_BIT if solid else 0
	_planks.visible = solid
	if solid:
		_apply_looks(false)


## Planks darken as health falls; a hit lightens them for a moment.
func _apply_looks(flash: bool) -> void:
	var fraction: float = clampf(health.health / health.max_health, 0.0, 1.0)
	for i in _materials.size():
		var color: Color = _base_colors[i].darkened(0.55 * (1.0 - fraction))
		_materials[i].albedo_color = color.lightened(0.6) if flash else color


func _build_planks(width: float, along_x: bool, plank_seed: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = plank_seed
	_planks = Node3D.new()
	_planks.name = "Planks"
	add_child(_planks)
	var done: float = 0.0
	while width - done > 0.1:
		var wide: float = minf(rng.randf_range(PLANK_MIN_WIDTH, PLANK_MAX_WIDTH), width - done)
		if width - done - wide < PLANK_MIN_WIDTH:
			wide = width - done
		var tall: float = rng.randf_range(HEIGHT - 0.15, HEIGHT)
		var shade: float = rng.randf_range(0.8, 1.0)
		var color := Color(0.5 * shade, 0.32 * shade, 0.16 * shade)
		var material := StandardMaterial3D.new()
		material.albedo_color = color
		var box := BoxMesh.new()
		box.size = Vector3(wide, tall, DEPTH * rng.randf_range(0.6, 1.0)) if along_x \
				else Vector3(DEPTH * rng.randf_range(0.6, 1.0), tall, wide)
		box.material = material
		var mesh := MeshInstance3D.new()
		mesh.mesh = box
		mesh.name = "Plank"
		var along: float = done + wide / 2.0 - width / 2.0
		mesh.position = Vector3(along, tall / 2.0, 0.0) if along_x else Vector3(0.0, tall / 2.0, along)
		_planks.add_child(mesh, true)
		_materials.append(material)
		_base_colors.append(color)
		done += wide + rng.randf_range(GAP_MIN, GAP_MAX)
