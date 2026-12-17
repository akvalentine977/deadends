extends TestCase
## Checks Waves: wave sizes, the break/fight cycle, the HUD line, the freeze
## when the spawner is off, the max_alive cap and reset().

const ZOMBIE_SCENE: PackedScene = preload("res://scenes/zombie.tscn")

var _floor: StaticBody3D
var _spawner: ZombieSpawner
var _waves: Waves
var _spawned: Array[int] = [0]
var _changed: Array[int] = [0]


## Floor, spawner and waves, as the contract describes. Waves is added last.
func _setup(max_alive: int = 50) -> void:
	_floor = add_floor()
	_spawner = ZombieSpawner.new()
	_spawner.zombie_scene = ZOMBIE_SCENE
	var points: Array[Vector3] = [Vector3(20.0, 0.0, 0.0), Vector3(-20.0, 0.0, 0.0), Vector3(0.0, 0.0, 23.0)]
	_spawner.spawn_points = points
	_spawner.max_alive = max_alive
	root.add_child(_spawner)
	_spawned[0] = 0
	_changed[0] = 0
	_spawner.zombie_spawned.connect(func(_z: Zombie) -> void: _spawned[0] += 1)
	_waves = Waves.new()
	_waves.spawner = _spawner
	_waves.first_break = 1.0
	_waves.break_time = 2.0
	_waves.base_size = 3
	_waves.growth = 2
	_waves.spawn_gap = 0.1
	_waves.wave_changed.connect(func() -> void: _changed[0] += 1)
	root.add_child(_waves)


func _teardown() -> void:
	_waves.queue_free()
	_spawner.queue_free()
	_floor.queue_free()
	await physics_frames(3)


func _living() -> Array[Zombie]:
	var out: Array[Zombie] = []
	for child: Node in _spawner.get_children():
		var zombie := child as Zombie
		if zombie != null and zombie.is_alive():
			out.append(zombie)
	return out


func _kill(zombie: Zombie) -> void:
	Health.find_on(zombie).apply_damage(1000.0)


func run() -> void:
	_test_wave_size()
	await _test_start_and_first_wave()
	await _test_second_wave()
	await _test_freeze_without_spawner()
	await _test_cap()
	await _test_reset()


func _test_wave_size() -> void:
	var waves := Waves.new()
	waves.base_size = 3
	waves.growth = 2
	var cases: Array = [[1, 1, 3], [2, 1, 5], [4, 1, 9], [1, 3, 6], [1, 0, 3], [2, 2, 8]]
	for c: Array in cases:
		var got: int = waves.wave_size(c[0], c[1])
		check(got == c[2], "wave_size(%d, %d) == %d, got %d" % [c[0], c[1], c[2], got])
	waves.free()


func _test_start_and_first_wave() -> void:
	_setup()
	check(_waves.number == 0, "number is 0 when added, got %d" % _waves.number)
	check(_waves.phase == Waves.Phase.BREAK, "phase is BREAK when added, got %d" % _waves.phase)
	check(_waves.left() == 0, "left() is 0 in the first break, got %d" % _waves.left())
	check(_waves.status_text() == "Wave 1 in 1", "status at start, got '%s'" % _waves.status_text())
	await physics_frames(3)
	check(_spawner.budget == 0, "budget is 0 before wave 1, got %d" % _spawner.budget)
	check(_spawned[0] == 0 and _living().size() == 0, "nothing spawned at start, spawned=%d" % _spawned[0])

	await physics_frames(27)  # 0.5 s in
	check(_waves.status_text() == "Wave 1 in 1", "status 0.5 s in, got '%s'" % _waves.status_text())
	check(_spawned[0] == 0, "nothing spawned 0.5 s in, spawned=%d" % _spawned[0])

	await physics_frames(36)  # about 1.05 s in
	check(_waves.number == 1, "wave 1 has started at ~1.05 s, number=%d" % _waves.number)
	check(_waves.phase == Waves.Phase.FIGHT, "phase is FIGHT at ~1.05 s, got %d" % _waves.phase)
	check(_changed[0] >= 1, "wave_changed emitted by then, count=%d" % _changed[0])

	await physics_frames(60)  # about 2.05 s in
	check(_spawner.alive_count() == 3, "3 released one second into the wave, alive=%d" % _spawner.alive_count())
	check(_spawner.budget == 0, "budget used up, got %d" % _spawner.budget)
	check(_waves.left() == 3, "left() is 3, got %d" % _waves.left())
	check(_waves.status_text() == "Wave 1  -  3 left", "status in wave, got '%s'" % _waves.status_text())
	await physics_frames(60)
	check(_spawner.alive_count() == 3 and _spawned[0] == 3,
		"still exactly 3 a second later: alive=%d spawned=%d" % [_spawner.alive_count(), _spawned[0]])

	_kill(_living()[0])
	await physics_frames(3)
	check(_waves.left() == 2, "left() is 2 after one kill, got %d" % _waves.left())
	check(_waves.status_text() == "Wave 1  -  2 left", "status after kill, got '%s'" % _waves.status_text())
	check(_waves.phase == Waves.Phase.FIGHT, "still FIGHT after one kill, got %d" % _waves.phase)

	for z: Zombie in _living():
		_kill(z)
	await physics_frames(3)
	check(_waves.phase == Waves.Phase.BREAK, "BREAK after the last kill, got %d" % _waves.phase)
	check(_waves.number == 1, "number stays 1 in the break, got %d" % _waves.number)
	check(absf(_waves.break_left - 2.0) < 0.1, "break_left about 2.0, got %.3f" % _waves.break_left)
	check(_waves.left() == 0, "left() is 0 in the break, got %d" % _waves.left())
	check(_waves.status_text() == "Wave 2 in 2", "status in the break, got '%s'" % _waves.status_text())
	await _teardown()


func _test_second_wave() -> void:
	_setup()
	await physics_frames(75)
	check(_waves.number == 1, "setup reached wave 1, number=%d" % _waves.number)
	await physics_frames(60)
	for z: Zombie in _living():
		_kill(z)
	_spawned[0] = 0
	await physics_frames(3 + 120)  # the 2 s break, plus a little
	check(_waves.number == 2, "wave 2 has started shortly after the break, number=%d" % _waves.number)
	check(_waves.phase == Waves.Phase.FIGHT, "phase is FIGHT in wave 2, got %d" % _waves.phase)
	await physics_frames(60)
	check(_spawned[0] == 5, "5 zombies released for wave 2, got %d" % _spawned[0])
	check(_spawner.alive_count() == 5, "5 alive in wave 2, got %d" % _spawner.alive_count())
	await _teardown()


func _test_freeze_without_spawner() -> void:
	_setup()
	await physics_frames(20)
	_spawner.enabled = false
	var frozen_at: float = _waves.break_left
	await physics_frames(120)
	check(_waves.break_left >= frozen_at - 0.0001,
		"break_left does not go down while the spawner is off: %.3f -> %.3f" % [frozen_at, _waves.break_left])
	check(_waves.number == 0, "no wave starts while the spawner is off, number=%d" % _waves.number)
	_spawner.enabled = true
	await physics_frames(30)
	check(_waves.number == 0, "wave not yet started 0.5 s after re-enabling, number=%d, break_left=%.3f" % [_waves.number, _waves.break_left])
	await physics_frames(45)
	check(_waves.number == 1 and _waves.phase == Waves.Phase.FIGHT,
		"wave starts about 1 s after re-enabling: number=%d phase=%d break_left=%.3f" % [_waves.number, _waves.phase, _waves.break_left])
	await _teardown()


func _test_cap() -> void:
	_setup(2)
	await physics_frames(65)
	check(_waves.number == 1, "setup reached wave 1, number=%d" % _waves.number)
	var peak: int = 0
	for i in 90:
		await physics_frames(1)
		peak = maxi(peak, _spawner.alive_count())
	check(peak <= 2, "alive_count never exceeds max_alive 2, peak=%d" % peak)
	check(peak == 2, "cap is reached, peak=%d" % peak)
	check(_spawner.alive_count() == 2 and _waves.left() == 3,
		"2 alive and 1 to release: alive=%d left()=%d budget=%d" % [_spawner.alive_count(), _waves.left(), _spawner.budget])
	_kill(_living()[0])
	await physics_frames(20)
	check(_spawned[0] == 3, "third zombie released after a kill, spawned=%d" % _spawned[0])
	check(_waves.left() == 2, "left() is 2 after the third is released, got %d" % _waves.left())
	await _teardown()


func _test_reset() -> void:
	_setup()
	await physics_frames(150)
	check(_waves.phase == Waves.Phase.FIGHT and _spawner.alive_count() > 0,
		"in a wave with zombies alive: phase=%d alive=%d" % [_waves.phase, _spawner.alive_count()])
	var alive_before: int = _spawner.alive_count()
	_waves.reset()
	check(_waves.number == 0, "reset: number is 0, got %d" % _waves.number)
	check(_waves.phase == Waves.Phase.BREAK, "reset: phase is BREAK, got %d" % _waves.phase)
	check(absf(_waves.break_left - _waves.first_break) < 0.01, "reset: break_left %.3f is first_break %.1f" % [_waves.break_left, _waves.first_break])
	check(_spawner.budget == 0, "reset: budget is 0, got %d" % _spawner.budget)
	check(_spawner.alive_count() == alive_before, "reset leaves zombies alone: %d -> %d" % [alive_before, _spawner.alive_count()])
	await _teardown()
