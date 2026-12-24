extends TestCase
## Checks the two carried weapons, the shove and the machete.
##
## What it covers: which place each kind is carried in and what fills the
## other place; a player's two Weapon nodes and their own rounds; changing
## weapon through the `wants_held` intent (the wait before the first shot, a
## reload dropped, the HUD following); the host judging a client's hits by the
## weapon in hand; the shove (reach, cone, push, stagger, wait, guns only, a
## bot using it); the machete (reach, cone, the most it hits, a wall between,
## no rounds).
## Side effects: it builds the level scene several times and frees it each
## time, and for that while sets Net.level and Net.wanted_weapon (and the two
## carried kinds), which it puts back. Keys and the wheel are not pressed (a
## headless run has no pointer): the intents are what they set.

const ZOMBIE_SCENE: PackedScene = preload("res://scenes/zombie.tscn")
const PLAYER_SCENE: PackedScene = preload("res://scenes/player.tscn")
const PHYSICS_FPS: int = 60
## Physics steps for a small change to take effect.
const SETTLE_FRAMES: int = 3
## Physics steps added to a timed wait, so the check comes after it.
const MARGIN_FRAMES: int = 4
## Made-up machine ids for players that are not this machine's own.
const CLIENT_ID: int = 91
## Hit points of a zombie that nothing here should kill.
const TOUGH: float = 5000.0
## A zombie's ordinary hit points (scenes/zombie.tscn).
const ZOMBIE_HEALTH: float = 100.0
## Metres a pushed zombie may be off the worked-out place.
const PUSH_TOLERANCE: float = 0.35
## Milliseconds between two judged hits, so the rate never refuses one.
const HIT_GAP_MSEC: int = 5000
## The numbers of the guns and the blade, written here on purpose (not read
## from the files the code under test reads).
const PISTOL_DAMAGE: float = 34.0
const RIFLE_DAMAGE: float = 26.0
const MACHETE_DAMAGE: float = 60.0
const MACHETE_REACH: float = 2.4
const MACHETE_MOST: int = 3


func run() -> void:
	_check_places()
	_check_arguments()
	var saved_level: Net.Level = Net.level
	var saved: Array[int] = [Net.wanted_weapon, Net.wanted_primary, Net.wanted_secondary]
	Net.level = Net.Level.ROOM
	await _check_two_weapons()
	await _check_host_judges_by_hand()
	await _check_shove()
	await _check_bot_shoves()
	await _check_machete()
	Net.level = saved_level
	Net.wanted_weapon = saved[0]
	Net.wanted_primary = saved[1]
	Net.wanted_secondary = saved[2]


func _check_places() -> void:
	var places: Array[int] = []
	for kind: int in Weapons.NAMES.size():
		places.append(Weapons.carry_of(kind))
	check(places == [Weapons.Carry.SECONDARY, Weapons.Carry.PRIMARY, Weapons.Carry.PRIMARY, Weapons.Carry.PRIMARY, Weapons.Carry.SECONDARY],
		"the pistol and the machete are secondaries, the shotgun, rifle and sniper primaries: places by kind %s" % [places])
	check(Weapons.other_kind_for(Weapons.Kind.PISTOL, -1) == Weapons.Kind.RIFLE and Weapons.other_kind_for(Weapons.Kind.SNIPER, -1) == Weapons.Kind.PISTOL,
		"with nothing asked for, a pistol in hand comes with the rifle and a sniper with the pistol: %d, %d" % [Weapons.other_kind_for(Weapons.Kind.PISTOL, -1), Weapons.other_kind_for(Weapons.Kind.SNIPER, -1)])
	check(Weapons.other_kind_for(Weapons.Kind.RIFLE, Weapons.Kind.MACHETE) == Weapons.Kind.MACHETE and Weapons.other_kind_for(Weapons.Kind.RIFLE, Weapons.Kind.SHOTGUN) == Weapons.Kind.PISTOL
			and Weapons.other_kind_for(Weapons.Kind.PISTOL, Weapons.Kind.MACHETE) == Weapons.Kind.RIFLE and Weapons.other_kind_for(Weapons.Kind.PISTOL, 99) == Weapons.Kind.RIFLE,
		"the other place takes only a kind that belongs there (two primaries, two secondaries or no such kind give its default): %d, %d, %d, %d" % [
			Weapons.other_kind_for(Weapons.Kind.RIFLE, Weapons.Kind.MACHETE), Weapons.other_kind_for(Weapons.Kind.RIFLE, Weapons.Kind.SHOTGUN),
			Weapons.other_kind_for(Weapons.Kind.PISTOL, Weapons.Kind.MACHETE), Weapons.other_kind_for(Weapons.Kind.PISTOL, 99)])
	var saved: Array[int] = [Net.wanted_weapon, Net.wanted_primary, Net.wanted_secondary]
	Net.wanted_weapon = Weapons.Kind.SHOTGUN
	Net.wanted_secondary = Weapons.Kind.MACHETE
	var with_shotgun: int = Net.wanted_other()
	Net.wanted_weapon = Weapons.Kind.PISTOL
	Net.wanted_primary = Weapons.Kind.SNIPER
	var with_pistol: int = Net.wanted_other()
	check(with_shotgun == Weapons.Kind.MACHETE and with_pistol == Weapons.Kind.SNIPER,
		"Net.wanted_other() is the wanted kind of the place not in hand: machete beside the shotgun (%d), sniper beside the pistol (%d)" % [with_shotgun, with_pistol])
	Net.wanted_weapon = saved[0]
	Net.wanted_primary = saved[1]
	Net.wanted_secondary = saved[2]
	for action: String in ["shove", "weapon_secondary", "weapon_primary", "weapon_next", "weapon_previous"]:
		check(InputMap.has_action(action) and InputMap.action_get_events(action).size() == 1, "the %s action exists with one binding: %s" % [action, InputMap.action_get_events(action) if InputMap.has_action(action) else []])


func _check_arguments() -> void:
	var boot: GDScript = load("res://scripts/boot.gd") as GDScript
	var options: Dictionary = boot.parse_launch_arguments(PackedStringArray(["--solo", "--primary=sniper", "--secondary=machete"]))
	check(options["primary"] == "sniper" and options["secondary"] == "machete" and options["weapon"] == "",
		"--primary= and --secondary= are read: '%s', '%s', weapon '%s'" % [options["primary"], options["secondary"], options["weapon"]])
	options = boot.parse_launch_arguments(PackedStringArray(["--solo"]))
	check(options["primary"] == "" and options["secondary"] == "", "not given, they are empty: '%s', '%s'" % [options["primary"], options["secondary"]])


func _new_level() -> Node3D:
	var main: Node3D = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	main.spawner.max_alive = 0
	await physics_frames(SETTLE_FRAMES)
	main.player.reads_input = false
	return main


func _free_level(main: Node3D) -> void:
	main.queue_free()
	await physics_frames(SETTLE_FRAMES)


## A zombie that stands where it is put and hurts nobody, with `hit_points`.
func _still_zombie(main: Node3D, at: Vector3, hit_points: float = TOUGH) -> Zombie:
	var zombie: Zombie = main.spawner.spawn_at(at)
	zombie.move_speed = 0.0
	zombie.attack_damage = 0.0
	var health: Health = Health.find_on(zombie)
	health.max_health = hit_points
	health.health = hit_points
	return zombie


func _check_two_weapons() -> void:
	Net.wanted_weapon = Weapons.Kind.PISTOL
	Net.wanted_primary = Weapons.Kind.RIFLE
	Net.wanted_secondary = Weapons.Kind.PISTOL
	var main: Node3D = await _new_level()
	var me: Player = main.player
	var pistol: WeaponData = Weapons.data(Weapons.Kind.PISTOL)
	var rifle: WeaponData = Weapons.data(Weapons.Kind.RIFLE)
	var secondary: Weapon = me.guns[Weapons.Carry.SECONDARY]
	var primary: Weapon = me.guns[Weapons.Carry.PRIMARY]
	check(secondary != null and primary != null and secondary != primary and me.weapon == secondary and me.held == Weapons.Carry.SECONDARY
			and secondary.data == pistol and primary.data == rifle and me.weapon_kind == Weapons.Kind.PISTOL and me.other_kind == Weapons.Kind.RIFLE,
		"a player has two Weapon nodes, the pistol in hand and the rifle carried: in hand '%s' (place %d), carried '%s', kinds %d and %d" % [
			me.weapon.data.display_name, me.held, primary.data.display_name if primary != null else "none", me.weapon_kind, me.other_kind])
	check(primary.in_magazine == rifle.magazine_size and primary.in_reserve == rifle.starting_reserve and secondary.in_magazine == pistol.magazine_size,
		"each starts fully loaded: rifle %d / %d (expected %d / %d), pistol %d (expected %d)" % [primary.in_magazine, primary.in_reserve, rifle.magazine_size, rifle.starting_reserve, secondary.in_magazine, pistol.magazine_size])
	check(main.hud.ammo_label.text == "Pistol  %d / %d" % [pistol.magazine_size, pistol.starting_reserve], "the HUD names the weapon in hand with its rounds: '%s'" % main.hud.ammo_label.text)

	# Two pistol rounds gone, then the rifle in hand.
	secondary.try_fire()
	await physics_frames(int(pistol.fire_interval * PHYSICS_FPS) + MARGIN_FRAMES)
	secondary.try_fire()
	var changes: Array[Weapon] = []
	me.weapon_changed.connect(func(gun: Weapon) -> void: changes.append(gun))
	me.wants_held = Weapons.Carry.SECONDARY
	await physics_frames(SETTLE_FRAMES)
	check(changes.is_empty() and me.weapon == secondary and me.wants_held == -1, "asking for the place already in hand changes nothing: %d changes, intent back to %d" % [changes.size(), me.wants_held])
	me.wants_held = Weapons.Carry.PRIMARY
	await physics_frames(1)
	check(changes == [primary] and me.weapon == primary and me.held == Weapons.Carry.PRIMARY and me.weapon_kind == Weapons.Kind.RIFLE and me.other_kind == Weapons.Kind.PISTOL and me.wants_held == -1,
		"the intent takes the rifle in hand at once, says so once, and is used up: in hand '%s', kinds %d and %d, %d changes, intent %d" % [me.weapon.data.display_name, me.weapon_kind, me.other_kind, changes.size(), me.wants_held])
	check(main.hud.ammo_label.text == "Assault rifle  %d / %d" % [rifle.magazine_size, rifle.starting_reserve], "and the HUD follows: '%s'" % main.hud.ammo_label.text)

	# No shot for SWITCH_TIME after the change, then it fires.
	me.wants_fire = true
	await physics_frames(int(Player.SWITCH_TIME * PHYSICS_FPS) - MARGIN_FRAMES)
	var during: int = primary.in_magazine
	await physics_frames(2 * MARGIN_FRAMES + SETTLE_FRAMES)
	me.wants_fire = false
	check(during == rifle.magazine_size and primary.in_magazine < rifle.magazine_size,
		"a weapon just taken out does not fire for %.1f s, then does: %d rounds just before (expected %d), %d after" % [Player.SWITCH_TIME, during, rifle.magazine_size, primary.in_magazine])
	check(secondary.in_magazine == pistol.magazine_size - 2, "the pistol put away keeps its own rounds: %d, expected %d" % [secondary.in_magazine, pistol.magazine_size - 2])

	# A reload under way is dropped by the change, and nothing is loaded.
	await physics_frames(int(rifle.fire_interval * PHYSICS_FPS) + MARGIN_FRAMES)
	var fired: int = primary.in_magazine
	var began: bool = primary.start_reload()
	me.wants_held = Weapons.Carry.SECONDARY
	await physics_frames(1)
	var dropped: bool = not primary.is_reloading
	await physics_frames(int(rifle.reload_time * PHYSICS_FPS) + MARGIN_FRAMES)
	check(began and dropped and primary.in_magazine == fired and me.weapon == secondary and main.hud.ammo_label.text == "Pistol  %d / %d" % [pistol.magazine_size - 2, pistol.starting_reserve],
		"changing weapon drops the reload and loads nothing: began=%s, dropped=%s, rifle still %d (expected %d), HUD '%s'" % [began, dropped, primary.in_magazine, fired, main.hud.ammo_label.text])

	# A new round fills both.
	me.respawn(me.position)
	check(primary.in_magazine == rifle.magazine_size and secondary.in_magazine == pistol.magazine_size and me.weapon == secondary,
		"a new round refills both and leaves in hand what was: rifle %d, pistol %d, in hand '%s'" % [primary.in_magazine, secondary.in_magazine, me.weapon.data.display_name])

	# A bot: the rifle in hand, the pistol carried, neither ever out of spare rounds.
	var bot: Player = main._create_player(Net.bot_id(2), Vector3(5.0, 0.0, 5.0), 2, 0.0, main.BOT_WEAPON, main.BOT_OTHER)
	await physics_frames(SETTLE_FRAMES)
	check(bot.weapon.data == rifle and bot.guns[Weapons.Carry.SECONDARY].data == pistol and bot.guns[0].in_reserve == Player.ENDLESS and bot.guns[1].in_reserve == Player.ENDLESS,
		"a bot has the rifle in hand and the pistol besides, both with endless spare rounds: '%s', '%s', reserves %d and %d" % [
			bot.weapon.data.display_name, bot.guns[Weapons.Carry.SECONDARY].data.display_name, bot.guns[0].in_reserve, bot.guns[1].in_reserve])
	await _free_level(main)


func _check_host_judges_by_hand() -> void:
	Net.wanted_weapon = Weapons.Kind.PISTOL
	var main: Node3D = await _new_level()
	HitRules.reset()
	var client: Player = main._create_player(CLIENT_ID, Vector3(4.0, 0.0, 4.0), 1, 0.0, Weapons.Kind.RIFLE, Weapons.Kind.MACHETE)
	await physics_frames(SETTLE_FRAMES)
	var zombie: Zombie = _still_zombie(main, Vector3(4.0, 0.0, 2.0))
	var far: Zombie = _still_zombie(main, Vector3(4.0, 0.0, -6.0))
	await physics_frames(SETTLE_FRAMES)
	var health: Health = Health.find_on(zombie)
	var number: int = int(String(zombie.name).trim_prefix("Z"))
	var far_number: int = int(String(far.name).trim_prefix("Z"))
	var clock: int = HIT_GAP_MSEC
	var with_rifle: bool = main.spawner.host_apply_hit(CLIENT_ID, number, clock)
	var after_rifle: float = health.health
	client.hold(Weapons.Carry.SECONDARY)
	clock += HIT_GAP_MSEC
	var with_blade: bool = main.spawner.host_apply_hit(CLIENT_ID, number, clock)
	var after_blade: float = health.health
	clock += HIT_GAP_MSEC
	var too_far: bool = main.spawner.host_apply_hit(CLIENT_ID, far_number, clock)
	check(with_rifle and is_equal_approx(TOUGH - after_rifle, RIFLE_DAMAGE) and with_blade and is_equal_approx(after_rifle - after_blade, MACHETE_DAMAGE),
		"the host takes a client's hit at the damage of the weapon in hand: %.0f with the rifle (expected %.0f), then %.0f with the machete (expected %.0f)" % [TOUGH - after_rifle, RIFLE_DAMAGE, after_rifle - after_blade, MACHETE_DAMAGE])
	check(not too_far and is_equal_approx(Health.find_on(far).health, TOUGH),
		"and refuses a machete hit on a zombie 10 m away (reach %.1f m plus slack): applied=%s, its health %.0f" % [MACHETE_REACH, too_far, Health.find_on(far).health])
	await _free_level(main)


func _check_shove() -> void:
	Net.wanted_weapon = Weapons.Kind.RIFLE
	Net.wanted_secondary = Weapons.Kind.MACHETE
	var main: Node3D = await _new_level()
	var me: Player = main.player
	me.position = Vector3(0.0, 0.0, 0.0)
	me.rotation.y = 0.0
	await physics_frames(SETTLE_FRAMES)
	# Faces -Z. One in front, one to the side inside the cone's reach but outside
	# its angle, one behind, one in front beyond reach.
	var front: Zombie = _still_zombie(main, Vector3(0.0, 0.0, -1.5))
	var side: Zombie = _still_zombie(main, Vector3(1.8, 0.0, 0.3))
	var behind: Zombie = _still_zombie(main, Vector3(0.0, 0.0, 1.5))
	var beyond: Zombie = _still_zombie(main, Vector3(1.5, 0.0, -2.0))
	await physics_frames(SETTLE_FRAMES)
	var counts: Array[int] = []
	me.shoved.connect(func(pushed: int) -> void: counts.append(pushed))
	var rounds: int = me.weapon.in_magazine
	me.wants_shove = true
	me.wants_fire = true
	await physics_frames(1)
	check(counts == [1] and front.is_staggered() and not side.is_staggered() and not behind.is_staggered() and not beyond.is_staggered(),
		"a press of the shove intent pushes the one zombie in reach in front: counts %s, staggered front=%s side=%s behind=%s beyond=%s" % [counts, front.is_staggered(), side.is_staggered(), behind.is_staggered(), beyond.is_staggered()])
	# Let go early enough that the remembered press (Player.FIRE_BUFFER) has run
	# out before the gun is free again.
	await physics_frames(int((Player.SHOVE_BUSY - Player.FIRE_BUFFER) * PHYSICS_FPS) - MARGIN_FRAMES)
	var held_fire: int = me.weapon.in_magazine
	me.wants_fire = false
	await physics_frames(int(Player.FIRE_BUFFER * PHYSICS_FPS) + MARGIN_FRAMES)
	await physics_frames(int(Zombie.PUSH_TIME * PHYSICS_FPS) + MARGIN_FRAMES)
	check(held_fire == rounds and me.weapon.in_magazine == rounds, "with the trigger held through it, the gun does not fire for %.2f s after a shove: %d rounds, then %d, expected %d" % [Player.SHOVE_BUSY, held_fire, me.weapon.in_magazine, rounds])
	check(absf(front.position.z - (-1.5 - Player.SHOVE_DISTANCE)) < PUSH_TOLERANCE and absf(front.position.x) < PUSH_TOLERANCE and is_equal_approx(Health.find_on(front).health, TOUGH),
		"it slides %.1f m straight away and is not hurt: now at z=%.2f (expected %.2f), x=%.2f, health %.0f" % [Player.SHOVE_DISTANCE, front.position.z, -1.5 - Player.SHOVE_DISTANCE, front.position.x, Health.find_on(front).health])
	check(side.position.distance_to(Vector3(1.8, 0.0, 0.3)) < PUSH_TOLERANCE and behind.position.distance_to(Vector3(0.0, 0.0, 1.5)) < PUSH_TOLERANCE,
		"the ones beside and behind stay put: %.2f m and %.2f m from where they stood" % [side.position.distance_to(Vector3(1.8, 0.0, 0.3)), behind.position.distance_to(Vector3(0.0, 0.0, 1.5))])
	# Held down, it does not repeat; and a fresh press inside the wait does nothing.
	me.wants_shove = false
	await physics_frames(1)
	me.wants_shove = true
	await physics_frames(SETTLE_FRAMES)
	me.wants_shove = false
	check(counts == [1] and me.host_shove() == -1, "a second press inside the %.1f s wait does nothing: counts %s" % [Player.SHOVE_INTERVAL, counts])
	await physics_frames(int(Player.SHOVE_STAGGER * PHYSICS_FPS))
	check(not front.is_staggered(), "the stagger ends after %.1f s: staggered=%s" % [Player.SHOVE_STAGGER, front.is_staggered()])
	# After the wait: turned round, the one that was behind goes, and so do two at once.
	me.rotation.y = PI
	var also: Zombie = _still_zombie(main, Vector3(0.8, 0.0, 1.4))
	await physics_frames(SETTLE_FRAMES)
	var both: int = me.host_shove()
	check(both == 2 and behind.is_staggered() and also.is_staggered(), "facing the other way, a shove pushes both zombies in front: %d pushed" % both)
	# A blade in hand: no shove.
	await physics_frames(int(Player.SHOVE_INTERVAL * PHYSICS_FPS) + MARGIN_FRAMES)
	me.hold(Weapons.Carry.SECONDARY)
	check(me.weapon.data.melee and not me.can_shove() and me.host_shove() == -1, "with the machete in hand there is no shove: in hand '%s', can shove=%s" % [me.weapon.data.display_name, me.can_shove()])
	# A client's shove: judged from the host's copy, a little early forgiven, a flood refused.
	var client: Player = main._create_player(CLIENT_ID, Vector3(10.0, 0.0, 0.0), 1, 0.0, Weapons.Kind.RIFLE)
	var theirs: Zombie = _still_zombie(main, Vector3(10.0, 0.0, -1.5))
	await physics_frames(SETTLE_FRAMES)
	var first: int = client.host_shove(Player.SHOVE_JITTER)
	var flood: int = client.host_shove(Player.SHOVE_JITTER)
	check(first == 1 and flood == -1 and theirs.is_staggered(), "the host shoves for a client's player and refuses a second straight after: %d, then %d" % [first, flood])
	await _free_level(main)


func _check_bot_shoves() -> void:
	Net.wanted_weapon = Weapons.Kind.PISTOL
	var main: Node3D = await _new_level()
	# The screen's own player well away, so the bot has nobody to walk to at once.
	var bot: Player = main._create_player(Net.bot_id(1), Vector3(6.0, 0.0, 6.0), 1, 0.0, main.BOT_WEAPON, main.BOT_OTHER)
	await physics_frames(SETTLE_FRAMES)
	var zombie: Zombie = _still_zombie(main, bot.position + Vector3(0.0, 0.0, -1.4))
	var shoves: Array[int] = []
	bot.shoved.connect(func(pushed: int) -> void: shoves.append(pushed))
	var waited: int = 0
	while shoves.is_empty() and waited < 3 * PHYSICS_FPS:
		await physics_frames(1)
		waited += 1
	check(not shoves.is_empty() and shoves[0] >= 1 and is_instance_valid(zombie) and zombie.is_staggered(),
		"a bot shoves a zombie that is within reach in front of it: shoves %s after %d steps" % [shoves, waited])
	await _free_level(main)


func _check_machete() -> void:
	Net.wanted_weapon = Weapons.Kind.MACHETE
	Net.wanted_primary = Weapons.Kind.RIFLE
	var main: Node3D = await _new_level()
	var me: Player = main.player
	var blade: Weapon = me.weapon
	me.position = Vector3(0.0, 0.0, 0.0)
	me.rotation.y = 0.0
	me.head.rotation.x = 0.0
	await physics_frames(SETTLE_FRAMES)
	check(blade.data.display_name == "Machete" and blade.data.melee and me.held == Weapons.Carry.SECONDARY and me.guns[Weapons.Carry.PRIMARY].data == Weapons.data(Weapons.Kind.RIFLE)
			and is_equal_approx(blade.data.damage, MACHETE_DAMAGE) and is_equal_approx(blade.data.max_range, MACHETE_REACH) and blade.data.pellets == MACHETE_MOST,
		"asked for the machete, it is the secondary in hand with the rifle carried: '%s', melee=%s, %.0f damage, %.1f m, at most %d at a swing" % [blade.data.display_name, blade.data.melee, blade.data.damage, blade.data.max_range, blade.data.pellets])
	check(main.hud.ammo_label.text == "Machete", "the HUD shows its name and no rounds: '%s'" % main.hud.ammo_label.text)
	var near: Zombie = _still_zombie(main, Vector3(0.0, 0.0, -1.5), ZOMBIE_HEALTH)
	var behind: Zombie = _still_zombie(main, Vector3(0.0, 0.0, 1.5), ZOMBIE_HEALTH)
	var beyond: Zombie = _still_zombie(main, Vector3(0.0, 0.0, -3.2), ZOMBIE_HEALTH)
	await physics_frames(SETTLE_FRAMES)
	var swings: Array[int] = []
	var shots: Array[int] = [0]
	blade.swung.connect(func(hits: int) -> void: swings.append(hits))
	blade.shot_fired.connect(func(_from: Vector3, _to: Vector3, _hit: Object) -> void: shots[0] += 1)
	var kills_before: int = main.spawner.kills
	me.wants_fire = true
	# The blade's damage lands hit_delay after the swing starts (tests/test_melee_timing.gd).
	var hit_frames: int = blade.hit_delay_steps() + MARGIN_FRAMES
	await physics_frames(SETTLE_FRAMES + hit_frames)
	check(swings == [1] and is_equal_approx(Health.find_on(near).health, ZOMBIE_HEALTH - MACHETE_DAMAGE) and is_equal_approx(Health.find_on(behind).health, ZOMBIE_HEALTH) and is_equal_approx(Health.find_on(beyond).health, ZOMBIE_HEALTH),
		"a swing takes %.0f from the zombie in reach in front and nothing from the ones behind and beyond: swings %s, healths %.0f, %.0f, %.0f" % [
			MACHETE_DAMAGE, swings, Health.find_on(near).health, Health.find_on(behind).health, Health.find_on(beyond).health])
	# Held, it swings again one interval later: the second kills.
	await physics_frames(int(blade.data.fire_interval * PHYSICS_FPS) + MARGIN_FRAMES)
	me.wants_fire = false
	await physics_frames(hit_frames)
	check(swings.size() == 2 and main.spawner.kills == kills_before + 1 and shots[0] == 0 and blade.in_magazine == 0 and not blade.is_reloading,
		"held, it swings once per %.2f s and the second swing kills; no shot, no rounds, no reload: %d swings, kills %d (expected %d), %d shots, %d rounds" % [
			blade.data.fire_interval, swings.size(), main.spawner.kills, kills_before + 1, shots[0], blade.in_magazine])
	# Four in reach: only the nearest three are hit.
	await physics_frames(int(blade.data.fire_interval * PHYSICS_FPS) + MARGIN_FRAMES)
	var crowd: Array[Zombie] = []
	for place: Vector3 in [Vector3(-0.6, 0.0, -1.0), Vector3(0.6, 0.0, -1.0), Vector3(0.0, 0.0, -1.3), Vector3(0.0, 0.0, -2.0)]:
		crowd.append(_still_zombie(main, place))
	await physics_frames(SETTLE_FRAMES)
	var reached: int = blade.melee_targets().size()
	blade.try_fire()
	await physics_frames(hit_frames)
	var hurt: int = 0
	for zombie: Zombie in crowd:
		if Health.find_on(zombie).health < TOUGH:
			hurt += 1
	check(reached == MACHETE_MOST and hurt == MACHETE_MOST and is_equal_approx(Health.find_on(crowd[3]).health, TOUGH),
		"with four in reach a swing hits the nearest %d: %d reached, %d hurt, the furthest at %.0f" % [MACHETE_MOST, reached, hurt, Health.find_on(crowd[3]).health])
	for zombie: Zombie in crowd:
		zombie.queue_free()
	await physics_frames(SETTLE_FRAMES)
	# A wall between: nothing.
	var walled: Zombie = _still_zombie(main, Vector3(0.0, 0.0, -1.6))
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	wall.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(3.0, 3.0, 0.1)
	shape.shape = box
	wall.add_child(shape)
	wall.position = Vector3(0.0, 1.5, -0.8)
	main.add_child(wall)
	await physics_frames(SETTLE_FRAMES)
	check(blade.melee_targets().is_empty(), "a wall between the blade and a zombie stops the swing: %d in reach" % blade.melee_targets().size())
	wall.queue_free()
	await physics_frames(SETTLE_FRAMES)
	check(blade.melee_targets() == ([walled] as Array[Node3D]), "and without the wall it is in reach again: %d" % blade.melee_targets().size())
	# The wheel's intent takes the rifle out, and the HUD shows rounds again.
	me.wants_held = Weapons.other_carry(me.held)
	await physics_frames(1)
	var rifle: WeaponData = Weapons.data(Weapons.Kind.RIFLE)
	check(me.weapon.data == rifle and main.hud.ammo_label.text == "Assault rifle  %d / %d" % [rifle.magazine_size, rifle.starting_reserve],
		"changing to the rifle shows its rounds again: '%s'" % main.hud.ammo_label.text)
	await _free_level(main)
