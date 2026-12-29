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
## spare rounds never run out, on every difficulty level.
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
## Ammunition, the host's count: each machine counts the rounds of the
## players it moves (its own; the host also the bots), so a shot shows at
## once. For a client's player the HOST's copy of its two Weapon nodes holds
## the true count, learnt from the data files when the player is made (as the
## difficulty level in play scales them: Weapon.starting_spare, the pistol's
## endless on hard and below) and
## changed only by the host's rules: the owner's machine sends, carrying
## nothing, `_submit_fired` once per gun shot (hit or miss, before the shot's
## hit requests), `_submit_reload` when a reload begins, and `_submit_held`
## when the weapon in hand changes, all reliable on channel 0, so they and
## the hit requests arrive in the order sent. The host spends a round for a
## shot it accepts (host_fired; one per shot, whatever its pellets; a blade
## has none), pays the shot's hits from it (host_pay_hit), runs the reload
## on its own copy for the data file's time (host_reload; a shot arriving
## up to RELOAD_SLACK_STEPS before the host's reload ends completes it), and
## refuses a shot or hit with nothing in the host's magazine. It sends the
## owner its count (`_receive_ammo`, with how many requests it had seen) after
## a refusal, at a reload's end, after a change of weapon, after a restock
## (respawn: a new round, full; or a section's start, the level's restock
## fraction, the same rule on the owner's machine and the host's) and when a late joiner takes a place;
## never once per shot. The owner takes it, less any shots still on their
## way (apply_host_ammo); what it shows then is the host's count, and the
## HUD follows. Nobody else is ever sent a player's count. Bots and the
## host's own player never send these: their counts are already the host's.
## A restock crossing shots on their way: the owner, applying a restock,
## forgets its unanswered shots and reloads and sends `_submit_restocked`
## (carrying nothing, on the same channel, after them); until it arrives the
## host ignores that player's shot, hit and reload requests (awaits_restock),
## which were sent for the rounds the restock replaced. A refused shot leaves
## no pellets for the hits sent after it.
## Going down (scripts/health.gd; numbers in the difficulty level's file, read
## through scripts/down_rules.gd): at zero
## health the player is down (is_down; still is_alive, not is_standing). Every
## machine then does the same on Health's went_down (_on_health_went_down):
## no walking or jumping, no shove, no change of weapon (only looking), the
## eye and the gun lowered by DownRules.eye_drop, the pistol put in hand if it
## is carried, firing DownRules.fire_interval_scale times slower
## (Weapon.interval_scale); with the machete carried instead nothing attacks
## (may_attack). The host's judge of a client's shots asks may_attack and
## slows the fire-rate bucket by the same factor (fire_interval_scale), so a
## modified client firing at the standing rate is refused past the burst.
## Helped up (got_up) it stands where it lay with the weapon it had before.
## Other machines lay its capsule down and show the DownMarker label over it
## (its bleed-out, red when low). While this player holds the use action on a
## downed teammate (help_wanted_id, scripts/help_acts.gd) it neither fires nor
## shoves. Signals for the art side: went_down, got_up.
## Helped up, it takes no damage for a short while (Health, decided on the
## host, known on every machine): is_protected(), and protection_changed for
## the art side; with a window a ProtectionRing round its feet is the stand-in.
## Med kits and ammunition piles (scripts/pickups.gd lays them; a player
## takes one by holding the use action, a help act: scripts/help_acts.gd):
## `med_kits` is how many this player
## carries (at most MAX_MED_KITS), the host's number the true one, set only
## there (host_set_med_kits: the start of a run or round, a kit taken, the
## safe room, a heal spent: scripts/help_acts.gd) and sent to the owner alone
## (_receive_med_kits); med_kits_changed on both. A pile's use (host_take_box) adds
## the level's share of each counted gun's starting spare rounds to the
## host's count, capped (DifficultyData.box_topped_up); the owner is sent the
## count by the usual correction. A bot gains nothing from one (box_would_help).
## Scope: two carried weapons, no crouch; a med kit is carried, nothing else
## is picked up (a pile's rounds are given at once).

## Emitted once when this player is dead (bled out while down, or killed).
signal died
## Emitted when this player starts or stops looking through its gun's scope.
signal scope_changed(scoped: bool)
## Emitted on every machine when this player shoves. `pushed` is how many
## zombies it moved on the host, and -1 on the other machines, which are
## not told the count.
signal shoved(pushed: int)
## Emitted on every machine when this player takes its other weapon in hand.
signal weapon_changed(weapon: Weapon)
## Owner's machine of a client only: the host's count of `weapon` arrived and
## differed from the one shown, which now shows the host's (the HUD follows by
## the weapon's ammo_changed). For a later look on the gun itself.
signal ammo_corrected(weapon: Weapon)
## Emitted on every machine when this player goes down (zero health: see
## scripts/health.gd). For the art side: the fall and the lying pose hang here
## (the stand-ins: the lowered eye, the tipped capsule, the DownMarker label).
signal went_down
## Emitted on every machine when this player is up again from down (helped
## up, or a new round or section). For the art side: getting up.
signal got_up
## Emitted on every machine when the short protection after being helped up
## starts (true) and ends (false): see Health. For the art side.
signal protection_changed(protected: bool)
## Emitted on the host and on the owner's machine when the number of med kits
## this player carries changes (the HUD; later a kit on the belt).
signal med_kits_changed(count: int)
## What a client's player asked the host about its ammunition, in the order
## asked: a shot, a reload, a change of weapon.
enum AmmoAsk { FIRED, RELOAD, HELD }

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
## The machete's wrapper (WeaponData.model_path names it too). The middle of the
## handle at the scene's origin, blade along -Z, edge down, 0.6 m long.
const MACHETE_MODEL_PATH: String = "res://scenes/models/machete_model.tscn"
## Where the machete's grip is, in the camera's space: low on the right, like the
## pistol; its blade is cocked up and inward by WeaponData.held_turn_degrees (GunView).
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
## The teammate (its peer_id) this player is holding the use action to help
## up or heal with a med kit (its own id: healing itself), or 0: set by
## scripts/help_acts.gd on the machine that moves this player (want) and on
## the host (host_hold). While it is set the player neither fires nor
## shoves, and the host refuses its shots.
var help_wanted_id: int = 0
## Going down: the place (a Weapons.Carry) in hand when this player went
## down, given back when it gets up; -1 when not down.
var held_before_down: int = -1
## Med kits carried (0 to MAX_MED_KITS). The HOST's is the true number: it
## gives (a pickup, the start of a run, the safe room) and spends (a heal:
## scripts/help_acts.gd); the owner's machine is told (_receive_med_kits),
## nobody else. Other machines' copies of this player keep 0.
var med_kits: int = 0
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
## Seconds a weapon just taken in hand cannot fire.
const SWITCH_TIME: float = 0.4
## The host's count of a client's ammunition (see the header): a shot that
## arrives while the host's own copy of that client's reload is still
## running is let complete the steps due within this many physics steps
## (0.15 s): the reload request and the shot travel at different speeds, so
## the host's reload may end that much after the client's. First guess,
## cheap to change; it is also how much sooner than the data file allows a
## modified client can have its rounds.
const RELOAD_SLACK_STEPS: int = 9
## Physics steps after a shot message during which its pellets' hits are paid
## from that shot (1 s). The hits follow it in the same frame on the same
## ordered channel, so they arrive with it; this only stops a shot's unused
## pellets being kept for later. First guess, cheap to change.
const SHOT_HITS_STEPS: int = 60
## Most requests the owner's machine remembers as not yet answered: beyond
## that the oldest are forgotten (the host has long seen them).
const MAX_PENDING_ASKS: int = 512
## Seconds the view takes to zoom in or out when the scope goes up or down.
const SCOPE_TIME: float = 0.12
## A weapon reserve that never runs out (see WeaponData.starting_reserve).
const ENDLESS: int = -1
## Most med kits a player carries at once. First guess, cheap to change.
const MAX_MED_KITS: int = 1
## The name over a remote copy's head: how high above its feet, and its size.
const NAME_HEIGHT: float = 2.1
const NAME_FONT_SIZE: int = 48
const NAME_PIXEL_SIZE: float = 0.005
## The DownMarker over a downed player (other machines): how high above its
## feet, its size and outline, and its colours, plain and with the bleed-out
## running low (DownRules.marker_low_seconds). Looks only, a stand-in.
const DOWN_MARKER_HEIGHT: float = 1.4
const DOWN_MARKER_FONT_SIZE: int = 64
const DOWN_MARKER_OUTLINE: int = 12
const DOWN_MARKER_COLOR: Color = Color(1.0, 0.85, 0.2)
const DOWN_MARKER_LOW_COLOR: Color = Color(1.0, 0.2, 0.15)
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
## The Head node's height standing (from the scene); lowered while down.
var _standing_eye: float = 1.6
## Remote copies: the label over a downed player (DOWN and its bleed-out), or
## null; made the first time this player goes down.
var _down_marker: Label3D = null

## Host, for a client's player: how many ammunition requests (AmmoAsk) the
## host has received from its owner, and how many of those, and of its hits,
## it refused. Tests read them.
var ammo_seen: int = 0
var ammo_refusals: int = 0
## Host, for a client's player: per carried place, whether the owner is to
## be sent the host's count (at the end of the physics step, and only while
## that weapon is not reloading).
var _ammo_dirty: Array[bool] = [false, false]
## Host, for a client's player: hits still to be paid from the last shot
## message, and the physics frame after which they lapse.
var _shot_hits_left: int = 0
var _shot_hits_until: int = 0
## Host, for a client's player: restocks (respawn) whose owner has not yet
## said it applied them (_submit_restocked). While above zero, the owner's
## shot, hit and reload requests were sent before the restock and are
## ignored: they belong to the rounds it replaced (awaits_restock).
var _restocks_unanswered: int = 0
## Owner's machine of a client: requests sent so far, and those the host has
## not yet said it has seen: [number, AmmoAsk, carried place].
var _ammo_sent: int = 0
var _ammo_pending: Array = []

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
	for carry: int in guns.size():
		var gun: Weapon = guns[carry]
		gun.exclude_body(self)
		gun.shot_fired.connect(_on_shot_fired)
		gun.fired.connect(_on_gun_fired.bind(carry))
		gun.reload_started.connect(_on_gun_reload_started.bind(carry))
		gun.reload_finished.connect(_on_gun_reload_finished.bind(carry))
		gun.dry_fired.connect(_on_gun_dry_fired)
	health.died.connect(_on_health_died)
	health.revived.connect(_on_health_revived)
	health.down_rules = DownRules.current()
	health.went_down.connect(_on_health_went_down)
	health.got_up.connect(_on_health_got_up)
	health.protection_changed.connect(protection_changed.emit)
	_standing_eye = head.position.y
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
	if not _is_headless():
		ProtectionRing.attach(self)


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
	return wants_aim and is_standing() and weapon.data != null and weapon.data.scope_zoom > 1.0 and not weapon.is_reloading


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


## True when a shove would go off now: standing, not helping a teammate up, a
## gun in hand (not a blade), and the wait since the last one over (`early`
## seconds of it forgiven).
func can_shove(early: float = 0.0) -> bool:
	return is_standing() and help_wanted_id == 0 and weapon != null and weapon.data != null and not weapon.data.melee and _shove_wait <= early


## True when the weapon in hand may attack now: standing and not helping a
## teammate up; or down with the pistol in hand (nothing else fires from the
## ground). The host asks it of its own copy before judging any shot or hit.
func may_attack() -> bool:
	if is_standing():
		return help_wanted_id == 0
	return is_down() and weapon_kind == Weapons.Kind.PISTOL


## What the gun in hand's fire interval is multiplied by now: the rules'
## fire_interval_scale while down, else 1.
func fire_interval_scale() -> float:
	return health.down_rules.fire_interval_scale if is_down() and health.down_rules != null else 1.0


## The place (a Weapons.Carry) of the pistol this player carries, or -1.
func pistol_place() -> int:
	for carry: int in guns.size():
		if guns[carry] != null and guns[carry].data == Weapons.data(Weapons.Kind.PISTOL):
			return carry
	return -1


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
	# The host's credit for a shot's pellets belongs to the weapon put away.
	_shot_hits_left = 0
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


## True while this player is down: at zero health, not dead, bleeding out
## (scripts/health.gd). A downed player is still alive.
func is_down() -> bool:
	return health.is_down


## True while this player, just helped up, takes no damage (Health).
func is_protected() -> bool:
	return health.is_protected()


## True for a living player who is not down: the one who can move, use doors,
## shove and help others.
func is_standing() -> bool:
	return not health.is_dead and not health.is_down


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
## refills the weapon and takes the mouse pointer back. `restock` true (a
## section's start in a safe room): the guns get the level's restock
## (DifficultyData.restock_fraction of what they miss) instead of a full refill.
func respawn(at: Vector3, restock: bool = false) -> void:
	_respawn_here(at, restock)
	Net.send_ready(self, &"_receive_respawn", [at, restock])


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
	if _keeps_count_for_client():
		_send_ammo_corrections()
	_update_down_marker()
	if not is_local():
		_follow_network(delta)
		return
	if is_alive():
		if reads_input:
			_read_input()
		_move(delta)
		if is_standing():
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
	# Down: no walking and no jump; only gravity.
	var down: bool = is_down()
	if not is_on_floor():
		velocity.y -= _gravity * delta
	elif wants_jump and not down:
		velocity.y = jump_velocity

	var intent: Vector2 = Vector2.ZERO if down else move_intent.limit_length(1.0)
	# The body only ever turns about the vertical axis, so its basis is level.
	var wish: Vector3 = (transform.basis.x * intent.x - transform.basis.z * intent.y)
	var speed: float = sprint_speed if (wants_sprint and intent.y > 0.0) else walk_speed
	var target := Vector2(wish.x, wish.z) * speed
	var current := Vector2(velocity.x, velocity.z)
	var rate: float = ground_acceleration if is_on_floor() else air_acceleration
	current = current.move_toward(target, rate * delta)
	if down:
		current = Vector2.ZERO
	velocity.x = current.x
	velocity.z = current.y
	move_and_slide()


## Owner's machine: acts on the wants_held intent and tells the others.
## Only while standing (the caller checks); a helper may change weapon.
func _change_weapon() -> void:
	if wants_held < 0 or not hold(wants_held):
		return
	if multiplayer.is_server():
		Net.send_ready(self, &"_receive_held", [held])
	else:
		note_ammo_request(AmmoAsk.HELD, held)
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
	if not may_attack():
		# Down without the pistol in hand, or helping a teammate up: the
		# trigger does nothing, and no press is remembered for later.
		_fire_buffer = 0.0
		_trigger_was_down = wants_fire
		return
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


## The gun in hand clicked empty (nothing to load): the press is answered, so
## it is not remembered to click again when the click's interval ends. A held
## automatic trigger still clicks once per interval (it pulls every step).
func _on_gun_dry_fired() -> void:
	_fire_buffer = 0.0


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
## host's copy follows (it judges that client's hits by the weapon in hand,
## and keeps its count: host_held) and the others are told.
@rpc("any_peer", "call_remote", "reliable")
func _submit_held(carry: int) -> void:
	if not multiplayer.is_server() or multiplayer.get_remote_sender_id() != peer_id:
		return
	if host_held(carry):
		Net.send_ready(self, &"_receive_held", [held], [peer_id])


## Runs on the other machines: the host saying what a player has in hand.
@rpc("authority", "call_remote", "reliable")
func _receive_held(carry: int) -> void:
	if not is_local():
		hold(carry)


@rpc("authority", "call_remote", "reliable")
func _receive_respawn(at: Vector3, restock: bool = false) -> void:
	_respawn_here(at, restock)


## What the guns get back on a respawn: everything, or the level's restock.
func _restock_fraction(restock: bool) -> float:
	return Difficulties.current().restock_fraction if restock else 1.0


func _respawn_here(at: Vector3, restock: bool = false) -> void:
	position = at
	velocity = Vector3.ZERO
	_net_position = at
	var fraction: float = _restock_fraction(restock)
	if is_local():
		for gun: Weapon in guns:
			gun.restock(fraction)
			if is_bot():
				gun.in_reserve = ENDLESS
		_trigger_was_down = false
		if _gun_view != null:
			_gun_view.equip()
		if reads_input and not _is_headless():
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		_forget_asks_before_restock()
		if is_own() and not multiplayer.is_server():
			# After every shot and reload sent before it, on their channel:
			# the host pays nothing more from those (host_restocked).
			_submit_restocked.rpc_id(1)
	elif _keeps_count_for_client():
		# The restock, on the host's count, by the same rule: and the owner is
		# sent the host's numbers after its own (see _send_ammo_corrections).
		for carry: int in guns.size():
			guns[carry].restock(fraction)
			_ammo_dirty[carry] = true
		_shot_hits_left = 0
		# Shots, hits and reloads its owner sent before it applies this
		# restock are still on their way: they belong to the rounds before it.
		_restocks_unanswered += 1


# --- Ammunition: the host's count of a client's rounds ---------------------

## True on the host for a player a client owns: the host's copy of its
## weapons is then the true count. False for the host's own player and the
## bots (their weapons are counted where they fire, which is the host) and on
## every other machine.
func _keeps_count_for_client() -> bool:
	return multiplayer.is_server() and not is_local()


## A gun in this player's hand fired a shot. A client's own player tells the
## host, before the shot's hits (Weapon.fired comes first).
func _on_gun_fired(carry: int) -> void:
	if multiplayer.is_server():
		# The host's own player and the bots: the weapon's own count is the host's.
		return
	if not is_own():
		return
	note_ammo_request(AmmoAsk.FIRED, carry)
	_submit_fired.rpc_id(1)


## A reload began. A client's own player asks the host for the same one.
func _on_gun_reload_started(_duration: float, carry: int) -> void:
	if multiplayer.is_server() or not is_own():
		return
	note_ammo_request(AmmoAsk.RELOAD, carry)
	_submit_reload.rpc_id(1)


## A reload ended (loaded, cancelled by a shot, dropped by a change of weapon
## or a restock). On the host, for a client's player: its owner is sent the
## host's count.
func _on_gun_reload_finished(carry: int) -> void:
	if _keeps_count_for_client():
		_ammo_dirty[carry] = true


## Owner's machine of a client: remembers one request sent to the host, so a
## correction can tell which of them the host had seen when it sent it.
func note_ammo_request(ask: AmmoAsk, carry: int) -> void:
	_ammo_sent += 1
	_ammo_pending.append([_ammo_sent, ask, carry])
	if _ammo_pending.size() > MAX_PENDING_ASKS:
		_ammo_pending.pop_front()


## Owner's machine: requests the host has not yet said it has seen.
func pending_ammo_requests() -> int:
	return _ammo_pending.size()


## Owner's machine, applying a restock: the shots and reloads it sent before
## are forgotten (the host ignores them: awaits_restock), so a correction
## from the host is not lessened by them. A change of weapon on its way is
## kept: the host still applies it.
func _forget_asks_before_restock() -> void:
	_ammo_pending = _ammo_pending.filter(func(entry: Array) -> bool: return int(entry[1]) == AmmoAsk.HELD)


## Host, for a client's player: true while a restock has been applied here
## that its owner has not yet said it applied. Its shot, hit and reload
## requests until then were sent for the rounds before the restock, and are
## ignored (host_fired, host_reload, HitRules.pay_for_hit): a shot fired just
## before a new round or section must not spend a round of the new magazine.
func awaits_restock() -> bool:
	return _restocks_unanswered > 0


## Host, for a client's player: its owner says it applied a restock (sent
## after every request of the rounds before, on their ordered channel). More
## of these than restocks change nothing.
func host_restocked() -> void:
	_restocks_unanswered = maxi(_restocks_unanswered - 1, 0)


## Host, for a client's player: its owner says a shot went off. Refused (and
## the owner corrected) when the player is dead, holds a blade, has shot
## faster than its gun allows (HitRules.spend_shot) or had no round on the
## host's count (Weapon.host_spend_round, which first completes a reload
## due within RELOAD_SLACK_STEPS). Accepted: one round spent, and the next
## hits, up to the gun's pellets, are paid from this shot. `now_msec` is the
## bucket's clock (-1: now). Returns whether it was accepted.
func host_fired(now_msec: int = -1) -> bool:
	if not multiplayer.is_server():
		return false
	ammo_seen += 1
	if awaits_restock():
		# Fired before its owner had the restock: from the rounds it replaced.
		return false
	if _host_take_shot(now_msec):
		return true
	# A refused shot has no pellets: hits sent for it must not be paid from
	# what the shot before left (only here: host_reload refuses too).
	_shot_hits_left = 0
	_host_refused()
	return false


## Host, for a client's player: pays for one hit of the gun in hand (see
## HitRules.pay_for_hit): a pellet of the last shot message while it lasts,
## or else a shot of its own (a round and a shot's tokens), in which case the
## owner is sent the host's count. False, and the hit refused, when neither
## can be paid.
func host_pay_hit(now_msec: int = -1) -> bool:
	if _shot_hits_left > 0 and Engine.get_physics_frames() <= _shot_hits_until:
		_shot_hits_left -= 1
		return true
	# No shot message paid for this hit: a modified client, or one whose hit
	# lapsed. Either way the owner is told the count the host now has.
	_ammo_dirty[held] = true
	if not _host_take_shot(now_msec):
		ammo_refusals += 1
		return false
	_shot_hits_left -= 1
	return true


## Host, for a client's player: its owner asks for a reload of the weapon in
## hand. Started on the host's copy by the data file's rules (room in the
## magazine, spare rounds, none already under way; the pump's wait after a
## shot is not asked for: start_reload(true)), taking no numbers from the
## client; the rounds come only when the host's own reload has run its
## time. Refused (and the owner corrected) otherwise. Returns whether it began.
func host_reload() -> bool:
	if not multiplayer.is_server():
		return false
	ammo_seen += 1
	if awaits_restock():
		# Asked before its owner had the restock, which ended that reload there.
		return false
	var began: bool = is_alive() and weapon.data != null and not weapon.data.melee and weapon.start_reload(true)
	if not began:
		_host_refused()
	return began


## Host, for a client's player: its owner took the weapon in `carry` in hand.
## The host's copy follows (a reload under way is dropped, as on the owner's
## machine), and the owner is sent the host's count of both. Refused while
## down (a downed player keeps the pistol: a modified client asking gains
## nothing), and the owner then corrected the same way. Returns whether
## anything changed.
func host_held(carry: int) -> bool:
	ammo_seen += 1
	var changed: bool = is_standing() and hold(carry)
	for place: int in guns.size():
		_ammo_dirty[place] = true
	return changed


func _host_take_shot(now_msec: int) -> bool:
	if not is_alive() or weapon.data == null or weapon.data.melee or not may_attack():
		return false
	if not HitRules.spend_shot(peer_id, weapon.data, Time.get_ticks_msec() if now_msec < 0 else now_msec, fire_interval_scale()):
		return false
	if not weapon.host_spend_round(float(RELOAD_SLACK_STEPS) / Engine.physics_ticks_per_second):
		return false
	_shot_hits_left = maxi(weapon.data.pellets, 1)
	_shot_hits_until = Engine.get_physics_frames() + SHOT_HITS_STEPS
	return true


func _host_refused() -> void:
	ammo_refusals += 1
	_ammo_dirty[held] = true


## Host: the magazine count of each carried place, with its weapon's data
## ([data, rounds] in Weapons.Carry order), for a place being taken over.
func magazines() -> Array:
	var result: Array = []
	for gun: Weapon in guns:
		result.append([gun.data, gun.in_magazine])
	return result


## Host: this player takes over a place: each carried weapon of the same
## kind as the one the place had (`from`, see magazines()) keeps that one's
## magazine. Spare rounds stay this player's own (a bot's never run out).
func take_magazines(from: Array) -> void:
	for carry: int in mini(guns.size(), from.size()):
		var was: Array = from[carry]
		if guns[carry].data == was[0]:
			guns[carry].set_rounds(int(was[1]), guns[carry].in_reserve)


## Host: sends the owner of this client's player the host's count of every
## carried weapon now (a late joiner, after the message that creates it).
func send_all_ammo_to_owner() -> void:
	for carry: int in guns.size():
		_send_ammo(carry)


## Host, each physics step: sends the owner the count of each weapon that
## changed by the host's own rules (a refusal, a reload's end, a change of
## weapon, a restock) and is not reloading now; a reload's count is sent
## when it ends. Never once per shot.
func _send_ammo_corrections() -> void:
	for carry: int in guns.size():
		if _ammo_dirty[carry] and not guns[carry].is_reloading:
			_ammo_dirty[carry] = false
			_send_ammo(carry)


func _send_ammo(carry: int) -> void:
	if not _keeps_count_for_client() or not multiplayer.get_peers().has(peer_id):
		return
	_receive_ammo.rpc_id(peer_id, carry, guns[carry].in_magazine, guns[carry].in_reserve, ammo_seen)


## Runs on a client's own player: the host's count of the weapon in `carry`
## as it was after the host had seen `seen` of this machine's requests.
@rpc("authority", "call_remote", "reliable")
func _receive_ammo(carry: int, magazine: int, reserve: int, seen: int) -> void:
	apply_host_ammo(carry, magazine, reserve, seen)


## Owner's machine: takes the host's count (see _receive_ammo). Requests sent
## after the host's count was taken are still on their way: shots among them
## are taken off it (the host will spend them); while a reload or a change of
## weapon is on its way, the count is left for the host's next one (which
## that request always brings). With nothing on its way, a reload still
## running here is dropped (the host's has ended). ammo_corrected when the
## numbers shown change.
func apply_host_ammo(carry: int, magazine: int, reserve: int, seen: int) -> void:
	if not is_own() or carry < 0 or carry >= guns.size() or guns[carry] == null:
		return
	while not _ammo_pending.is_empty() and int(_ammo_pending[0][0]) <= seen:
		_ammo_pending.pop_front()
	var shots: int = 0
	for entry: Array in _ammo_pending:
		var ask: int = entry[1]
		if ask == AmmoAsk.HELD or (ask == AmmoAsk.RELOAD and int(entry[2]) == carry):
			return
		if ask == AmmoAsk.FIRED and int(entry[2]) == carry:
			shots += 1
	var gun: Weapon = guns[carry]
	if shots == 0:
		gun.drop_reload()
	if gun.set_rounds(maxi(magazine - shots, 0), reserve):
		ammo_corrected.emit(gun)


# --- Med kits and ammunition boxes (the host's) ---------------------------------

## Host: this player now carries `count` med kits (held to 0..MAX_MED_KITS).
## A client's player's owner is sent the number, always (even unchanged: a
## late joiner learns it this way); nobody else is told.
func host_set_med_kits(count: int) -> void:
	if not multiplayer.is_server():
		return
	var new_count: int = clampi(count, 0, MAX_MED_KITS)
	var changed: bool = new_count != med_kits
	med_kits = new_count
	if changed:
		med_kits_changed.emit(med_kits)
	if not is_bot() and not is_local() and multiplayer.get_peers().has(peer_id):
		_receive_med_kits.rpc_id(peer_id, med_kits)


## Runs on a client's own player: the host's number of med kits it carries.
@rpc("authority", "call_remote", "reliable")
func _receive_med_kits(count: int) -> void:
	if not is_own():
		return
	var changed: bool = count != med_kits
	med_kits = count
	if changed:
		med_kits_changed.emit(med_kits)


## True when an ammunition box would give this player anything now: a
## standing person (never a bot: a bot's spare rounds never run out) with a
## counted gun below the level's starting spare rounds (DifficultyData.box_helps).
## An endless gun is never short.
func box_would_help() -> bool:
	if is_bot() or not is_standing():
		return false
	var data: DifficultyData = Difficulties.current()
	for gun: Weapon in guns:
		if gun != null and data.box_helps(gun.data, gun.in_reserve):
			return true
	return false


## Host: this player takes an ammunition box: each carried counted gun gets
## the level's box_share of its starting spare rounds, capped at them
## (DifficultyData.box_topped_up); endless ones are left alone. On a client's
## player that is the host's count, and its owner is sent it the usual way
## (_send_ammo_corrections). Returns false, changing nothing, when the box
## would give nothing (box_would_help).
func host_take_box() -> bool:
	if not multiplayer.is_server() or not box_would_help():
		return false
	var data: DifficultyData = Difficulties.current()
	for carry: int in guns.size():
		var gun: Weapon = guns[carry]
		var topped: int = data.box_topped_up(gun.data, gun.in_reserve)
		if topped != gun.in_reserve:
			gun.set_rounds(gun.in_magazine, topped)
			if _keeps_count_for_client():
				_ammo_dirty[carry] = true
	return true


# --- Network: ammunition requests, run on the host --------------------------

## A client's player fired a shot (hit or miss). Carries nothing: the host
## judges it from its own copy (host_fired). Reliable on channel 0, the same
## ordered channel as the reload request before it and the hits after it.
@rpc("any_peer", "call_remote", "reliable")
func _submit_fired() -> void:
	if not multiplayer.is_server() or multiplayer.get_remote_sender_id() != peer_id:
		return
	host_fired()


## A client's player began a reload of the weapon in hand. Carries nothing
## (host_reload).
@rpc("any_peer", "call_remote", "reliable")
func _submit_reload() -> void:
	if not multiplayer.is_server() or multiplayer.get_remote_sender_id() != peer_id:
		return
	host_reload()


## A client's player applied a restock the host sent (_receive_respawn).
## Carries nothing; on the same ordered channel as the shots before it
## (host_restocked).
@rpc("any_peer", "call_remote", "reliable")
func _submit_restocked() -> void:
	if not multiplayer.is_server() or multiplayer.get_remote_sender_id() != peer_id:
		return
	host_restocked()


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


# --- Death, and going down ---------------------------------------------------

func _on_health_died(_source: Node) -> void:
	velocity = Vector3.ZERO
	help_wanted_id = 0
	_show_down_marker(false)
	if _body_model != null:
		# A remote copy lies down so the others can see who is out.
		_body_model.rotation = Vector3(deg_to_rad(90.0), 0.0, 0.0)
		_body_model.position = Vector3(0.0, 0.4, 0.5)
	died.emit()


func _on_health_revived() -> void:
	_back_on_feet()
	if _body_model != null:
		_body_model.rotation = Vector3.ZERO
		_body_model.position = Vector3(0.0, 0.9, 0.0)
	_tell_held_later()


## Host, on getting up or coming back from dead: tells every machine what is
## in hand, deferred to the end of this frame so the message goes AFTER the
## health state that Health sends once its signal returns (one ordered
## channel). A machine that joined while this player was down or dead made
## its copy with the weapon of that moment and may restore a stale one when
## the state arrives; this word, arriving last, then sets it right.
func _tell_held_later() -> void:
	if multiplayer.is_server():
		_tell_held.call_deferred()


func _tell_held() -> void:
	if is_inside_tree() and is_alive():
		Net.send_ready(self, &"_receive_held", [held])


## Every machine: this player went down (the host decided; see Health). It
## stops where it is, the eye drops to the ground (the shots come from there
## too), the pistol, if carried, is put in hand (a reload or a scope on the
## gun that was in hand is dropped) and fires DownRules.fire_interval_scale
## times slower; a player who carries the machete keeps what it has in hand
## and cannot attack (may_attack). Done the same on every machine, so no
## message about the weapon is needed. Other machines lay the capsule down and
## show the DownMarker label over it.
func _on_health_went_down() -> void:
	velocity = Vector3.ZERO
	help_wanted_id = 0
	held_before_down = held
	var rules: DownRules = health.down_rules
	var place: int = pistol_place()
	if place >= 0 and place != held:
		hold(place)
	for gun: Weapon in guns:
		gun.interval_scale = rules.fire_interval_scale
	head.position.y = _standing_eye - rules.eye_drop
	_fire_buffer = 0.0
	_shove_was_down = wants_shove
	if _body_model != null:
		# Lying on its side, lower than a dead one's, so the two differ a little.
		_body_model.rotation.z = deg_to_rad(90.0)
		_body_model.position = Vector3(0.0, 0.4, 0.0)
	_show_down_marker(true)
	went_down.emit()


## Every machine: this player is up again from down (helped up, or a new round
## or section). It stands where it lay with the weapon it had in hand before.
## The host then tells every machine what is in hand (after the standing
## state: _tell_held_later), so a machine that joined while it was down (and
## never saw what it held before) agrees. The same after coming back from
## dead (_on_health_revived).
func _on_health_got_up() -> void:
	_back_on_feet()
	if _body_model != null:
		_body_model.rotation.z = 0.0
		_body_model.position = Vector3(0.0, 0.9, 0.0)
	_tell_held_later()
	got_up.emit()


## Undoes what going down changed: the eye, the slower fire, the weapon in hand.
func _back_on_feet() -> void:
	head.position.y = _standing_eye
	for gun: Weapon in guns:
		gun.interval_scale = 1.0
	if held_before_down >= 0 and held_before_down != held:
		hold(held_before_down)
	held_before_down = -1
	_show_down_marker(false)


## Remote copies: shows or hides the label over a downed player (made the
## first time). A 3D label in the world, so a headset shows it the same way.
func _show_down_marker(shown: bool) -> void:
	if _body_model == null:
		return
	if _down_marker == null:
		if not shown:
			return
		_down_marker = Label3D.new()
		_down_marker.name = "DownMarker"
		_down_marker.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		_down_marker.no_depth_test = true
		_down_marker.font_size = DOWN_MARKER_FONT_SIZE
		_down_marker.pixel_size = NAME_PIXEL_SIZE
		_down_marker.outline_size = DOWN_MARKER_OUTLINE
		_down_marker.position = Vector3(0.0, DOWN_MARKER_HEIGHT, 0.0)
		add_child(_down_marker)
	_down_marker.visible = shown
	_update_down_marker()


## Remote copies, each physics step while down: "DOWN" and the seconds of
## bleed-out left, in DOWN_MARKER_COLOR, turning DOWN_MARKER_LOW_COLOR when
## fewer than DownRules.marker_low_seconds are left.
func _update_down_marker() -> void:
	if _down_marker == null or not _down_marker.visible:
		return
	var left: float = health.bleed_seconds_left()
	_down_marker.text = "DOWN  %d s" % ceili(left)
	_down_marker.modulate = DOWN_MARKER_LOW_COLOR if left < health.down_rules.marker_low_seconds else DOWN_MARKER_COLOR


## The DownMarker label's text, for tests ("" when there is none or it is hidden).
func down_marker_text() -> String:
	return _down_marker.text if _down_marker != null and _down_marker.visible else ""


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
