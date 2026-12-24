extends TestCase
## Barricades and the host's rules, tested without a network: how the host
## judges a client's hit (Barricade.host_apply_hit, the function the network
## message calls), that the host's own shots count once, that a round restart
## restores every barricade, and that a barricade takes no damage by the
## generic Health request. The two-machine behaviour is in tests/net/.

const SEED: int = 424242
## A made-up client id, and the clock the rate checks run on (milliseconds).
const CLIENT_ID: int = 77
const T0: int = 1_000_000
## Rounds the client's gun is given so that the host's count never refuses.
const ENDLESS_ROUNDS: int = 100000


func run() -> void:
	var saved_level: Net.Level = Net.level
	var saved_seed: int = Net.map_seed
	await _run_in_city()
	Net.level = saved_level
	Net.map_seed = saved_seed


func _run_in_city() -> void:
	Net.level = Net.Level.CITY
	Net.map_seed = SEED
	var main: Node3D = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	main.spawner.max_alive = 0
	await physics_frames(10)
	var barricades: Array[Barricade] = main.all_barricades()
	check(barricades.size() == 2, "all_barricades finds the two barricades of seed %d, found %d" % [SEED, barricades.size()])
	if barricades.size() != 2:
		main.queue_free()
		return
	var first: Barricade = barricades[0]
	var second: Barricade = barricades[1]
	var damage: float = (load("res://data/weapons/pistol.tres") as WeaponData).damage

	# A made-up client: its player node is there, at the barricade.
	main._create_player(CLIENT_ID, first.global_position + Vector3(0.0, 0.05, -3.0))
	var client: Player = main.players_root.get_node(str(CLIENT_ID))
	client.reads_input = false
	client.weapon.data = client.weapon.data.duplicate()
	# The host now counts the client's rounds; these checks are about the
	# rate and the range, so its gun is given rounds that do not run out.
	client.weapon.data.magazine_size = ENDLESS_ROUNDS
	client.weapon.refill()
	await physics_frames(2)
	var data: WeaponData = client.weapon.data

	# The host's own shot counts exactly once.
	var host_player: Player = main.player
	host_player.reads_input = false
	host_player.position = first.global_position - _across(first) * 4.0 + Vector3(0.0, 0.05, 0.0)
	host_player.velocity = Vector3.ZERO
	host_player.aim_at(first.global_position + Vector3(0.0, 1.2, 0.0))
	await physics_frames(3)
	var hurt: Array[float] = [0.0]
	var times: Array[int] = [0]
	first.health.damaged.connect(func(amount: float, _source: Node) -> void:
		hurt[0] += amount
		times[0] += 1)
	host_player.wants_fire = true
	await physics_frames(1)
	host_player.wants_fire = false
	await physics_frames(20)
	check(times[0] == 1 and is_equal_approx(hurt[0], damage) and is_equal_approx(first.health.health, first.health.max_health - damage),
		"the host's own shot hurts the barricade once, by %.0f: %d hit(s), %.0f damage" % [damage, times[0], hurt[0]])
	first.health.reset()
	times[0] = 0
	hurt[0] = 0.0

	# A good hit from a client: the damage is the sender's weapon's.
	data.damage = 10.0
	var clock: int = T0
	var first_hit: bool = first.host_apply_hit(CLIENT_ID, clock)
	check(first_hit and is_equal_approx(first.health.health, first.health.max_health - 10.0),
		"a client's hit takes the damage from the client's weapon data (10), not from the message, got %s, health=%.0f" % [str(first_hit), first.health.health])
	data.damage = damage

	# Rate: one more at once passes (a little tolerance), the third does not.
	var second_hit: bool = first.host_apply_hit(CLIENT_ID, clock)
	check(second_hit, "a second hit at the same instant is let through (tolerance for network jitter), got %s" % str(second_hit))
	var third_hit: bool = first.host_apply_hit(CLIENT_ID, clock)
	check(not third_hit, "a third at the same instant is refused, got %s" % str(third_hit))
	var before: float = first.health.health
	var soon_hit: bool = first.host_apply_hit(CLIENT_ID, clock + 50)
	check(not soon_hit, "a hit 50 ms later, inside the 120 ms fire interval, is refused, got %s" % str(soon_hit))
	var later_hit: bool = first.host_apply_hit(CLIENT_ID, clock + 400)
	check(later_hit, "a hit 400 ms later is allowed, got %s" % str(later_hit))
	check(is_equal_approx(first.health.health, before - damage), "and costs one weapon's damage, health=%.0f, expected %.0f" % [first.health.health, before - damage])

	# A flood: fifty in one instant after a rest costs at most the burst.
	first.health.reset()
	clock += 10_000
	var landed: int = 0
	for i in 50:
		if first.host_apply_hit(CLIENT_ID, clock):
			landed += 1
	check(landed == 2 and not first.is_destroyed(), "fifty hits in one instant: %d land, it stands" % landed)
	# Sustained fire at the weapon's rate keeps passing; faster does not. One
	# hit point each, so nothing is destroyed on the way.
	first.health.reset()
	data.damage = 1.0
	clock += 10_000
	landed = 0
	for i in 40:
		clock += 120
		if first.host_apply_hit(CLIENT_ID, clock):
			landed += 1
	check(landed == 40, "shooting steadily at the weapon's rate is never refused, %d of 40 landed" % landed)
	first.health.reset()
	clock += 10_000
	landed = 0
	for i in 40:
		clock += 60
		if first.host_apply_hit(CLIENT_ID, clock):
			landed += 1
	check(landed <= 22 and landed >= 20, "shooting twice as fast as allowed lands only about half, %d of 40" % landed)

	# The sender must be a living player that exists.
	data.damage = damage
	first.health.reset()
	clock += 10_000
	var no_player_hit: bool = first.host_apply_hit(999, clock)
	check(not no_player_hit, "a sender with no player is refused, got %s" % str(no_player_hit))
	var zero_hit: bool = first.host_apply_hit(0, clock)
	check(not zero_hit, "id 0 (a local call, not a message) is refused, got %s" % str(zero_hit))
	var host_id_hit: bool = first.host_apply_hit(1, clock)
	check(not host_id_hit, "id 1 (the host's own shots do not come this way) is refused, got %s" % str(host_id_hit))
	client.health.apply_damage(1000.0)
	var dead_player_hit: bool = first.host_apply_hit(CLIENT_ID, clock)
	check(not dead_player_hit, "a dead player's hit is refused, got %s" % str(dead_player_hit))
	client.health.reset()
	check(is_equal_approx(first.health.health, first.health.max_health), "none of those took any health, health=%.0f" % first.health.health)

	# A kind the barricade's Health does not take: refused, nothing lost.
	first.health.accepts = [&"melee"]
	var took: bool = first.host_apply_hit(CLIENT_ID, clock)
	check(not took, "a barricade that takes only melee refuses a bullet hit (returns false), got %s" % str(took))
	check(is_equal_approx(first.health.health, first.health.max_health), "and loses no health, health=%.0f, expected %.0f" % [first.health.health, first.health.max_health])
	first.health.accepts = []
	HitRules.reset()

	# Range: the weapon's own, measured to the barricade's near face.
	data.max_range = 5.0
	var near_hit: bool = first.host_apply_hit(CLIENT_ID, clock + 1000)
	check(near_hit, "a client 3 m away with a 5 m weapon is in range, got %s" % str(near_hit))
	client.position = first.global_position + _across(first) * 30.0 + Vector3(0.0, 0.05, 0.0)
	client._set_network_target(client.position, 0.0, 0.0)
	await physics_frames(2)
	before = first.health.health
	var far_hit: bool = first.host_apply_hit(CLIENT_ID, clock + 3000)
	check(not far_hit, "a client 30 m away with a 5 m weapon is refused, got %s" % str(far_hit))
	check(first.health.health == before, "and it costs nothing, health=%.0f" % first.health.health)
	data.max_range = 100.0
	var real_hit: bool = first.host_apply_hit(CLIENT_ID, clock + 5000)
	check(real_hit, "with the real 100 m range the same spot is in range, got %s" % str(real_hit))

	# A barricade already gone takes nothing, and cannot be hit by the generic request.
	first.health.reset()
	second.health.apply_damage(100000.0)
	check(second.is_destroyed() and second.health.health == 0.0, "the second barricade is destroyed by the host, health=%.0f, got %s" % [second.health.health, str(second.is_destroyed())])
	client.position = second.global_position + Vector3(0.0, 0.05, 0.0)
	var gone_hit: bool = second.host_apply_hit(CLIENT_ID, clock + 20_000)
	check(not gone_hit, "a hit on a destroyed barricade is refused, got %s" % str(gone_hit))
	var level: float = first.health.health
	first.health._request_damage(500.0)
	check(first.health.health == level, "the generic Health request (client-chosen amount) does nothing to a barricade, health=%.0f, expected %.0f" % [first.health.health, level])

	# Round restart: both back, whole, solid and visible.
	first.health.apply_damage(3 * damage)
	main.restart_round()
	await physics_frames(2)
	for barricade: Barricade in barricades:
		check(not barricade.is_destroyed() and barricade.health.health == barricade.health.max_health
				and not barricade.health.is_dead and barricade.collision_layer == Barricade.LAYER_BIT
				and barricade.get_node("Planks").visible and not barricade.get_node("CollisionShape3D").disabled,
			"restart_round restores %s: health %.0f, solid, visible" % [barricade.name, barricade.health.health])
	main.queue_free()
	await physics_frames(2)


## The horizontal unit vector across the street, from the near side to the
## barricade: the way the barricade's thin side faces.
func _across(barricade: Barricade) -> Vector3:
	var size: Vector3 = ((barricade.get_node("CollisionShape3D") as CollisionShape3D).shape as BoxShape3D).size
	return Vector3(0.0, 0.0, 1.0) if size.x > size.z else Vector3(1.0, 0.0, 0.0)
