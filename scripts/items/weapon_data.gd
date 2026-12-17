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
## Seconds a reload takes.
@export var reload_time: float = 1.4
## How far a shot reaches, in metres.
@export var max_range: float = 100.0
## Pellets per shot. 1 for a pistol or rifle, more for a shotgun.
@export var pellets: int = 1
## Half-angle of the random cone each pellet is fired into, in degrees.
@export var spread_degrees: float = 0.0
