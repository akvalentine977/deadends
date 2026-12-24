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
## Carrying: a player carries two of them, one per Carry place: a SECONDARY
## (the pistol or the machete) and a PRIMARY (the shotgun, the assault rifle or the sniper
## rifle). carry_of() says which place a kind goes in.
## Scope: what a player starts with, chosen by launch arguments (--weapon=,
## --primary=, --secondary=). No picking guns up yet. All static.

enum Kind { PISTOL, SHOTGUN, RIFLE, SNIPER, MACHETE }

## The two places a player carries a weapon in. Key 1 is the secondary and
## key 2 the primary.
enum Carry { SECONDARY, PRIMARY }

## The place each kind is carried in, in Kind order.
const CARRY_OF: Array[int] = [Carry.SECONDARY, Carry.PRIMARY, Carry.PRIMARY, Carry.PRIMARY, Carry.SECONDARY]
## What is carried in each place when nothing else is asked for, in Carry order.
const DEFAULT_KINDS: Array[int] = [Kind.PISTOL, Kind.RIFLE]

## What --weapon= accepts for each kind, in Kind order.
const NAMES: Array[String] = ["pistol", "shotgun", "rifle", "sniper", "machete"]
## The data file of each kind, in Kind order.
const DATA_PATHS: Array[String] = [
	"res://data/weapons/pistol.tres",
	"res://data/weapons/shotgun.tres",
	"res://data/weapons/assault_rifle.tres",
	"res://data/weapons/sniper_rifle.tres",
	"res://data/weapons/machete.tres",
]


## `kind` if it is one of the guns, else PISTOL.
static func valid(kind: int) -> int:
	return kind if kind >= 0 and kind < NAMES.size() else Kind.PISTOL


## The place (a Carry) that `kind` is carried in.
static func carry_of(kind: int) -> int:
	return CARRY_OF[valid(kind)]


## The other place: PRIMARY for SECONDARY and the reverse.
static func other_carry(carry: int) -> int:
	return Carry.SECONDARY if carry == Carry.PRIMARY else Carry.PRIMARY


## What a player holding `held_kind` carries in its other place: `asked` if
## that is a kind and belongs there, else that place's default.
static func other_kind_for(held_kind: int, asked: int) -> int:
	var place: int = other_carry(carry_of(held_kind))
	if asked >= 0 and asked < NAMES.size() and CARRY_OF[asked] == place:
		return asked
	return DEFAULT_KINDS[place]


## The kind called `name` (any letter case), or -1.
static func named(name: String) -> int:
	return NAMES.find(name.strip_edges().to_lower())


## The numbers of gun `kind` (the pistol's for a kind that does not exist).
static func data(kind: int) -> WeaponData:
	return load(DATA_PATHS[valid(kind)]) as WeaponData


## The kind whose data file `weapon_data` is (the same loaded resource), or
## -1 for any other WeaponData (a test's copy).
static func kind_of(weapon_data: WeaponData) -> int:
	if weapon_data == null:
		return -1
	for kind: int in DATA_PATHS.size():
		if data(kind) == weapon_data:
			return kind
	return -1
