class_name PlayerStatus
extends RefCounted
## PlayerStatus -- what can be known of one player at a glance, on any
## machine: the data behind a status block, kept apart from its drawing.
##
## Purpose: one object per player, filled and kept current by
## scripts/status_board.gd (Main/StatusBoard). The HUD's status column
## (scripts/status_block.gd) only reads it; a headset could show the same
## object another way (a wrist panel). Nothing here decides anything.
## Fields: the place's name and slot, health and its maximum, down and dead,
## the bleed-out left as a fraction (1 standing, 0 at death), protected (the
## short protection after being helped up), for each carried weapon
## (Weapons.Carry order) its kind, rounds in the magazine and spare, which
## one is in hand, and the items carried (med kits, a count).
## Rounds: a spare count of Player.ENDLESS never runs out; a melee weapon has
## NO_ROUNDS in both; UNKNOWN until this machine has been told (another
## player's rounds come only from the host's messages: StatusBoard).
## Signals: status_changed, once after any field changed (commit()).
## Side effects: none; it holds values and emits its signal.
## Scope: med kits are the only item today; another item is one more Item
## value, one more count in `items()`, and one more icon entry in
## scripts/status_looks.gd.

## Emitted (by commit) when any field differs from the last commit.
signal status_changed

## The items a player can carry, one icon each per item carried.
enum Item { MED_KIT }

## The rounds of a weapon that uses none (a blade).
const NO_ROUNDS: int = -2
## Rounds this machine has not been told yet.
const UNKNOWN: int = -3

## The player's network id (below zero: a bot), its place and the place's name.
var peer_id: int = 0
var slot: int = -1
var name: String = ""
var health: float = 0.0
var max_health: float = 0.0
var down: bool = false
var dead: bool = false
## The bleed-out left, 0 to 1: 1 while standing, falling while down (a hit
## while down makes it jump), 0 when dead.
var bleed_fraction: float = 1.0
var protected: bool = false
## Per carried place (Weapons.Carry order): the Weapons.Kind (-1: none), the
## rounds in the magazine and the spare rounds (see the header).
var kinds: Array[int] = [-1, -1]
var magazines: Array[int] = [UNKNOWN, UNKNOWN]
var spares: Array[int] = [UNKNOWN, UNKNOWN]
## The place (a Weapons.Carry) in hand.
var in_hand: int = Weapons.Carry.SECONDARY
## Med kits carried.
var med_kits: int = 0

var _last: Array = []


## True when the weapon carried in `carry` uses no rounds (a blade).
func is_melee(carry: int) -> bool:
	return magazines[carry] == NO_ROUNDS


## True when the spare rounds of the weapon in `carry` never run out.
func is_endless(carry: int) -> bool:
	return spares[carry] == Player.ENDLESS


## True when this machine has been told the rounds of the weapon in `carry`.
func rounds_known(carry: int) -> bool:
	return magazines[carry] != UNKNOWN


## The items carried, one entry per item (an icon each), in Item order.
func items() -> Array[int]:
	var result: Array[int] = []
	for i in maxi(med_kits, 0):
		result.append(Item.MED_KIT)
	return result


## Emits status_changed if any field differs from the last call. Returns
## whether it did.
func commit() -> bool:
	var now: Array = [peer_id, slot, name, health, max_health, down, dead, bleed_fraction, protected,
		kinds.duplicate(), magazines.duplicate(), spares.duplicate(), in_hand, med_kits]
	if now == _last:
		return false
	_last = now
	status_changed.emit()
	return true
