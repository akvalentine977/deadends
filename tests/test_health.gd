extends TestCase
## Checks Health: damage and death as before, and damage kinds (`accepts`).
## A hit of a kind the node does not accept does nothing; an empty `accepts`
## takes everything; apply_damage() without a kind is a bullet.


func _health(max_health: float) -> Health:
	var health := Health.new()
	health.name = "Health"
	health.max_health = max_health
	root.add_child(health)
	return health


func run() -> void:
	# Unchanged behaviour: old call shapes, one `died`, no damage once dead.
	var plain: Health = _health(100.0)
	var died: Array[int] = [0]
	var hurt: Array[float] = [0.0]
	plain.died.connect(func(_source: Node) -> void: died[0] += 1)
	plain.damaged.connect(func(amount: float, _source: Node) -> void: hurt[0] += amount)
	plain.apply_damage(30.0)
	plain.apply_damage(10.0, null)
	check(plain.health == 60.0 and hurt[0] == 40.0 and not plain.is_dead, "apply_damage(amount) and apply_damage(amount, source) work as before, health=%.0f, damage=%.0f, dead=%s" % [plain.health, hurt[0], str(plain.is_dead)])
	plain.apply_damage(0.0)
	plain.apply_damage(-5.0)
	check(plain.health == 60.0, "a zero or negative amount does nothing, health=%.0f" % plain.health)
	plain.request_damage(10.0)
	check(plain.health == 50.0, "request_damage(amount) on the host applies it, health=%.0f" % plain.health)
	plain.apply_damage(500.0)
	plain.apply_damage(500.0)
	check(plain.health == 0.0 and plain.is_dead and died[0] == 1, "death happens once, health=%.0f, dead=%s, died=%d" % [plain.health, str(plain.is_dead), died[0]])
	plain.reset()
	check(plain.health == 100.0 and not plain.is_dead, "reset() brings it back, health=%.0f, dead=%s" % [plain.health, str(plain.is_dead)])

	# Empty accepts: every kind hurts.
	check(plain.accepts.is_empty(), "accepts is empty by default, got %s" % str(plain.accepts.is_empty()))
	plain.apply_damage(5.0, null, Health.KIND_MELEE)
	plain.apply_damage(5.0, null, &"anything")
	plain.apply_damage(5.0, null, Health.KIND_BULLET)
	check(plain.health == 85.0, "an empty accepts takes bullets, melee and any other kind, health %.0f" % plain.health)

	# A list: only those kinds.
	var picky: Health = _health(100.0)
	picky.accepts = [&"fire"]
	var signals: Array[int] = [0]
	picky.damaged.connect(func(_amount: float, _source: Node) -> void: signals[0] += 1)
	picky.apply_damage(50.0)
	picky.apply_damage(50.0, null, Health.KIND_MELEE)
	picky.request_damage(50.0)
	check(picky.health == 100.0 and signals[0] == 0 and not picky.takes(Health.KIND_BULLET),
		"a kind not in accepts does no damage and sends no signal, health=%.0f, signals=%d, takes bullet=%s" % [picky.health, signals[0], str(picky.takes(Health.KIND_BULLET))])
	picky.apply_damage(40.0, null, &"fire")
	check(picky.health == 60.0 and signals[0] == 1, "a kind in accepts does damage, health=%.0f, signals=%d" % [picky.health, signals[0]])
	picky.request_damage(10.0, null, &"fire")
	check(picky.health == 50.0, "request_damage passes the kind on the host, health=%.0f" % picky.health)
	picky.accepts = [Health.KIND_BULLET]
	picky.apply_damage(10.0)
	check(picky.health == 40.0, "a call without a kind counts as a bullet, health=%.0f" % picky.health)

	# A zombie's blow is melee: a player that only accepts bullets is not hurt.
	var player: Player = add_player(Vector3(0.0, 0.5, 0.0))
	player.health.accepts = [Health.KIND_BULLET]
	var zombie: Zombie = (load("res://scenes/zombie.tscn") as PackedScene).instantiate()
	root.add_child(zombie)
	zombie.target = player
	zombie._attack()
	check(player.health.health == 100.0, "zombie melee is sent as KIND_MELEE, health=%.0f" % player.health.health)
	player.health.accepts = [Health.KIND_MELEE]
	zombie._attack()
	check(player.health.health == 100.0 - zombie.attack_damage, "and hurts a player that accepts melee, health=%.0f" % player.health.health)
	zombie.queue_free()

	# A barricade that ignores bullets (the later burn-or-blow-up rule).
	var barricade: Barricade = Barricade.create(CityBuilder.CELL_SIZE, true, 1)
	root.add_child(barricade)
	barricade.health.accepts = [&"fire"]
	barricade.health.apply_damage(100000.0)
	check(not barricade.is_destroyed() and barricade.health.health == barricade.health.max_health,
		"a barricade whose Health accepts only fire ignores bullets, health=%.0f of %.0f, destroyed=%s" % [barricade.health.health, barricade.health.max_health, str(barricade.is_destroyed())])
	barricade.health.apply_damage(100000.0, null, &"fire")
	check(barricade.is_destroyed(), "and falls to fire, got %s" % str(barricade.is_destroyed()))
