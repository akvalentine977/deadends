#!/usr/bin/env bash
# play.sh -- the one command to remember: update Dead Ends, make sure Godot's
# class cache is current, and start the game.
#
# PURPOSE
#   After `git pull` brings in a new GDScript file that declares a class_name,
#   Godot's class cache (.godot/global_script_class_cache.cfg) is stale until
#   `godot --headless --path . --import` has run, and the game then opens a
#   blank grey window with no message. This script does the pull, the import
#   (when needed) and the start in the right order, and checks the cache before
#   it starts the game.
#
# WHAT IT DOES, IN ORDER (each step names the command it runs)
#   1. Finds the repository from its own location (readlink -f resolves
#      symlinks; no dependence on the current directory). Reads
#      `godot --version` and refuses if godot is missing or older than 4.8.
#   2. Update: `git pull --ff-only` on the CURRENT branch, bounded by `timeout`.
#      Skipped with one plain line if: -n was given, git is missing, this is
#      not a git checkout, the tree has uncommitted changes to tracked files,
#      or the pull fails (offline, cannot fast-forward). In every such case it
#      carries on with the files that are there. It never switches branches,
#      stashes, resets, merges or discards anything.
#   3. Import: `godot --headless --path REPO --import`, its output appended to
#      the log, not the terminal. Skipped when the class cache is newer than
#      every .gd and .tscn file and the pull changed nothing (-i forces it).
#      Then it CHECKS THE ARTEFACT, not godot's exit status: the cache file
#      must exist and name every class_name found by scanning the .gd files
#      (outside .godot/). A missing class stops the script (exit 4). The check
#      also runs when the import was skipped; a failed check forces the import.
#   4. Start: `godot --path REPO -- GAME-ARGS` (opens a window). -c stops
#      before this step; -N prints the command instead of running it.
#
# DIFFICULTY
#   The game always gets a --difficulty: the level named with -d, else
#   --difficulty=normal, so a person always plays a named level. (The game
#   itself, started WITHOUT --difficulty, plays the baseline: the numbers it
#   had before levels existed, which the tests rely on. Only a bare godot
#   command gives that.) An unknown name is refused here with the list of
#   names (exit 2), before anything is updated or started.
#
# SIDE EFFECTS (the script is NOT read-only)
#   - May fast-forward the checked-out branch and its files (step 2).
#   - Rewrites REPO/.godot/ (Godot's import cache, git-ignored) (step 3).
#   - Appends to a log file outside the repository (see LOG); if the log grows
#     past 512 KiB it is moved to play.log.1 (replacing an older play.log.1).
#   - Starts the game (step 4), which has its own side effects (network
#     host/join, the player's Godot settings file).
#   - Nothing else: no files in the repository other than via git and Godot,
#     no sudo, no packages, no services, no other directories.
#
# ENVIRONMENT
#   XDG_STATE_HOME  log directory base (default ~/.local/state)
#   PLAY_LOG        full path of the log file (overrides the default)
#
# Requires bash 4.4+, godot (>= 4.8) on PATH, and GNU coreutils/findutils
# (readlink -f, timeout, find -newer). git is optional (no git, no update).

set -euo pipefail

# ---- log: one file per script, dated banner per run, ANSI stripped ----------
SELF="$(readlink -f "${BASH_SOURCE[0]}")"
NAME="$(basename "$SELF" .sh)"
STATE_BASE="${XDG_STATE_HOME:-${HOME:-}/.local/state}"
LOG="${PLAY_LOG:-$STATE_BASE/dead-ends/$NAME.log}"
LOG_MAX_BYTES=524288
if [[ "$LOG" != /dev/null ]]; then
    if ! mkdir -p "$(dirname "$LOG")" 2>/dev/null; then
        LOG="${TMPDIR:-/tmp}/dead-ends-$NAME.log"
    fi
    if [[ -f "$LOG" ]] && (( $(stat -c %s "$LOG" 2>/dev/null || echo 0) > LOG_MAX_BYTES )); then
        mv -f "$LOG" "$LOG.1" 2>/dev/null || : >"$LOG"
    fi
fi
printf '\n===== %s  %s %s\n' "$(date -Is)" "$NAME" "$*" >>"$LOG"
exec > >(tee >(sed -u 's/\x1b\[[0-9;]*m//g' >>"$LOG")) 2>&1

# ---- messages ---------------------------------------------------------------
say()  { printf '%s\n' "$*"; }
warn() { printf 'play.sh: %s\n' "$*"; }
die()  { local code="$1"; shift; printf 'play.sh: %s\n' "$*"; exit "$code"; }

usage() {
    cat <<'EOF'
play.sh - update Dead Ends, rebuild Godot's import cache if needed, and play.

Usage: play.sh [options] [-- GAME-ARGUMENTS]

Update and import:
  -n, --no-pull     Do not update (skip git pull); use the files as they are.
  -i, --import      Force the Godot import even if nothing seems to have changed.
  -c, --check       Do the update and import, check the result, and stop
                    without starting the game.
  -N, --dry-run     Do the update and import, then print the godot command that
                    would start the game (one argument per line) and stop.

Starting the game (each becomes a game argument):
  -s, --solo        Play alone                       (--solo)
  -H, --host        Host a game for others to join   (--host)
  -j, --join ADDR   Join the game hosted at ADDR     (--join=ADDR)
  -p, --port N      Network port, 1-65535            (--port=N)
  -S, --seed N      Fix the map seed (whole number)  (--seed=N)
  -P, --players N   Survivors in the game, 1-4, with -s or -H; bots play the
                    places no person does          (--players=N)
  -a, --as NAME     Who to play: Anthony, Jeff, Lynette or Jessica (--name=NAME)
  -w, --weapon NAME Weapon in hand at the start: pistol, shotgun, rifle, sniper
                    or machete
      --primary NAME    Primary carried: rifle (default), shotgun or sniper
      --secondary NAME  Secondary carried: pistol (default) or machete
  -d, --difficulty NAME
                    Difficulty level: easy, normal (the default here), hard,
                    expert or legendary, for -s or -H (a joiner plays the
                    host's)                         (--difficulty=NAME)
  -b, --bot         Let a test bot play this copy    (--driver=res://tests/dev/wander_driver.gd)
  -f, --follow      Bot that follows the other player (the bot, plus --follow)

  -h, --help        Show this help and exit.

  --                Everything after a bare -- goes to the game unchanged,
                    after the arguments the flags above produce.
Options are separate words (-n -f, not -nf).

What it does: finds the game from its own location (so any directory and any
symlink to it works), needs godot 4.8 or newer on PATH, runs `git pull
--ff-only` on the current branch (never switches branch, stashes or discards;
with local changes, no network or no fast-forward it says so and carries on),
imports only when something changed, checks that Godot's class cache names
every class_name in the game's scripts, then starts the game.

Log: $XDG_STATE_HOME/dead-ends/play.log, or ~/.local/state/dead-ends/play.log
(PLAY_LOG=FILE overrides). It holds each run and the full import output; past
512 KiB it is moved to play.log.1. Send the log when asking for help.

Examples:
  ./play.sh                                  update, then play (opens the menu)
  ./play.sh -s -S 424242                     solo game on map seed 424242
  ./play.sh -H                               two-PC test, PC one: host
  ./play.sh -H -P 4 -a Jeff                  host a game of four as Jeff; bots play the rest
  ./play.sh -s -d legendary                  solo game on the hardest level
  ./play.sh -j ADDRESS -a Lynette            join and take Lynette over from her bot
  ./play.sh -j ADDRESS -f                    two-PC test, PC two: join and follow
  ./play.sh -c                               only update and check, no game
  ./play.sh -- --host --seed=424242          pass game arguments directly

Exit status:
  0  success (-c / -N / -h: finished; otherwise the game exited with 0)
  2  bad command line
  3  godot is missing from PATH or older than 4.8
  4  the import did not produce a class cache naming every class_name
  5  the game's folder could not be found from the script's location
  other  when the game was started: the game's own exit status
EOF
}

# ---- arguments --------------------------------------------------------------
NO_PULL=0 FORCE_IMPORT=0 CHECK_ONLY=0 DRY_RUN=0 BOT=0 FOLLOW=0
# A person always plays a named level: normal unless -d names another.
DIFFICULTY_DEFAULT=normal DIFFICULTY=""
GAME_ARGS=() PASSTHRU=()
need_value() { [[ $# -ge 2 && -n "$2" ]] || { warn "$1 needs a value. Try: play.sh --help"; exit 2; }; }
while (( $# )); do
    case "$1" in
        -n|--no-pull) NO_PULL=1 ;;
        -i|--import)  FORCE_IMPORT=1 ;;
        -c|--check)   CHECK_ONLY=1 ;;
        -N|--dry-run) DRY_RUN=1 ;;
        -s|--solo)    GAME_ARGS+=(--solo) ;;
        -H|--host)    GAME_ARGS+=(--host) ;;
        -j|--join)    need_value "$@"; GAME_ARGS+=("--join=$2"); shift ;;
        -p|--port)    need_value "$@"
                      if ! [[ "$2" =~ ^[0-9]+$ ]] || (( 10#$2 < 1 || 10#$2 > 65535 )); then
                          warn "--port needs a number from 1 to 65535, not '$2'."; exit 2
                      fi
                      GAME_ARGS+=("--port=$2"); shift ;;
        -S|--seed)    need_value "$@"
                      [[ "$2" =~ ^-?[0-9]+$ ]] \
                          || { warn "--seed needs a whole number, not '$2'."; exit 2; }
                      GAME_ARGS+=("--seed=$2"); shift ;;
        -P|--players) need_value "$@"
                      [[ "$2" =~ ^[1-4]$ ]] \
                          || { warn "--players needs a number from 1 to 4, not '$2'."; exit 2; }
                      GAME_ARGS+=("--players=$2"); shift ;;
        -a|--as)      need_value "$@"; GAME_ARGS+=("--name=$2"); shift ;;
        -w|--weapon)  need_value "$@"
                      [[ "$2" =~ ^(pistol|shotgun|rifle|sniper|machete)$ ]] \
                          || { warn "--weapon needs pistol, shotgun, rifle, sniper or machete, not '$2'."; exit 2; }
                      GAME_ARGS+=("--weapon=$2"); shift ;;
        --primary)    need_value "$@"
                      [[ "$2" =~ ^(shotgun|rifle|sniper)$ ]] \
                          || { warn "--primary needs rifle, shotgun or sniper, not '$2'."; exit 2; }
                      GAME_ARGS+=("--primary=$2"); shift ;;
        --secondary)  need_value "$@"
                      [[ "$2" =~ ^(pistol|machete)$ ]] \
                          || { warn "--secondary needs pistol or machete, not '$2'."; exit 2; }
                      GAME_ARGS+=("--secondary=$2"); shift ;;
        -d|--difficulty) need_value "$@"
                      # The same list as scripts/difficulties.gd (a test checks it).
                      [[ "${2,,}" =~ ^(easy|normal|hard|expert|legendary)$ ]] \
                          || { warn "--difficulty needs one of: easy, normal, hard, expert, legendary; not '$2'."; exit 2; }
                      DIFFICULTY="${2,,}"; shift ;;
        -b|--bot)     BOT=1 ;;
        -f|--follow)  BOT=1; FOLLOW=1 ;;
        -h|--help)    usage; exit 0 ;;
        --)           shift; PASSTHRU=("$@"); break ;;
        *)            warn "unknown option '$1'. Try: play.sh --help"; exit 2 ;;
    esac
    shift
done
(( BOT ))    && GAME_ARGS+=(--driver=res://tests/dev/wander_driver.gd)
(( FOLLOW )) && GAME_ARGS+=(--follow)
GAME_ARGS+=("--difficulty=${DIFFICULTY:-$DIFFICULTY_DEFAULT}")
GAME_ARGS+=("${PASSTHRU[@]}")

# ---- 1. repository and godot ------------------------------------------------
REPO="$(dirname "$SELF")"
[[ -f "$REPO/project.godot" ]] \
    || die 5 "cannot find the game: no project.godot next to $SELF."

command -v godot >/dev/null 2>&1 \
    || die 3 "godot is not installed or not on PATH. Install Godot 4.8 or newer and make 'godot' runnable."
GODOT_VERSION="$(godot --version 2>&1 | head -n 1 || true)"
if [[ "$GODOT_VERSION" =~ ^([0-9]+)\.([0-9]+) ]]; then
    gmaj="${BASH_REMATCH[1]}" gmin="${BASH_REMATCH[2]}"
    if (( gmaj < 4 || (gmaj == 4 && gmin < 8) )); then
        die 3 "godot $GODOT_VERSION is too old; Dead Ends needs 4.8 or newer."
    fi
else
    die 3 "could not read a version from 'godot --version' (got: '$GODOT_VERSION'); Dead Ends needs godot 4.8 or newer."
fi
say "Dead Ends in $REPO, godot $GODOT_VERSION"

# ---- 2. update --------------------------------------------------------------
PULLED=0
update() {
    if (( NO_PULL )); then say "Update skipped (--no-pull)."; return; fi
    if ! command -v git >/dev/null 2>&1; then
        warn "git is not installed, so the game was not updated; using the files that are here."; return
    fi
    if ! git -C "$REPO" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        warn "this folder is not a git checkout, so the game was not updated; using the files that are here."; return
    fi
    if [[ -n "$(git -C "$REPO" status --porcelain --untracked-files=no 2>/dev/null)" ]]; then
        warn "you have local changes, so the game was not updated; using the files that are here."; return
    fi
    local before after out rc=0
    before="$(git -C "$REPO" rev-parse HEAD 2>/dev/null || true)"
    out="$(GIT_TERMINAL_PROMPT=0 timeout 60 git -C "$REPO" pull --ff-only 2>&1)" || rc=$?
    printf 'git pull: %s\n' "$out" >>"$LOG"
    if (( rc != 0 )); then
        warn "could not update (no network, or this branch cannot be fast-forwarded); using the files that are here. Details are in the log: $LOG"
        return
    fi
    after="$(git -C "$REPO" rev-parse HEAD 2>/dev/null || true)"
    if [[ "$before" != "$after" ]]; then
        PULLED=1; say "Updated to $(git -C "$REPO" rev-parse --short HEAD)."
    else
        say "Already up to date."
    fi
}
update

# ---- 3. import and artefact check -------------------------------------------
CACHE="$REPO/.godot/global_script_class_cache.cfg"

# Prints every class_name declared in the repository's .gd files, one per line.
declared_classes() {
    find "$REPO" -path "$REPO/.godot" -prune -o -type f -name '*.gd' -print0 \
        | xargs -0 sed -n -E 's/^[[:space:]]*(@[A-Za-z_]+(\([^)]*\))?[[:space:]]+)*class_name[[:space:]]+([A-Za-z_][A-Za-z0-9_]*).*/\3/p' \
        | sort -u
}

# Prints the classes declared in the scripts but absent from the cache.
missing_classes() {
    local c
    if [[ ! -s "$CACHE" ]]; then declared_classes; return; fi
    while IFS= read -r c; do
        grep -qF "\"class\": &\"$c\"" "$CACHE" || printf '%s\n' "$c"
    done < <(declared_classes)
}

# Succeeds when the cache exists and is newer than every .gd and .tscn file.
cache_is_fresh() {
    [[ -s "$CACHE" ]] || return 1
    [[ -z "$(find "$REPO" -path "$REPO/.godot" -prune -o -type f \
        \( -name '*.gd' -o -name '*.tscn' \) -newer "$CACHE" -print -quit)" ]]
}

run_import() {
    say "Preparing the game's files (Godot import); this can take a minute..."
    printf '%s  import: godot --headless --path %s --import\n' "$(date -Is)" "$REPO" >>"$LOG"
    # Exit status deliberately not trusted: the cache is checked below.
    timeout 900 godot --headless --path "$REPO" --import >>"$LOG" 2>&1 </dev/null || true
}

NEED_IMPORT=0
if (( FORCE_IMPORT )); then NEED_IMPORT=1; say "Import forced (--import)."
elif (( PULLED )); then NEED_IMPORT=1
elif ! cache_is_fresh; then NEED_IMPORT=1
fi
(( NEED_IMPORT )) && run_import

MISSING="$(missing_classes)"
if [[ -n "$MISSING" && $NEED_IMPORT -eq 0 ]]; then
    warn "Godot's class cache is out of date; rebuilding it."
    run_import
    MISSING="$(missing_classes)"
fi
if [[ -n "$MISSING" ]]; then
    if [[ ! -s "$CACHE" ]]; then
        warn "the import did not create $CACHE."
    fi
    warn "after the import, Godot still does not know these classes: $(tr '\n' ' ' <<<"$MISSING")"
    die 4 "the game would open a blank window, so it was not started. The import output is in the log: $LOG"
fi
NCLASSES="$(declared_classes | wc -l)"
say "Import is current: Godot's class cache names all $NCLASSES classes."

# ---- 4. start ---------------------------------------------------------------
CMD=(godot --path "$REPO" -- "${GAME_ARGS[@]}")
if (( CHECK_ONLY )); then say "Check finished; not starting the game (--check)."; exit 0; fi
if (( DRY_RUN )); then
    say "Dry run; would start (one argument per line):"
    printf '%s\n' "${CMD[@]}"
    exit 0
fi
say "Starting the game..."
{ printf '%s  start:' "$(date -Is)"; printf ' %q' "${CMD[@]}"; printf '\n'; } >>"$LOG"
rc=0
"${CMD[@]}" || rc=$?
(( rc == 0 )) || warn "the game exited with status $rc."
exit "$rc"
