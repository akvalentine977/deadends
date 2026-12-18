class_name Sections
extends RefCounted
## Sections -- the rules of a run: a run is a number of sections, each one a
## city map played from its start square to its finish square.
##
## Purpose: the pure rules the level (scripts/main.gd) applies, kept apart so
## they can be tested without a scene or a network:
##   - when a section is complete (is_complete): every LIVING player stands
##     within FINISH_RADIUS of the finish square's centre, and at least one
##     player is alive;
##   - which map a section is (section_seed): worked out from the run's first
##     seed and the section number by plain integer arithmetic, so every
##     machine, and every later run started with the same --seed, gets the
##     same maps; section 0 is the run seed itself;
##   - how many sections a run has (DEFAULT_COUNT, parse_count, clamp_count);
##   - the words shown when one is completed (complete_text).
## Section numbers are counted from 0 here and in Net.section; players are
## shown them counted from 1.
## Side effects: none. No nodes, no files, no network, no random numbers.
## Scope: no safe rooms, difficulty, loot or score between sections yet; a
## later rule that changes with the section number (harder zombies, say) can
## take the section number from Net.section the way section_seed does.

## Sections in a run when --sections is not given.
const DEFAULT_COUNT: int = 5
## The fewest and most sections a run may have (--sections is clamped to these).
const MIN_COUNT: int = 1
const MAX_COUNT: int = 9

## A living player counts as at the finish within this many metres of the
## finish square's centre, measured flat (height ignored, so a jump still
## counts). A square is CityBuilder.CELL_SIZE (16 m) across, so 6 m keeps
## everyone inside the finish square, round the green pillar.
const FINISH_RADIUS: float = 6.0

## Seed arithmetic: everything is reduced modulo this prime (2^31 - 1, the
## largest seed Net picks), so every product below fits in a 64-bit integer
## and no machine's integer overflow behaviour matters.
const SEED_MODULUS: int = 2147483647
## Added once per section before mixing: a prime well apart from 1, so the
## sections of one run never land on neighbouring numbers.
const SECTION_STEP: int = 1000003
## The mixing multiplier (the "MINSTD" generator's, a primitive root of
## SEED_MODULUS), so different inputs below the modulus give different seeds.
const SEED_MULTIPLIER: int = 48271


## The map seed of section `section` (0 = the first) of the run whose first
## seed is `run_seed`. Section 0 is `run_seed` unchanged, so a run started
## with --seed=N begins on the map --seed=N always gave. Later sections are
## ((run_seed mod M) + section * SECTION_STEP) * SEED_MULTIPLIER mod M, plus 1
## so the result is never 0 ("no seed yet" elsewhere). Two sections of one
## run always get different seeds: the multiplier is invertible modulo the
## prime M, and section * SECTION_STEP differs for sections below M.
static func section_seed(run_seed: int, section: int) -> int:
	if section <= 0:
		return run_seed
	var base: int = posmod(run_seed, SEED_MODULUS)
	var stepped: int = (base + (section % SEED_MODULUS) * SECTION_STEP) % SEED_MODULUS
	return (stepped * SEED_MULTIPLIER) % SEED_MODULUS + 1


## `count` held inside MIN_COUNT..MAX_COUNT.
static func clamp_count(count: int) -> int:
	return clampi(count, MIN_COUNT, MAX_COUNT)


## The section count asked for by the text after `--sections=`: a whole
## number, clamped to MIN_COUNT..MAX_COUNT, or 0 (meaning "not given, use the
## default") when the text is not a whole number.
static func parse_count(text: String) -> int:
	if not text.strip_edges().is_valid_int():
		return 0
	return clamp_count(text.strip_edges().to_int())


## True when `section` (0 = the first) is the last of `count`.
static func is_last(section: int, count: int) -> bool:
	return section + 1 >= count


## The completion rule. `positions[i]` and `alive[i]` describe player i (both
## arrays the same length; the caller leaves out players that have left).
## True when at least one player is alive and every living one is within
## `radius` metres of `finish`, measured flat. Dead players are not waited
## for, wherever they lie.
static func is_complete(positions: Array[Vector3], alive: Array[bool], finish: Vector3, radius: float = FINISH_RADIUS) -> bool:
	if positions.size() != alive.size():
		return false
	var living: int = 0
	for i in positions.size():
		if not alive[i]:
			continue
		living += 1
		var flat := Vector2(positions[i].x - finish.x, positions[i].z - finish.z)
		if flat.length() > radius:
			return false
	return living > 0


## The words every machine shows when section `section` (0 = the first) of
## `count` is complete: "Section 2 of 5 complete", or for the last one
## "Run complete\nAll 5 sections cleared". The caller adds what happens next.
static func complete_text(section: int, count: int) -> String:
	if is_last(section, count):
		return "Run complete\nAll %d %s cleared" % [count, "section" if count == 1 else "sections"]
	return "Section %d of %d complete" % [section + 1, count]


## The HUD line naming the section being played: "Section 2 of 5".
static func status_text(section: int, count: int) -> String:
	return "Section %d of %d" % [section + 1, count]
