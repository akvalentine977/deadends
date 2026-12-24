class_name Weapon
extends Node3D
## Weapon -- fires a gun described by a WeaponData resource.
##
## Purpose: tracks ammunition, fire rate and reloading, and resolves each shot
## as an instant ray ("hitscan": the bullet has no travel time) from this node's
## position along its forward direction.
## Side effects: calls Health.request_damage() on whatever the ray hits (the
## host then applies it), and emits signals. It reads no input itself: the
## owner (player or bot) calls try_fire() and start_reload(), so the same code
## serves both. Ammunition is counted on the shooter's own machine, which shows
## it at once; for a client's player the HOST's copy of this node is the true
## count (scripts/player.gd, "the host's count"): the host spends a round
## there with host_spend_round() and reloads it with start_reload(true), and
## the owner's machine is corrected with set_rounds().
## Starting rounds: a full magazine and starting_spare(), which is the data
## file's starting_reserve as the difficulty level in play scales it (the
## pistol's endless on hard and below); with no level named, the file's own.
## The data file is never changed. restock() is a safe room's partial refill.
## Reloading: a whole-magazine reload (the pistol) takes WeaponData.reload_time
## and fills the magazine at its end. With WeaponData.reload_one_at_a_time (a
## shotgun's tube) it loads ONE round every reload_time until the magazine is
## full or the reserve is empty; if it began with an empty magazine, the first
## round is followed by a chamber step (chamber_time) in which nothing fires.
## Pulling the trigger during such a reload, with at least one round loaded and
## not in the chamber step, CANCELS it and fires at once (when the cooldown
## allows). reload_started and reload_finished come once each per reload, in
## every case (the HUD's "Reloading" text relies on that pair).
## Melee: with WeaponData.melee the trigger swings instead (try_fire): no
## rounds, no ray, no shot_fired. The swing asks the host to hurt the nearest
## zombies in reach in front (see WeaponData.melee) and emits swung.
## Carried, not in hand: a Player has two of these and uses one at a time. The
## one put away is told holster() (a reload under way is dropped, nothing
## loaded), and the one taken out ready_in() (it cannot fire for that long).
## Fire rate: an automatic gun carries the part of a physics step left over
## when its cooldown ran out into the next one, so a held trigger fires at the
## data file's rate on average (0.1 s is 6 steps, 0.08 s alternates 5 and 4).
## The carry is never more than one step and lasts one step: a gun not fired
## in the step its cooldown ran out keeps none (whatever it fired before), so
## a first shot after a pause is one shot. Single-shot guns and blades keep a
## whole number of steps between shots. `interval_scale` (set by the owner:
## 2.0 for a downed player) stretches every gun shot's interval.
## Melee timing: WeaponData.hit_delay holds a swing's damage back, counted in
## physics steps from the frame after the swing's (hit_delay_steps() frames
## after it, whichever of the owner and this node takes its step first); swung
## is still emitted when the swing STARTS (see _swing). A Player owner who may
## no longer attack when the delay ends (down, helping) lands nothing.
## Scope: no recoil here (the owner's view does that, scripts/gun_view.gd), no
## projectile weapons, no sound yet.

## Physics layers a shot can hit: world (layer 1), zombies (layer 3) and
## barricades (layer 4), as a bit mask: 0b1101. Players (layer 2) are not hit.
const HIT_MASK: int = 0b1101
## Layers that stop a blade on its way to a zombie: world and barricades.
const MELEE_BLOCK_MASK: int = 0b1001
## Metres above a zombie's feet that a swing is measured to (its chest).
const MELEE_AIM_HEIGHT: float = 1.0
## A cooldown this close to zero (seconds) is zero: float noise from adding up
## steps must not cost a whole step.
const COOLDOWN_EPSILON: float = 1e-6

## Emitted for every pellet: where it started, where it ended, and what it hit
## (null for a miss). Used for the shot's network message and tests.
signal shot_fired(from: Vector3, to: Vector3, hit: Object)
## Emitted once per shot of a gun (never for a swing), after its round is
## spent and BEFORE its pellets: a client's player tells the host here, so
## that message goes ahead of the shot's hit requests on the same channel.
signal fired
## Emitted when the magazine or reserve count changes.
signal ammo_changed(in_magazine: int, in_reserve: int)
## `duration` is the whole reload for a magazine swap, and the seconds one
## round takes for a one-at-a-time reload.
signal reload_started(duration: float)
signal reload_finished
## One-at-a-time reload only: the next round's loading begins (the first one
## right after reload_started, later ones when the previous round, and the
## chamber step if any, is done). It lands `duration` seconds later: round_loaded.
signal round_loading(duration: float)
## One-at-a-time reload only: a round went into the magazine (in_magazine and
## ammo_changed are already updated). Emitted before reload_finished when it was
## the last one.
signal round_loaded(in_magazine: int)
## One-at-a-time reload that began with an empty magazine: the pump that
## chambers the first round begins, and takes `duration` seconds.
signal chambering(duration: float)
## Emitted when the trigger is pulled on an empty magazine and no reload can
## start (nothing in reserve): the "click" of an empty gun. At most once per
## fire interval, so a trigger held or buffered for a moment is not a burst.
signal dry_fired
## A melee weapon was swung; `hits` is how many zombies it reached (0: a miss).
signal swung(hits: int)

@export var data: WeaponData

## What the data file's fire_interval is multiplied by (the owner sets it:
## Player, 2.0 while down by DownRules). 1.0: the data file's rate.
var interval_scale: float = 1.0
var in_magazine: int = 0
var in_reserve: int = 0
var is_reloading: bool = false

## Seconds until the next shot is allowed.
var _cooldown: float = 0.0
## Physics steps left before a swing's damage is requested, 0 when none is
## waiting (see WeaponData.hit_delay), and the physics frame the swing began
## in, which counts for none of them.
var _hit_steps_left: int = 0
var _swing_frame: int = -1
## Seconds left in the current reload step (a whole reload, one round, or the
## chamber step).
var _reload_left: float = 0.0
## One-at-a-time reload: it began with an empty magazine, so the first round is
## followed by a chamber step; and that step is running now.
var _chamber_pending: bool = false
var _chambering: bool = false
## Bodies a shot must pass through, normally the shooter itself.
var _excluded: Array[RID] = []
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	if data == null:
		push_error("Weapon has no WeaponData assigned")
		return
	in_magazine = data.magazine_size
	in_reserve = starting_spare()
	ammo_changed.emit(in_magazine, in_reserve)


## The spare rounds this weapon starts with on the difficulty level in play:
## the data file's starting_reserve scaled by the level, or -1 (endless) for
## the pistol on a level whose pistol never runs out (DifficultyData.starting_spare).
## With no level named, the data file's own number.
func starting_spare() -> int:
	return Difficulties.current().starting_spare(data)


## Stops shots from hitting `body` (the shooter's own collision body).
func exclude_body(body: CollisionObject3D) -> void:
	_excluded.append(body.get_rid())


func _physics_process(delta: float) -> void:
	if _cooldown > 0.0:
		_cooldown -= delta
		if absf(_cooldown) < COOLDOWN_EPSILON:
			_cooldown = 0.0
	elif _cooldown < 0.0:
		# The step the carried remainder was for has passed without a shot
		# (the owner, this node's parent, tries before this node's step): it
		# is gone.
		_cooldown = 0.0
	if _hit_steps_left > 0 and Engine.get_physics_frames() != _swing_frame:
		# Counted from the frame after the swing's, whichever of the owner
		# and this node takes its step first in that frame.
		_hit_steps_left -= 1
		if _hit_steps_left == 0:
			_land_swing()
	if is_reloading:
		_reload_left -= delta
		if _reload_left <= 0.0:
			if data.reload_one_at_a_time:
				_finish_step()
			else:
				_finish_reload()


## True when a shot would go off right now (a one-at-a-time reload with a round
## loaded, outside its chamber step, counts as ready: the shot cancels it).
func can_fire() -> bool:
	if data != null and data.melee:
		return _cooldown <= 0.0
	return data != null and _cooldown <= 0.0 and in_magazine > 0 \
			and (not is_reloading or can_interrupt_reload())


## True while a reload can be cancelled by firing: one round at a time, at
## least one round loaded, and not in the chamber step.
func can_interrupt_reload() -> bool:
	return data != null and is_reloading and data.reload_one_at_a_time \
			and in_magazine > 0 and not _chambering


## Fires one shot if allowed. Returns true if a shot went off. With an empty
## magazine it starts a reload instead and returns false; if no reload can start
## (reserve empty) it emits dry_fired and returns false. During a one-at-a-time
## reload that can be interrupted (can_interrupt_reload) the reload is cancelled
## first (reload_finished), and the shot goes off if the cooldown allows.
func try_fire() -> bool:
	if data == null:
		return false
	if data.melee:
		if _cooldown > 0.0:
			return false
		_cooldown = data.fire_interval
		var steps: int = hit_delay_steps()
		if steps <= 0:
			swung.emit(_swing())
			return true
		# The blade is still on its way: tell the view now, hurt the zombies
		# that are in reach when the delay ends.
		_hit_steps_left = steps
		_swing_frame = Engine.get_physics_frames()
		swung.emit(melee_targets().size())
		return true
	if is_reloading:
		if not can_interrupt_reload():
			return false
		_end_reload()
	if _cooldown > 0.0:
		return false
	if in_magazine <= 0:
		if not start_reload():
			dry_fired.emit()
			# Pace the click like a shot, so a held trigger is not one click per frame.
			_cooldown = data.fire_interval
		return false
	in_magazine -= 1
	_cooldown = data.fire_interval * interval_scale + _carried_step()
	ammo_changed.emit(in_magazine, in_reserve)
	fired.emit()
	for i in data.pellets:
		_fire_pellet()
	return true


## Begins a reload if there is room in the magazine and rounds in reserve. A
## pump gun does not start one while its action is still cycling after a shot
## (the cooldown): the caller may ask again, as the player's held reload key does.
## `ignore_action` true (the host, for a client's request) skips that one
## wait: the host's copy is never cycled by the client's shots, and a change
## of weapon's wait there runs late by the message's delay.
func start_reload(ignore_action: bool = false) -> bool:
	if data == null or is_reloading or data.melee:
		return false
	if in_magazine >= data.magazine_size or in_reserve == 0:
		return false
	if data.reload_one_at_a_time and _cooldown > 0.0 and not ignore_action:
		return false
	is_reloading = true
	_reload_left = data.reload_time
	_chamber_pending = data.reload_one_at_a_time and in_magazine <= 0
	_chambering = false
	reload_started.emit(data.reload_time)
	if data.reload_one_at_a_time:
		round_loading.emit(data.reload_time)
	return true


func _finish_reload() -> void:
	is_reloading = false
	var wanted: int = data.magazine_size - in_magazine
	# A reserve below zero never runs out (see WeaponData.starting_reserve).
	var moved: int = wanted if in_reserve < 0 else mini(wanted, in_reserve)
	in_magazine += moved
	if in_reserve > 0:
		in_reserve -= moved
	ammo_changed.emit(in_magazine, in_reserve)
	reload_finished.emit()


## One-at-a-time reload: the current step (a round or the chamber step) is done.
func _finish_step() -> void:
	if _chambering:
		_chambering = false
		if _reload_is_complete():
			_end_reload()
		else:
			_next_round()
		return
	in_magazine += 1
	# A reserve below zero never runs out (see WeaponData.starting_reserve).
	if in_reserve > 0:
		in_reserve -= 1
	ammo_changed.emit(in_magazine, in_reserve)
	round_loaded.emit(in_magazine)
	if not is_reloading:
		# A listener cancelled the reload (or refilled) in reaction: nothing more to do.
		return
	if _chamber_pending:
		_chamber_pending = false
		_chambering = true
		_reload_left += data.chamber_time
		chambering.emit(data.chamber_time)
	elif _reload_is_complete():
		_end_reload()
	else:
		_next_round()


## The magazine is full or there is nothing left to put in it.
func _reload_is_complete() -> bool:
	return in_magazine >= data.magazine_size or in_reserve == 0


## Starts the next round's step. The step's length is added to what is left of
## the last one (zero or a little below), so the loop keeps its rhythm.
func _next_round() -> void:
	_reload_left += data.reload_time
	round_loading.emit(data.reload_time)


## Ends the reload (finished or cancelled by a shot) and announces it, once.
func _end_reload() -> void:
	is_reloading = false
	_chambering = false
	_chamber_pending = false
	reload_finished.emit()


## Put away: a reload under way is dropped (reload_finished comes, and no
## round of an unfinished step is loaded).
func holster() -> void:
	_hit_steps_left = 0
	if is_reloading:
		_end_reload()


## Taken out: no shot for the next `seconds`, at least.
func ready_in(seconds: float) -> void:
	_cooldown = maxf(_cooldown, seconds)


## A reload under way stops where it is: nothing more is loaded, and
## reload_finished comes (nothing if none is under way).
func drop_reload() -> void:
	if is_reloading:
		_end_reload()


## Sets both counts at once (the host's correction on the owner's machine, a
## place taken over from a bot on the host). Emits ammo_changed when either
## changed. Returns whether either changed.
func set_rounds(magazine: int, reserve: int) -> bool:
	if magazine == in_magazine and reserve == in_reserve:
		return false
	in_magazine = magazine
	in_reserve = reserve
	ammo_changed.emit(in_magazine, in_reserve)
	return true


## Host, on its copy of a client's weapon: the client says it fired a shot.
## The reload under way, if any, first has every step that is due within
## `slack` seconds completed now (the client's reload began earlier than the
## host's, by however much sooner its reload request arrived than this
## message: see Player.RELOAD_SLACK_STEPS). Then the same rules as try_fire,
## without the ray or the cooldown (the host's fire-rate bucket judges the
## rate): a one-round-at-a-time reload with a round loaded and not in its
## chamber step is cancelled by the shot; any other reload refuses it; an
## empty magazine refuses it. Spends one round (a shotgun shell is one round,
## whatever its pellets) and returns true, or changes nothing it was not
## allowed to and returns false. A melee weapon has no rounds: false.
func host_spend_round(slack: float) -> bool:
	if data == null or data.melee:
		return false
	# Every step ends after at least one physics step, so this ends; the
	# guard only bounds it against a reload time of zero.
	var guard: int = data.magazine_size + 2
	while is_reloading and _reload_left <= slack + COOLDOWN_EPSILON and guard > 0:
		guard -= 1
		if data.reload_one_at_a_time:
			_finish_step()
		else:
			_finish_reload()
	if is_reloading:
		if not can_interrupt_reload():
			return false
		_end_reload()
	if in_magazine <= 0:
		return false
	in_magazine -= 1
	ammo_changed.emit(in_magazine, in_reserve)
	return true


## Back to a full magazine and the starting spare rounds (starting_spare(): the
## level's), for a new round.
func refill() -> void:
	restock(1.0)


## A safe room's restock (and, with `fraction` 1.0, the full refill of a new
## round): `fraction` of the rounds missing from a full magazine and the
## level's starting spare is given back, the magazine first
## (DifficultyData.restocked). A reload under way ends either way.
func restock(fraction: float) -> void:
	if data == null:
		return
	var was_reloading: bool = is_reloading
	is_reloading = false
	_chambering = false
	_chamber_pending = false
	_cooldown = 0.0
	_hit_steps_left = 0
	if fraction >= 1.0:
		in_magazine = data.magazine_size
		in_reserve = starting_spare()
	else:
		var counts: Vector2i = Difficulties.current().restocked(data, in_magazine, in_reserve, fraction)
		in_magazine = counts.x
		in_reserve = counts.y
	ammo_changed.emit(in_magazine, in_reserve)
	if was_reloading:
		reload_finished.emit()


## The zombies a swing made now would reach, nearest first, at most
## WeaponData.pellets of them: alive, within max_range of this node (measured
## to the chest), within melee_half_angle of forward, and with no wall,
## barricade or closed safe-room door between.
func melee_targets() -> Array[Node3D]:
	var found: Array[Node3D] = []
	if data == null or not is_inside_tree():
		return found
	var origin: Vector3 = global_position
	var forward: Vector3 = -global_transform.basis.z
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	var ranked: Array = []
	for node: Node in get_tree().get_nodes_in_group("zombies"):
		var zombie := node as Node3D
		var health: Health = Health.find_on(zombie)
		if zombie == null or health == null or health.is_dead:
			continue
		var chest: Vector3 = zombie.global_position + Vector3.UP * MELEE_AIM_HEIGHT
		var reach: Vector3 = chest - origin
		var distance: float = reach.length()
		if distance > data.max_range:
			continue
		if distance > 0.01 and forward.angle_to(reach) > deg_to_rad(data.melee_half_angle):
			continue
		if SafeRoom.any_blocks(get_tree(), origin, chest):
			continue
		var query := PhysicsRayQueryParameters3D.create(origin, chest, MELEE_BLOCK_MASK, _excluded)
		if not space.intersect_ray(query).is_empty():
			continue
		ranked.append([distance, zombie])
	ranked.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	for entry: Array in ranked.slice(0, maxi(data.pellets, 1)):
		found.append(entry[1] as Node3D)
	return found


## Physics steps between the start of a swing and its damage: WeaponData.hit_delay
## rounded up to whole steps (0: at once).
func hit_delay_steps() -> int:
	if data == null or data.hit_delay <= 0.0:
		return 0
	return ceili(data.hit_delay * Engine.physics_ticks_per_second - COOLDOWN_EPSILON)


## The delay of a swing is over: hurts whoever is in reach now, unless the
## owner has died meanwhile, or is a Player who may no longer attack
## (Player.may_attack: he went down with the blade in hand, or started
## helping a teammate up). (Holstering, refill() and leaving the tree clear
## the wait before it gets here.)
func _land_swing() -> void:
	var owner_health: Health = Health.find_on(owner) if owner != null else null
	if owner_health != null and owner_health.is_dead:
		return
	var holder := owner as Player
	if holder != null and not holder.may_attack():
		return
	_swing()


func _exit_tree() -> void:
	_hit_steps_left = 0


## What an automatic gun's next cooldown is shortened by: the part of the last
## step that was left over when the cooldown ran out, never more than one step
## (a gun that sat idle has none to give). Zero for single-shot guns.
func _carried_step() -> float:
	if not data.automatic or data.melee or _cooldown >= 0.0:
		return 0.0
	return maxf(_cooldown, -1.0 / Engine.physics_ticks_per_second)


## One swing: asks for melee damage on every zombie in reach. Returns how many.
func _swing() -> int:
	var targets: Array[Node3D] = melee_targets()
	for zombie: Node3D in targets:
		Health.find_on(zombie).request_damage(data.damage, owner, Health.KIND_MELEE)
	return targets.size()


## Casts one ray forward (with random spread) and damages what it hits.
func _fire_pellet() -> void:
	var origin: Vector3 = global_position
	var direction: Vector3 = _spread_direction()
	var target: Vector3 = origin + direction * data.max_range
	var query := PhysicsRayQueryParameters3D.create(origin, target, HIT_MASK, _excluded)
	var result: Dictionary = get_world_3d().direct_space_state.intersect_ray(query)
	if result.is_empty():
		shot_fired.emit(origin, target, null)
		return
	var collider: Object = result["collider"]
	var health: Health = Health.find_on(collider as Node)
	if health != null:
		health.request_damage(data.damage, owner)
	shot_fired.emit(origin, result["position"], collider)


## Forward direction, tilted by a random angle inside the spread cone.
func _spread_direction() -> Vector3:
	var forward: Vector3 = -global_transform.basis.z
	if data.spread_degrees <= 0.0:
		return forward
	var angle: float = deg_to_rad(data.spread_degrees) * sqrt(_rng.randf())
	var around: float = _rng.randf() * TAU
	var right: Vector3 = global_transform.basis.x
	var tilted: Vector3 = forward.rotated(right, angle)
	return tilted.rotated(forward, around).normalized()
