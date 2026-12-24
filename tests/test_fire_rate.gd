extends TestCase
## Checks how fast a held trigger fires, and that the host accepts that rate.
##
## What it covers: an automatic gun fires at the rate its data file asks for on
## average, even when the interval is not a whole number of physics steps (the
## remainder of a step is carried, not thrown away); a gun that sat idle does
## not fire a burst when the trigger is pulled (a first shot after a pause is
## one shot), whether fresh or with part of a step carried from held fire
## before the pause; the single-shot guns (pistol, shotgun, sniper) keep their old
## spacing, a whole number of steps; and HitRules (the host's token bucket)
## accepts a client firing at that true rate for five seconds and refuses twice
## that rate. Every figure is read from the weapon's data file.
## Side effects: adds bare Weapon nodes under `root`; resets HitRules' buckets.

const RIFLE_DATA: String = "res://data/weapons/assault_rifle.tres"
const PISTOL_DATA: String = "res://data/weapons/pistol.tres"
const SHOTGUN_DATA: String = "res://data/weapons/shotgun.tres"
const SNIPER_DATA: String = "res://data/weapons/sniper_rifle.tres"
const PHYSICS_FPS: int = 60
## Steps the trigger is held for in the rate checks.
const HELD_STEPS: int = 600
## Rounds the test gives a gun so that no reload interrupts the count.
const ENDLESS_ROUNDS: int = 100000
## A shot more or less than the exact average is fine (where the first and the
## last shot fall in the window).
const SHOT_TOLERANCE: float = 1.0
## A fire interval that is NOT a whole number of steps (0.08 s is 4.8 steps).
const ODD_INTERVAL: float = 0.08
## Steps a gun is left untouched before the trigger is pulled.
const IDLE_STEPS: Array[int] = [1, 5, 120]
## Shots of held fire before the pause in the carry check, and the most steps
## the trigger is held to get them (a test limit).
const BURST_SHOTS: int = 4
const BURST_LIMIT_STEPS: int = 60
## Seconds a client fires for in the host checks, and how many times faster
## than allowed it fires in the refusal check.
const HOST_SECONDS: float = 5.0
const FLOOD_FACTOR: float = 2.0
## Milliseconds a shot may reach the host early or late (network jitter).
const JITTER_MSEC: int = 30
const MSEC_PER_SEC: float = 1000.0
## The sending machine's id in the host checks.
const SENDER: int = 77
## Float noise allowed when turning seconds into whole steps.
const STEP_EPSILON: float = 1e-6


func run() -> void:
	await _check_held_rate()
	await _check_odd_interval()
	await _check_no_burst()
	await _check_no_burst_after_firing()
	await _check_single_shot_guns()
	await _check_host_accepts_true_rate()


## A bare weapon on `path`'s data with rounds that do not run out, and the fire
## interval replaced when `interval` is above zero.
func _weapon(path: String, interval: float = -1.0) -> Weapon:
	var data: WeaponData = (load(path) as WeaponData).duplicate() as WeaponData
	data.magazine_size = ENDLESS_ROUNDS
	data.starting_reserve = -1
	if interval > 0.0:
		data.fire_interval = interval
	var weapon := Weapon.new()
	weapon.data = data
	root.add_child(weapon)
	return weapon


## Steps (0-based) at which a trigger held for `steps` steps got a shot.
func _hold(weapon: Weapon, steps: int) -> Array[int]:
	var at: Array[int] = []
	for step in steps:
		if weapon.try_fire():
			at.append(step)
		await physics_frames(1)
	return at


func _steps_per_shot(data: WeaponData) -> float:
	return data.fire_interval * PHYSICS_FPS


func _check_held_rate() -> void:
	var weapon: Weapon = _weapon(RIFLE_DATA)
	var asked: float = _steps_per_shot(weapon.data)
	var expected: int = roundi(HELD_STEPS / asked)
	var at: Array[int] = await _hold(weapon, HELD_STEPS)
	check(at.size() == expected,
		"rifle: a trigger held %d steps fires every %.2f steps by its data (interval %.3f s), so %d shots; measured %d" % [HELD_STEPS, asked, weapon.data.fire_interval, expected, at.size()])
	weapon.queue_free()


func _check_odd_interval() -> void:
	var weapon: Weapon = _weapon(RIFLE_DATA, ODD_INTERVAL)
	var asked: float = _steps_per_shot(weapon.data)
	var expected: float = HELD_STEPS / asked
	var at: Array[int] = await _hold(weapon, HELD_STEPS)
	check(absf(at.size() - expected) <= SHOT_TOLERANCE,
		"an interval of %.2f steps (%.2f s) averages %.1f shots in %d steps, within %.0f; measured %d" % [asked, ODD_INTERVAL, expected, HELD_STEPS, SHOT_TOLERANCE, at.size()])
	# Never closer than the interval allows, whole steps: the gap is the interval rounded down or up.
	var closest: int = HELD_STEPS
	for i in range(1, at.size()):
		closest = mini(closest, at[i] - at[i - 1])
	check(closest >= floori(asked),
		"no two shots are nearer than %d steps (the interval %.2f rounded down); the nearest pair is %d apart" % [floori(asked), asked, closest])
	weapon.queue_free()


## A first shot after a pause is one shot, whatever the pause.
func _check_no_burst() -> void:
	for idle: int in IDLE_STEPS:
		var weapon: Weapon = _weapon(RIFLE_DATA)
		await physics_frames(idle)
		var window: int = ceili(_steps_per_shot(weapon.data) - STEP_EPSILON)
		var at: Array[int] = await _hold(weapon, window)
		check(at.size() == 1,
			"after %d idle steps one pull gives ONE shot in the next %d steps (the interval), not a burst; measured %d at steps %s" % [idle, window, at.size(), at])
		weapon.queue_free()


## The same after held fire, not only from a fresh gun: a trigger held for
## BURST_SHOTS shots at an interval that is not a whole number of steps leaves
## part of a step carried when it is let go. That carry belongs to the next
## step only; after any pause the first pull is still one shot in the
## interval's window, not two.
func _check_no_burst_after_firing() -> void:
	for idle: int in IDLE_STEPS:
		var weapon: Weapon = _weapon(RIFLE_DATA, ODD_INTERVAL)
		var shots: int = 0
		var held: int = 0
		while shots < BURST_SHOTS and held < BURST_LIMIT_STEPS:
			if weapon.try_fire():
				shots += 1
			held += 1
			await physics_frames(1)
		check(shots == BURST_SHOTS, "(setup) held fire gives %d shots, got %d in %d steps" % [BURST_SHOTS, shots, held])
		await physics_frames(idle)
		var window: int = ceili(_steps_per_shot(weapon.data) - STEP_EPSILON)
		var at: Array[int] = await _hold(weapon, window)
		check(at.size() == 1,
			"after %d held shots (interval %.2f s = %.2f steps) and %d idle steps, a pull gives ONE shot in the next %d steps, not a burst; measured %d at steps %s" % [
				BURST_SHOTS, ODD_INTERVAL, _steps_per_shot(weapon.data), idle, window, at.size(), at])
		weapon.queue_free()


## Pistol, shotgun and sniper space their shots a whole number of steps apart,
## the interval rounded up, as they always did: nothing is carried for them.
func _check_single_shot_guns() -> void:
	for path: String in [PISTOL_DATA, SHOTGUN_DATA, SNIPER_DATA]:
		var weapon: Weapon = _weapon(path)
		var gap: int = ceili(_steps_per_shot(weapon.data) - STEP_EPSILON)
		var expected: int = ceili(float(HELD_STEPS) / gap)
		var at: Array[int] = await _hold(weapon, HELD_STEPS)
		var gaps_ok: bool = true
		for i in range(1, at.size()):
			gaps_ok = gaps_ok and at[i] - at[i - 1] == gap
		check(at.size() == expected and gaps_ok,
			"%s: shots every %d steps (interval %.3f s = %.2f steps, rounded up), so %d in %d steps; measured %d, gaps all equal: %s" % [
				weapon.data.display_name, gap, weapon.data.fire_interval, _steps_per_shot(weapon.data), expected, HELD_STEPS, at.size(), gaps_ok])
		weapon.queue_free()


## The host's bucket against the real cadence of the rifle, then against
## clean and jittery shots at the true rate, then against twice the rate.
func _check_host_accepts_true_rate() -> void:
	var weapon: Weapon = _weapon(RIFLE_DATA)
	var data: WeaponData = weapon.data
	var held: int = int(HOST_SECONDS * PHYSICS_FPS)
	var at: Array[int] = await _hold(weapon, held)
	HitRules.reset()
	var accepted: int = 0
	for step: int in at:
		if HitRules.spend_token(SENDER, data, roundi(step * MSEC_PER_SEC / PHYSICS_FPS)):
			accepted += 1
	check(accepted == at.size(),
		"the host accepts every shot of the rifle's real cadence over %.0f s: %d of %d accepted" % [HOST_SECONDS, accepted, at.size()])

	var shots: int = int(HOST_SECONDS / data.fire_interval)
	HitRules.reset()
	accepted = 0
	for i in shots:
		if HitRules.spend_token(SENDER, data, roundi(i * data.fire_interval * MSEC_PER_SEC)):
			accepted += 1
	check(accepted == shots,
		"%d shots a second for %.0f s (one per %.3f s) are all accepted: %d of %d" % [roundi(1.0 / data.fire_interval), HOST_SECONDS, data.fire_interval, accepted, shots])

	HitRules.reset()
	accepted = 0
	for i in shots:
		var jitter: int = JITTER_MSEC if i % 2 == 0 else -JITTER_MSEC
		if HitRules.spend_token(SENDER, data, maxi(roundi(i * data.fire_interval * MSEC_PER_SEC) + jitter, 0)):
			accepted += 1
	check(accepted == shots,
		"the same shots arriving %d ms early or late alternately are all accepted (the bucket holds %.1f spare shots, HitRules.BURST_EXTRA_SHOTS): %d of %d" % [JITTER_MSEC, HitRules.BURST_EXTRA_SHOTS, accepted, shots])

	HitRules.reset()
	var flood_gap: float = data.fire_interval / FLOOD_FACTOR
	var flood_shots: int = int(HOST_SECONDS / flood_gap)
	accepted = 0
	for i in flood_shots:
		if HitRules.spend_token(SENDER, data, roundi(i * flood_gap * MSEC_PER_SEC)):
			accepted += 1
	var duration: float = (flood_shots - 1) * flood_gap
	var most: float = float(data.pellets) * (1.0 + HitRules.BURST_EXTRA_SHOTS) + duration * data.pellets / data.fire_interval
	check(accepted <= int(most) and accepted < flood_shots and accepted >= int(duration * data.pellets / data.fire_interval),
		"%.0f times the rate (%d shots in %.1f s) is refused beyond what the bucket holds: %d accepted, at most %d (bucket plus refill), of %d sent" % [FLOOD_FACTOR, flood_shots, duration, accepted, int(most), flood_shots])
	HitRules.reset()
	weapon.queue_free()
