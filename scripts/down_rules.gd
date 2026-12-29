class_name DownRules
extends RefCounted
## DownRules -- every number of going down and being helped up, as the code
## reads them.
##
## Purpose: a player whose health reaches zero goes DOWN instead of dying
## (scripts/health.gd), bleeds out over `bleed_out_seconds`, can fire only the
## pistol from the ground at a slower rate, and is helped up by a teammate who
## holds the use action beside him (scripts/help_acts.gd). Zombies prefer a
## standing player to a downed one by `zombie_prefers_standing_by` metres
## (scripts/zombie.gd). A bot clears the zombies round a downed teammate
## before it helps him up (`bot_clear_range`, `bot_break_range`, with the
## deadline `bot_rush_seconds`: scripts/bot_brain.gd), and a player helped
## up takes no damage for `protect_seconds` (scripts/health.gd). The
## baseline sets those four to 0: off.
## Where the numbers live: in the difficulty level's data file
## (scripts/difficulty_data.gd, data/difficulty/*.tres), the one place every
## level's numbers are kept; this is a view of them, filled by
## DifficultyData.down_rules(). current() gives the rules of the level in
## play (Net.difficulty); with no level named, the baseline's, which are the
## numbers the game had before levels existed. Kept as its own class so the
## code that goes down and helps up reads one small object with its step
## arithmetic, and needs no change when a level's file gains other numbers.
## Tests read the numbers from current(), never as literals (except the
## baseline pin in tests/test_difficulty.gd).
## Side effects: none. A plain container.
## Scope: numbers only, filled from the level's file.

## Seconds a downed player lasts before he bleeds out and is dead, draining
## steadily (counted in physics steps on the host).
var bleed_out_seconds: float = 0.0
## Seconds of that taken off by each zombie hit while down, whatever the hit's
## damage.
var hit_slice_seconds: float = 0.0
## A downed player's pistol fires this many times slower than its data file's
## fire_interval (2.0: half as often). Its reload is unchanged.
var fire_interval_scale: float = 1.0
## How near (metres, flat, feet to feet, on the host) a standing teammate must
## be to help a downed one.
var help_reach: float = 0.0
## Seconds the use action must be held, without a break, to help a downed
## teammate up (counted in physics steps on the host).
var revive_seconds: float = 0.0
## Health a player has when helped up.
var revive_health: float = 0.0
## A zombie choosing whom to chase counts a downed player as this many metres
## further away than he is, so a standing player about as near is chosen
## first, and a downed one is still chased when nobody standing is near.
var zombie_prefers_standing_by: float = 0.0
## A standing bot goes to help a downed teammate within this many metres
## (straight line) of it; it revives even while being hit.
var bot_help_range: float = 0.0
## Metres the eye (the Head node, the gun with it) is lowered while down: from
## a standing eye of 1.6 m to 0.5 m. A stand-in for a lying pose.
var eye_drop: float = 0.0
## The world marker over a downed player turns to its warning colour when the
## bleed-out left is under this many seconds.
var marker_low_seconds: float = 0.0
## Clear first (bots only, scripts/bot_brain.gd): a bot does not begin the
## help hold while a living zombie is within `bot_clear_range` metres (flat)
## of the downed teammate; while holding, it lets go when one comes within
## `bot_break_range` (smaller, so it does not flap); with `bot_rush_seconds`
## of bleed-out left or fewer it helps regardless. bot_clear_range 0: off
## (it helps at once).
var bot_clear_range: float = 0.0
var bot_break_range: float = 0.0
var bot_rush_seconds: float = 0.0
## Seconds after being helped up (Health.host_get_up) during which a player
## takes no damage of any kind, counted in physics steps on the host. 0: none.
var protect_seconds: float = 0.0


## The rules in play: those of the difficulty level in play (Net.difficulty).
static func current() -> DownRules:
	return Difficulties.current().down_rules()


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


## Physics steps a player just helped up takes no damage (0: none).
func protect_steps() -> int:
	return steps(protect_seconds) if protect_seconds > 0.0 else 0


## True when bots clear the zombies round a downed teammate before helping.
func clears_first() -> bool:
	return bot_clear_range > 0.0
