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
## breaks or darkens the copy as well. A client's shot reaches the host as
## `_request_hit` on this node, with NO figures in it: the host checks who
## sent it (a living player), that the barricade still stands, how fast that
## player has been shooting (a bucket of tokens refilled at the weapon's fire
## rate) and how far away it is (the weapon's range), and then works the
## damage out from that player's own weapon data. State for late joiners
## (Main.request_world) and for a new round (Main._round_restarted) goes
## through Health, as for everything else.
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
## A client's hits are paid for with tokens: one per pellet, refilled at the
## weapon's own rate (pellets per fire interval). The bucket holds one shot's
## pellets plus this many extra shots, which absorbs network jitter (two shots
## sent apart can arrive together) but lets a flood through only that far.
const BURST_EXTRA_SHOTS: float = 1.0
## Metres a client's player may be further than the weapon's range, because
## the host's copy of it lags the real one by a few network updates.
const RANGE_SLACK: float = 3.0

var health: Health
var _destroyed: bool = false
var _planks: Node3D
var _shape: CollisionShape3D
var _materials: Array[StandardMaterial3D] = []
var _base_colors: Array[Color] = []
## Counts hits so an old flash timer does not end a newer flash.
var _flash_serial: int = 0
## The health last shown, to tell a rise (a repair, a new round) from a hit.
var _shown_health: float = 0.0

## Host only, one entry per sending machine, shared by every barricade so a
## cheat cannot spread its hits over several: [tokens left, time of the last
## hit in milliseconds].
static var _buckets: Dictionary = {}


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
	barricade.health.health_changed.connect(barricade._on_health_changed)
	barricade._shown_health = barricade.health.max_health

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


## Client: this machine's player shot the barricade. Only the fact is sent;
## `_amount` (what the weapon says it did) is ignored on purpose.
func _on_client_hit(_amount: float) -> void:
	if _destroyed or not is_inside_tree():
		return
	_request_hit.rpc_id(1)


## Runs on the host: a client says its shot hit this barricade.
@rpc("any_peer", "call_remote", "reliable")
func _request_hit() -> void:
	if not multiplayer.is_server():
		return
	host_apply_hit(multiplayer.get_remote_sender_id())


## Host: checks one client hit and applies it. Returns true when it was
## applied. Public so tests can call it without a network. `now_msec` is the
## clock the rate is judged by (-1: now).
func host_apply_hit(sender: int, now_msec: int = -1) -> bool:
	if not multiplayer.is_server() or _destroyed or health.is_dead or not is_inside_tree():
		return false
	var shooter: Player = null
	for node: Node in get_tree().get_nodes_in_group("players"):
		var one := node as Player
		if one != null and one.peer_id == sender and not one.is_queued_for_deletion():
			shooter = one
	# Id 0 is a local call, not a message; the host's own shots never come here.
	if sender <= 1 or shooter == null or not shooter.is_alive() or shooter.weapon.data == null:
		return false
	var data: WeaponData = shooter.weapon.data
	if _distance_from(shooter.weapon.global_position) > data.max_range + RANGE_SLACK:
		return false
	if not _spend_token(sender, data, Time.get_ticks_msec() if now_msec < 0 else now_msec):
		return false
	health.apply_damage(data.damage, shooter, Health.KIND_BULLET)
	return true


## Metres from `point` to the nearest point of the solid box.
func _distance_from(point: Vector3) -> float:
	var half: Vector3 = (_shape.shape as BoxShape3D).size / 2.0
	var local: Vector3 = to_local(point) - _shape.position
	var nearest := Vector3(clampf(local.x, -half.x, half.x), clampf(local.y, -half.y, half.y), clampf(local.z, -half.z, half.z))
	return local.distance_to(nearest)


## Takes one token from `sender`'s bucket; false when it is empty.
static func _spend_token(sender: int, data: WeaponData, now_msec: int) -> bool:
	var pellets: float = maxf(float(data.pellets), 1.0)
	var capacity: float = pellets * (1.0 + BURST_EXTRA_SHOTS)
	var rate: float = pellets / maxf(data.fire_interval, 0.001)
	var bucket: Array = _buckets.get(sender, [capacity, now_msec])
	var tokens: float = minf(capacity, float(bucket[0]) + rate * maxf(float(now_msec - int(bucket[1])), 0.0) / 1000.0)
	var paid: bool = tokens >= 1.0
	if paid:
		tokens -= 1.0
	_buckets[sender] = [tokens, now_msec]
	return paid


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


## A rise in health (a new round, on a machine that never saw it die) lights
## the planks again; a fall is shown by _on_damaged.
func _on_health_changed(current: float, _maximum: float) -> void:
	if current > _shown_health and not _destroyed:
		_apply_looks(false)
	_shown_health = current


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
