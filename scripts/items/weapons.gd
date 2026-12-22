class_name Weapons
extends RefCounted
## Weapons -- the guns a player can start with, by number.
##
## Purpose: one list of the guns that exist, so that a machine can say which
## one its player carries with a small number (a "kind") and every machine
## finds the same WeaponData for it. The numbers themselves are in the .tres
## files under res://data/weapons/.
## Networking: a kind travels in the messages that create a player
## (scripts/main.gd), so the host works a client's hits out from the right
## gun's data (scripts/hit_rules.gd). Anything out of range counts as PISTOL.
## Side effects: data() loads a resource file the first time it is asked.
## Scope: the gun a player starts with, chosen by the launch argument
## --weapon=NAME. No picking up or swapping guns yet. All static.

enum Kind { PISTOL, SHOTGUN, RIFLE, SNIPER }

## What --weapon= accepts for each kind, in Kind order.
const NAMES: Array[String] = ["pistol", "shotgun", "rifle", "sniper"]
## The data file of each kind, in Kind order.
const DATA_PATHS: Array[String] = [
	"res://data/weapons/pistol.tres",
	"res://data/weapons/shotgun.tres",
	"res://data/weapons/assault_rifle.tres",
	"res://data/weapons/sniper_rifle.tres",
]


## `kind` if it is one of the guns, else PISTOL.
static func valid(kind: int) -> int:
	return kind if kind >= 0 and kind < NAMES.size() else Kind.PISTOL


## The kind called `name` (any letter case), or -1.
static func named(name: String) -> int:
	return NAMES.find(name.strip_edges().to_lower())


## The numbers of gun `kind` (the pistol's for a kind that does not exist).
static func data(kind: int) -> WeaponData:
	return load(DATA_PATHS[valid(kind)]) as WeaponData
