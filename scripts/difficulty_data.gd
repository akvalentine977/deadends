class_name DifficultyData
extends Resource
## DifficultyData -- every number a difficulty level sets, in one schema.
##
## Purpose: a difficulty level is a data file of these numbers, one .tres per
## level under res://data/difficulty/ (the list, in order, with the names a
## player types and the names shown: scripts/difficulties.gd). The level in
## play is a session setting held in Net (Net.difficulty), the same on every
## machine; Difficulties.current() gives its numbers. A game started with no
## --difficulty plays the BASELINE file, which is the game exactly as it was
## before levels existed (number for number, the pistol's spare rounds
## counted); play.sh always names a level, so a person never plays it.
## What reads it, and when:
##   zombies       ZombieSpawner._create, on every machine, when a zombie is
##                 made (apply_to_zombie): health and the damage of its blow.
##                 A late joiner makes its copies the same way, then takes the
##                 host's current health for each.
##   waves         Main._ready, on every machine (apply_to_waves); only the
##                 host acts on them.
##   ammunition    Weapon, when it is made and on refill() (starting_spare),
##                 and on a safe room's restock at a section's start
##                 (restocked). The host's copy of a client's weapons is a
##                 Weapon too, so the host's count uses the same numbers.
##                 Bots keep endless spare rounds on every level.
##   going down    DownRules.current() is a DownRules filled from this
##                 (down_rules), so every going-down number comes from here.
##   med kits and  the starting and safe-room kits (scripts/main.gd), the
##   ammunition    pickups laid in each section (scripts/pickups.gd), a kit's
##   boxes         heal and its hold (scripts/help_acts.gd), and what a box
##                 gives (box_topped_up, scripts/player.gd); the hold that
##                 takes a pickup and each place's uses of a pile
##                 (pickup_seconds, pile_uses_per_player). The baseline
##                 lays none, gives none and starts everyone with none; it
##                 sets the taking rules too, since they are everyone's.
## Adding a number: add the @export var with UNSET as its default, add it to
## FIELDS with the direction it moves in from easy to legendary, and set it
## in all six files. tests/test_difficulty.gd fails until every file sets it
## (it reads each file's text) and until the five run the stated way.
## Defaults: every field's default is UNSET (-1), never a real number, so a
## field a file forgets is caught (missing_fields(), and the test) instead
## of quietly taking a value, and the Godot editor, which leaves default
## values out when it saves, never drops a real one.
## Side effects: none. A plain container; down_rules() builds its DownRules
## once.
## Scope: numbers only. Every value in the five level files is a first
## guess, cheap to change; the baseline file is pinned by the tests.

## The default of every field: "not set". Never a real value.
const UNSET: float = -1.0
## pistol_spare: the pistol's spare rounds counted like every gun's, or endless.
enum PistolSpare { COUNTED, ENDLESS }
## How a field moves from easy to legendary: up, down, or the same on every level.
const RISES: int = 1
const FALLS: int = -1
const SAME: int = 0
## Every field, with its direction from easy to legendary (a test checks
## the five files against it, and that no exported field is missing here).
const FIELDS: Array[Array] = [
	["zombie_health_scale", RISES],
	["zombie_damage_scale", RISES],
	["wave_base_size", RISES],
	["wave_growth", RISES],
	["wave_per_extra_player", RISES],
	["wave_spawn_gap", FALLS],
	["wave_break_seconds", FALLS],
	["pistol_spare_scale", FALLS],
	["shotgun_spare_scale", FALLS],
	["rifle_spare_scale", FALLS],
	["sniper_spare_scale", FALLS],
	["pistol_spare", FALLS],
	["restock_fraction", FALLS],
	["bleed_out_seconds", FALLS],
	["hit_slice_seconds", RISES],
	["down_fire_interval_scale", RISES],
	["help_reach", FALLS],
	["revive_seconds", RISES],
	["revive_health", FALLS],
	["zombie_prefers_standing_by", FALLS],
	["bot_help_range", SAME],
	["eye_drop", SAME],
	["marker_low_seconds", SAME],
	["bot_clear_range", SAME],
	["bot_break_range", SAME],
	["bot_rush_seconds", RISES],
	["protect_seconds", FALLS],
	["starting_kits", FALLS],
	["safe_room_kit", SAME],
	["kits_per_section", FALLS],
	["boxes_per_section", FALLS],
	["kit_heal_amount", SAME],
	["kit_heal_seconds", SAME],
	["box_share", SAME],
	["pickup_seconds", SAME],
	["pile_uses_per_player", SAME],
]
## The spare-round scale field of each Weapons.Kind, in Kind order ("" for a
## weapon with no rounds). A test checks it has one entry per kind.
const SPARE_FIELDS: Array[String] = ["pistol_spare_scale", "shotgun_spare_scale", "rifle_spare_scale", "sniper_spare_scale", ""]

## --- Zombies ---------------------------------------------------------------

## A zombie's hit points are its scene's (100) times this.
@export var zombie_health_scale: float = UNSET
## The damage of a zombie's blow is its scene's (10) times this.
@export var zombie_damage_scale: float = UNSET

## --- Zombie numbers (scripts/waves.gd; the spawner's own max_alive is a
## --- performance limit, scripts/main.gd MAX_ZOMBIES, and is not a level's) ---

## Zombies in wave 1 with one player (Waves.base_size).
@export var wave_base_size: int = -1
## Extra zombies in each wave after the first (Waves.growth).
@export var wave_growth: int = -1
## Share of a wave's size added for each player beyond the first
## (Waves.per_extra_player).
@export var wave_per_extra_player: float = UNSET
## Seconds between zombies being released during a wave (Waves.spawn_gap).
@export var wave_spawn_gap: float = UNSET
## Seconds between the end of one wave and the start of the next
## (Waves.break_time).
@export var wave_break_seconds: float = UNSET

## --- Ammunition --------------------------------------------------------------

## Each gun's spare rounds at the start are its data file's
## starting_reserve times its scale, rounded. The data files are not changed.
@export var pistol_spare_scale: float = UNSET
@export var shotgun_spare_scale: float = UNSET
@export var rifle_spare_scale: float = UNSET
@export var sniper_spare_scale: float = UNSET
## The pistol's spare rounds: counted (by pistol_spare_scale) or endless.
## The owner's rule: endless on hard and below only.
@export_enum("Counted", "Endless") var pistol_spare: int = -1
## The restock when a section begins in a safe room: this share of the
## rounds each gun is missing (from a full magazine and the level's starting
## spare rounds) is given back, the magazine first, rounded. 1.0: full. A new
## round after everyone died, a beaten wave's return of the dead and a new run
## still give everything.
@export var restock_fraction: float = UNSET

## --- Going down (read through DownRules.current(); see scripts/down_rules.gd) -

## Seconds a downed player lasts before he bleeds out.
@export var bleed_out_seconds: float = UNSET
## Seconds taken off that by each zombie hit while down.
@export var hit_slice_seconds: float = UNSET
## A downed player's pistol fires this many times slower than its data file says.
@export var down_fire_interval_scale: float = UNSET
## Metres (flat, feet to feet) a helper must be within.
@export var help_reach: float = UNSET
## Seconds the use action is held to help a teammate up.
@export var revive_seconds: float = UNSET
## Health a player has when helped up.
@export var revive_health: float = UNSET
## Metres further away a zombie counts a downed player than he is.
@export var zombie_prefers_standing_by: float = UNSET
## A standing bot goes to help a downed teammate within this many metres.
@export var bot_help_range: float = UNSET
## Metres the eye is lowered while down (a look: the same on every level).
@export var eye_drop: float = UNSET
## The marker over a downed player turns to its warning colour under this
## many seconds of bleed-out (a look: the same on every level).
@export var marker_low_seconds: float = UNSET
## A bot does not begin helping a downed teammate up while a living zombie
## is within this many metres (flat) of him; it fights instead. 0: off (it
## helps at once, the baseline).
@export var bot_clear_range: float = UNSET
## A bot already holding the help lets go and fights when a living zombie
## comes within this many metres (flat) of the downed teammate; below
## bot_clear_range so it does not flap. 0 with bot_clear_range 0: off.
@export var bot_break_range: float = UNSET
## With this many seconds of bleed-out left or fewer, a bot helps regardless
## of zombies (the deadline of the two ranges above).
@export var bot_rush_seconds: float = UNSET
## Seconds a player just helped up takes no damage of any kind (counted in
## physics steps on the host). 0: none (the baseline).
@export var protect_seconds: float = UNSET

## --- Med kits and ammunition piles (scripts/pickups.gd lays them in the
## --- street; scripts/help_acts.gd times the heal; scripts/player.gd holds
## --- what a player carries). The baseline sets the counts to 0: nothing. ---

## Med kits each player and bot carries when a run (or a restarted round)
## starts. A player carries at most Player.MAX_MED_KITS.
@export var starting_kits: int = -1
## 1: entering the next section through the safe room gives each player and
## bot who carries no med kit one. 0: it gives nothing.
@export var safe_room_kit: int = -1
## Med kits, and ammunition piles, the host lays in the street of each
## section (Pickups.plan_places spreads them along the route). The piles'
## field keeps its old name, boxes_per_section.
@export var kits_per_section: int = -1
@export var boxes_per_section: int = -1
## Hit points a med kit gives back (capped at full), and the seconds the use
## action is held to use one, on a teammate or on oneself.
@export var kit_heal_amount: float = UNSET
@export var kit_heal_seconds: float = UNSET
## One use of an ammunition pile (as a box once did) gives each carried counted gun this share of the
## level's starting spare rounds of that gun, capped at that number.
@export var box_share: float = UNSET
## Seconds the use action is held, without a break, within reach of a
## pickup and facing it, to take it (scripts/help_acts.gd's PICKUP act). One
## number for every kind. The rule is everyone's: the baseline sets it too.
@export var pickup_seconds: float = UNSET
## Times each place in the game (a person's or a bot's: Player.slot) may use
## one ammunition pile before it is spent for that place (scripts/pickups.gd).
## 0: no limit (negative is UNSET, never a real value). The baseline sets it
## too: the rule is everyone's.
@export var pile_uses_per_player: int = -1

var _down_rules: DownRules = null


## The fields of FIELDS this resource has left at UNSET (none for a good file).
func missing_fields() -> Array[String]:
	var missing: Array[String] = []
	for field: Array in FIELDS:
		if float(get(field[0])) < 0.0:
			missing.append(field[0])
	return missing


## The spare-round scale of gun `kind` (a Weapons.Kind); 1.0 for a weapon
## that is none of the listed kinds or has no rounds.
func spare_scale(kind: int) -> float:
	if kind < 0 or kind >= SPARE_FIELDS.size() or SPARE_FIELDS[kind] == "":
		return 1.0
	return float(get(SPARE_FIELDS[kind]))


## The spare rounds a weapon with `data` starts with on this level: the data
## file's starting_reserve times its kind's scale, rounded; -1 (endless) for a
## weapon whose file already says endless, and for the pistol when
## pistol_spare is ENDLESS. A blade, and a WeaponData that is none of the
## guns' files (a test's copy), keep the file's number.
func starting_spare(data: WeaponData) -> int:
	if data == null:
		return 0
	if data.melee or data.starting_reserve < 0:
		return data.starting_reserve
	var kind: int = Weapons.kind_of(data)
	if kind == Weapons.Kind.PISTOL and pistol_spare == PistolSpare.ENDLESS:
		return -1
	return roundi(data.starting_reserve * spare_scale(kind))


## The counts [magazine, spare] a weapon with `data` holding `magazine` and
## `spare` rounds has after a restock that gives back `fraction` of what it
## is missing (restock_fraction, for a safe room's), the magazine first,
## rounded. An endless spare stays endless and fills the magazine.
func restocked(data: WeaponData, magazine: int, spare: int, fraction: float) -> Vector2i:
	var full_spare: int = starting_spare(data)
	if data == null or data.melee:
		return Vector2i(magazine, spare)
	if full_spare < 0 or spare < 0:
		return Vector2i(data.magazine_size, -1)
	var missing_magazine: int = maxi(data.magazine_size - magazine, 0)
	var missing_spare: int = maxi(full_spare - spare, 0)
	var given: int = roundi(clampf(fraction, 0.0, 1.0) * (missing_magazine + missing_spare))
	var into_magazine: int = mini(given, missing_magazine)
	return Vector2i(magazine + into_magazine, spare + given - into_magazine)


## True when an ammunition box would give a weapon with `data` holding
## `spare` spare rounds anything: a counted gun (not a blade, not endless)
## below the level's starting spare rounds.
func box_helps(data: WeaponData, spare: int) -> bool:
	if data == null or data.melee or spare < 0:
		return false
	var full_spare: int = starting_spare(data)
	return full_spare >= 0 and spare < full_spare


## The spare rounds a weapon with `data` holding `spare` has after an
## ammunition box: box_share of the level's starting spare rounds added,
## capped at them. Unchanged for a blade, an endless gun, or a full one.
func box_topped_up(data: WeaponData, spare: int) -> int:
	if not box_helps(data, spare):
		return spare
	var full_spare: int = starting_spare(data)
	return mini(spare + roundi(box_share * full_spare), full_spare)


## Physics steps of an unbroken hold that take a pickup (pickup_seconds).
func pickup_steps() -> int:
	return DownRules.steps(pickup_seconds)


## Physics steps of an unbroken hold that use a med kit (kit_heal_seconds).
func kit_heal_steps() -> int:
	return DownRules.steps(kit_heal_seconds)


## The going-down rules of this level, as a DownRules (made once).
func down_rules() -> DownRules:
	if _down_rules == null:
		_down_rules = DownRules.new()
		_down_rules.bleed_out_seconds = bleed_out_seconds
		_down_rules.hit_slice_seconds = hit_slice_seconds
		_down_rules.fire_interval_scale = down_fire_interval_scale
		_down_rules.help_reach = help_reach
		_down_rules.revive_seconds = revive_seconds
		_down_rules.revive_health = revive_health
		_down_rules.zombie_prefers_standing_by = zombie_prefers_standing_by
		_down_rules.bot_help_range = bot_help_range
		_down_rules.eye_drop = eye_drop
		_down_rules.marker_low_seconds = marker_low_seconds
		_down_rules.bot_clear_range = bot_clear_range
		_down_rules.bot_break_range = bot_break_range
		_down_rules.bot_rush_seconds = bot_rush_seconds
		_down_rules.protect_seconds = protect_seconds
	return _down_rules


## A zombie just made (before it enters the tree, on every machine): its hit
## points and its blow scaled by this level.
func apply_to_zombie(zombie: Zombie) -> void:
	var health: Health = Health.find_on(zombie)
	if health != null:
		health.max_health *= zombie_health_scale
		health.health = health.max_health
	zombie.attack_damage *= zombie_damage_scale


## The level's zombie numbers given to the waves.
func apply_to_waves(waves: Waves) -> void:
	waves.base_size = wave_base_size
	waves.growth = wave_growth
	waves.per_extra_player = wave_per_extra_player
	waves.spawn_gap = wave_spawn_gap
	waves.break_time = wave_break_seconds
