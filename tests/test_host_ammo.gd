extends TestCase
## Checks the host's own count of every player's ammunition, without a network.
##
## What it covers: (a) the host's own player and a bot count exactly as they
## always did, over a pinned sequence of shots, reloads, weapon changes and a
## restock, and nothing of theirs goes through the new requests; the host's
## ledger for a client's player (Player.host_fired, host_reload and the hit
## path through HitRules.pay_for_hit): (b) a shot or a hit with an empty
## host-side magazine is refused and does no damage, a shotgun shot is one
## shell whatever its pellets, a blade spends nothing; (c) reload requests
## sent many at once, too soon or with no spare rounds gain nothing; (d) a
## shot that hits nothing spends a round; the jitter guarantee (a shot that
## arrives up to Player.RELOAD_SLACK_STEPS before the host's own reload ends
## is accepted, one step earlier is not; the same for a shell and the chamber
## step of a one-round-at-a-time reload); (g) the fire-rate bucket against
## the rifle held for 30 s with arrival jittered by up to 50 ms, and against
## 1.5 times its rate; every request that must keep its order uses ONE
## reliable channel; and the owner's side of a correction from the host
## (rounds still on their way subtracted, a reload dropped, the HUD following);
## the bucket kept in shots across a change of weapon (a shotgun blast a
## change's wait after a pistol shot is paid, a change gives nothing back);
## a refused shot leaves no pellet for its hits; and a shot and hit that cross
## a restock (sent before the owner applied it) spend nothing of the new
## magazine, on the host and in the owner's correction.
## Every gun number is read from the weapon's data file.
## Side effects: builds the level scene a few times (Net.level ROOM) and frees
## it; sets Net.wanted_weapon and the carried kinds, and puts them back;
## resets HitRules' buckets.

const PHYSICS_FPS: int = 60
const MSEC_PER_SEC: float = 1000.0
## Physics steps for a small change to take effect.
const SETTLE_FRAMES: int = 3
## Physics steps added to a timed wait, so the check comes after it.
const MARGIN_FRAMES: int = 4
## A made-up client machine whose player the host keeps the count for.
const CLIENT_ID: int = 83
## Hit points of a zombie that nothing here should kill.
const TOUGH: float = 5000.0
## Milliseconds between two judged requests, so the rate never refuses one.
const REST_MSEC: int = 5000
const T0: int = 7_000_000
## The bucket checks: seconds the rifle is held, the jitter either way (ms),
## how many seeds of random jitter, and the flood's speed-up and deadline (s).
const HOLD_SECONDS: float = 30.0
const JITTER_MSEC: int = 50
## Physics steps a shot may arrive before the host's reload ends when the
## reload request came up to 50 ms late and the shot up to 50 ms early: the
## jitter the brief names, twice, written here on purpose (not read from the
## constant under test).
const JITTER_EARLY_STEPS: int = 6
const JITTER_SEEDS: int = 20
const FAST_FACTOR: float = 1.5
const REFUSED_WITHIN: float = 2.0
## Pistol shots fired before the reload, rifle shots fired after the change.
const PISTOL_SHOTS: int = 3
const RIFLE_SHOTS: int = 4


func run() -> void:
	var saved_level: Net.Level = Net.level
	var saved: Array[int] = [Net.wanted_weapon, Net.wanted_primary, Net.wanted_secondary]
	Net.level = Net.Level.ROOM
	Net.wanted_weapon = Weapons.Kind.PISTOL
	Net.wanted_primary = Weapons.Kind.RIFLE
	Net.wanted_secondary = Weapons.Kind.PISTOL
	_check_one_channel()
	_check_bucket_margin()
	await _check_host_and_bot_unchanged()
	await _check_client_ledger()
	await _check_reload_rules()
	await _check_slack_one_at_a_time()
	await _check_owner_correction()
	await _check_bucket_across_change()
	await _check_refused_shot_credit()
	await _check_shot_crossing_restock()
	Net.level = saved_level
	Net.wanted_weapon = saved[0]
	Net.wanted_primary = saved[1]
	Net.wanted_secondary = saved[2]
	HitRules.reset()


func _new_level() -> Node3D:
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


## A zombie that stands where it is put and hurts nobody.
func _still_zombie(main: Node3D, at: Vector3) -> Zombie:
	var zombie: Zombie = main.spawner.spawn_at(at)
	zombie.move_speed = 0.0
	zombie.attack_damage = 0.0
	var health: Health = Health.find_on(zombie)
	health.max_health = TOUGH
	health.health = TOUGH
	return zombie


func _counts(gun: Weapon) -> String:
	return "%d / %d" % [gun.in_magazine, gun.in_reserve]


## One press of a semi-automatic trigger, then the wait its fire interval needs.
func _pull(player: Player) -> void:
	player.wants_fire = true
	await physics_frames(1)
	player.wants_fire = false
	await physics_frames(int(player.weapon.data.fire_interval * PHYSICS_FPS) + MARGIN_FRAMES)


func _steps(seconds: float) -> int:
	return ceili(seconds * PHYSICS_FPS - 1e-6)


# --- Messages that must keep their order --------------------------------------

## The shot message, the reload request, the change of weapon and both hit
## requests are reliable on channel 0: ENet delivers one channel's reliable
## messages in the order they were sent, so a shot never overtakes the reload
## request that justifies it, nor its own hits.
func _check_one_channel() -> void:
	var wanted: Array = [
		[load("res://scripts/player.gd"), "_submit_fired"], [load("res://scripts/player.gd"), "_submit_reload"],
		[load("res://scripts/player.gd"), "_submit_held"], [load("res://scripts/player.gd"), "_submit_restocked"],
		[load("res://scripts/zombie_spawner.gd"), "_request_hit"],
		[load("res://scripts/barricade.gd"), "_request_hit"],
	]
	for entry: Array in wanted:
		var config: Dictionary = (entry[0] as Script).get_rpc_config()
		var one: Dictionary = config.get(StringName(entry[1]), config.get(String(entry[1]), {}))
		var mode: int = int(one.get("transfer_mode", -1))
		# Godot leaves "channel" out of the config when it is the default, 0.
		var channel: int = int(one.get("channel", 0)) if not one.is_empty() else -1
		check(mode == MultiplayerPeer.TRANSFER_MODE_RELIABLE and channel == 0,
			"%s.%s is reliable on channel 0 (ordered with the others): transfer mode %d (reliable is %d), channel %d" % [
				(entry[0] as Script).resource_path.get_file(), entry[1], mode, MultiplayerPeer.TRANSFER_MODE_RELIABLE, channel])


# --- (g) The fire-rate bucket ---------------------------------------------------

## Accepted count of `times` (ms) through one fresh bucket for `data`, and the
## time of the first refusal (-1: none).
func _through_bucket(data: WeaponData, times: Array[int]) -> Array[int]:
	HitRules.reset()
	var accepted: int = 0
	var first_refused: int = -1
	for at: int in times:
		if HitRules.spend_shot(CLIENT_ID, data, at):
			accepted += 1
		elif first_refused < 0:
			first_refused = at
	HitRules.reset()
	return [accepted, first_refused]


func _check_bucket_margin() -> void:
	var rifle: WeaponData = Weapons.data(Weapons.Kind.RIFLE)
	var interval_ms: float = rifle.fire_interval * MSEC_PER_SEC
	var shots: int = int(HOLD_SECONDS / rifle.fire_interval)
	# The rifle at its data file's rate (a whole number of physics steps for
	# it), each message arriving up to JITTER_MSEC early or late, in the order
	# sent (one ordered channel).
	var worst: int = shots
	for seed_value in JITTER_SEEDS:
		var rng := RandomNumberGenerator.new()
		rng.seed = seed_value
		var times: Array[int] = []
		for i in shots:
			times.append(maxi(roundi(i * interval_ms) + rng.randi_range(-JITTER_MSEC, JITTER_MSEC), 0))
		times.sort()
		worst = mini(worst, _through_bucket(rifle, times)[0])
	check(worst == shots, "the rifle held %.0f s (%d shots) with every message up to %d ms early or late is never refused, over %d seeds: worst %d of %d accepted" % [
		HOLD_SECONDS, shots, JITTER_MSEC, JITTER_SEEDS, worst, shots])
	# The worst order for a bucket: a long run of late messages (the bucket
	# fills to the top), then one late and one early in turn, all the way.
	var swing: Array[int] = []
	for i in shots:
		swing.append(maxi(roundi(i * interval_ms) + (JITTER_MSEC if i % 2 == 0 else -JITTER_MSEC), 0))
	var swung: Array[int] = _through_bucket(rifle, swing)
	check(swung[0] == shots, "and with them alternately %d ms late and early: %d of %d accepted, first refused at %d ms" % [JITTER_MSEC, swung[0], shots, swung[1]])
	var bunched: Array[int] = []
	for i in shots:
		# Every message after the first comes as late as it may, except every
		# tenth, which comes as early: a gap of the interval less twice the jitter.
		bunched.append(roundi(i * interval_ms) + (-JITTER_MSEC if i % 10 == 9 else JITTER_MSEC))
	var bunch: Array[int] = _through_bucket(rifle, bunched)
	check(bunch[0] == shots, "and with a late run broken by one early message every tenth shot: %d of %d accepted" % [bunch[0], shots])
	# 1.5 times the rate: refused within REFUSED_WITHIN seconds.
	var fast: Array[int] = []
	var fast_shots: int = int(HOLD_SECONDS * FAST_FACTOR / rifle.fire_interval)
	for i in fast_shots:
		fast.append(roundi(i * interval_ms / FAST_FACTOR))
	var flood: Array[int] = _through_bucket(rifle, fast)
	check(flood[1] >= 0 and flood[1] <= roundi(REFUSED_WITHIN * MSEC_PER_SEC),
		"the rifle's messages at %.1f times its rate are first refused within %.0f s: first refusal at %d ms" % [FAST_FACTOR, REFUSED_WITHIN, flood[1]])
	var most: float = HitRules.BURST_EXTRA_SHOTS + 1.0 + HOLD_SECONDS / rifle.fire_interval
	check(flood[0] <= int(most), "and over %.0f s they land no more than the bucket and its refill allow: %d accepted of %d, at most %d" % [HOLD_SECONDS, flood[0], fast_shots, int(most)])
	# A shotgun shot is paid for whole (its pellets) in one go: one shot, then one more, then none.
	var shotgun: WeaponData = Weapons.data(Weapons.Kind.SHOTGUN)
	var three: Array[int] = _through_bucket(shotgun, [T0, T0, T0] as Array[int])
	check(three[0] == 2, "three shotgun shots in one instant: the bucket holds %.1f shots, so 2 are paid for, got %d" % [1.0 + HitRules.BURST_EXTRA_SHOTS, three[0]])


# --- (a) The host's own player and a bot ------------------------------------------

func _check_host_and_bot_unchanged() -> void:
	var main: Node3D = await _new_level()
	var me: Player = main.player
	var pistol: WeaponData = Weapons.data(Weapons.Kind.PISTOL)
	var rifle: WeaponData = Weapons.data(Weapons.Kind.RIFLE)
	var secondary: Weapon = me.guns[Weapons.Carry.SECONDARY]
	var primary: Weapon = me.guns[Weapons.Carry.PRIMARY]
	me.aim_at(me.global_position + Vector3(0.0, 50.0, -1.0))
	for i in PISTOL_SHOTS:
		await _pull(me)
	check(_counts(secondary) == "%d / %d" % [pistol.magazine_size - PISTOL_SHOTS, pistol.starting_reserve],
		"host: %d pistol shots leave %d / %d, got %s" % [PISTOL_SHOTS, pistol.magazine_size - PISTOL_SHOTS, pistol.starting_reserve, _counts(secondary)])
	me.wants_reload = true
	await physics_frames(1)
	me.wants_reload = false
	await physics_frames(_steps(pistol.reload_time) + MARGIN_FRAMES)
	check(_counts(secondary) == "%d / %d" % [pistol.magazine_size, pistol.starting_reserve - PISTOL_SHOTS],
		"host: a reload fills the pistol from the spare rounds: %d / %d, got %s" % [pistol.magazine_size, pistol.starting_reserve - PISTOL_SHOTS, _counts(secondary)])
	me.wants_held = Weapons.Carry.PRIMARY
	await physics_frames(_steps(Player.SWITCH_TIME) + MARGIN_FRAMES)
	# Held for the steps that give RIFLE_SHOTS shots at the data file's rate.
	var per_shot: int = _steps(rifle.fire_interval)
	me.wants_fire = true
	await physics_frames((RIFLE_SHOTS - 1) * per_shot + 1)
	me.wants_fire = false
	await physics_frames(per_shot + MARGIN_FRAMES)
	check(_counts(primary) == "%d / %d" % [rifle.magazine_size - RIFLE_SHOTS, rifle.starting_reserve],
		"host: the rifle held for %d shots leaves %d / %d, got %s" % [RIFLE_SHOTS, rifle.magazine_size - RIFLE_SHOTS, rifle.starting_reserve, _counts(primary)])
	# A reload dropped half way by a change of weapon loads nothing.
	me.wants_reload = true
	await physics_frames(1)
	me.wants_reload = false
	await physics_frames(_steps(rifle.reload_time / 2.0))
	me.wants_held = Weapons.Carry.SECONDARY
	await physics_frames(_steps(rifle.reload_time) + MARGIN_FRAMES)
	check(_counts(primary) == "%d / %d" % [rifle.magazine_size - RIFLE_SHOTS, rifle.starting_reserve] and not primary.is_reloading,
		"host: a rifle reload dropped half way by a change of weapon loads nothing: %d / %d, got %s" % [rifle.magazine_size - RIFLE_SHOTS, rifle.starting_reserve, _counts(primary)])
	me.wants_held = Weapons.Carry.PRIMARY
	await physics_frames(_steps(Player.SWITCH_TIME) + MARGIN_FRAMES)
	me.wants_reload = true
	await physics_frames(1)
	me.wants_reload = false
	await physics_frames(_steps(rifle.reload_time) + MARGIN_FRAMES)
	check(_counts(primary) == "%d / %d" % [rifle.magazine_size, rifle.starting_reserve - RIFLE_SHOTS],
		"host: then a whole reload fills it: %d / %d, got %s" % [rifle.magazine_size, rifle.starting_reserve - RIFLE_SHOTS, _counts(primary)])
	# The restock at a section's start or a new round: both full again.
	await _pull(me)
	me.respawn(me.position)
	check(_counts(primary) == "%d / %d" % [rifle.magazine_size, rifle.starting_reserve] and _counts(secondary) == "%d / %d" % [pistol.magazine_size, pistol.starting_reserve],
		"host: a restock fills both: rifle %s, pistol %s" % [_counts(primary), _counts(secondary)])
	check(me.ammo_seen == 0 and me.ammo_refusals == 0 and me.pending_ammo_requests() == 0,
		"host: nothing of its own player went through the requests: %d seen, %d refused, %d pending" % [me.ammo_seen, me.ammo_refusals, me.pending_ammo_requests()])

	# A bot: the same rules, endless spare rounds.
	var bot: Player = main._create_player(Net.bot_id(2), Vector3(5.0, 0.0, 5.0), 2, 0.0, main.BOT_WEAPON, main.BOT_OTHER)
	await physics_frames(SETTLE_FRAMES)
	var brain: Node = bot.get_node_or_null("BotBrain")
	if brain != null:
		brain.set_physics_process(false)
	bot.aim_at(bot.global_position + Vector3(0.0, 50.0, -1.0))
	bot.wants_fire = true
	await physics_frames((RIFLE_SHOTS - 1) * per_shot + 1)
	bot.wants_fire = false
	await physics_frames(per_shot + MARGIN_FRAMES)
	check(bot.weapon.in_magazine == rifle.magazine_size - RIFLE_SHOTS and bot.weapon.in_reserve == Player.ENDLESS,
		"bot: %d rifle shots leave %d with endless spare (%d), got %d / %d" % [RIFLE_SHOTS, rifle.magazine_size - RIFLE_SHOTS, Player.ENDLESS, bot.weapon.in_magazine, bot.weapon.in_reserve])
	bot.wants_reload = true
	await physics_frames(1)
	bot.wants_reload = false
	await physics_frames(_steps(rifle.reload_time) + MARGIN_FRAMES)
	check(bot.weapon.in_magazine == rifle.magazine_size and bot.weapon.in_reserve == Player.ENDLESS and bot.ammo_seen == 0 and bot.ammo_refusals == 0,
		"bot: a reload fills it and its spare never runs out: %d / %d, %d seen, %d refused" % [bot.weapon.in_magazine, bot.weapon.in_reserve, bot.ammo_seen, bot.ammo_refusals])
	await _free_level(main)


# --- (b, d) The host's ledger for a client's player -------------------------------

func _check_client_ledger() -> void:
	var main: Node3D = await _new_level()
	var pistol: WeaponData = Weapons.data(Weapons.Kind.PISTOL)
	var client: Player = main._create_player(CLIENT_ID, Vector3(4.0, 0.0, 4.0), 1, 0.0, Weapons.Kind.PISTOL, Weapons.Kind.SHOTGUN)
	await physics_frames(SETTLE_FRAMES)
	var gun: Weapon = client.weapon
	check(_counts(gun) == "%d / %d" % [pistol.magazine_size, pistol.starting_reserve],
		"the host learns a client's counts from the data file when the player is made: %s, expected %d / %d" % [_counts(gun), pistol.magazine_size, pistol.starting_reserve])
	var zombie: Zombie = _still_zombie(main, Vector3(4.0, 0.0, 1.0))
	await physics_frames(SETTLE_FRAMES)
	var health: Health = Health.find_on(zombie)
	var number: int = int(String(zombie.name).trim_prefix("Z"))
	var clock: int = T0

	# (d) A shot that hits nothing still spends a round on the host.
	clock += REST_MSEC
	check(client.host_fired(clock) and gun.in_magazine == pistol.magazine_size - 1,
		"a client's shot with no hit spends a round on the host: %d left, expected %d" % [gun.in_magazine, pistol.magazine_size - 1])
	# A shot and its hit: one round, the damage lands.
	clock += REST_MSEC
	var before: float = health.health
	var fired: bool = client.host_fired(clock)
	var hit: bool = main.spawner.host_apply_hit(CLIENT_ID, number, clock)
	check(fired and hit and gun.in_magazine == pistol.magazine_size - 2 and is_equal_approx(before - health.health, pistol.damage),
		"a shot then its hit: one round (%d left, expected %d), %.0f damage (expected %.0f)" % [gun.in_magazine, pistol.magazine_size - 2, before - health.health, pistol.damage])
	# A second hit for the same one-pellet shot is a shot of its own.
	clock += REST_MSEC
	check(main.spawner.host_apply_hit(CLIENT_ID, number, clock) and gun.in_magazine == pistol.magazine_size - 3,
		"a hit with no shot message before it is a shot of its own: a round goes, %d left (expected %d)" % [gun.in_magazine, pistol.magazine_size - 3])
	# Empty it, then (b): no shot and no hit is accepted, and nothing is hurt.
	clock = _empty(client, clock)
	# The last shot's unused pellet may still be claimed as a hit for
	# SHOT_HITS_STEPS: wait that out, so only the empty magazine can refuse.
	await physics_frames(Player.SHOT_HITS_STEPS + 1)
	var refusals: int = client.ammo_refusals
	before = health.health
	var landed: int = 0
	for i in 20:
		clock += REST_MSEC
		if main.spawner.host_apply_hit(CLIENT_ID, number, clock):
			landed += 1
	for i in 10:
		clock += REST_MSEC
		if client.host_fired(clock):
			landed += 1
		if main.spawner.host_apply_hit(CLIENT_ID, number, clock):
			landed += 1
	check(landed == 0 and health.health == before and gun.in_magazine == 0,
		"with the host's magazine empty, 20 hits and 10 shots-with-hits are all refused: %d accepted, health %.0f (was %.0f), magazine %d" % [landed, health.health, before, gun.in_magazine])
	check(client.ammo_refusals - refusals == 40, "and each was counted as refused: %d" % (client.ammo_refusals - refusals))
	check(client.ammo_seen == 2 + pistol.magazine_size - 3 + 10, "the host counted every shot message it was sent: %d, expected %d" % [client.ammo_seen, 2 + pistol.magazine_size - 3 + 10])

	# The shotgun: one shell per shot however many pellets hit.
	client.host_held(Weapons.Carry.PRIMARY)
	var shotgun: WeaponData = Weapons.data(Weapons.Kind.SHOTGUN)
	var tube: Weapon = client.weapon
	clock += REST_MSEC
	before = health.health
	var pellets_in: int = 0
	if client.host_fired(clock):
		for i in shotgun.pellets:
			if main.spawner.host_apply_hit(CLIENT_ID, number, clock):
				pellets_in += 1
	check(pellets_in == shotgun.pellets and tube.in_magazine == shotgun.magazine_size - 1 and is_equal_approx(before - health.health, shotgun.pellets * shotgun.damage),
		"a shotgun shot is one shell (%d left, expected %d) and all %d pellets land (%d did)" % [tube.in_magazine, shotgun.magazine_size - 1, shotgun.pellets, pellets_in])
	clock += REST_MSEC
	var extra: int = 0
	if client.host_fired(clock):
		for i in shotgun.pellets + 1:
			if main.spawner.host_apply_hit(CLIENT_ID, number, clock):
				extra += 1
	check(extra == shotgun.pellets + 1 and tube.in_magazine == shotgun.magazine_size - 3,
		"a pellet more than the shot has is a shot of its own: %d hits took %d shells (expected %d left, %d)" % [extra, shotgun.magazine_size - tube.in_magazine - 1, shotgun.magazine_size - 3, tube.in_magazine])
	await _free_level(main)

	# A blade spends nothing and its swings pay the bucket as before.
	main = await _new_level()
	var cutter: Player = main._create_player(CLIENT_ID, Vector3(4.0, 0.0, 4.0), 1, 0.0, Weapons.Kind.MACHETE, Weapons.Kind.RIFLE)
	await physics_frames(SETTLE_FRAMES)
	zombie = _still_zombie(main, Vector3(4.0, 0.0, 2.5))
	await physics_frames(SETTLE_FRAMES)
	number = int(String(zombie.name).trim_prefix("Z"))
	var rifle_gun: Weapon = cutter.guns[Weapons.Carry.PRIMARY]
	clock += REST_MSEC
	var cut: bool = main.spawner.host_apply_hit(CLIENT_ID, number, clock)
	check(cut and cutter.weapon.in_magazine == 0 and _counts(rifle_gun) == "%d / %d" % [Weapons.data(Weapons.Kind.RIFLE).magazine_size, Weapons.data(Weapons.Kind.RIFLE).starting_reserve],
		"a machete hit lands and spends no round of either weapon: hit=%s, rifle %s" % [cut, _counts(rifle_gun)])
	check(not cutter.host_fired(clock + REST_MSEC), "a shot message with a blade in hand is refused")
	await _free_level(main)


# --- (c) Reload requests ------------------------------------------------------------

## Empties the client's in-hand gun on the host, one shot message at a time
## (at most a magazine's worth of messages, so a broken ledger cannot hang the run).
func _empty(client: Player, clock: int) -> int:
	for i in client.weapon.data.magazine_size + 1:
		if client.weapon.in_magazine <= 0:
			break
		clock += REST_MSEC
		client.host_fired(clock)
	return clock


func _check_reload_rules() -> void:
	var main: Node3D = await _new_level()
	var pistol: WeaponData = Weapons.data(Weapons.Kind.PISTOL)
	var client: Player = main._create_player(CLIENT_ID, Vector3(4.0, 0.0, 4.0), 1, 0.0, Weapons.Kind.PISTOL, Weapons.Kind.RIFLE)
	await physics_frames(SETTLE_FRAMES)
	var gun: Weapon = client.weapon
	var clock: int = _empty(client, T0)
	var spare: int = gun.in_reserve
	# Ten requests in one frame: one reload.
	var granted: int = 0
	for i in 10:
		if client.host_reload():
			granted += 1
	check(granted == 1, "ten reload requests in one frame start one reload on the host, %d did" % granted)
	# The limit for a modified client: a shot arriving more than the slack
	# before the host's reload ends is refused, and nothing is loaded.
	var due: int = _steps(pistol.reload_time)
	var refused_at: int = due - Player.RELOAD_SLACK_STEPS - 1
	await physics_frames(refused_at)
	clock += REST_MSEC
	var early: bool = client.host_fired(clock)
	check(not early and gun.in_magazine == 0 and gun.in_reserve == spare,
		"a shot %d steps after the request (the reload takes %d, %d forgiven) is refused and nothing is loaded: %s" % [refused_at, due, Player.RELOAD_SLACK_STEPS, _counts(gun)])
	# The guarantee for an honest one: its reload request 50 ms late and its
	# shot 50 ms early, the shot arrives JITTER_EARLY_STEPS before the host's
	# reload ends; the reload completes and the shot goes.
	await physics_frames(maxi(due - JITTER_EARLY_STEPS - refused_at, 0))
	clock += REST_MSEC
	var on_time: bool = client.host_fired(clock)
	check(on_time and gun.in_magazine == pistol.magazine_size - 1 and gun.in_reserve == spare - pistol.magazine_size,
		"a shot arriving %d steps (100 ms) before the host's reload ends completes it and goes: %s, expected %d / %d" % [JITTER_EARLY_STEPS, _counts(gun), pistol.magazine_size - 1, spare - pistol.magazine_size])
	# A reload with room for one round: the data file's whole reload time, one round.
	var topped: bool = client.host_reload()
	check(topped, "a reload request with room for the one round fired starts a reload")
	await physics_frames(due + MARGIN_FRAMES)
	check(gun.in_magazine == pistol.magazine_size and gun.in_reserve == spare - pistol.magazine_size - 1,
		"that reload loads only the one round fired: %s, expected %d / %d" % [_counts(gun), pistol.magazine_size, spare - pistol.magazine_size - 1])
	# No spare rounds: refused, nothing gained.
	clock = _empty(client, clock)
	gun.in_reserve = 0
	var refused_before: int = client.ammo_refusals
	var no_spare: bool = client.host_reload()
	await physics_frames(due + MARGIN_FRAMES)
	check(not no_spare and gun.in_magazine == 0 and gun.in_reserve == 0 and client.ammo_refusals == refused_before + 1,
		"a reload request with no spare rounds is refused and gains nothing: %s, refusals +%d" % [_counts(gun), client.ammo_refusals - refused_before])
	# A change of weapon drops a reload under way on the host.
	gun.in_reserve = spare
	check(client.host_reload(), "a reload starts again once there are spare rounds")
	await physics_frames(due / 2)
	client.host_held(Weapons.Carry.PRIMARY)
	await physics_frames(due + MARGIN_FRAMES)
	check(gun.in_magazine == 0 and gun.in_reserve == spare and not gun.is_reloading,
		"a change of weapon on the host drops its reload and loads nothing: %s, expected 0 / %d" % [_counts(gun), spare])
	await _free_level(main)


## The shotgun from empty: the first shell, the chamber step, then a shot that
## cancels the reload; and a shell due within the slack loaded by a shot.
func _check_slack_one_at_a_time() -> void:
	var main: Node3D = await _new_level()
	var shotgun: WeaponData = Weapons.data(Weapons.Kind.SHOTGUN)
	var client: Player = main._create_player(CLIENT_ID, Vector3(4.0, 0.0, 4.0), 1, 0.0, Weapons.Kind.SHOTGUN, Weapons.Kind.PISTOL)
	await physics_frames(SETTLE_FRAMES)
	var tube: Weapon = client.weapon
	var clock: int = _empty(client, T0)
	var spare: int = tube.in_reserve
	check(client.host_reload(), "the host starts the shotgun's reload from empty")
	# The client fires the moment its pump is done: shell plus chamber step.
	var ready_at: int = _steps(shotgun.reload_time + shotgun.chamber_time)
	var refused_at: int = ready_at - Player.RELOAD_SLACK_STEPS - 1
	await physics_frames(refused_at)
	clock += REST_MSEC
	check(not client.host_fired(clock), "a shot in the chamber step, earlier than the slack forgives, is refused: %s" % _counts(tube))
	await physics_frames(maxi(ready_at - JITTER_EARLY_STEPS - refused_at, 0))
	clock += REST_MSEC
	var pumped: bool = client.host_fired(clock)
	check(pumped and tube.in_magazine == 0 and tube.in_reserve == spare - 1 and not tube.is_reloading,
		"a shot %d steps (100 ms) before the host's pump ends finishes it, fires the one shell and cancels the reload: %s, expected 0 / %d" % [JITTER_EARLY_STEPS, _counts(tube), spare - 1])
	# Three shells, the shot arriving while the third is still due on the host.
	await physics_frames(_steps(shotgun.fire_interval))
	check(client.host_reload(), "a second reload starts")
	await physics_frames(_steps(shotgun.reload_time + shotgun.chamber_time) + 2 * _steps(shotgun.reload_time) - JITTER_EARLY_STEPS)
	clock += REST_MSEC
	var third: bool = client.host_fired(clock)
	check(third and tube.in_magazine == 2 and tube.in_reserve == spare - 4,
		"a shot arriving %d steps (100 ms) before the third shell is due on the host loads it, then fires: %s, expected 2 / %d" % [JITTER_EARLY_STEPS, _counts(tube), spare - 4])
	await _free_level(main)


# --- The owner's side of a correction --------------------------------------------

func _check_owner_correction() -> void:
	var main: Node3D = await _new_level()
	var me: Player = main.player
	var pistol: WeaponData = Weapons.data(Weapons.Kind.PISTOL)
	var gun: Weapon = me.weapon
	var carry: int = me.held
	var corrected: Array[int] = [0]
	me.ammo_corrected.connect(func(_weapon: Weapon) -> void: corrected[0] += 1)
	# Nothing on its way: the host's numbers are taken as they are.
	me.apply_host_ammo(carry, 4, 50, 0)
	check(_counts(gun) == "4 / 50" and main.hud.ammo_label.text == "Pistol  4 / 50" and corrected[0] == 1,
		"a correction with nothing on its way sets the counts and the HUD follows: %s, HUD '%s', corrections %d" % [_counts(gun), main.hud.ammo_label.text, corrected[0]])
	me.apply_host_ammo(carry, 4, 50, 0)
	check(corrected[0] == 1, "the same numbers again are no correction: %d" % corrected[0])
	# Two shots on their way that the host had not seen when it sent this.
	me.note_ammo_request(Player.AmmoAsk.FIRED, carry)
	me.note_ammo_request(Player.AmmoAsk.FIRED, carry)
	me.apply_host_ammo(carry, 4, 50, 0)
	check(_counts(gun) == "2 / 50", "two shots still on their way are taken off the host's count: %s, expected 2 / 50" % _counts(gun))
	me.apply_host_ammo(carry, 2, 50, 2)
	check(_counts(gun) == "2 / 50" and me.pending_ammo_requests() == 0, "the host's count once it has them is the same, and nothing is left pending: %s, %d pending" % [_counts(gun), me.pending_ammo_requests()])
	# A reload request on its way: the correction waits for the host's next.
	gun.start_reload()
	me.note_ammo_request(Player.AmmoAsk.RELOAD, carry)
	me.apply_host_ammo(carry, 9, 9, 2)
	check(_counts(gun) == "2 / 50" and gun.is_reloading, "with a reload request on its way a correction is left for the next one: %s, reloading=%s" % [_counts(gun), gun.is_reloading])
	# The host had it and is not reloading: the reload here is dropped.
	me.apply_host_ammo(carry, 2, 50, 3)
	check(_counts(gun) == "2 / 50" and not gun.is_reloading and main.hud.ammo_label.text == "Pistol  2 / 50",
		"when the host has every request and is not reloading, a reload here is dropped: reloading=%s, HUD '%s'" % [gun.is_reloading, main.hud.ammo_label.text])
	check(_counts(me.guns[Weapons.other_carry(carry)]) == "%d / %d" % [Weapons.data(Weapons.Kind.RIFLE).magazine_size, Weapons.data(Weapons.Kind.RIFLE).starting_reserve],
		"the weapon carried besides is untouched: %s" % _counts(me.guns[Weapons.other_carry(carry)]))
	check(pistol != null, "pistol data loaded")
	await _free_level(main)


# --- The bucket across a change of weapon ------------------------------------------

## A client's pistol shot, then the shotgun taken in hand and fired as soon
## as the change allows (Player.SWITCH_TIME later): the bucket is one per
## sender, and a pistol shot must not leave too little for a whole shotgun
## blast. And the other way: two blasts at once, then the pistol at once (a
## modified client skipping the change's wait), must not find the bucket
## filled again by the change.
func _check_bucket_across_change() -> void:
	var main: Node3D = await _new_level()
	var client: Player = main._create_player(CLIENT_ID, Vector3(4.0, 0.0, 4.0), 1, 0.0, Weapons.Kind.PISTOL, Weapons.Kind.SHOTGUN)
	await physics_frames(SETTLE_FRAMES)
	var shotgun: WeaponData = Weapons.data(Weapons.Kind.SHOTGUN)
	var clock: int = T0
	check(client.host_fired(clock), "(setup) a pistol shot is accepted")
	client.host_held(Weapons.Carry.PRIMARY)
	check(client.weapon.data == shotgun, "(setup) the host's copy has the shotgun in hand")
	clock += roundi(Player.SWITCH_TIME * MSEC_PER_SEC)
	var blast: bool = client.host_fired(clock)
	check(blast and client.weapon.in_magazine == shotgun.magazine_size - 1,
		"a shotgun blast %d ms after a pistol shot (the change's wait) is accepted: %s, shells %d (expected %d)" % [
			roundi(Player.SWITCH_TIME * MSEC_PER_SEC), blast, client.weapon.in_magazine, shotgun.magazine_size - 1])
	# Two blasts in one instant empty what the bucket holds beyond them...
	clock += REST_MSEC
	var blasts: int = 0
	for i in 2:
		if client.host_fired(clock):
			blasts += 1
	check(blasts == 2, "(setup) two blasts at one instant are paid for: %d" % blasts)
	# ...and a change of weapon at that instant gives nothing back.
	client.host_held(Weapons.Carry.SECONDARY)
	var pistol_shots: int = 0
	for i in 3:
		if client.host_fired(clock):
			pistol_shots += 1
	check(pistol_shots == 0,
		"after two blasts at one instant (%.1f shots in the bucket), a change to the pistol at that instant fires nothing more: %d of 3 accepted" % [1.0 + HitRules.BURST_EXTRA_SHOTS, pistol_shots])
	await _free_level(main)


# --- A refused shot is paid nothing ------------------------------------------------

## The last accepted shot of a magazine leaves its pellet unclaimed; the next
## shot is refused (the host's magazine is empty), and a hit sent for that
## refused shot must not be paid from the earlier shot's pellet.
func _check_refused_shot_credit() -> void:
	var main: Node3D = await _new_level()
	var client: Player = main._create_player(CLIENT_ID, Vector3(4.0, 0.0, 4.0), 1, 0.0, Weapons.Kind.PISTOL, Weapons.Kind.SHOTGUN)
	await physics_frames(SETTLE_FRAMES)
	var zombie: Zombie = _still_zombie(main, Vector3(4.0, 0.0, 1.0))
	await physics_frames(SETTLE_FRAMES)
	var health: Health = Health.find_on(zombie)
	var number: int = int(String(zombie.name).trim_prefix("Z"))
	var clock: int = _empty(client, T0)
	check(client.weapon.in_magazine == 0, "(setup) the host's magazine is empty: %d" % client.weapon.in_magazine)
	clock += REST_MSEC
	var before: float = health.health
	var refused: bool = not client.host_fired(clock)
	var hit: bool = main.spawner.host_apply_hit(CLIENT_ID, number, clock)
	check(refused and not hit and is_equal_approx(health.health, before),
		"a hit sent for a refused shot is refused too, though the shot before left a pellet unclaimed: shot refused %s, hit landed %s, health %.0f (was %.0f)" % [refused, hit, health.health, before])
	await _free_level(main)


# --- A shot that crosses a restock -------------------------------------------------

## The host restocks a client's player (a new round: full) while a shot the
## owner fired BEFORE it applied the restock is still on its way: the host
## must not spend that shot, nor pay its hit, from the new magazine. Once the
## owner has applied the restock (Player.host_restocked, its message on the
## shots' own channel), its shots spend rounds as before. On the owner's
## side, the shot sent before the restock is not taken off the host's count.
func _check_shot_crossing_restock() -> void:
	var main: Node3D = await _new_level()
	var pistol: WeaponData = Weapons.data(Weapons.Kind.PISTOL)
	var client: Player = main._create_player(CLIENT_ID, Vector3(4.0, 0.0, 4.0), 1, 0.0, Weapons.Kind.PISTOL, Weapons.Kind.SHOTGUN)
	await physics_frames(SETTLE_FRAMES)
	var zombie: Zombie = _still_zombie(main, Vector3(4.0, 0.0, 1.0))
	await physics_frames(SETTLE_FRAMES)
	var health: Health = Health.find_on(zombie)
	var number: int = int(String(zombie.name).trim_prefix("Z"))
	var gun: Weapon = client.weapon
	var clock: int = T0
	for i in PISTOL_SHOTS:
		clock += REST_MSEC
		client.host_fired(clock)
	check(gun.in_magazine == pistol.magazine_size - PISTOL_SHOTS, "(setup) %d shots spent: %s" % [PISTOL_SHOTS, _counts(gun)])
	client.respawn(client.position)
	var full: String = "%d / %d" % [pistol.magazine_size, gun.starting_spare()]
	check(_counts(gun) == full, "(setup) the host's restock fills the client's pistol: %s, expected %s" % [_counts(gun), full])
	# The shot and its hit, sent before the owner applied the restock.
	clock += REST_MSEC
	var before: float = health.health
	var stale_shot: bool = client.host_fired(clock)
	var stale_hit: bool = main.spawner.host_apply_hit(CLIENT_ID, number, clock)
	check(not stale_shot and not stale_hit and _counts(gun) == full and is_equal_approx(health.health, before),
		"a shot and its hit sent before the owner had the restock spend nothing of the new magazine: shot %s, hit %s, %s (expected %s), health %.0f (was %.0f)" % [
			stale_shot, stale_hit, _counts(gun), full, health.health, before])
	# The owner has applied it: its next shot is paid as always.
	client.host_restocked()
	clock += REST_MSEC
	var fresh: bool = client.host_fired(clock)
	var fresh_hit: bool = main.spawner.host_apply_hit(CLIENT_ID, number, clock)
	check(fresh and fresh_hit and gun.in_magazine == pistol.magazine_size - 1 and is_equal_approx(before - health.health, pistol.damage),
		"after the owner's word that it has the restock, a shot spends a round and its hit lands: %s, %s, %s, damage %.0f (expected %.0f)" % [
			fresh, fresh_hit, _counts(gun), before - health.health, pistol.damage])
	# The owner's side: a shot it sent before the restock, which the host's
	# count, sent after the restock, has not seen yet.
	var me: Player = main.player
	var mine: Weapon = me.weapon
	var carry: int = me.held
	me.note_ammo_request(Player.AmmoAsk.FIRED, carry)
	me.respawn(me.position)
	var mine_full: String = _counts(mine)
	me.apply_host_ammo(carry, mine.in_magazine, mine.in_reserve, 0)
	check(_counts(mine) == mine_full and me.pending_ammo_requests() == 0,
		"on the owner's machine a shot sent before the restock is not taken off the host's restocked count: %s (expected %s), %d pending" % [
			_counts(mine), mine_full, me.pending_ammo_requests()])
	await _free_level(main)
