extends TestCase
## Checks the player and weapon: gravity and walking, ammunition, the
## semi-automatic trigger, reloading, that a shot damages what it hits, and
## that one press on an empty gun with nothing in reserve is one click.


## A solid box on the zombie layer with a Health child: a stand-in target.
func _add_target(at: Vector3, hit_points: float) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 4
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(1.0, 2.0, 1.0)
	shape.shape = box
	body.add_child(shape)
	var health := Health.new()
	health.name = "Health"
	health.max_health = hit_points
	body.add_child(health)
	body.position = at
	root.add_child(body)
	return body


func run() -> void:
	add_floor()
	var player: Player = add_player(Vector3(0.0, 0.5, 0.0))
	await physics_frames(40)
	check(player.is_on_floor(), "player lands on the floor")
	check(absf(player.position.y) < 0.05, "player rests at floor height, y=%.3f" % player.position.y)

	# Walking: forward is -Z when the player has not turned.
	player.move_intent = Vector2(0.0, 1.0)
	await physics_frames(60)
	player.move_intent = Vector2.ZERO
	check(player.position.z < -3.5 and player.position.z > -5.5,
		"one second of walking covers about %.1f m, z=%.2f" % [player.walk_speed, player.position.z])
	await physics_frames(30)
	check(player.velocity.length() < 0.05, "player stops when input stops")

	# Jumping.
	player.wants_jump = true
	await physics_frames(10)
	player.wants_jump = false
	check(player.position.y > 0.3, "jump lifts the player, y=%.2f" % player.position.y)
	await physics_frames(60)
	check(player.is_on_floor(), "player lands after the jump")

	# Shooting a target 10 m ahead.
	var weapon: Weapon = player.weapon
	var data: WeaponData = weapon.data
	check(data != null and data.display_name == "Pistol", "player starts with the pistol data file")
	check(weapon.in_magazine == data.magazine_size, "magazine starts full")
	var target: StaticBody3D = _add_target(player.position + Vector3(0.0, 1.0, -10.0), data.damage * 2.5)
	var target_health: Health = Health.find_on(target)
	await physics_frames(2)
	player.aim_at(target.global_position)
	var saved_spread: float = data.spread_degrees
	data.spread_degrees = 0.0

	player.wants_fire = true
	await physics_frames(1)
	check(weapon.in_magazine == data.magazine_size - 1, "one shot uses one round")
	check(is_equal_approx(target_health.health, data.damage * 1.5),
		"a hit removes the weapon's damage, health=%.1f" % target_health.health)
	# Holding the trigger on a semi-automatic must not fire again.
	await physics_frames(60)
	check(weapon.in_magazine == data.magazine_size - 1, "holding the trigger does not repeat a semi-automatic")
	player.wants_fire = false
	await physics_frames(1)

	# Two more presses kill the target (2.5 x damage of health).
	var deaths: Array[int] = [0]
	target_health.died.connect(func(_source: Node) -> void: deaths[0] += 1)
	for i in 3:
		player.wants_fire = true
		await physics_frames(1)
		player.wants_fire = false
		await physics_frames(int(data.fire_interval * 60.0) + 3)
	check(target_health.is_dead, "target dies after enough hits")
	check(deaths[0] == 1, "died is emitted exactly once, got %d" % deaths[0])

	# A miss: aim straight up.
	var before: int = weapon.in_magazine
	player.aim_at(player.head.global_position + Vector3(0.0, 10.0, -0.01))
	var hits: Array[Object] = []
	weapon.shot_fired.connect(func(_from: Vector3, _to: Vector3, hit: Object) -> void: hits.append(hit))
	player.wants_fire = true
	await physics_frames(1)
	player.wants_fire = false
	check(weapon.in_magazine == before - 1 and hits.size() == 1 and hits[0] == null,
		"a shot at the sky uses a round and hits nothing")

	# A press two steps after a shot, while the gun cannot fire yet, is not
	# lost: the shot goes off once the gun is ready. One press, one shot.
	await physics_frames(1)
	before = weapon.in_magazine
	player.wants_fire = true
	await physics_frames(1)
	check(not weapon.can_fire(), "the early press lands while the gun is still cycling")
	player.wants_fire = false
	await physics_frames(int((data.fire_interval + Player.FIRE_BUFFER) * 60.0) + 6)
	check(weapon.in_magazine == before - 1,
		"an early press fires once the gun is ready, used %d rounds" % (before - weapon.in_magazine))

	# Reload.
	var reserve_before: int = weapon.in_reserve
	var magazine_before: int = weapon.in_magazine
	player.wants_reload = true
	await physics_frames(1)
	player.wants_reload = false
	check(weapon.is_reloading, "reload starts")
	check(not weapon.try_fire(), "cannot fire while reloading")
	await physics_frames(int(data.reload_time * 60.0) + 5)
	check(not weapon.is_reloading and weapon.in_magazine == data.magazine_size, "reload refills the magazine")
	check(reserve_before > 0 and weapon.in_reserve == reserve_before - (data.magazine_size - magazine_before),
		"the pistol's spare rounds are counted: %d before, %d loaded, %d after" % [reserve_before, data.magazine_size - magazine_before, weapon.in_reserve])

	# A gun with a counted reserve: the reload takes what it needs, then what
	# is left, then refuses.
	weapon.in_reserve = 5
	weapon.in_magazine = data.magazine_size - 3
	weapon.start_reload()
	await physics_frames(int(data.reload_time * 60.0) + 5)
	check(weapon.in_magazine == data.magazine_size and weapon.in_reserve == 2,
		"a counted reserve gives up the rounds it loads: magazine=%d reserve=%d" % [weapon.in_magazine, weapon.in_reserve])
	weapon.in_magazine = 0
	weapon.start_reload()
	await physics_frames(int(data.reload_time * 60.0) + 5)
	check(weapon.in_magazine == 2 and weapon.in_reserve == 0,
		"a short reserve loads what it has: magazine=%d reserve=%d" % [weapon.in_magazine, weapon.in_reserve])
	check(not weapon.start_reload(), "an empty reserve cannot reload")
	weapon.in_reserve = reserve_before

	# Empty magazine: the trigger starts a reload instead of firing.
	weapon.in_magazine = 0
	check(not weapon.try_fire() and weapon.is_reloading, "an empty magazine reloads instead of firing")

	# The player cannot shoot itself; at zero health it is down (not dead),
	# and dies once when killed.
	var died: Array[int] = [0]
	player.died.connect(func() -> void: died[0] += 1)
	player.health.apply_damage(60.0)
	check(player.is_alive(), "player survives 60 damage")
	player.health.apply_damage(60.0)
	player.health.apply_damage(60.0)
	check(player.is_alive() and player.is_down() and died[0] == 0, "player is down, not dead, at zero health: alive=%s, down=%s, died %d" % [player.is_alive(), player.is_down(), died[0]])
	player.health.kill()
	player.health.kill()
	check(not player.is_alive() and died[0] == 1, "player dies once when killed, died %d" % died[0])

	data.spread_degrees = saved_spread
	await _check_one_click_per_press()


## An empty gun with nothing in reserve: one press of the trigger is one
## "click" (dry_fired), even though the press is remembered for
## Player.FIRE_BUFFER while the gun cycles; a second press, after the click's
## interval, is a second click.
func _check_one_click_per_press() -> void:
	var player: Player = add_player(Vector3(0.0, 0.5, 4.0))
	await physics_frames(5)
	var weapon: Weapon = player.weapon
	var interval_steps: int = ceili(weapon.data.fire_interval * 60.0)
	var wait_steps: int = ceili(maxf(Player.FIRE_BUFFER, weapon.data.fire_interval) * 60.0) * 2
	weapon.set_rounds(0, 0)
	var clicks: Array[int] = [0]
	weapon.dry_fired.connect(func() -> void: clicks[0] += 1)
	player.wants_fire = true
	await physics_frames(1)
	player.wants_fire = false
	await physics_frames(wait_steps)
	check(clicks[0] == 1,
		"%s empty, nothing in reserve: one press (remembered %.2f s, interval %.2f s) gives one click in %d steps, got %d" % [weapon.data.display_name, Player.FIRE_BUFFER, weapon.data.fire_interval, wait_steps, clicks[0]])
	player.wants_fire = true
	await physics_frames(1)
	player.wants_fire = false
	await physics_frames(interval_steps)
	check(clicks[0] == 2, "a second press after the click's interval is a second click: %d" % clicks[0])
	player.queue_free()
