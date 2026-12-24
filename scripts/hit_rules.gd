class_name HitRules
extends RefCounted
## HitRules -- what the host checks about a client's claimed hit, in one place.
##
## Purpose: a client says "my shot hit that". The host never takes figures from
## it; it checks WHO sent it (a living player with a weapon, who may attack
## now: not down without the pistol in hand, not helping a teammate up), HOW
## FAST that player has been shooting (a downed player's pistol at its slower
## rate), whether that player HAD A ROUND for it (the host's
## own count, scripts/player.gd), and works the damage out from that player's
## own weapon data. Barricades and zombies both go through here, so they share
## ONE bucket per sender: a player fires one gun, and alternating targets must
## not double the allowed rate. The distance check differs per target and stays
## with the target (it needs the target's shape).
## Shots and hits: a client's gun shot reaches the host first as a shot
## message (Player._submit_fired, which carries nothing), paid here with one
## whole shot from the sender's bucket (spend_shot) and one round of the host's count; the
## shot's hits, which follow it on the same ordered channel, are then paid
## from that shot (at most its pellets: pay_for_hit). A hit with no shot left
## to pay for it is a shot of its own, paid the same way, so a client that
## leaves out the shot message gains nothing. A blade's hits have no rounds
## and pay one pellet's share each (spend_token), as before. While a client's
## player waits for its owner to apply a restock (Player.awaits_restock), its
## hits are refused: they were sent for the rounds before it.
## Side effects: keeps the buckets in a static dictionary (host only, one entry
## per sending machine). It reads no input, mouse or camera, so VR is unaffected.
## Scope: bullets and blades.

## A client's shots are paid from a balance kept in shots (a pellet is that
## gun's 1/pellets of a shot: a whole shot's pellets at once), refilled at the
## rate of the gun in hand (one shot per fire interval). Shots, not pellets,
## so a change of weapon leaves the balance worth the same: no reset (which
## would let a burst through) and no shortfall (a pistol shot must not leave
## too little for a whole shotgun blast). The bucket holds one shot plus this
## many extra shots,
## which absorbs network jitter but lets a flood through only that far. Why
## one and a half: messages that come up to J late and then up to J early
## bring two shots 2J closer than the fire interval T, and a bucket that was
## full drops to its capacity less 2J/T shots; it must still hold one shot.
## The rifle (T = 0.1 s) with J = 50 ms needs at least one spare shot exactly,
## which float rounding can miss; half a shot more leaves 25 ms each way to
## spare. A faster refill would not help: a bucket at the top throws its
## refill away, so only capacity covers bunching. A flood at 1.5 times the
## rate is first refused at its sixth shot (a third of a second for the rifle).
## First guess, cheap to change.
const BURST_EXTRA_SHOTS: float = 1.5
## Metres a client's player may be further than the weapon's range, because
## the host's copy of it lags the real one by a few network updates.
const RANGE_SLACK: float = 3.0
## The smallest fire interval (seconds) the token rate is computed from, so a
## weapon with a zero or tiny interval cannot divide by it.
const MIN_FIRE_INTERVAL: float = 0.001
## Milliseconds in one second: the bucket's clock is in ms, the rate per s.
const MSEC_PER_SEC: float = 1000.0
## A balance this little short of the price still pays (in shots): float noise
## from dividing by the pellets must not refuse what whole pellets allowed.
const SHOT_EPSILON: float = 1e-6

## [shots left, time of the last hit in milliseconds], per sending machine.
static var _buckets: Dictionary = {}


## The living player node of machine `sender` that has a weapon, or null.
## Id 0 is a local call, not a message, and id 1 is the host, whose own shots
## never come this way: both give null.
static func shooter_of(tree: SceneTree, sender: int) -> Player:
	if sender <= 1:
		return null
	for node: Node in tree.get_nodes_in_group("players"):
		var one := node as Player
		if one != null and one.peer_id == sender and not one.is_queued_for_deletion():
			return one if one.is_alive() and one.weapon.data != null else null
	return null


## Takes one pellet's share of a shot (1 / the gun's pellets) from `sender`'s
## bucket; false when it holds less.
static func spend_token(sender: int, data: WeaponData, now_msec: int) -> bool:
	return _spend(sender, data, now_msec, 1.0)


## Takes one whole shot (all its pellets) from `sender`'s bucket at once;
## false, taking nothing, when it holds less. `interval_scale` slows the
## refill (a downed player's pistol: DownRules.fire_interval_scale), so a
## client firing faster than its slowed gun allows is refused past the burst.
static func spend_shot(sender: int, data: WeaponData, now_msec: int, interval_scale: float = 1.0) -> bool:
	return _spend(sender, data, now_msec, maxf(float(data.pellets), 1.0), interval_scale)


## Host: pays for one hit of `shooter` (a client's player, judged by the
## weapon in its hand). Nothing when the shooter may not attack now (down
## without the pistol in hand, or helping a teammate up: Player.may_attack),
## nor while the host waits for its owner to apply a restock (the hit was
## sent before it: Player.awaits_restock).
## A blade: one pellet's share. A gun: a pellet of the shot it
## last fired (Player.host_pay_hit), or else a shot of its own (a round of the
## host's count and a whole shot). False when it cannot be paid for.
static func pay_for_hit(shooter: Player, now_msec: int) -> bool:
	if not shooter.may_attack() or shooter.awaits_restock():
		return false
	var data: WeaponData = shooter.weapon.data
	if data.melee:
		return spend_token(shooter.peer_id, data, now_msec)
	return shooter.host_pay_hit(now_msec)


static func _spend(sender: int, data: WeaponData, now_msec: int, cost: float, interval_scale: float = 1.0) -> bool:
	# Kept in SHOTS, not pellets, so a change of weapon (another pellet
	# count) leaves the balance meaning the same: one shot is one shot of
	# whichever gun is in hand, and `cost` pellets are cost / pellets of it.
	var pellets: float = maxf(float(data.pellets), 1.0)
	var capacity: float = 1.0 + BURST_EXTRA_SHOTS
	var rate: float = 1.0 / maxf(data.fire_interval * maxf(interval_scale, 1.0), MIN_FIRE_INTERVAL)
	var bucket: Array = _buckets.get(sender, [capacity, now_msec])
	var shots: float = minf(capacity, float(bucket[0]) + rate * maxf(float(now_msec - int(bucket[1])), 0.0) / MSEC_PER_SEC)
	var price: float = cost / pellets
	var paid: bool = shots >= price - SHOT_EPSILON
	if paid:
		shots -= price
	_buckets[sender] = [shots, now_msec]
	return paid


## Forgets every bucket (tests; a new session).
static func reset() -> void:
	_buckets.clear()
