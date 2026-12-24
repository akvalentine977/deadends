class_name Difficulties
extends RefCounted
## Difficulties -- the difficulty levels, in order, by number.
##
## Purpose: one list of the levels that exist, so that a machine can say
## which one is in play with a small number and every machine finds the same
## DifficultyData for it. The numbers themselves are in the .tres files under
## res://data/difficulty/ (the schema: scripts/difficulty_data.gd).
## Which level is in play: Net.difficulty, a session setting. The host (or a
## solo player) takes Net.next_difficulty when the session starts (the launch
## argument --difficulty=NAME; play.sh passes --difficulty=normal when the
## player names none) and sends it in the welcome every joiner gets before
## it loads, a late joiner included; a client's own argument is never used.
## It does not change for the whole session: a restart, a new section and a
## new run keep it. Not on the start menu: a start option goes on the command
## line and in play.sh unless the owner says the menu.
## BASELINE: no --difficulty given. Its file reproduces the game as it was
## before levels existed, number for number (the pistol's spare rounds
## counted), which every network test and the suite play. It is not a level
## and cannot be chosen by name.
## Side effects: data() loads a resource file the first time it is asked
## for a level, and keeps it for the rest of the run.
## Scope: all static.

enum Level { EASY, NORMAL, HARD, EXPERT, LEGENDARY }

## No level named: the game as it was (see the header).
const BASELINE: int = -1
## What --difficulty= (and play.sh's -d) accepts for each level, in Level order.
const NAMES: Array[String] = ["easy", "normal", "hard", "expert", "legendary"]
## What the HUD shows for each level, in Level order.
const DISPLAY_NAMES: Array[String] = ["Easy", "Normal", "Hard", "Expert", "Legendary"]
## The data file of each level, in Level order.
const DATA_PATHS: Array[String] = [
	"res://data/difficulty/easy.tres",
	"res://data/difficulty/normal.tres",
	"res://data/difficulty/hard.tres",
	"res://data/difficulty/expert.tres",
	"res://data/difficulty/legendary.tres",
]
## The BASELINE's file.
const BASELINE_PATH: String = "res://data/difficulty/baseline.tres"

## Every level's numbers loaded so far, by level (see data()).
static var _loaded: Dictionary = {}


## `level` if it is one of the levels, else BASELINE.
static func valid(level: int) -> int:
	return level if level >= 0 and level < NAMES.size() else BASELINE


## The level called `name` (any letter case), or -1 (which is BASELINE: a
## caller that must refuse an unknown name checks for it first).
static func named(name: String) -> int:
	return NAMES.find(name.strip_edges().to_lower())


## The names a player may type, for a message: "easy, normal, hard, expert, legendary".
static func names_text() -> String:
	return ", ".join(NAMES)


## What the HUD shows for `level`; "" for BASELINE.
static func display_name(level: int) -> String:
	var known: int = valid(level)
	return DISPLAY_NAMES[known] if known != BASELINE else ""


## The numbers of `level` (BASELINE's for anything that is not a level).
## Each file is loaded once and kept (by level, BASELINE included): the
## going-down rules are looked up every physics step by every zombie while a
## player is down, and a resource nobody else holds would otherwise be read
## from disk again on each lookup. The files are never changed in play.
static func data(level: int) -> DifficultyData:
	var known: int = valid(level)
	if not _loaded.has(known):
		_loaded[known] = load(BASELINE_PATH if known == BASELINE else DATA_PATHS[known]) as DifficultyData
	return _loaded[known]


## The numbers of the level in play (Net.difficulty).
static func current() -> DifficultyData:
	return data(Net.difficulty)
