class_name DownRules
extends Resource
## DownRules -- every number of going down and being helped up, in one place.
##
## Purpose: a player whose health reaches zero goes DOWN instead of dying
## (scripts/health.gd), bleeds out over `bleed_out_seconds`, can fire only the
## pistol from the ground at a slower rate, and is helped up by a teammate who
## holds the use action beside him (scripts/help_acts.gd). Zombies prefer a
## standing player to a downed one by `zombie_prefers_standing_by` metres
## (scripts/zombie.gd). Every number of that feature is here and nowhere else.
## Difficulty: the per-level difficulty files will take these numbers over
## (one DownRules per difficulty); until they exist the game uses the single
## file at PATH, read once by current(). Tests read the numbers from there too,
## never as literals.
## Side effects: none. A plain container; current() loads the file once.
## Scope: numbers only. All of them are first guesses, cheap to change.

## The file the game reads (one per difficulty level later).
const PATH: String = "res://data/rules/down_rules.tres"

## Seconds a downed player lasts before he bleeds out and is dead, draining
## steadily (counted in physics steps on the host).
@export var bleed_out_seconds: float = 45.0
## Seconds of that taken off by each zombie hit while down, whatever the hit's
## damage.
@export var hit_slice_seconds: float = 5.0
## A downed player's pistol fires this many times slower than its data file's
## fire_interval (2.0: half as often). Its reload is unchanged.
@export var fire_interval_scale: float = 2.0
## How near (metres, flat, feet to feet, on the host) a standing teammate must
## be to help a downed one.
@export var help_reach: float = 2.0
## Seconds the use action must be held, without a break, to help a downed
## teammate up (counted in physics steps on the host).
@export var revive_seconds: float = 4.0
## Health a player has when helped up.
@export var revive_health: float = 30.0
## A zombie choosing whom to chase counts a downed player as this many metres
## further away than he is, so a standing player about as near is chosen
## first, and a downed one is still chased when nobody standing is near.
@export var zombie_prefers_standing_by: float = 3.0
## A standing bot goes to help a downed teammate within this many metres
## (straight line) of it; it revives even while being hit.
@export var bot_help_range: float = 60.0
## Metres the eye (the Head node, the gun with it) is lowered while down: from
## a standing eye of 1.6 m to 0.5 m. A stand-in for a lying pose.
@export var eye_drop: float = 1.1
## The world marker over a downed player turns to its warning colour when the
## bleed-out left is under this many seconds.
@export var marker_low_seconds: float = 10.0

static var _current: DownRules = null


## The rules in play: the file at PATH, loaded the first time it is asked for
## (a default DownRules if the file is missing).
static func current() -> DownRules:
	if _current == null:
		_current = load(PATH) as DownRules
		if _current == null:
			_current = DownRules.new()
	return _current


## `seconds` as whole physics steps (rounded up), at the engine's rate.
static func steps(seconds: float) -> int:
	return ceili(seconds * Engine.physics_ticks_per_second - 1e-6)


## Physics steps a downed player lasts.
func bleed_out_steps() -> int:
	return steps(bleed_out_seconds)


## Physics steps one zombie hit takes off a downed player's bleed-out.
func hit_slice_steps() -> int:
	return steps(hit_slice_seconds)


## Physics steps of an unbroken hold that help a downed teammate up.
func revive_steps() -> int:
	return steps(revive_seconds)
