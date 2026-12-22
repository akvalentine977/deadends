extends TestCase
## Runs and sections (scripts/sections.gd, and the level in scripts/main.gd):
## the completion rule, the seed of each section, the section count limits,
## and what a section change tears down and builds again in the game's own
## level scene. The two-machine side is tests/net/section_driver.gd.

## A run seed whose first two sections both have barricades (2 and 2), so a
## barricade can be hurt in one and checked whole in the next. Written here on
## purpose, not read from the code under test.
## Seconds this test holds a completed section before the next loads, so that
## it can act inside the gap (in play there is no wait but the loading).
const TEST_PAUSE: float = 4.0
const SEED: int = 99
const BARRICADES_FIRST: int = 2
const BARRICADES_SECOND: int = 2
## Run seeds swept for "no two consecutive sections share a map".
const SWEEP_RUN_SEEDS: int = 200
## Physics steps per second the tests wait in.
const PHYSICS_FPS: int = 60
## Physics steps a moved player is given to be noticed at the finish (the
## level's settling time after a section starts is waited out first).
const NOTICE_FRAMES: int = 10
## Physics steps beyond the level's pause before the next section must be in.
const LOAD_MARGIN_FRAMES: int = 20
## Net id given to a second, remote player made inside this test.
const OTHER_ID: int = 2
## Damage that kills anything in the game at once.
const LETHAL: float = 100000.0


func run() -> void:
	_check_completion_rule()
	_check_seeds()
	_check_counts()
	await _check_section_change()
	await _check_room_has_no_sections()


# --- The completion rule --------------------------------------------------------

func _check_completion_rule() -> void:
	var result: bool = Sections.is_complete(_flags([false, false]), _flags([true, true]), true)
	check(not result, "nobody in the safe room: not complete, expected false, got %s" % result)
	result = Sections.is_complete(_flags([true, false]), _flags([true, true]), true)
	check(not result, "one of two living players inside: not complete, expected false, got %s" % result)
	result = Sections.is_complete(_flags([true, true]), _flags([true, true]), true)
	check(result, "both living players inside and the door closed: complete, expected true, got %s" % result)
	result = Sections.is_complete(_flags([true, true]), _flags([true, true]), false)
	check(not result, "both inside but the door open: not complete, expected false, got %s" % result)
	result = Sections.is_complete(_flags([true, false, true]), _flags([true, false, true]), true)
	check(result, "every living player inside and one dead outside: complete, expected true, got %s" % result)
	result = Sections.is_complete(_flags([true, true]), _flags([false, false]), true)
	check(not result, "nobody alive, even lying in the room: not complete, expected false, got %s" % result)
	result = Sections.is_complete(_flags([]), _flags([]), true)
	check(not result, "no players at all: not complete, expected false, got %s" % result)
	result = Sections.is_complete(_flags([true]), _flags([true, true]), true)
	check(not result, "arrays of different lengths are never complete, expected false, got %s" % result)


## `items` as a typed array of alive flags.
func _flags(items: Array) -> Array[bool]:
	var result: Array[bool] = []
	result.assign(items)
	return result


# --- Seeds ------------------------------------------------------------------------

func _check_seeds() -> void:
	var a: int = Sections.section_seed(SEED, 3)
	var b: int = Sections.section_seed(SEED, 3)
	check(a == b, "the same run seed and section give the same seed: %d and %d" % [a, b])
	check(Sections.section_seed(SEED, 0) == SEED, "section 0 is the run seed itself, expected %d, got %d" % [SEED, Sections.section_seed(SEED, 0)])
	# A fixed value, worked out by hand: ((99 + 1 * 1000003) mod M) * 48271 mod M + 1.
	var by_hand: int = (((SEED + Sections.SECTION_STEP) % Sections.SEED_MODULUS) * Sections.SEED_MULTIPLIER) % Sections.SEED_MODULUS + 1
	check(Sections.section_seed(SEED, 1) == by_hand, "section 1 of run %d is %d, got %d" % [SEED, by_hand, Sections.section_seed(SEED, 1)])
	var seen: Dictionary[int, bool] = {}
	for k in Sections.MAX_COUNT:
		seen[Sections.section_seed(SEED, k)] = true
	check(seen.size() == Sections.MAX_COUNT, "the %d sections of one run have %d different seeds, got %d" % [Sections.MAX_COUNT, Sections.MAX_COUNT, seen.size()])
	# Run seeds whose section k would mix to the run seed itself and so repeat
	# section 1's map, one for each k from 1 to 8, worked out outside the game:
	# s = (k * 1000003 * 48271 + 1) / (1 - 48271) modulo M.
	var fixed_points: Array[int] = [415505920, 651587735, 887669550, 1123751365, 1359833180, 1595914995, 1831996810, 2068078625]
	var repeats: int = 0
	var first_repeat: String = ""
	for index: int in fixed_points.size():
		var run_seed: int = fixed_points[index]
		var of_run: Dictionary[int, bool] = {}
		for k in Sections.MAX_COUNT:
			of_run[Sections.section_seed(run_seed, k)] = true
		if of_run.size() != Sections.MAX_COUNT or Sections.section_seed(run_seed, index + 1) == run_seed:
			repeats += 1
			if first_repeat == "":
				first_repeat = "run seed %d, section %d" % [run_seed, index + 2]
	check(repeats == 0, "no later section repeats the first section's seed, even for the %d run seeds built to: %d repeat, first %s" % [fixed_points.size(), repeats, first_repeat])
	check(Sections.section_seed(415505920, 1) == 509980409, "section 2 of run 415505920 takes the spare seed 509980409, got %d" % Sections.section_seed(415505920, 1))
	var out_of_range: int = 0
	for run_seed: int in [-5, -2147483647, 0, 1, 2147483647]:
		for k in range(1, Sections.MAX_COUNT):
			var value: int = Sections.section_seed(run_seed, k)
			if value < 1 or value > Sections.SEED_MODULUS:
				out_of_range += 1
	check(out_of_range == 0, "later sections' seeds are 1 to %d even for negative or extreme run seeds, %d outside" % [Sections.SEED_MODULUS, out_of_range])

	# The maps themselves: over many runs, no section has the same layout as
	# the one before it (layout_signature leaves the seed out, so equal seeds
	# are not what is being compared).
	var started: int = Time.get_ticks_msec()
	var pairs: int = 0
	var same_layout: int = 0
	var same_full: int = 0
	var first_same: String = ""
	for run_seed in range(1, SWEEP_RUN_SEEDS + 1):
		var previous: CityPlan = CityPlan.generate(Sections.section_seed(run_seed, 0))
		for k in range(1, Sections.MAX_COUNT):
			var plan: CityPlan = CityPlan.generate(Sections.section_seed(run_seed, k))
			pairs += 1
			if plan.layout_signature() == previous.layout_signature():
				same_layout += 1
				if first_same == "":
					first_same = "run %d sections %d and %d" % [run_seed, k - 1, k]
			if plan.signature() == previous.signature():
				same_full += 1
			previous = plan
	print("    section sweep: %d consecutive pairs in %d ms" % [pairs, Time.get_ticks_msec() - started])
	var expected_pairs: int = SWEEP_RUN_SEEDS * (Sections.MAX_COUNT - 1)
	check(pairs == expected_pairs and same_layout == 0,
		"over run seeds 1 to %d, %d consecutive section pairs, expected 0 with the same layout, got %d %s" % [SWEEP_RUN_SEEDS, pairs, same_layout, first_same])
	check(same_full == 0, "and 0 with the same plan signature, got %d" % same_full)


# --- Section count limits -----------------------------------------------------------

func _check_counts() -> void:
	check(Sections.DEFAULT_COUNT == 5 and Sections.MIN_COUNT == 1 and Sections.MAX_COUNT == 9,
		"a run has 5 sections by default, 1 to 9 allowed, got %d (%d to %d)" % [Sections.DEFAULT_COUNT, Sections.MIN_COUNT, Sections.MAX_COUNT])
	var cases: Dictionary[String, int] = {"5": 5, "1": 1, "9": 9, "0": 1, "10": 9, "-3": 1, "99999": 9, "abc": 0, "": 0, "2.5": 0, " 3 ": 3}
	for text: String in cases:
		var got: int = Sections.parse_count(text)
		check(got == cases[text], "--sections=%s gives %d (0 = use the default), got %d" % [text, cases[text], got])
	var boot: GDScript = load("res://scripts/boot.gd") as GDScript
	var given: Dictionary = boot.parse_launch_arguments(PackedStringArray(["--host", "--sections=3"]))
	var absent: Dictionary = boot.parse_launch_arguments(PackedStringArray(["--host"]))
	var big: Dictionary = boot.parse_launch_arguments(PackedStringArray(["--sections=12"]))
	check(given["sections"] == 3 and absent["sections"] == 0 and big["sections"] == Sections.MAX_COUNT,
		"the launch arguments read --sections=3 as 3, none as 0, 12 as %d; got %d, %d, %d" % [Sections.MAX_COUNT, given["sections"], absent["sections"], big["sections"]])

	var saved_forced_sections: int = Net.forced_sections
	var saved_next: Net.Level = Net.next_level
	Net.next_level = Net.Level.ROOM
	Net.forced_sections = 0
	Net.start_solo()
	check(Net.section_count == Sections.DEFAULT_COUNT and Net.section == 0,
		"a run without --sections has %d sections and starts on section 0, got %d and %d" % [Sections.DEFAULT_COUNT, Net.section_count, Net.section])
	check(Net.map_seed == Sections.section_seed(Net.run_seed, 0), "its map seed is section 0's, %d and %d" % [Net.map_seed, Net.run_seed])
	Net.forced_sections = 2
	Net.start_solo()
	check(Net.section_count == 2, "with --sections=2 the run has 2, got %d" % Net.section_count)
	Net.begin_section(SEED, 1, 42)
	check(Net.section_count == Sections.MAX_COUNT and Net.map_seed == Sections.section_seed(SEED, 1),
		"a count sent from elsewhere is clamped to %d, got %d; the map seed follows the section, %d" % [Sections.MAX_COUNT, Net.section_count, Net.map_seed])
	Net._close_peer()
	Net.forced_sections = saved_forced_sections
	Net.next_level = saved_next


# --- A section change in the game's level ------------------------------------------

func _check_section_change() -> void:
	var saved_level: Net.Level = Net.level
	var saved_forced: int = Net.forced_seed
	Net.level = Net.Level.CITY
	Net.forced_seed = SEED
	Net.begin_section(SEED, 0, 2)
	var first_plan: CityPlan = CityPlan.generate(SEED)
	var second_plan: CityPlan = CityPlan.generate(Sections.section_seed(SEED, 1))
	check(first_plan.barricade_edges().size() == BARRICADES_FIRST and second_plan.barricade_edges().size() == BARRICADES_SECOND,
		"run %d has %d and %d barricades in its two sections, got %d and %d" % [SEED, BARRICADES_FIRST, BARRICADES_SECOND, first_plan.barricade_edges().size(), second_plan.barricade_edges().size()])

	var main: Node3D = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	main.spawner.max_alive = 0
	main.section_pause = TEST_PAUSE
	await physics_frames(int(main.SECTION_SETTLE * PHYSICS_FPS) + NOTICE_FRAMES)
	var me: Player = main.player
	check(me != null and main.city != null and main.city.plan.signature() == first_plan.signature(),
		"the level starts on section 1's map, seed %d, got %d" % [SEED, main.map_seed])
	if me == null or main.city == null:
		main.queue_free()
		return
	me.reads_input = false
	check(main.section_state == main.SectionState.PLAYING and main.hud.section_label.text == "Section 1 of 2",
		"section 1 is being played and the HUD says so: '%s'" % main.hud.section_label.text)
	check(not main.finish_reached(), "a player at the start has not finished, finish_reached=%s" % main.finish_reached())

	# State that must not survive: a hurt barricade, a zombie, a dead player.
	var old_city: Node = main.city.root
	var old_barricade: Barricade = main.all_barricades()[0]
	var hit: float = (load("res://data/weapons/pistol.tres") as WeaponData).damage
	old_barricade.health.apply_damage(hit * 3.0)
	main._create_player(OTHER_ID, main.player_spawns[1])
	var other: Player = main.players_root.get_node(str(OTHER_ID)) as Player
	other.health.apply_damage(LETHAL)
	check(not other.is_alive() and main.anyone_alive(), "a second player is dead at the start while this one lives, expected dead/alive, got alive=%s/%s" % [other.is_alive(), me.is_alive()])

	# Every living player in the safe room (the dead one stays at the start).
	var room: SafeRoom = main.city.safe_room
	check(room.is_closed(), "the safe room's door starts closed, closed=%s" % room.is_closed())
	room.host_set_closed(false)
	_stand(me, room.center() + Vector3(1.0, 0.0, 1.0))
	var zombie: Zombie = main.spawner.spawn_at(main.city.cell_center(main.city.plan.start))
	check(zombie != null and main.spawner.alive_count() == 1, "a zombie is about, alive=%d" % main.spawner.alive_count())
	await physics_frames(NOTICE_FRAMES)
	check(main.section_state == main.SectionState.PLAYING and not room.is_closed(),
		"in the safe room with its door open the section goes on, state %d, closed=%s" % [main.section_state, room.is_closed()])
	room.host_set_closed(true)
	await physics_frames(NOTICE_FRAMES)
	check(main.section_state == main.SectionState.COMPLETE,
		"every living player in the safe room with the door closed, one dead elsewhere: the section is complete, state %d expected %d" % [main.section_state, main.SectionState.COMPLETE])
	check(not main.hud.message_label.visible, "nothing is said on the screen between sections: visible=%s, '%s'" % [
		main.hud.message_label.visible, main.hud.message_label.text.replace("\n", " | ")])
	check(main.spawner.alive_count() == 0 and not main.spawner.enabled,
		"zombies are cleared and spawning stops, alive=%d, enabled=%s" % [main.spawner.alive_count(), main.spawner.enabled])
	check(Net.section == 0, "the next section waits for the pause, section %d" % Net.section)
	check(not main.can_restart(), "and nobody can restart during the pause, can_restart=%s" % main.can_restart())

	await physics_frames(int(main.section_pause * PHYSICS_FPS) + LOAD_MARGIN_FRAMES)
	check(Net.section == 1 and main.section_state == main.SectionState.PLAYING,
		"after the pause section 2 is being played, section %d, state %d" % [Net.section, main.section_state])
	_check_new_map(main, second_plan, old_city, old_barricade)
	check(me.is_alive() and is_equal_approx(me.health.health, me.health.max_health) and other.is_alive() and is_equal_approx(other.health.health, other.health.max_health),
		"both players are alive with full health, %.0f and %.0f" % [me.health.health, other.health.health])
	check(main.city.start_room != null and main.city.start_room.contains(me.position) and main.city.start_room.contains(other.position),
		"both stand in the new section's start room: has one=%s, inside %s and %s" % [
			main.city.start_room != null, main.city.start_room != null and main.city.start_room.contains(me.position),
			main.city.start_room != null and main.city.start_room.contains(other.position)])
	check(is_equal_approx(wrapf(me.rotation.y - main.city.start_yaw(), -PI, PI), 0.0),
		"the local player faces the start room's door, yaw %.2f expected %.2f" % [me.rotation.y, main.city.start_yaw()])
	check(me.weapon.in_magazine == me.weapon.data.magazine_size, "with a full magazine, %d" % me.weapon.in_magazine)
	check(main.spawner.alive_count() == 0 and main.spawner.kills == 0 and main.waves.number == 0 and main.spawner.enabled,
		"no zombies, no kills, waves from the start, spawning on: alive=%d kills=%d wave=%d enabled=%s" % [main.spawner.alive_count(), main.spawner.kills, main.waves.number, main.spawner.enabled])
	check(main.hud.section_label.text == "Section 2 of 2" and not main.hud.message_label.visible,
		"the HUD shows 'Section 2 of 2' and no message: '%s', message %s" % [main.hud.section_label.text, main.hud.message_label.visible])

	# Everyone dead in a section: the same section again, same map, mended.
	var barricade: Barricade = main.all_barricades()[0]
	barricade.health.apply_damage(hit * 2.0)
	me.health.apply_damage(LETHAL)
	other.health.apply_damage(LETHAL)
	check(main.can_restart(), "with everyone dead the host may restart, can_restart=%s" % main.can_restart())
	main.restart_round()
	await physics_frames(2)
	check(Net.section == 1 and main.city.plan.signature() == second_plan.signature() and main.city.root == barricade.get_parent(),
		"a restart after everyone died plays section 2 again on the same map (seed %d, same nodes), section %d, seed %d" % [Sections.section_seed(SEED, 1), Net.section + 1, main.map_seed])
	check(is_equal_approx(barricade.health.health, barricade.health.max_health) and me.is_alive(),
		"with its barricade mended and the players back, health %.0f" % barricade.health.health)

	# A player who leaves does not hold the section up; the last one ends the run.
	main._remove_player(OTHER_ID)
	await physics_frames(int(main.SECTION_SETTLE * PHYSICS_FPS))
	_stand(me, main.city.safe_room.center())
	main.city.safe_room.host_set_closed(true)
	await physics_frames(NOTICE_FRAMES)
	check(main.section_state == main.SectionState.RUN_OVER,
		"with the other player gone, closing the last safe room's door ends the run, state %d expected %d" % [main.section_state, main.SectionState.RUN_OVER])
	check(main.hud.message_label.visible and main.hud.message_label.text.begins_with("Run complete"),
		"the HUD says the run is complete: '%s'" % main.hud.message_label.text.replace("\n", " | "))
	await physics_frames(int(main.section_pause * PHYSICS_FPS) + LOAD_MARGIN_FRAMES)
	check(Net.section == 1 and main.section_state == main.SectionState.RUN_OVER,
		"nothing loads after the last section, section %d, state %d" % [Net.section, main.section_state])
	check(main.can_restart() and main.anyone_alive(), "the host may start a new run with the player alive, can_restart=%s" % main.can_restart())
	main.restart_round()
	await physics_frames(2)
	check(Net.section == 0 and Net.run_seed == SEED and main.section_state == main.SectionState.PLAYING
			and main.city.plan.signature() == first_plan.signature(),
		"Enter after the run starts a new run on section 1 (the same map again under --seed), section %d, run seed %d" % [Net.section, Net.run_seed])
	check(main.city.cell_at(me.position) == first_plan.start, "with the player at its start %s, got %s" % [first_plan.start, main.city.cell_at(me.position)])

	# As played: no wait between sections. The next map loads straight after
	# the door closes, and the player begins it inside the start room.
	main.section_pause = 0.0
	await physics_frames(int(main.SECTION_SETTLE * PHYSICS_FPS) + NOTICE_FRAMES)
	me.weapon.in_magazine = 1
	me.weapon.in_reserve = 5
	_stand(me, main.city.safe_room.center())
	main.city.safe_room.host_set_closed(true)
	await physics_frames(NOTICE_FRAMES)
	check(Net.section == 1 and main.section_state == main.SectionState.PLAYING,
		"with no pause the next section is being played %d steps after the door closes: section %d, state %d" % [NOTICE_FRAMES, Net.section + 1, main.section_state])
	check(main.city.start_room != null and main.city.start_room.contains(me.position) and main.city.start_room.is_closed() and not main.hud.message_label.visible,
		"the player is inside the start room behind a closed door, with no message: inside=%s, message shown=%s" % [main.city.at_start(me.position), main.hud.message_label.visible])
	check(me.weapon.in_magazine == me.weapon.data.magazine_size and me.weapon.in_reserve == me.weapon.data.starting_reserve,
		"with the gun, left at 1 round and 5 spare, full again: %d in the magazine, %d spare" % [me.weapon.in_magazine, me.weapon.in_reserve])

	main.queue_free()
	await physics_frames(2)
	Net.level = saved_level
	Net.forced_seed = saved_forced
	Net.begin_section(0, 0, Sections.DEFAULT_COUNT)


## The checks on what a section change tore down and built.
## `old_city` and `old_barricade` are untyped: they are expected to be freed.
func _check_new_map(main: Node3D, plan: CityPlan, old_city: Variant, old_barricade: Variant) -> void:
	var expected_seed: int = Sections.section_seed(SEED, 1)
	check(main.map_seed == expected_seed and main.city.plan.signature() == plan.signature(),
		"the level holds section 2's map, seed %d expected %d" % [main.map_seed, expected_seed])
	var cities: int = 0
	var navigations: int = 0
	for child: Node in main.get_children():
		if child.name == &"City":
			cities += 1
		if child is NavigationRegion3D:
			navigations += 1
	check(cities == 1 and navigations == 1, "exactly one City and one navigation map, %d and %d" % [cities, navigations])
	check(not is_instance_valid(old_city) and not is_instance_valid(old_barricade),
		"the old city and its barricades are freed, expected false/false, still valid: %s/%s" % [is_instance_valid(old_city), is_instance_valid(old_barricade)])
	var barricades: Array[Barricade] = main.all_barricades()
	var whole: int = 0
	for one: Barricade in barricades:
		if not one.is_destroyed() and is_equal_approx(one.health.health, one.health.max_health):
			whole += 1
	check(barricades.size() == BARRICADES_SECOND and whole == BARRICADES_SECOND,
		"the new section has its own %d barricades, all whole: %d of %d" % [BARRICADES_SECOND, whole, barricades.size()])
	check(main.spawner.spawn_points == main.city.zombie_spawn_points(), "zombies now appear on the new map's streets, %d points" % main.spawner.spawn_points.size())
	check(main.get_node_or_null("City/FinishMarker") != null, "the new map has its finish pillar, found %s" % (main.get_node_or_null("City/FinishMarker") != null))


## Puts `player` at `at`, standing still.
func _stand(player: Player, at: Vector3) -> void:
	player.position = at + Vector3(0.0, 0.05, 0.0)
	player.velocity = Vector3.ZERO


# --- The test room ---------------------------------------------------------------------

func _check_room_has_no_sections() -> void:
	var saved_level: Net.Level = Net.level
	Net.level = Net.Level.ROOM
	var main: Node3D = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	main.spawner.max_alive = 0
	main.section_pause = TEST_PAUSE
	await physics_frames(int(main.SECTION_SETTLE * PHYSICS_FPS) + NOTICE_FRAMES)
	check(main.city == null and not main.finish_reached() and main.section_state == main.SectionState.PLAYING,
		"the test room has no finish: never complete, state %d" % main.section_state)
	check(main.hud.section_label.text == "", "and no section line on the HUD: '%s'" % main.hud.section_label.text)
	main.queue_free()
	await physics_frames(2)
	Net.level = saved_level
