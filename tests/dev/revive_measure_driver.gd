extends NetDriver
## Revive measurement -- a development measurement (not a pass/fail test): how often
## a player helped up by the bots goes down again within RE_DOWN_SECONDS,
## with clear-first and the protection after getting up off ("off") and on
## ("on"), on a real city map with zombies spawning.
##
## Run from the project directory, headless and as fast as the machine goes:
##     godot --headless --fixed-fps 60 --path . -- --solo --seed=424242 --difficulty=normal --players=3 --driver=res://tests/dev/revive_measure_driver.gd --measure-mode=on --measure-runs=6
## (--measure-mode=off for the comparison; boot.gd ignores the two
## --measure-* arguments, this script reads them.)
## The scene of each run, not the ideal line: the host's own player (with
## --measure-brain given a BotBrain, so after getting up it fights and moves
## like a bot; without, it stands and does nothing) is put down
## on the first route square after the start, OFF_SIDE metres to one side of
## its middle; the two bots stand in the start square's middle; PILE zombies
## are put round him (most of them, BESIDE_MIN to BESIDE_MAX metres away) and
## on the way between them and him (jittered by the run's own random numbers).
## Also counted: how often a bot goes down during the run. The waves
## keep spawning as in play. A run ends when he is up and RE_DOWN_SECONDS
## have passed, when he goes down again, when he dies, or after RUN_LIMIT
## seconds. "off" sets the four numbers (clear range, break range, rush
## seconds, protect seconds) of the level's live rules object to 0 in this
## process, which is the baseline's meaning: the rest of normal stays.
## Prints one line per run and a summary; quits with 0.
## Side effects: plays the game in this process only (solo); prints. Writes
## no files.

## Metres to the side of the first route square's middle the player lies.
const OFF_SIDE: float = 5.0
## Zombies put round him and between, and how many of them lie beside him
## (the swarm the owner saw: they were hitting him); --measure-pile=N changes
## the total (BESIDE_SHARE of it beside him).
const PILE: int = 10
const BESIDE_SHARE: float = 0.7
## Metres of jitter of each zombie on the way, and the nearest and furthest
## metres beside him.
const JITTER: float = 1.5
const BESIDE_MIN: float = 1.0
const BESIDE_MAX: float = 3.0
## Radians either side of straight beyond him the zombies there are spread.
const BESIDE_SPREAD: float = 1.0
## Seconds after getting up he is watched; seconds a run may last at most.
const RE_DOWN_SECONDS: float = 5.0
const RUN_LIMIT: float = 70.0
## Seconds given to the level to load and the walkable-area map to work.
const LOAD_WAIT: float = 20.0
const NAV_SETTLE: float = 3.0
const SETTLE: float = 0.5
const DEFAULT_RUNS: int = 6

var _mode: String = "on"
var _runs: int = DEFAULT_RUNS
var _pile: int = PILE
## --measure-trace: a line every TRACE_SECONDS of each run (who stands where, doing what).
var _trace: bool = false
## --measure-brain: the downed player gets a BotBrain (fights as soon as he
## is up). Without it he stands where he got up and does nothing for the
## watched seconds: a person who has not yet turned round.
var _brain: bool = false
const TRACE_SECONDS: float = 1.0
var _near: float = BESIDE_MIN
var _far: float = BESIDE_MAX
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	label = "measure"
	for argument: String in OS.get_cmdline_user_args():
		if argument.begins_with("--measure-mode="):
			_mode = argument.trim_prefix("--measure-mode=")
		elif argument.begins_with("--measure-runs="):
			_runs = argument.trim_prefix("--measure-runs=").to_int()
		elif argument == "--measure-brain":
			_brain = true
		elif argument == "--measure-trace":
			_trace = true
		elif argument.begins_with("--measure-near="):
			_near = argument.trim_prefix("--measure-near=").to_float()
		elif argument.begins_with("--measure-far="):
			_far = argument.trim_prefix("--measure-far=").to_float()
		elif argument.begins_with("--measure-pile="):
			_pile = argument.trim_prefix("--measure-pile=").to_int()
	_rng.seed = 7
	await _run()
	get_tree().quit(0)


func _run() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null and level().city != null, LOAD_WAIT)
	if not loaded:
		say("the city level did not load")
		return
	var main: Node = level()
	var rules: DownRules = DownRules.current()
	if _mode == "off":
		rules.bot_clear_range = 0.0
		rules.bot_break_range = 0.0
		rules.bot_rush_seconds = 0.0
		rules.protect_seconds = 0.0
	say("mode %s: clear %.1f m, break %.1f m, rush %.1f s, protect %.1f s; level %s, seed %d" % [
		_mode, rules.bot_clear_range, rules.bot_break_range, rules.bot_rush_seconds, rules.protect_seconds, Difficulties.NAMES[Net.difficulty], Net.run_seed])
	var me: Player = main.player
	me.reads_input = false
	if _brain:
		var brain := BotBrain.new()
		brain.name = "BotBrain"
		brain.level = main
		brain.seat = 3
		me.add_child(brain)
	await wait_seconds(NAV_SETTLE)
	var results: Array = []
	for run: int in _runs:
		results.append(await _one_run(main, me, run))
	var counted: int = 0
	var re_down: int = 0
	var never_up: int = 0
	var up_total: float = 0.0
	var bot_downs: int = 0
	for result: Dictionary in results:
		bot_downs += int(result["bot_downs"])
		if not bool(result["up"]):
			never_up += 1
			continue
		counted += 1
		up_total += float(result["up_after"])
		if bool(result["re_down"]):
			re_down += 1
	say("SUMMARY mode=%s brain=%s bots=%d pile=%d at %.0f-%.0f m: %d runs; helped up %d; down again within %.0f s: %d of %d; never up (bled out or killed): %d; mean time to get up %.1f s; bots gone down %d" % [
		_mode, _brain, main.all_players().size() - 1, _pile, _near, _far, _runs, counted, RE_DOWN_SECONDS, re_down, counted, never_up, up_total / maxf(counted, 1.0), bot_downs])


## One run (see the header). Returns {up, up_after, re_down, note}.
func _one_run(main: Node, me: Player, run: int) -> Dictionary:
	main.restart_round()
	await wait_seconds(SETTLE)
	var plan: CityPlan = main.city.plan
	var start: Vector3 = main.city.cell_center(plan.route[0])
	var next: Vector3 = main.city.cell_center(plan.route[1])
	var along: Vector3 = (next - start).normalized()
	var side: Vector3 = along.cross(Vector3.UP).normalized() * (OFF_SIDE if run % 2 == 0 else -OFF_SIDE)
	var down_at: Vector3 = NavigationServer3D.map_get_closest_point(me.get_world_3d().navigation_map, next + side) + Vector3(0.0, 0.05, 0.0)
	var bots: Array[Player] = []
	for one: Player in main.all_players():
		if one.is_bot():
			bots.append(one)
	for i in bots.size():
		_place(bots[i], start + along.cross(Vector3.UP).normalized() * (float(i) - 0.5) * 2.0 + Vector3(0.0, 0.05, 0.0))
	_place(me, down_at)
	var beside: int = roundi(_pile * BESIDE_SHARE)
	var away: Vector3 = Vector3(down_at.x - start.x, 0.0, down_at.z - start.z).normalized()
	for i in _pile:
		var at: Vector3
		if i < beside:
			# Beyond him, seen from the bots: they reach him while the help goes on.
			var spread: Vector3 = away.rotated(Vector3.UP, _rng.randf_range(-BESIDE_SPREAD, BESIDE_SPREAD))
			at = down_at + spread * _rng.randf_range(_near, _far)
		else:
			var fraction: float = 0.45 + 0.4 * float(i - beside) / maxf(_pile - beside - 1, 1.0)
			at = start.lerp(down_at, fraction) + Vector3(_rng.randf_range(-JITTER, JITTER), 0.0, _rng.randf_range(-JITTER, JITTER))
		# On the walkable area (not inside a building, from which a zombie
		# is pushed up onto its roof).
		var on_map: Vector3 = NavigationServer3D.map_get_closest_point(me.get_world_3d().navigation_map, Vector3(at.x, 0.0, at.z))
		main.spawner.spawn_at(Vector3(on_map.x, 0.0, on_map.z))
	await get_tree().physics_frame
	me.health.apply_damage(me.health.health)
	var downed_at: int = Engine.get_physics_frames()
	var up_frame: int = -1
	var re_down: bool = false
	var note: String = ""
	var bot_downs: Array[int] = [0]
	var on_bot_down: Callable = func() -> void: bot_downs[0] += 1
	for bot: Player in bots:
		bot.went_down.connect(on_bot_down)
	var limit: int = downed_at + int(RUN_LIMIT * Engine.physics_ticks_per_second)
	var watch: int = int(RE_DOWN_SECONDS * Engine.physics_ticks_per_second)
	while Engine.get_physics_frames() < limit:
		await get_tree().physics_frame
		if _trace and (Engine.get_physics_frames() - downed_at) % int(TRACE_SECONDS * Engine.physics_ticks_per_second) == 0:
			_trace_line(main, me, bots)
		if not me.is_alive():
			note = "dead" if up_frame < 0 else "died after getting up"
			re_down = up_frame >= 0
			break
		if up_frame < 0:
			if me.is_standing():
				up_frame = Engine.get_physics_frames()
				if is_equal_approx(me.health.health, me.health.max_health):
					# Stood up by a beaten wave's return, not by a helper.
					note = "(stood up by a wave's end, not helped)"
		elif me.is_down():
			re_down = Engine.get_physics_frames() - up_frame <= watch
			note = "down again after %.1f s" % ((Engine.get_physics_frames() - up_frame) / float(Engine.physics_ticks_per_second))
			break
		elif Engine.get_physics_frames() - up_frame > watch:
			break
	for bot: Player in bots:
		bot.went_down.disconnect(on_bot_down)
	var up: bool = up_frame >= 0
	var up_after: float = (up_frame - downed_at) / float(Engine.physics_ticks_per_second) if up else -1.0
	say("run %d mode=%s side=%s: up=%s after %.1f s, down again within %.0f s=%s, bots gone down %d %s" % [
		run + 1, _mode, "left" if run % 2 == 0 else "right", up, up_after, RE_DOWN_SECONDS, re_down, bot_downs[0], note])
	return {"up": up, "up_after": up_after, "re_down": re_down, "note": note, "bot_downs": bot_downs[0]}


func _place(one: Player, at: Vector3) -> void:
	one.position = at
	one.velocity = Vector3.ZERO


## One trace line: his bleed-out and the zombies near him; per bot its
## distance to him, health, mode, clearing/holding and its target's distance.
func _trace_line(main: Node, me: Player, bots: Array[Player]) -> void:
	var near: int = 0
	for node: Node in get_tree().get_nodes_in_group("zombies"):
		var zombie := node as Zombie
		if zombie != null and zombie.is_alive() and HelpActs.flat_distance(zombie, me) < 8.0:
			near += 1
	var parts: Array[String] = ["him: down=%s bleed %.0f s hp %.0f, zombies within 8 m %d" % [me.is_down(), me.health.bleed_seconds_left(), me.health.health, near]]
	for bot: Player in bots:
		var brain: BotBrain = bot.get_node_or_null("BotBrain") as BotBrain
		var target: Node3D = brain._target if brain != null and is_instance_valid(brain._target) else null
		parts.append("%s: %.1f m hp %.0f down=%s mode %s clearing=%s holding=%s target %s" % [bot.name, HelpActs.flat_distance(bot, me), bot.health.health, bot.is_down(),
			brain._mode if brain != null else "-", brain._clearing if brain != null else false, brain._holding_help if brain != null else false,
			"%.1f m" % HelpActs.flat_distance(bot, target) if target != null else "none"])
	say(" | ".join(parts))
