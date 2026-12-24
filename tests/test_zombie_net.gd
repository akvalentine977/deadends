extends TestCase
## The host's rules for a client's hit on a zombie, tested without a network:
## ZombieSpawner.host_apply_hit (the function the network message calls), that
## the damage is the sender's weapon's and never the caller's, that zombie and
## barricade hits share one bucket per sender, and that a zombie takes no
## generic Health request. The two-machine behaviour is in tests/net/.

const CLIENT_ID: int = 78
const T0: int = 5_000_000
## Rounds the client's gun is given so that the host's count never refuses.
const ENDLESS_ROUNDS: int = 100000


func run() -> void:
	await _run_in_room()


func _run_in_room() -> void:
	HitRules.reset()
	var main: Node3D = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	var spawner: ZombieSpawner = main.spawner
	spawner.max_alive = 0
	await physics_frames(10)
	var damage: float = (load("res://data/weapons/pistol.tres") as WeaponData).damage

	main._create_player(CLIENT_ID, Vector3(20.0, 0.05, 20.0))
	var client: Player = main.players_root.get_node(str(CLIENT_ID))
	client.reads_input = false
	client.weapon.data = client.weapon.data.duplicate()
	# The host now counts the client's rounds; these checks are about the
	# rate and the range, so its gun is given rounds that do not run out.
	client.weapon.data.magazine_size = ENDLESS_ROUNDS
	client.weapon.refill()
	var data: WeaponData = client.weapon.data
	# The weapon's fire interval in ms, and half of it: the waits below are the
	# fire interval and twice the rate.
	var fire_interval_ms: int = int(data.fire_interval * 1000.0)
	var half_fire_interval_ms: int = fire_interval_ms / 2
	print("    fire interval %d ms, half %d ms" % [fire_interval_ms, half_fire_interval_ms])
	await physics_frames(2)
	var zombie: Zombie = spawner.spawn_at(client.global_position + Vector3(3.0, 0.0, 0.0))
	zombie.set_physics_process(false)
	var health: Health = Health.find_on(zombie)
	var full: float = health.max_health
	var number: int = int(String(zombie.name).trim_prefix("Z"))

	# A good hit: the damage is the sender's weapon's, as a bullet, from the sender.
	var seen: Array = []
	health.damaged.connect(func(amount: float, source: Node) -> void: seen.append([amount, source]))
	data.damage = 10.0
	var clock: int = T0
	check(spawner.host_apply_hit(CLIENT_ID, number, clock) and is_equal_approx(health.health, full - 10.0),
		"a client's hit takes the damage from the client's weapon data (10), not from the message, health=%.1f (of %.1f at full)" % [health.health, full])
	check(seen.size() == 1 and seen[0][1] == client, "the hit is credited to the sender's player, %d damaged signal(s), got %s" % [seen.size(), str(seen.size() == 1 and seen[0][1] == client)])
	data.damage = damage
	health.accepts = [&"melee"]
	var level: float = health.health
	var took: bool = spawner.host_apply_hit(CLIENT_ID, number, clock)
	check(not took, "the kind is fixed as bullet on the host: a zombie that takes only melee is refused (returns false), got %s" % str(took))
	check(health.health == level, "and that zombie takes no damage, health=%.1f (was %.1f)" % [health.health, level])
	health.accepts = []
	health.reset()
	HitRules.reset()

	# Rate: a second at once passes, the third does not.
	check(spawner.host_apply_hit(CLIENT_ID, number, clock), "a first hit lands, health=%.1f (of %.1f at full)" % [health.health, full])
	check(spawner.host_apply_hit(CLIENT_ID, number, clock), "a second at the same instant is let through (jitter), health=%.1f" % health.health)
	check(not spawner.host_apply_hit(CLIENT_ID, number, clock), "a third at the same instant is refused, health=%.1f (still)" % health.health)
	check(not spawner.host_apply_hit(CLIENT_ID, number, clock + 50), "a hit 50 ms later, inside the fire interval, is refused, health=%.1f (still)" % health.health)
	check(spawner.host_apply_hit(CLIENT_ID, number, clock + 400), "a hit 400 ms later is allowed, health=%.1f" % health.health)
	check(is_equal_approx(health.health, full - 3.0 * damage) or health.is_dead, "three hits cost three weapon damages, health=%.1f, dead=%s" % [health.health, str(health.is_dead)])
	health = _fresh(spawner, client)
	zombie = spawner.get_node(NodePath(health.get_parent().name))
	number = int(String(zombie.name).trim_prefix("Z"))

	# A flood: fifty in one instant after a rest costs at most the burst.
	clock += 10_000
	var landed: int = 0
	for i in 50:
		if spawner.host_apply_hit(CLIENT_ID, number, clock):
			landed += 1
	check(landed == 2 and health.health == full - 2.0 * damage and zombie.is_alive(), "fifty hits in one instant: %d land, it lives, health=%.1f, alive=%s" % [landed, health.health, str(zombie.is_alive())])
	# Steady fire at the weapon's rate is never refused; twice as fast is halved.
	data.damage = 0.5
	health.reset()
	clock += 10_000
	landed = 0
	for i in 40:
		clock += fire_interval_ms
		if spawner.host_apply_hit(CLIENT_ID, number, clock):
			landed += 1
	check(landed == 40, "shooting steadily at the weapon's rate is never refused, %d of 40 landed" % landed)
	clock += 10_000
	landed = 0
	for i in 40:
		clock += half_fire_interval_ms
		if spawner.host_apply_hit(CLIENT_ID, number, clock):
			landed += 1
	check(landed >= 20 and landed <= 22, "shooting twice as fast as allowed lands only about half, %d of 40" % landed)
	health.reset()

	# One gun, one bucket: alternating zombie and barricade hits do not double the rate.
	HitRules.reset()
	clock += 10_000
	var barricade: Barricade = Barricade.create(6.0, true, 1)
	main.add_child(barricade)
	barricade.global_position = client.global_position + Vector3(0.0, 0.0, -3.0)
	await physics_frames(2)
	landed = 0
	for i in 50:
		var ok: bool = spawner.host_apply_hit(CLIENT_ID, number, clock) if i % 2 == 0 else barricade.host_apply_hit(CLIENT_ID, clock)
		if ok:
			landed += 1
	check(landed == 2, "fifty alternating zombie and barricade hits in one instant: %d land, the same 2 as one target, health=%.1f" % [landed, health.health])
	landed = 0
	for i in 40:
		clock += 60
		var on_zombie: bool = i % 2 == 0
		var ok2: bool = spawner.host_apply_hit(CLIENT_ID, number, clock) if on_zombie else barricade.host_apply_hit(CLIENT_ID, clock)
		if ok2:
			landed += 1
	check(landed <= 22, "alternating targets at twice the weapon's rate land about half, %d of 40" % landed)
	barricade.queue_free()
	data.damage = damage
	health.reset()
	HitRules.reset()
	clock += 10_000

	# The sender must be a living player that exists.
	var level2: float = health.health
	check(not spawner.host_apply_hit(999, number, clock), "a sender with no player is refused, health=%.1f (unchanged)" % health.health)
	check(not spawner.host_apply_hit(0, number, clock), "id 0 (a local call, not a message) is refused, health=%.1f (unchanged)" % health.health)
	check(not spawner.host_apply_hit(1, number, clock), "id 1 (the host's own shots do not come this way) is refused, health=%.1f (unchanged)" % health.health)
	client.health.apply_damage(1000.0)
	check(not spawner.host_apply_hit(CLIENT_ID, number, clock), "a dead player's hit is refused, health=%.1f (unchanged)" % health.health)
	client.health.reset()
	check(health.health == level2, "none of those took any health, health=%.1f (was %.1f)" % [health.health, level2])

	# The zombie must exist and live.
	check(not spawner.host_apply_hit(CLIENT_ID, 9999, clock), "a zombie that does not exist is refused, health=%.1f (unchanged)" % health.health)
	check(not spawner.host_apply_hit(CLIENT_ID, -1, clock), "a negative zombie number is refused, health=%.1f (unchanged)" % health.health)

	# Range: the weapon's own, from the shooter to the zombie.
	data.max_range = 5.0
	check(spawner.host_apply_hit(CLIENT_ID, number, clock), "a zombie 3 m away with a 5 m weapon is in range, health=%.1f" % health.health)
	zombie.global_position = client.global_position + Vector3(30.0, 0.0, 0.0)
	var before: float = health.health
	check(not spawner.host_apply_hit(CLIENT_ID, number, clock + 3000), "a zombie 30 m away with a 5 m weapon is refused, health=%.1f (was %.1f)" % [health.health, before])
	check(health.health == before, "and it costs nothing, health=%.1f (was %.1f)" % [health.health, before])
	data.max_range = 100.0
	check(spawner.host_apply_hit(CLIENT_ID, number, clock + 5000), "with the real 100 m range the same zombie is in range, health=%.1f" % health.health)
	zombie.global_position = client.global_position + Vector3(3.0, 0.0, 0.0)

	# A dead zombie takes nothing, and the generic Health request does nothing to a zombie.
	health.reset()
	var generic: float = health.health
	health._request_damage(500.0)
	check(health.health == generic, "the generic Health request (client-chosen amount) does nothing to a zombie, health=%.1f (was %.1f)" % [health.health, generic])
	health.apply_damage(100000.0)
	check(not zombie.is_alive() and not spawner.host_apply_hit(CLIENT_ID, number, clock + 20_000), "a hit on a dead zombie is refused, alive=%s" % str(zombie.is_alive()))

	# The host's own shot is applied exactly once.
	var host_zombie: Zombie = spawner.spawn_at(main.player.global_position + Vector3(0.0, 0.0, -4.0))
	host_zombie.set_physics_process(false)
	var host_health: Health = Health.find_on(host_zombie)
	var times: Array[int] = [0]
	host_health.damaged.connect(func(_a: float, _s: Node) -> void: times[0] += 1)
	main.player.reads_input = false
	main.player.weapon.data.spread_degrees = 0.0
	main.player.aim_at(host_zombie.global_position + Vector3(0.0, 1.0, 0.0))
	await physics_frames(3)
	main.player.wants_fire = true
	await physics_frames(1)
	main.player.wants_fire = false
	await physics_frames(20)
	check(times[0] == 1 and is_equal_approx(host_health.health, host_health.max_health - damage),
		"the host's own shot hurts the zombie once, by %.0f: %d hit(s)" % [damage, times[0]])
	HitRules.reset()
	main.queue_free()
	await physics_frames(2)


## A new, full-health zombie next to `client`; returns its Health.
func _fresh(spawner: ZombieSpawner, client: Player) -> Health:
	var zombie: Zombie = spawner.spawn_at(client.global_position + Vector3(3.0, 0.0, 0.0))
	zombie.set_physics_process(false)
	return Health.find_on(zombie)
