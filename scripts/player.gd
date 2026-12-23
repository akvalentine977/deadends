class_name Player
extends CharacterBody3D
## Player -- a first-person character: walking, jumping, looking and shooting.
##
## Purpose: turns "intent" (which way to move, whether the trigger is held)
## into movement and weapon calls. Intent normally comes from the keyboard and
## mouse; with `reads_input` false it is set by whoever drives the player
## instead (the headless tests now, bots later).
## Networking: every machine in a game has one Player node per person, named
## after that person's network id (`peer_id`). On its owner's machine the node
## is "local": it reads input, moves, shoots, and sends its position and aim
## about 30 times a second. On every other machine it is a "remote" copy that
## only glides toward the last position received. A client sends to the host,
## which passes it on to the others.
## Side effects: moves its own body, captures the mouse pointer while playing,
## sends the network messages above (no tracer lines: the operator wants only
## the muzzle flash). On its owner's machine, with a window, it adds
## the gun (a GunView holding the weapon data's model: the pistol's
## PISTOL_MODEL_PATH, or the shotgun's; or the rifle with `--gun-model=rifle`) to the camera, with its muzzle flash and shell (nothing
## headless). On the other machines a shot shows only a brief light at the
## copy's weapon.
## Bots: a player no person owns has an id below zero (Net.bot_id). The host
## moves it, through the same intent variables, from a BotBrain child node
## (scripts/bot_brain.gd); every other machine has a remote copy of it. A bot's
## spare rounds never run out.
## Names: `slot` is the place in the game this player holds (Net.SLOT_NAMES);
## the other machines show the name over its head.
## Weapons: a player carries two, one per Weapons.Carry place (a secondary
## and a primary), each a Weapon node of its own with its own rounds; `weapon`
## is the one in hand and `held` its place. `weapon_kind` (a Weapons.Kind) is
## the kind in hand and `other_kind` the kind carried besides, the same on
## every machine. Both Weapon nodes get their data when this node enters the
## tree, on every machine, so the host judges a client's hits by the data
## the client shoots with.
## Changing weapon: the intent `wants_held` (a Carry, or -1) is set by keys
## 1 and 2 and by the mouse wheel; the owner's machine then calls hold(),
## which puts the old one away (a reload under way is dropped), takes the
## other out (no shot for SWITCH_TIME) and says weapon_changed, and tells
## the host, which tells the others, so every machine agrees on what is in
## hand. With a window the owner has one GunView per carried weapon; only the
## one in hand is shown and runs.
## Aiming: while the aim intent is held and the gun has a scope
## (WeaponData.scope_zoom above 1), is_scoped() is true and scope_changed
## says so. On its owner's machine the view narrows by that zoom (the
## camera's field of view, eased over SCOPE_TIME), the view turns slower by
## the same factor, and the held gun is hidden; the HUD draws the scope
## (scripts/hud.gd). It is the owner's view only: nothing is sent, no shot
## depends on it, and no other machine shows it. In VR the zoom would have
## to be a picture inside the scope's lens instead of the whole view.
## Shove: the intent `wants_shove` (the F key), with a gun in hand, pushes
## back every zombie within SHOVE_REACH in front (can_shove, shove_targets)
## and staggers it; no damage. The HOST decides it (host_shove): its own
## player and the bots call it directly, a client asks with a message that
## carries nothing, and the host judges from its own copy of that player and
## its own count of the wait between shoves. `shoved` is emitted on every
## machine, for the look.
## Scope: two carried weapons, no crouch, no picking things up yet.

## Emitted once when health reaches zero.
signal died
## Emitted when this player starts or stops looking through its gun's scope.
signal scope_changed(scoped: bool)
## Emitted on every machine when this player shoves. `pushed` is how many
## zombies it moved on the host, and -1 on the other machines, which are
## not told the count.
signal shoved(pushed: int)
## Emitted on every machine when this player takes its other weapon in hand.
signal weapon_changed(weapon: Weapon)

## The pistol the owner sees: replace this scene to change the model. Grip at
## the scene's origin, barrel along -Z.
const PISTOL_MODEL_PATH: String = "res://scenes/models/pistol_model.tscn"
## The rifle, shown instead of the pistol with `--gun-model=rifle`. Looks only:
## the weapon stays the pistol's. Grip at the scene's origin, barrel along -Z.
const RIFLE_MODEL_PATH: String = "res://scenes/models/rifle_model.tscn"
## Where the rifle is held, in the camera's space: lower and further right
## than the pistol, so its stock stays out of the middle of the view.
const RIFLE_HELD_AT: Vector3 = Vector3(0.3, -0.3, -0.55)
## The shotgun's wrapper (WeaponData.model_path names it too). Grip at the
## scene's origin (the wrist of the stock), barrel along -Z, 1.0 m long.
const SHOTGUN_MODEL_PATH: String = "res://scenes/models/shotgun_model.tscn"
## Where the shotgun is held, in the camera's space: lower and further right
## than the pistol, like the rifle, so its stock stays out of the middle of the view.
const SHOTGUN_HELD_AT: Vector3 = Vector3(0.3, -0.3, -0.55)
## The sniper rifle's wrapper (WeaponData.model_path names it too). Grip at the
## scene's origin (the wrist of the stock), barrel along -Z, 1.1 m long.
const SNIPER_MODEL_PATH: String = "res://scenes/models/sniper_model.tscn"
## Where the sniper is held, in the camera's space: lower right like the shotgun,
## so the scope stays below the crosshair.
const SNIPER_HELD_AT: Vector3 = Vector3(0.3, -0.3, -0.55)
## The machete's wrapper (WeaponData.model_path names it too). Handle at the
## scene's origin, blade along -Z, 0.6 m long.
const MACHETE_MODEL_PATH: String = "res://scenes/models/machete_model.tscn"
## Where the machete is held, in the camera's space.
const MACHETE_HELD_AT: Vector3 = Vector3(0.26, -0.26, -0.42)
## Where the pistol is held, in the camera's space.
const PISTOL_HELD_AT: Vector3 = Vector3(0.22, -0.28, -0.45)

## The wrapper scene held in the hand. Set once at start-up by scripts/boot.gd
## (`--gun-model=rifle`); the pistol otherwise, which means "the weapon data's
## own model" (WeaponData.model_path, if it names one).
static var gun_model_path: String = PISTOL_MODEL_PATH

## Physics steps between position messages: 2 is 30 a second.
const SEND_EVERY: int = 2
## How fast a remote copy closes on the last position received (per second).
const FOLLOW_RATE: float = 18.0
## A remote copy further than this from its target jumps instead of gliding.
const SNAP_DISTANCE: float = 4.0

@export var walk_speed: float = 5.0
@export var sprint_speed: float = 7.5
@export var jump_velocity: float = 4.6
## How quickly the player reaches full speed on the ground, in m/s per second.
@export var ground_acceleration: float = 45.0
## The same in the air: lower, so a jump cannot be steered much.
@export var air_acceleration: float = 10.0
## Radians of turn per pixel of mouse movement.
@export var mouse_sensitivity: float = 0.0022

## Network id of the machine this player belongs to. 1 is the host, and the
## only id there is when playing alone. Set before the node enters the scene.
var peer_id: int = 1
## The weapon this player has in hand (a Weapons.Kind). Set before the node
## enters the scene; kept up to date by hold().
var weapon_kind: int = Weapons.Kind.PISTOL
## The weapon it carries in its other place (-1 before the node enters the
## scene: that place's default). Kept up to date by hold().
var other_kind: int = -1
## The place (a Weapons.Carry) of the weapon in hand.
var held: int = Weapons.Carry.SECONDARY
## The two carried weapons, in Weapons.Carry order, and the one in hand.
var guns: Array[Weapon] = [null, null]
var weapon: Weapon = null
## The place in the game this player holds (its name is Net.slot_name(slot)),
## or -1 when it has none (some tests). Set before the node enters the scene.
var slot: int = -1

## False: ignore keyboard and mouse and use the intent variables as set.
var reads_input: bool = true

## Intent. x is right(+)/left(-), y is forward(+)/back(-), each -1..1.
var move_intent: Vector2 = Vector2.ZERO
var wants_jump: bool = false
var wants_sprint: bool = false
## True while the trigger is held.
var wants_fire: bool = false
var wants_reload: bool = false
## True while the use key is held (the level acts on a fresh press: a door).
var wants_use: bool = false
## True while the aim button is held: looks through the gun's scope, if it has one.
var wants_aim: bool = false
## True while the shove key is held (a fresh press shoves).
var wants_shove: bool = false
## The place (a Weapons.Carry) whose weapon the player wants in hand, or -1
## for no change. Acted on, then set back to -1, on the owner's machine.
var wants_held: int = -1

## The shove: how far a zombie may be (metres, feet to feet, on the flat) and
## how far to either side of where the player faces (degrees); how far it is
## pushed (metres) and how long it then neither walks nor hits (seconds);
## seconds between shoves; seconds the gun cannot fire after one; and how
## much early the host accepts a client's next shove (network jitter).
const SHOVE_REACH: float = 2.2
const SHOVE_HALF_ANGLE: float = 60.0
const SHOVE_DISTANCE: float = 3.0
const SHOVE_STAGGER: float = 0.9
const SHOVE_INTERVAL: float = 0.9
const SHOVE_BUSY: float = 0.35
const SHOVE_JITTER: float = 0.15
## A zombie this far above or below the player's feet is not shoved (metres).
const SHOVE_HEIGHT: float = 1.5
## The blade's stand-in swing (until it has a motion of its own): how far
## the held model turns, in degrees about X, Y and Z, and the seconds out and back.
const SWING_TURN_DEGREES: Vector3 = Vector3(-55.0, 35.0, 40.0)
const SWING_OUT_SECONDS: float = 0.08
const SWING_BACK_SECONDS: float = 0.25
## Seconds a weapon just taken in hand cannot fire.
const SWITCH_TIME: float = 0.4
## Seconds the view takes to zoom in or out when the scope goes up or down.
const SCOPE_TIME: float = 0.12
## A weapon reserve that never runs out (see WeaponData.starting_reserve).
const ENDLESS: int = -1
## The name over a remote copy's head: how high above its feet, and its size.
const NAME_HEIGHT: float = 2.1
const NAME_FONT_SIZE: int = 48
const NAME_PIXEL_SIZE: float = 0.005
## Where, in the head's space, the brief light of another player's shot is
## placed: low and to the right of the eye, a little ahead.
const REMOTE_FLASH_AT: Vector3 = Vector3(0.2, -0.15, -0.5)

## Seconds an early trigger press stays wanted while the gun cannot fire yet.
const FIRE_BUFFER: float = 0.15

var _trigger_was_down: bool = false
var _shove_was_down: bool = false
## Seconds until this player may shove again (counted on every machine).
var _shove_wait: float = 0.0
## Whether is_scoped() was true last physics step, for scope_changed.
var _was_scoped: bool = false
## The camera's field of view with no scope, in degrees, and how far the view
## is zoomed now (1.0: not at all), eased toward the gun's scope_zoom.
var _base_fov: float = 75.0
var _zoom_now: float = 1.0
var _fire_buffer: float = 0.0
var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")
var _send_countdown: int = 0
## Remote copies only: the last position and aim received.
var _net_position: Vector3 = Vector3.ZERO
var _net_yaw: float = 0.0
var _net_pitch: float = 0.0
## Remote copies only: the capsule other players see.
var _body_model: MeshInstance3D = null
## Owner with a window: the holder of the weapon in hand in front of the
## camera, and the holders of both carried weapons in Weapons.Carry order.
var _gun_view: GunView = null
var _gun_views: Array[GunView] = [null, null]
## Remote copies: the light shown when this player's shot arrives (made once).
var _remote_flash: MuzzleFlash = null

@onready var head: Node3D = $Head
@onready var camera: Camera3D = $Head/Camera3D
@onready var health: Health = $Health


func _enter_tree() -> void:
	# Before the Weapons' own _ready reads their data (children are ready first).
	var first := get_node_or_null("Head/Weapon") as Weapon
	if first == null or weapon != null:
		return
	weapon_kind = Weapons.valid(weapon_kind)
	other_kind = Weapons.other_kind_for(weapon_kind, other_kind)
	held = Weapons.carry_of(weapon_kind)
	first.data = Weapons.data(weapon_kind)
	# The weapon carried besides: a second Weapon node in the same place.
	var second := Weapon.new()
	second.name = "OtherWeapon"
	second.data = Weapons.data(other_kind)
	second.transform = first.transform
	first.get_parent().add_child(second)
	second.owner = self
	guns[held] = first
	guns[Weapons.other_carry(held)] = second
	weapon = first


func _ready() -> void:
	add_to_group("players")
	for gun: Weapon in guns:
		gun.exclude_body(self)
		gun.shot_fired.connect(_on_shot_fired)
		gun.swung.connect(_on_swung.bind(gun))
	health.died.connect(_on_health_died)
	health.revived.connect(_on_health_revived)
	_net_position = position
	_net_yaw = rotation.y
	_base_fov = camera.fov
	if is_own():
		camera.make_current()
		if reads_input and not _is_headless():
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
			_add_gun_model()
	else:
		reads_input = false
		camera.current = false
		_add_body_model()
	if is_bot():
		for gun: Weapon in guns:
			gun.in_reserve = ENDLESS


## True on the machine that moves this player: its owner's, or the host's
## for a bot.
func is_local() -> bool:
	if is_bot():
		return multiplayer.is_server()
	return peer_id == multiplayer.get_unique_id()


## True for the player of the person at this machine: the one whose eyes the
## screen shows. Never a bot.
func is_own() -> bool:
	return not is_bot() and peer_id == multiplayer.get_unique_id()


## The name of the place this player holds, or "" when it has none.
func display_name() -> String:
	return Net.slot_name(slot)


## True while this player looks through its gun's scope: alive, the aim
## intent held, a gun with a scope, and not in the middle of a reload.
func is_scoped() -> bool:
	return wants_aim and is_alive() and weapon.data != null and weapon.data.scope_zoom > 1.0 and not weapon.is_reloading


## How many times closer things look right now: the gun's scope_zoom while
## scoped, else 1.0.
func scope_zoom() -> float:
	return weapon.data.scope_zoom if is_scoped() else 1.0


## What a turn of the view is multiplied by: slower through a scope, by its
## zoom, so the picture moves across the screen as fast as without one.
func look_scale() -> float:
	return 1.0 / scope_zoom()


## The field of view, in degrees, that makes things look `zoom` times closer
## than they do at `base_fov`.
static func zoomed_fov(base_fov: float, zoom: float) -> float:
	return rad_to_deg(2.0 * atan(tan(deg_to_rad(base_fov) / 2.0) / maxf(zoom, 1.0)))


## True when a shove would go off now: alive, a gun in hand (not a blade),
## and the wait since the last one over (`early` seconds of it forgiven).
func can_shove(early: float = 0.0) -> bool:
	return is_alive() and weapon != null and weapon.data != null and not weapon.data.melee and _shove_wait <= early


## The living zombies a shove made now would push: within SHOVE_REACH on the
## flat, within SHOVE_HALF_ANGLE of where the body faces, near this height,
## and with no closed safe-room door between.
func shove_targets() -> Array[Zombie]:
	var found: Array[Zombie] = []
	if not is_inside_tree():
		return found
	var forward: Vector3 = -global_transform.basis.z
	for node: Node in get_tree().get_nodes_in_group("zombies"):
		var zombie := node as Zombie
		if zombie == null or not zombie.is_alive():
			continue
		var to: Vector3 = zombie.global_position - global_position
		if absf(to.y) > SHOVE_HEIGHT:
			continue
		to.y = 0.0
		var distance: float = to.length()
		if distance > SHOVE_REACH:
			continue
		if distance > 0.01 and forward.angle_to(to) > deg_to_rad(SHOVE_HALF_ANGLE):
			continue
		if SafeRoom.any_blocks(get_tree(), global_position, zombie.global_position):
			continue
		found.append(zombie)
	return found


## Host only: this player shoves. Every zombie in shove_targets() is pushed
## SHOVE_DISTANCE straight away from the player and staggered; the wait
## before the next shove starts; `shoved` is emitted here and on the other
## machines. Returns how many were pushed, or -1 when no shove went off
## (`early`: see can_shove).
func host_shove(early: float = 0.0) -> int:
	if not multiplayer.is_server() or not can_shove(early):
		return -1
	_shove_wait = SHOVE_INTERVAL
	var forward: Vector3 = -global_transform.basis.z
	var targets: Array[Zombie] = shove_targets()
	for zombie: Zombie in targets:
		var away: Vector3 = zombie.global_position - global_position
		away.y = 0.0
		zombie.push_back(away if away.length() > 0.01 else forward, SHOVE_DISTANCE, SHOVE_STAGGER)
	shoved.emit(targets.size())
	Net.send_ready(self, &"_receive_shove", [], [peer_id])
	return targets.size()


## Takes the weapon carried in `carry` in hand. Returns true if that changed
## anything (false for the place already in hand, or a place that does not
## exist). The old weapon is put away, the new one cannot fire for
## SWITCH_TIME, and weapon_changed is emitted. Sends nothing: the owner's
## machine does that after calling this (see _change_weapon).
func hold(carry: int) -> bool:
	if carry == held or carry < 0 or carry >= guns.size() or guns[carry] == null:
		return false
	weapon.holster()
	_show_gun_view(held, false)
	held = carry
	weapon = guns[held]
	# Two places: what was in hand is now the one carried besides.
	var put_away: int = weapon_kind
	weapon_kind = other_kind
	other_kind = put_away
	weapon.ready_in(SWITCH_TIME)
	_fire_buffer = 0.0
	_trigger_was_down = wants_fire
	_show_gun_view(held, true)
	weapon_changed.emit(weapon)
	return true


## True for a player no person owns: the host moves it (scripts/bot_brain.gd).
## Bots have ids below zero, which no machine's network id ever is.
func is_bot() -> bool:
	return peer_id < 0


func is_alive() -> bool:
	return not health.is_dead


## Turns the body left/right and the head up/down by the given angles (radians).
func look_by(yaw: float, pitch: float) -> void:
	rotate_y(yaw)
	head.rotation.x = clampf(head.rotation.x + pitch, deg_to_rad(-89.0), deg_to_rad(89.0))


## Points the view at a world position. Used by tests and later by bots.
func aim_at(target: Vector3) -> void:
	var to_target: Vector3 = target - head.global_position
	var flat := Vector2(to_target.x, to_target.z)
	rotation.y = atan2(-to_target.x, -to_target.z)
	head.rotation.x = clampf(atan2(to_target.y, flat.length()), deg_to_rad(-89.0), deg_to_rad(89.0))


## Puts the player at `at` for a new round. The host calls this for every
## player; each machine then moves its own copy, and the owner's machine also
## refills the weapon and takes the mouse pointer back.
func respawn(at: Vector3) -> void:
	_respawn_here(at)
	Net.send_ready(self, &"_receive_respawn", [at])


func _unhandled_input(event: InputEvent) -> void:
	if not is_local() or not reads_input or not is_alive():
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var motion := event as InputEventMouseMotion
		var turn: float = mouse_sensitivity * look_scale()
		look_by(-motion.relative.x * turn, -motion.relative.y * turn)
	elif event.is_action_pressed("weapon_secondary"):
		wants_held = Weapons.Carry.SECONDARY
	elif event.is_action_pressed("weapon_primary"):
		wants_held = Weapons.Carry.PRIMARY
	elif event.is_action_pressed("weapon_next") or event.is_action_pressed("weapon_previous"):
		# Two carried: either way round the wheel is the other one.
		wants_held = Weapons.other_carry(held)
	elif event.is_action_pressed("release_mouse"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event.is_action_pressed("fire") and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		# First click after Esc only takes the pointer back; it does not shoot.
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		_trigger_was_down = true


func _physics_process(delta: float) -> void:
	if _shove_wait > 0.0:
		_shove_wait -= delta
	if not is_local():
		_follow_network(delta)
		return
	if is_alive():
		if reads_input:
			_read_input()
		_move(delta)
		_change_weapon()
		_use_shove()
		_use_weapon()
	wants_held = -1
	_update_scope(delta)
	_send_countdown -= 1
	if _send_countdown <= 0:
		_send_countdown = SEND_EVERY
		_send_state()


## Copies the keyboard and mouse state into the intent variables.
func _read_input() -> void:
	move_intent = Vector2(
		Input.get_axis("move_left", "move_right"),
		Input.get_axis("move_back", "move_forward"))
	wants_jump = Input.is_action_pressed("jump")
	wants_sprint = Input.is_action_pressed("sprint")
	wants_reload = Input.is_action_pressed("reload")
	wants_use = Input.is_action_pressed("use")
	wants_shove = Input.is_action_pressed("shove")
	wants_aim = Input.is_action_pressed("aim") and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	wants_fire = Input.is_action_pressed("fire") and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED


## Says when the scope goes up or down, and on the owner's machine eases the
## view toward the zoom (the held gun's GunView hides itself while scoped).
func _update_scope(delta: float) -> void:
	var scoped: bool = is_scoped()
	if scoped != _was_scoped:
		_was_scoped = scoped
		# The held gun's GunView raises itself to the eye and hides, and shows
		# itself again, on this signal.
		scope_changed.emit(scoped)
	if not is_own():
		return
	var wanted: float = scope_zoom()
	if is_equal_approx(_zoom_now, wanted):
		return
	# The whole way in SCOPE_TIME, whatever the gun's zoom.
	var full: float = maxf(weapon.data.scope_zoom if weapon.data != null else 1.0, 1.0) - 1.0
	_zoom_now = move_toward(_zoom_now, wanted, maxf(full, absf(wanted - _zoom_now)) * delta / SCOPE_TIME)
	camera.fov = zoomed_fov(_base_fov, _zoom_now)


func _move(delta: float) -> void:
	if not is_on_floor():
		velocity.y -= _gravity * delta
	elif wants_jump:
		velocity.y = jump_velocity

	var intent: Vector2 = move_intent.limit_length(1.0)
	# The body only ever turns about the vertical axis, so its basis is level.
	var wish: Vector3 = (transform.basis.x * intent.x - transform.basis.z * intent.y)
	var speed: float = sprint_speed if (wants_sprint and intent.y > 0.0) else walk_speed
	var target := Vector2(wish.x, wish.z) * speed
	var current := Vector2(velocity.x, velocity.z)
	var rate: float = ground_acceleration if is_on_floor() else air_acceleration
	current = current.move_toward(target, rate * delta)
	velocity.x = current.x
	velocity.z = current.y
	move_and_slide()


## Owner's machine: acts on the wants_held intent and tells the others.
func _change_weapon() -> void:
	if wants_held < 0 or not hold(wants_held):
		return
	if multiplayer.is_server():
		Net.send_ready(self, &"_receive_held", [held])
	else:
		_submit_held.rpc_id(1, held)


## Owner's machine: a fresh press of the shove intent. The host shoves at
## once; a client shows it and asks the host, which decides what moved.
func _use_shove() -> void:
	var fresh: bool = wants_shove and not _shove_was_down
	_shove_was_down = wants_shove
	if not fresh or not can_shove():
		return
	weapon.ready_in(SHOVE_BUSY)
	if multiplayer.is_server():
		host_shove()
	else:
		_shove_wait = SHOVE_INTERVAL
		shoved.emit(-1)
		_submit_shove.rpc_id(1)


func _use_weapon() -> void:
	if wants_reload:
		weapon.start_reload()
	var pull: bool = wants_fire
	if weapon.data != null and not weapon.data.automatic:
		# Semi-automatic: one shot per press, so only the moment the trigger goes down counts.
		pull = wants_fire and not _trigger_was_down
	_trigger_was_down = wants_fire
	# A press that comes a moment too early (the gun is still cycling) is
	# remembered for FIRE_BUFFER seconds instead of being lost.
	if pull:
		_fire_buffer = FIRE_BUFFER
	if _fire_buffer > 0.0:
		if weapon.try_fire():
			_fire_buffer = 0.0
		else:
			_fire_buffer -= get_physics_process_delta_time()


# --- Network: position and aim -------------------------------------------

## Local player: sends where it is. The host sends straight to the others; a
## client sends to the host, which passes it on. Alone, nothing is sent.
func _send_state() -> void:
	if multiplayer.is_server():
		Net.send_ready(self, &"_receive_state", [position, rotation.y, head.rotation.x])
	else:
		_submit_state.rpc_id(1, position, rotation.y, head.rotation.x)


## Runs on the host: a client reporting its own player's position.
@rpc("any_peer", "call_remote", "unreliable_ordered")
func _submit_state(at: Vector3, yaw: float, pitch: float) -> void:
	if not multiplayer.is_server() or multiplayer.get_remote_sender_id() != peer_id:
		return
	_set_network_target(at, yaw, pitch)
	Net.send_ready(self, &"_receive_state", [at, yaw, pitch], [peer_id])


## Runs on the other machines: the host passing on a player's position.
@rpc("authority", "call_remote", "unreliable_ordered")
func _receive_state(at: Vector3, yaw: float, pitch: float) -> void:
	if not is_local():
		_set_network_target(at, yaw, pitch)


func _set_network_target(at: Vector3, yaw: float, pitch: float) -> void:
	_net_position = at
	_net_yaw = yaw
	_net_pitch = pitch


## Remote copy: glide toward the last position received.
func _follow_network(delta: float) -> void:
	if position.distance_to(_net_position) > SNAP_DISTANCE:
		position = _net_position
	else:
		var weight: float = 1.0 - exp(-FOLLOW_RATE * delta)
		position = position.lerp(_net_position, weight)
		rotation.y = lerp_angle(rotation.y, _net_yaw, weight)
		head.rotation.x = lerp_angle(head.rotation.x, _net_pitch, weight)


# --- Network: the shove ----------------------------------------------------

## Runs on the host: a client's player shoves. The message carries nothing;
## the host checks who sent it and its own wait for that player (a little
## early is forgiven), and works out what moves from its own copy.
@rpc("any_peer", "call_remote", "reliable")
func _submit_shove() -> void:
	if not multiplayer.is_server() or multiplayer.get_remote_sender_id() != peer_id:
		return
	host_shove(SHOVE_JITTER)


## Runs on the other machines: the host saying this player shoved.
@rpc("authority", "call_remote", "reliable")
func _receive_shove() -> void:
	if not is_local():
		shoved.emit(-1)


# --- Network: the weapon in hand -----------------------------------------

## Runs on the host: a client's player took its other weapon in hand. The
## host's copy follows (it judges that client's hits by the weapon in hand)
## and the others are told.
@rpc("any_peer", "call_remote", "reliable")
func _submit_held(carry: int) -> void:
	if not multiplayer.is_server() or multiplayer.get_remote_sender_id() != peer_id:
		return
	if hold(carry):
		Net.send_ready(self, &"_receive_held", [held], [peer_id])


## Runs on the other machines: the host saying what a player has in hand.
@rpc("authority", "call_remote", "reliable")
func _receive_held(carry: int) -> void:
	if not is_local():
		hold(carry)


@rpc("authority", "call_remote", "reliable")
func _receive_respawn(at: Vector3) -> void:
	_respawn_here(at)


func _respawn_here(at: Vector3) -> void:
	position = at
	velocity = Vector3.ZERO
	_net_position = at
	if is_local():
		for gun: Weapon in guns:
			gun.refill()
			if is_bot():
				gun.in_reserve = ENDLESS
		_trigger_was_down = false
		if _gun_view != null:
			_gun_view.equip()
		if reads_input and not _is_headless():
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


# --- Network: shots, so others see the flash ------------------------------

func _on_shot_fired(_from: Vector3, to: Vector3, _hit: Object) -> void:
	if not is_local():
		return
	if multiplayer.is_server():
		Net.send_ready(self, &"_receive_shot", [to])
	else:
		_submit_shot.rpc_id(1, to)


@rpc("any_peer", "call_remote", "unreliable")
func _submit_shot(to: Vector3) -> void:
	if not multiplayer.is_server() or multiplayer.get_remote_sender_id() != peer_id:
		return
	_flash_remote()
	Net.send_ready(self, &"_receive_shot", [to], [peer_id])


@rpc("authority", "call_remote", "unreliable")
func _receive_shot(to: Vector3) -> void:
	if not is_local():
		_flash_remote()


## A blade was swung: its held model turns out and back (a stand-in until
## the blade has a motion of its own). Nothing without a window.
func _on_swung(_hits: int, gun: Weapon) -> void:
	var view: GunView = _gun_views[guns.find(gun)]
	var model: Node3D = view.get_node_or_null("GunModel") as Node3D if view != null else null
	if model == null:
		return
	var turn := Vector3(deg_to_rad(SWING_TURN_DEGREES.x), deg_to_rad(SWING_TURN_DEGREES.y), deg_to_rad(SWING_TURN_DEGREES.z))
	var tween: Tween = model.create_tween()
	tween.tween_property(model, "rotation", turn, SWING_OUT_SECONDS)
	tween.tween_property(model, "rotation", Vector3.ZERO, SWING_BACK_SECONDS)


# --- Death -----------------------------------------------------------------

func _on_health_died(_source: Node) -> void:
	velocity = Vector3.ZERO
	if _body_model != null:
		# A remote copy lies down so the others can see who is out.
		_body_model.rotation.x = deg_to_rad(90.0)
		_body_model.position = Vector3(0.0, 0.4, 0.5)
	died.emit()


func _on_health_revived() -> void:
	if _body_model != null:
		_body_model.rotation.x = 0.0
		_body_model.position = Vector3(0.0, 0.9, 0.0)


# --- Looks -----------------------------------------------------------------

func _is_headless() -> bool:
	return DisplayServer.get_name() == "headless"


## A GunView for each carried weapon, low in the lower right of the view with
## its grip held there; only the one in hand is shown and runs. Called only
## with a window.
func _add_gun_model() -> void:
	for carry: int in guns.size():
		_add_gun_view(carry)
	_gun_view = _gun_views[held]
	_show_gun_view(Weapons.other_carry(held), false)


## The GunView of the weapon carried in `carry`, with that weapon's own model
## (WeaponData.model_path; `gun_model_path` instead for the one in hand at the
## start, when a launch argument set it).
func _add_gun_view(carry: int) -> void:
	var gun_data: WeaponData = guns[carry].data
	var model_path: String = PISTOL_MODEL_PATH
	if gun_data != null and gun_data.model_path != "":
		model_path = gun_data.model_path
	if carry == held and gun_model_path != PISTOL_MODEL_PATH:
		model_path = gun_model_path
	var scene: PackedScene = load(model_path) as PackedScene
	if scene == null:
		return
	var gun: Node3D = scene.instantiate() as Node3D
	gun.name = "GunModel"
	# The gun is a held prop: it must not throw a shadow on the world.
	for node: Node in gun.find_children("*", "GeometryInstance3D", true, false):
		(node as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var view := GunView.new()
	view.name = "GunView" if carry == held else "GunViewOther"
	camera.add_child(view)
	var held_at: Vector3 = PISTOL_HELD_AT
	if model_path == RIFLE_MODEL_PATH:
		held_at = RIFLE_HELD_AT
	elif model_path == SHOTGUN_MODEL_PATH:
		held_at = SHOTGUN_HELD_AT
	elif model_path == SNIPER_MODEL_PATH:
		held_at = SNIPER_HELD_AT
	elif model_path == MACHETE_MODEL_PATH:
		held_at = MACHETE_HELD_AT
	view.setup(self, guns[carry], gun, held_at)
	_gun_views[carry] = view


## Shows and runs, or hides and stops, the GunView of the weapon carried in
## `carry` (nothing without a window). One shown rises into view; one hidden
## is first put back to rest, so that its kick is not left on the camera.
func _show_gun_view(carry: int, shown: bool) -> void:
	var view: GunView = _gun_views[carry]
	if view == null:
		return
	view.equip()
	view.visible = shown
	view.process_mode = Node.PROCESS_MODE_INHERIT if shown else Node.PROCESS_MODE_DISABLED
	if shown:
		_gun_view = view


## A blue capsule with a dark visor showing which way it faces: what the other
## players see of this one. Not added on the owner's machine.
func _add_body_model() -> void:
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.25, 0.42, 0.75)
	var capsule := CapsuleMesh.new()
	capsule.radius = 0.4
	capsule.height = 1.8
	capsule.material = material
	_body_model = MeshInstance3D.new()
	_body_model.name = "BodyModel"
	_body_model.mesh = capsule
	_body_model.position = Vector3(0.0, 0.9, 0.0)
	add_child(_body_model)
	var visor_material := StandardMaterial3D.new()
	visor_material.albedo_color = Color(0.08, 0.08, 0.1)
	var visor_box := BoxMesh.new()
	visor_box.size = Vector3(0.5, 0.16, 0.2)
	visor_box.material = visor_material
	var visor := MeshInstance3D.new()
	visor.mesh = visor_box
	visor.position = Vector3(0.0, 0.65, -0.32)
	_body_model.add_child(visor)
	if display_name() != "":
		# The name, always facing whoever looks, and not hidden by the body.
		var label := Label3D.new()
		label.name = "NameLabel"
		label.text = display_name()
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.font_size = NAME_FONT_SIZE
		label.pixel_size = NAME_PIXEL_SIZE
		label.position = Vector3(0.0, NAME_HEIGHT, 0.0)
		add_child(label)


## Another player's shot arrived: a brief light at this copy's weapon, so the
## shot shows even though the copy has no gun model. Skipped headless.
func _flash_remote() -> void:
	if _is_headless() or not is_inside_tree():
		return
	if _remote_flash == null:
		_remote_flash = MuzzleFlash.new()
		_remote_flash.light_only = true
		_remote_flash.position = REMOTE_FLASH_AT
		weapon.add_child(_remote_flash)
	_remote_flash.flash()
