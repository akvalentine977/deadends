extends TestCase
## Difficulty levels (scripts/difficulty_data.gd, scripts/difficulties.gd, the
## files under data/difficulty/), without a network. The two-machine side is
## tests/net/difficulty_driver.gd.
##
## What it pins:
##   a. no --difficulty (Net.difficulty BASELINE): every number is the game's
##      as it was before levels existed, written here as LITERALS captured
##      from the game before the change (zombie health and blow, the waves,
##      each gun's starting rounds with the pistol's spare rounds counted, the
##      going-down rules, a full restock), in the data and in a live level;
##      clear-first and the protection after getting up (added later) are 0:
##      off.
##   b. each of the five level files (and the baseline) sets every field in
##      its own text, loads with nothing missing, and the five run in the
##      direction DifficultyData.FIELDS states for each field; every exported
##      field is in FIELDS; one spare-round field per gun; play.sh offers the
##      same names.
##   c. normal: the pistol's spare rounds endless, every other gun's counted,
##      on the owner's count and the host's (a client's pistol reloads more
##      times than a counted pistol could); expert: the pistol's counted, and
##      the host refuses a reload past them. Bots keep endless rounds.
##   d. hard: a zombie made on the host, and a copy made the way a client
##      makes one, has the scaled health and blow.
##   e. the going-down rules in play come from the level: the bleed-out,
##      let run, lasts longer on easy than on legendary.
##   restock: a section's start on expert gives back its fraction of what is
##      missing; a restart gives everything.
##   g. the game refuses an unknown --difficulty, naming the levels (a real
##      headless run of the game, its exit status and output); and an empty
##      --difficulty= the same way (given is given; only absent is baseline).
##   loaded once: each level's file is one object for the whole run.
##   HUD: the level's name shows on a named level and nothing on the baseline.
## Side effects: builds test-room and city levels and frees them; starts two
## short headless copies of the game (no window, no network); sets
## Net.difficulty for a while and puts it back. Writes no files.

const PHYSICS_FPS: int = 60
const SETTLE_FRAMES: int = 3
const MARGIN_FRAMES: int = 4
## A made-up client machine whose player the host counts for.
const CLIENT_ID: int = 91
## Milliseconds between judged shots, so the fire rate never refuses one.
const REST_MSEC: int = 5000
const T0: int = 7_000_000
## Pistol magazines fired and reloaded on normal: more than a counted
## pistol's spare rounds could give (checked below against its data file).
const ENDLESS_CYCLES: int = 10
## A map for the restock check (any seed with a safe room works).
const SEED: int = 424242
## The exit status boot.gd gives an unknown --difficulty, and the frames the
## game is given to refuse it before it is stopped.
const EXIT_BAD_ARGUMENT: int = 2
const QUIT_AFTER_FRAMES: int = 600

## Today's numbers, captured from the game before levels existed
## (2026-12-24, a probe of the running game): never computed from the code.
const TODAY: Dictionary = {
	"zombie_health_scale": 1.0, "zombie_damage_scale": 1.0,
	"wave_base_size": 10, "wave_growth": 6, "wave_per_extra_player": 0.5,
	"wave_spawn_gap": 0.3, "wave_break_seconds": 8.0,
	"pistol_spare_scale": 1.0, "shotgun_spare_scale": 1.0, "rifle_spare_scale": 1.0, "sniper_spare_scale": 1.0,
	"pistol_spare": 0, "restock_fraction": 1.0,
	"bleed_out_seconds": 45.0, "hit_slice_seconds": 5.0, "down_fire_interval_scale": 2.0,
	"help_reach": 2.0, "revive_seconds": 4.0, "revive_health": 30.0,
	"zombie_prefers_standing_by": 3.0, "bot_help_range": 60.0, "eye_drop": 1.1, "marker_low_seconds": 10.0,
	# Added with clear-first and the protection after getting up: 0 is off,
	# which is how the game played before them.
	"bot_clear_range": 0.0, "bot_break_range": 0.0, "bot_rush_seconds": 0.0, "protect_seconds": 0.0,
	# Added with taking pickups by holding the use action: these REPLACE the
	# old rule for everyone, the baseline included (first guesses: a 2 s
	# hold, one use of each ammunition pile per place).
	"pickup_seconds": 2.0, "pile_uses_per_player": 1,
}
const TODAY_ZOMBIE_HEALTH: float = 100.0
const TODAY_ZOMBIE_DAMAGE: float = 10.0
## [magazine, spare] each weapon starts with, in Weapons.Kind order.
const TODAY_ROUNDS: Array = [[12, 96], [6, 36], [30, 150], [5, 30], [0, 0]]


func run() -> void:
	var saved_level: Net.Level = Net.level
	var saved: Array[int] = [Net.wanted_weapon, Net.wanted_primary, Net.wanted_secondary, Net.difficulty, Net.next_difficulty]
	Net.level = Net.Level.ROOM
	Net.wanted_weapon = Weapons.Kind.PISTOL
	Net.wanted_primary = Weapons.Kind.RIFLE
	Net.wanted_secondary = Weapons.Kind.PISTOL
	add_floor()
	Net.difficulty = Difficulties.BASELINE
	await _check_a_baseline()
	_check_b_files()
	await _check_c_ammunition()
	await _check_d_zombies()
	await _check_e_bleed_out()
	await _check_restock()
	_check_g_refused()
	_check_loaded_once()
	await _check_hud()
	Net.level = saved_level
	Net.wanted_weapon = saved[0]
	Net.wanted_primary = saved[1]
	Net.wanted_secondary = saved[2]
	Net.difficulty = saved[3]
	Net.next_difficulty = saved[4]
	HitRules.reset()


func _new_level(level: int) -> Node3D:
	Net.difficulty = level
	HitRules.reset()
	var main: Node3D = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	main.spawner.max_alive = 0
	await physics_frames(SETTLE_FRAMES)
	main.player.reads_input = false
	return main


func _free_level(main: Node3D) -> void:
	main.queue_free()
	await physics_frames(SETTLE_FRAMES)
	Net.difficulty = Difficulties.BASELINE


func _counts(gun: Weapon) -> Array:
	return [gun.in_magazine, gun.in_reserve]


## A Weapon carrying gun `kind`'s data, made under the level in play.
func _weapon(kind: int) -> Weapon:
	var gun := Weapon.new()
	gun.data = Weapons.data(kind)
	root.add_child(gun)
	return gun


# --- a. No --difficulty: today's numbers --------------------------------------

func _check_a_baseline() -> void:
	check(Net.next_difficulty == Difficulties.BASELINE, "a: with no --difficulty the next game is the baseline, got %d" % Net.next_difficulty)
	var data: DifficultyData = Difficulties.data(Difficulties.BASELINE)
	var differ: Array[String] = []
	for field: String in TODAY:
		if not is_equal_approx(float(data.get(field)), float(TODAY[field])):
			differ.append("%s=%s (today %s)" % [field, data.get(field), TODAY[field]])
	check(data != null and differ.is_empty(), "a: the baseline file holds today's numbers, differing: %s" % [differ])
	var main: Node3D = await _new_level(Difficulties.BASELINE)
	var waves: Waves = main.waves
	var got_waves: Array = [waves.base_size, waves.growth, waves.per_extra_player, waves.spawn_gap, waves.break_time]
	check(got_waves == [10, 6, 0.5, 0.3, 8.0], "a: the level's waves are today's [base, growth, per extra player, gap, break]: %s" % [got_waves])
	var zombie: Zombie = main.spawner.spawn_at(Vector3(10.0, 0.0, 10.0))
	var zombie_health: Health = Health.find_on(zombie)
	check(zombie_health.max_health == TODAY_ZOMBIE_HEALTH and zombie_health.health == TODAY_ZOMBIE_HEALTH and zombie.attack_damage == TODAY_ZOMBIE_DAMAGE,
		"a: a zombie is made with today's %.0f hit points and %.0f blow: %.1f / %.1f, blow %.1f" % [TODAY_ZOMBIE_HEALTH, TODAY_ZOMBIE_DAMAGE, zombie_health.health, zombie_health.max_health, zombie.attack_damage])
	var me: Player = main.player
	var own: Array = [_counts(me.guns[Weapons.Carry.SECONDARY]), _counts(me.guns[Weapons.Carry.PRIMARY])]
	check(own == [TODAY_ROUNDS[Weapons.Kind.PISTOL], TODAY_ROUNDS[Weapons.Kind.RIFLE]],
		"a: the player starts with today's pistol and rifle rounds, the pistol's spare counted: %s, expected %s" % [own, [TODAY_ROUNDS[Weapons.Kind.PISTOL], TODAY_ROUNDS[Weapons.Kind.RIFLE]]])
	var each: Array = []
	for kind: int in Weapons.NAMES.size():
		var gun: Weapon = _weapon(kind)
		each.append(_counts(gun))
		gun.queue_free()
	check(each == TODAY_ROUNDS, "a: every weapon starts with today's [magazine, spare]: %s, expected %s" % [each, TODAY_ROUNDS])
	var rules: DownRules = DownRules.current()
	var got_rules: Array = [rules.bleed_out_seconds, rules.hit_slice_seconds, rules.fire_interval_scale, rules.help_reach, rules.revive_seconds,
		rules.revive_health, rules.zombie_prefers_standing_by, rules.bot_help_range, rules.eye_drop, rules.marker_low_seconds]
	check(got_rules == [45.0, 5.0, 2.0, 2.0, 4.0, 30.0, 3.0, 60.0, 1.1, 10.0], "a: the going-down rules in play are today's: %s" % [got_rules])
	var got_new: Array = [rules.bot_clear_range, rules.bot_break_range, rules.bot_rush_seconds, rules.protect_seconds, rules.protect_steps(), rules.clears_first()]
	check(got_new == [0.0, 0.0, 0.0, 0.0, 0, false], "a: clear-first and the protection after getting up are off in play [clear, break, rush, protect, protect steps, clears first]: %s" % [got_new])
	check(me.health.down_rules == rules and me.health.down_rules.bleed_out_steps() == 45 * PHYSICS_FPS,
		"a: the player goes down by them: %d steps of bleed-out" % me.health.down_rules.bleed_out_steps())
	var pistol: WeaponData = Weapons.data(Weapons.Kind.PISTOL)
	var base: DifficultyData = Difficulties.current()
	check(base.restocked(pistol, 0, 0, base.restock_fraction) == Vector2i(12, 96), "a: a restock is full: %s" % base.restocked(pistol, 0, 0, base.restock_fraction))
	check(main.hud.difficulty_label.text == "" and not main.hud.difficulty_label.visible, "a: the HUD names no level: '%s'" % main.hud.difficulty_label.text)
	await _free_level(main)


# --- b. The files ----------------------------------------------------------------

func _check_b_files() -> void:
	check(Difficulties.NAMES.size() == 5 and Difficulties.DISPLAY_NAMES.size() == 5 and Difficulties.DATA_PATHS.size() == 5,
		"b: five levels, each with a name, a display name and a file: %d, %d, %d" % [Difficulties.NAMES.size(), Difficulties.DISPLAY_NAMES.size(), Difficulties.DATA_PATHS.size()])
	check(Difficulties.NAMES == ["easy", "normal", "hard", "expert", "legendary"], "b: in order: %s" % [Difficulties.NAMES])
	check(Difficulties.named(" Hard ") == Difficulties.Level.HARD and Difficulties.named("bogus") == -1 and Difficulties.valid(99) == Difficulties.BASELINE,
		"b: names are read in any case, an unknown one is -1, a number out of range is the baseline")
	# Every exported field is in FIELDS, with a direction.
	var listed: Array[String] = []
	for field: Array in DifficultyData.FIELDS:
		listed.append(field[0])
	var unlisted: Array[String] = []
	for property: Dictionary in DifficultyData.new().get_property_list():
		var usage: int = property["usage"]
		if usage & PROPERTY_USAGE_SCRIPT_VARIABLE and usage & PROPERTY_USAGE_STORAGE and not listed.has(property["name"]):
			unlisted.append(property["name"])
	check(unlisted.is_empty(), "b: every field of DifficultyData is in its FIELDS list with a direction, not listed: %s" % [unlisted])
	check(DifficultyData.SPARE_FIELDS.size() == Weapons.NAMES.size(), "b: one spare-round field per gun kind: %d for %d" % [DifficultyData.SPARE_FIELDS.size(), Weapons.NAMES.size()])
	for kind: int in Weapons.NAMES.size():
		var has_rounds: bool = not Weapons.data(kind).melee
		var field: String = DifficultyData.SPARE_FIELDS[kind]
		check((field != "" and listed.has(field)) == has_rounds, "b: %s has a spare-round field exactly when it has rounds: '%s'" % [Weapons.NAMES[kind], field])
	# Each file sets every field in its own text, and loads with nothing missing.
	var paths: Array[String] = Difficulties.DATA_PATHS.duplicate()
	paths.append(Difficulties.BASELINE_PATH)
	for path: String in paths:
		var text: String = FileAccess.get_file_as_string(path)
		var unset: Array[String] = []
		for field: String in listed:
			if not RegEx.create_from_string("(?m)^" + field + " = ").search(text):
				unset.append(field)
		check(text != "" and unset.is_empty(), "b: %s sets every field, missing: %s" % [path.get_file(), unset])
		var data: DifficultyData = load(path) as DifficultyData
		check(data != null and data.missing_fields().is_empty(), "b: %s loads with nothing left unset: %s" % [path.get_file(), data.missing_fields() if data != null else ["(did not load)"]])
	# The five run in the stated direction, field by field.
	for field: Array in DifficultyData.FIELDS:
		var values: Array[float] = []
		for level: int in Difficulties.NAMES.size():
			values.append(float(Difficulties.data(level).get(field[0])))
		var direction: int = field[1]
		var good: bool = true
		for i in range(1, values.size()):
			var step: float = values[i] - values[i - 1]
			if (direction == DifficultyData.RISES and step < 0.0) or (direction == DifficultyData.FALLS and step > 0.0) or (direction == DifficultyData.SAME and step != 0.0):
				good = false
		var words: String = {DifficultyData.RISES: "never falls", DifficultyData.FALLS: "never rises", DifficultyData.SAME: "is the same"}[direction]
		check(good and (direction == DifficultyData.SAME or values[0] != values[values.size() - 1]),
			"b: %s %s from easy to legendary (and differs end to end unless the same): %s" % [field[0], words, values])
	# The owner's rule, by file: endless on hard and below only.
	var endless: Array[int] = []
	for level: int in Difficulties.NAMES.size():
		endless.append(Difficulties.data(level).pistol_spare)
	var e: int = DifficultyData.PistolSpare.ENDLESS
	var c: int = DifficultyData.PistolSpare.COUNTED
	check(endless == [e, e, e, c, c], "b: the pistol's spare rounds are endless on easy, normal and hard only: %s" % [endless])
	# play.sh offers the same names.
	var launcher: String = FileAccess.get_file_as_string("res://play.sh")
	var pattern: String = "^(%s)$" % "|".join(Difficulties.NAMES)
	check(launcher.contains(pattern), "b: play.sh accepts exactly the levels' names ('%s' in it)" % pattern)


# --- c. Ammunition: endless pistol on normal, counted on expert ---------------------

## Fires the host's copy of `client`'s magazine dry (one judged shot each).
func _empty(client: Player, clock: int) -> int:
	for i in client.weapon.data.magazine_size + 1:
		if client.weapon.in_magazine <= 0:
			break
		clock += REST_MSEC
		client.host_fired(clock)
	return clock


## Empties and reloads the host's copy of `client`'s gun in hand `cycles`
## times; returns how many reloads the host granted.
func _reload_cycles(client: Player, cycles: int) -> int:
	var due: int = DownRules.steps(client.weapon.data.reload_time)
	var clock: int = T0
	var granted: int = 0
	for i in cycles:
		clock = _empty(client, clock)
		if client.host_reload():
			granted += 1
		await physics_frames(due + MARGIN_FRAMES)
	return granted


func _check_c_ammunition() -> void:
	var pistol: WeaponData = Weapons.data(Weapons.Kind.PISTOL)
	var rifle: WeaponData = Weapons.data(Weapons.Kind.RIFLE)
	var normal: DifficultyData = Difficulties.data(Difficulties.Level.NORMAL)
	var expert: DifficultyData = Difficulties.data(Difficulties.Level.EXPERT)
	# Normal.
	var main: Node3D = await _new_level(Difficulties.Level.NORMAL)
	var me: Player = main.player
	var rifle_spare: int = roundi(rifle.starting_reserve * normal.rifle_spare_scale)
	check(_counts(me.guns[Weapons.Carry.SECONDARY]) == [pistol.magazine_size, Player.ENDLESS] and _counts(me.guns[Weapons.Carry.PRIMARY]) == [rifle.magazine_size, rifle_spare],
		"c: normal: the player's pistol has endless spare rounds, the rifle counted ones: %s and %s, expected spare %d and %d" % [
			_counts(me.guns[Weapons.Carry.SECONDARY]), _counts(me.guns[Weapons.Carry.PRIMARY]), Player.ENDLESS, rifle_spare])
	check(main.hud.ammo_label.text == "%s  %d / ∞" % [pistol.display_name, pistol.magazine_size], "c: normal: the HUD shows the pistol's endless spare: '%s'" % main.hud.ammo_label.text)
	for kind: int in [Weapons.Kind.SHOTGUN, Weapons.Kind.SNIPER]:
		var gun: Weapon = _weapon(kind)
		var wanted: int = roundi(Weapons.data(kind).starting_reserve * normal.spare_scale(kind))
		check(gun.in_reserve == wanted and wanted > 0, "c: normal: the %s's spare rounds are counted: %d, expected %d" % [Weapons.NAMES[kind], gun.in_reserve, wanted])
		gun.queue_free()
	# The host's count of a client's pistol: more reloads than a counted one could have.
	var client: Player = main._create_player(CLIENT_ID, Vector3(4.0, 0.0, 4.0), 1, 0.0, Weapons.Kind.PISTOL, Weapons.Kind.RIFLE)
	await physics_frames(SETTLE_FRAMES)
	check(_counts(client.weapon) == [pistol.magazine_size, Player.ENDLESS], "c: normal: the host counts a client's pistol spare as endless: %s" % [_counts(client.weapon)])
	check(ENDLESS_CYCLES > pistol.starting_reserve / pistol.magazine_size + 1, "(setup) %d reloads is more than a counted pistol's %d spare could give" % [ENDLESS_CYCLES, pistol.starting_reserve])
	var granted: int = await _reload_cycles(client, ENDLESS_CYCLES)
	check(granted == ENDLESS_CYCLES and _counts(client.weapon) == [pistol.magazine_size, Player.ENDLESS] and client.ammo_refusals == 0,
		"c: normal: the host grants a client's pistol %d of %d reloads and stays endless: %s, %d refused" % [granted, ENDLESS_CYCLES, _counts(client.weapon), client.ammo_refusals])
	# And counts its rifle.
	client.host_held(Weapons.Carry.PRIMARY)
	await physics_frames(SETTLE_FRAMES)
	granted = await _reload_cycles(client, 1)
	check(granted == 1 and _counts(client.weapon) == [rifle.magazine_size, rifle_spare - rifle.magazine_size],
		"c: normal: the host counts a client's rifle: %s, expected %s" % [_counts(client.weapon), [rifle.magazine_size, rifle_spare - rifle.magazine_size]])
	var bot: Player = main._create_player(Net.bot_id(2), Vector3(-4.0, 0.0, 4.0), 2, 0.0, Weapons.Kind.RIFLE, Weapons.Kind.PISTOL)
	await physics_frames(SETTLE_FRAMES)
	check(bot.guns[0].in_reserve == Player.ENDLESS and bot.guns[1].in_reserve == Player.ENDLESS, "c: a bot's spare rounds are endless on every level: %d and %d" % [bot.guns[0].in_reserve, bot.guns[1].in_reserve])
	await _free_level(main)
	# Expert.
	main = await _new_level(Difficulties.Level.EXPERT)
	me = main.player
	var pistol_spare: int = roundi(pistol.starting_reserve * expert.pistol_spare_scale)
	check(pistol_spare > 0 and _counts(me.guns[Weapons.Carry.SECONDARY]) == [pistol.magazine_size, pistol_spare],
		"c: expert: the player's pistol spare rounds are counted: %s, expected %d" % [_counts(me.guns[Weapons.Carry.SECONDARY]), pistol_spare])
	client = main._create_player(CLIENT_ID, Vector3(4.0, 0.0, 4.0), 1, 0.0, Weapons.Kind.PISTOL, Weapons.Kind.RIFLE)
	await physics_frames(SETTLE_FRAMES)
	check(_counts(client.weapon) == [pistol.magazine_size, pistol_spare], "c: expert: and so are a client's on the host: %s" % [_counts(client.weapon)])
	var possible: int = ceili(float(pistol_spare) / pistol.magazine_size)
	granted = await _reload_cycles(client, possible + 1)
	check(granted == possible and client.weapon.in_reserve == 0 and client.weapon.in_magazine == 0 and client.ammo_refusals >= 1,
		"c: expert: the host grants %d reloads, then refuses one past the spare rounds: granted %d, %s, %d refused" % [possible, granted, _counts(client.weapon), client.ammo_refusals])
	await _free_level(main)


# --- d. Zombies on hard -----------------------------------------------------------

func _check_d_zombies() -> void:
	var hard: DifficultyData = Difficulties.data(Difficulties.Level.HARD)
	var main: Node3D = await _new_level(Difficulties.Level.HARD)
	var health_wanted: float = TODAY_ZOMBIE_HEALTH * hard.zombie_health_scale
	var blow_wanted: float = TODAY_ZOMBIE_DAMAGE * hard.zombie_damage_scale
	check(health_wanted != TODAY_ZOMBIE_HEALTH, "(setup) hard changes a zombie's health: %.1f" % health_wanted)
	var zombie: Zombie = main.spawner.spawn_at(Vector3(10.0, 0.0, 10.0))
	var health: Health = Health.find_on(zombie)
	check(health.max_health == health_wanted and health.health == health_wanted and zombie.attack_damage == blow_wanted,
		"d: hard: the host's zombie has %.1f hit points and a %.1f blow: %.1f / %.1f, blow %.1f" % [health_wanted, blow_wanted, health.health, health.max_health, zombie.attack_damage])
	# The way a client makes its copy of a zombie the host announced.
	main.spawner._receive_spawn(9001, Vector3(-10.0, 0.0, 10.0))
	var copy: Zombie = main.spawner.get_node_or_null("Z9001") as Zombie
	check(copy != null and copy.is_puppet and Health.find_on(copy).max_health == health_wanted and Health.find_on(copy).health == health_wanted,
		"d: hard: a copy made from the host's message has the same: %s" % ["%.1f / %.1f" % [Health.find_on(copy).health, Health.find_on(copy).max_health] if copy != null else "none"])
	check(main.waves.base_size == hard.wave_base_size and main.waves.spawn_gap == hard.wave_spawn_gap and main.waves.break_time == hard.wave_break_seconds,
		"d: hard: the waves take the level's numbers: base %d, gap %.2f, break %.1f" % [main.waves.base_size, main.waves.spawn_gap, main.waves.break_time])
	await _free_level(main)


# --- e. The bleed-out comes from the level -------------------------------------------

## Physics steps a player standing alone lasts once down, on `level`.
func _bleed_steps(level: int) -> int:
	Net.difficulty = level
	var one: Player = add_player(Vector3(0.0, 0.05, 0.0))
	await physics_frames(SETTLE_FRAMES)
	one.health.apply_damage(one.health.health)
	var steps: int = 0
	var limit: int = DownRules.steps(Difficulties.data(level).bleed_out_seconds) + 2 * PHYSICS_FPS
	while one.is_down() and steps < limit:
		await physics_frames(1)
		steps += 1
	var dead: bool = one.health.is_dead
	one.queue_free()
	await physics_frames(SETTLE_FRAMES)
	Net.difficulty = Difficulties.BASELINE
	return steps if dead else -1


func _check_e_bleed_out() -> void:
	var easy: DifficultyData = Difficulties.data(Difficulties.Level.EASY)
	var legendary: DifficultyData = Difficulties.data(Difficulties.Level.LEGENDARY)
	var on_easy: int = await _bleed_steps(Difficulties.Level.EASY)
	var on_legendary: int = await _bleed_steps(Difficulties.Level.LEGENDARY)
	check(on_easy > on_legendary and on_legendary > 0, "e: let run, the bleed-out lasts longer on easy than on legendary: %d and %d steps" % [on_easy, on_legendary])
	check(absi(on_easy - DownRules.steps(easy.bleed_out_seconds)) <= MARGIN_FRAMES and absi(on_legendary - DownRules.steps(legendary.bleed_out_seconds)) <= MARGIN_FRAMES,
		"e: each as its file says: %d steps for %.0f s, %d steps for %.0f s" % [on_easy, easy.bleed_out_seconds, on_legendary, legendary.bleed_out_seconds])
	Net.difficulty = Difficulties.Level.EASY
	var rules: DownRules = DownRules.current()
	check(rules.revive_seconds == easy.revive_seconds and rules.revive_health == easy.revive_health and rules.hit_slice_seconds == easy.hit_slice_seconds and rules.help_reach == easy.help_reach,
		"e: every going-down number in play is the level's: revive %.1f s, %.0f health, slice %.1f s, reach %.1f m" % [rules.revive_seconds, rules.revive_health, rules.hit_slice_seconds, rules.help_reach])
	Net.difficulty = Difficulties.BASELINE


# --- Restock -------------------------------------------------------------------------

func _check_restock() -> void:
	var pistol: WeaponData = Weapons.data(Weapons.Kind.PISTOL)
	var expert: DifficultyData = Difficulties.data(Difficulties.Level.EXPERT)
	var spare: int = roundi(pistol.starting_reserve * expert.pistol_spare_scale)
	var given: int = roundi(expert.restock_fraction * (pistol.magazine_size + spare))
	var wanted := Vector2i(pistol.magazine_size, given - pistol.magazine_size)
	var on_expert: Vector2i = expert.restocked(pistol, 0, 0, expert.restock_fraction)
	check(on_expert == wanted and expert.restock_fraction < 1.0,
		"restock: on expert an empty pistol gets back %.2f of what it is missing, the magazine first: %s, expected %s" % [expert.restock_fraction, on_expert, wanted])
	var normal: DifficultyData = Difficulties.data(Difficulties.Level.NORMAL)
	var endless: Vector2i = normal.restocked(pistol, 0, 0, 0.5)
	check(endless == Vector2i(pistol.magazine_size, -1), "restock: an endless pistol fills its magazine and stays endless: %s" % endless)
	# A real section start on expert.
	var saved_level: Net.Level = Net.level
	var saved_forced: int = Net.forced_seed
	Net.level = Net.Level.CITY
	Net.forced_seed = SEED
	Net.begin_section(SEED, 0, 2)
	var main: Node3D = await _new_level(Difficulties.Level.EXPERT)
	var me: Player = main.player
	var gun: Weapon = me.guns[Weapons.Carry.SECONDARY]
	gun.set_rounds(0, 0)
	main.load_section(1)
	await physics_frames(SETTLE_FRAMES)
	check(Net.section == 1 and _counts(gun) == [wanted.x, wanted.y], "restock: a section's start on expert gives the pistol %s, got %s" % [wanted, _counts(gun)])
	gun.set_rounds(0, 0)
	main.restart_round()
	await physics_frames(SETTLE_FRAMES)
	check(_counts(gun) == [pistol.magazine_size, spare], "restock: a restart gives everything: %s, expected %s" % [_counts(gun), [pistol.magazine_size, spare]])
	check(Net.difficulty == Difficulties.Level.EXPERT, "restock: and the level is kept through both: %d" % Net.difficulty)
	await _free_level(main)
	Net.level = saved_level
	Net.forced_seed = saved_forced
	Net.begin_section(0, 0, Sections.DEFAULT_COUNT)
	Net.level = Net.Level.ROOM


# --- g. An unknown name ----------------------------------------------------------------

func _check_g_refused() -> void:
	var boot: GDScript = load("res://scripts/boot.gd") as GDScript
	var none: Dictionary = boot.parse_launch_arguments(PackedStringArray(["--solo"]))
	var given: Dictionary = boot.parse_launch_arguments(PackedStringArray(["--solo", "--difficulty=Expert"]))
	check(none["difficulty"] == "" and given["difficulty"] == "Expert", "g: --difficulty is read as given, and absent is '': '%s', '%s'" % [none["difficulty"], given["difficulty"]])
	var output: Array = []
	# --quit-after: a game that failed to refuse stops by itself, so this check
	# fails instead of waiting for ever.
	var code: int = OS.execute(OS.get_executable_path(), PackedStringArray([
		"--headless", "--fixed-fps", str(PHYSICS_FPS), "--quit-after", str(QUIT_AFTER_FRAMES),
		"--path", ProjectSettings.globalize_path("res://"), "--", "--difficulty=impossible"]), output, true)
	var text: String = "".join(output)
	var named_all: bool = true
	for name: String in Difficulties.NAMES:
		named_all = named_all and text.contains(name)
	check(code == EXIT_BAD_ARGUMENT and named_all and text.contains("impossible"),
		"g: the game refuses --difficulty=impossible with exit status %d and lists the levels: status %d, said '%s'" % [EXIT_BAD_ARGUMENT, code, text.strip_edges().replace("\n", " | ").substr(0, 300)])
	# Given but empty is given: refused too, not taken for "no --difficulty".
	var empty: Dictionary = boot.parse_launch_arguments(PackedStringArray(["--solo", "--difficulty="]))
	check(bool(empty.get("difficulty_given", false)) and not bool(none.get("difficulty_given", false)) and bool(given.get("difficulty_given", false)),
		"g: --difficulty= with nothing after it counts as given; no argument does not: empty %s, none %s, named %s" % [empty.get("difficulty_given", false), none.get("difficulty_given", false), given.get("difficulty_given", false)])
	output = []
	code = OS.execute(OS.get_executable_path(), PackedStringArray([
		"--headless", "--fixed-fps", str(PHYSICS_FPS), "--quit-after", str(QUIT_AFTER_FRAMES),
		"--path", ProjectSettings.globalize_path("res://"), "--", "--difficulty="]), output, true)
	text = "".join(output)
	named_all = true
	for name: String in Difficulties.NAMES:
		named_all = named_all and text.contains(name)
	check(code == EXIT_BAD_ARGUMENT and named_all,
		"g: the game refuses an empty --difficulty= with exit status %d and lists the levels: status %d, said '%s'" % [EXIT_BAD_ARGUMENT, code, text.strip_edges().replace("\n", " | ").substr(0, 300)])


# --- Loaded once -------------------------------------------------------------------------

## Each level's file is read from disk once, not on every lookup (the
## going-down rules are asked for by every zombie every step while a player
## is down); the levels stay apart.
func _check_loaded_once() -> void:
	var first_ids: Array[int] = []
	for level: int in [Difficulties.BASELINE] + range(Difficulties.NAMES.size()):
		first_ids.append(Difficulties.data(level).get_instance_id())
	var again: Array[int] = []
	var same: bool = true
	for level: int in [Difficulties.BASELINE] + range(Difficulties.NAMES.size()):
		var id: int = Difficulties.data(level).get_instance_id()
		again.append(id)
		same = same and id == first_ids[again.size() - 1]
	var apart: bool = true
	for i in first_ids.size():
		for j in range(i + 1, first_ids.size()):
			apart = apart and first_ids[i] != first_ids[j]
	check(same and apart, "loaded once: asking for each level twice gives the same object each time, and a different one per level: first %s, again %s" % [first_ids, again])
	var rules_ids: Array[int] = [DownRules.current().get_instance_id(), DownRules.current().get_instance_id()]
	check(rules_ids[0] == rules_ids[1], "loaded once: the going-down rules in play are one object between two lookups: %s" % [rules_ids])


# --- The HUD ---------------------------------------------------------------------------

func _check_hud() -> void:
	var main: Node3D = await _new_level(Difficulties.Level.HARD)
	check(main.hud.difficulty_label.visible and main.hud.difficulty_label.text.contains(Difficulties.DISPLAY_NAMES[Difficulties.Level.HARD]),
		"HUD: a named level shows its name: '%s'" % main.hud.difficulty_label.text)
	await _free_level(main)
