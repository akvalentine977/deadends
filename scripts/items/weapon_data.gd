class_name WeaponData
extends Resource
## WeaponData -- the numbers that define one gun.
##
## Purpose: weapons are data, not code. A new gun is a new .tres file in
## res://data/weapons/ with different values here; scripts/weapon.gd reads them.
## Side effects: none. This is a plain container.

## Name shown on the HUD.
@export var display_name: String = "Weapon"
## Hit points removed per pellet that lands.
@export var damage: float = 25.0
## Seconds between shots.
@export var fire_interval: float = 0.25
## True: holding the trigger keeps firing. False: one shot per click.
@export var automatic: bool = false
## Rounds in a full magazine.
@export var magazine_size: int = 12
## Spare rounds carried at the start, outside the magazine. -1 means the spare
## rounds never run out (the HUD shows an infinity sign).
@export var starting_reserve: int = 60
## Seconds a reload takes; with `reload_one_at_a_time`, seconds PER ROUND.
@export var reload_time: float = 1.4
## How far a shot reaches, in metres.
@export var max_range: float = 100.0
## Pellets per shot. 1 for a pistol or rifle, more for a shotgun.
@export var pellets: int = 1
## Half-angle of the random cone each pellet is fired into, in degrees.
@export var spread_degrees: float = 0.0

## --- A blade or a club ---------------------------------------------------------

## True: a melee weapon. It uses no rounds and never reloads; the trigger
## swings it, once per `fire_interval`. A swing hurts the nearest living
## zombies (at most `pellets` of them, `damage` each, as melee damage) that
## are within `max_range` metres and within `melee_half_angle` of where the
## player looks, with nothing solid between.
@export var melee: bool = false
## Degrees either side of the view's direction a swing reaches (melee only).
@export var melee_half_angle: float = 50.0
## Seconds from the start of a swing until its damage is requested (melee
## only): the blade needs this long to cross the target. 0.0: at once. The
## zombies hurt are those in reach when the delay ends. Counted in physics steps.
@export var hit_delay: float = 0.0

## --- Aiming through a scope ---------------------------------------------------

## How many times closer things look while the player aims (the aim intent,
## the right mouse button): 4.0 is a 4x scope. 1.0: this gun has no scope and
## aiming does nothing. It changes what the owner sees and how fast the view
## turns, never where a shot goes.
@export var scope_zoom: float = 1.0

## --- Reloading one round at a time (a pump shotgun's tube) -------------------

## True: a reload loads ONE round per `reload_time` until the magazine is full
## or the reserve is empty, and firing (with at least one round loaded) cancels
## it. False: one reload takes `reload_time` and fills the whole magazine.
@export var reload_one_at_a_time: bool = false
## Seconds to chamber after a one-at-a-time reload that began with an EMPTY
## magazine (a pump to bring the first round up). Nothing fires in that time.
## Unused when `reload_one_at_a_time` is false.
@export var chamber_time: float = 0.45

## --- Looks (read by scripts/gun_view.gd and scripts/player.gd) ---------------

## True: the action is cycled (pumped) after EVERY shot. The spent shell is
## thrown out by the pump at the end of its backward stroke, not by the shot.
@export var pump_action: bool = false
## True: the bolt is worked after EVERY shot (handle up, bolt back, the spent
## case thrown at full back, bolt forward, handle down). The same idea as
## `pump_action`, a different motion; set at most one of the two. A bolt gun also
## opens its bolt for a one-round-at-a-time reload and holds it open while it loads.
@export var bolt_action: bool = false
## How hard the shot kicks the gun and the camera, as a multiple of the
## pistol's (1.0).
@export var recoil_scale: float = 1.0
## How big the muzzle flash is, as a multiple of the pistol's (1.0).
@export var flash_scale: float = 1.0
## The case this gun throws out: 0 a 9 mm brass case, 1 a 12-gauge shotshell,
## 2 a 5.56 mm rifle case, 3 a .308 rifle case (see EjectedShell.kind_for_casing).
@export_enum("9mm", "12 gauge", "5.56", ".308") var casing: int = 0
## How the whole gun is held during a reload (the pose that shows the magwell, or
## the loading port): where it moves (camera space, metres) and how it turns
## (degrees about X, Y, Z, applied roll first). The defaults are the pistol's pose
## (muzzle up, muzzle left, top rolled left); the assault rifle, the shotgun and
## the sniper set their own. A one-round-at-a-time reload holds the pose for as
## long as the loading lasts; a magazine reload eases in and out.
@export var reload_offset: Vector3 = Vector3(-0.06, 0.08, 0.0)
@export var reload_turn_degrees: Vector3 = Vector3(10.0, -55.0, 12.0)
## How the weapon is turned at rest in the hand, on top of the wrapper's own
## orientation (degrees about X, Y, Z in the node's Euler order: x lifts the
## wrapper's -Z end, y swings it to the left, z rolls it so +X goes down). Zero
## for a gun (it points straight ahead); a blade is held cocked up and inward.
## Looks only; GunView applies it (and a swing starts from it).
@export var held_turn_degrees: Vector3 = Vector3.ZERO
## The wrapper scene held in the hand (grip at its origin, barrel along -Z);
## empty keeps the player's default (the pistol).
@export_file("*.tscn") var model_path: String = ""
