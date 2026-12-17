class_name HitRules
extends RefCounted
## HitRules -- what the host checks about a client's claimed hit, in one place.
##
## Purpose: a client says "my shot hit that". The host never takes figures from
## it; it checks WHO sent it (a living player with a weapon), HOW FAST that
## player has been shooting, and works the damage out from that player's own
## weapon data. Barricades and zombies both go through here, so they share ONE
## bucket per sender: a player fires one gun, and alternating targets must not
## double the allowed rate. The distance check differs per target and stays
## with the target (it needs the target's shape).
## Side effects: keeps the buckets in a static dictionary (host only, one entry
## per sending machine). It reads no input, mouse or camera, so VR is unaffected.
## Scope: bullets only; pellets are one token each, so a shotgun may send
## several hits in one frame.

## A client's hits are paid for with tokens: one per pellet, refilled at the
## weapon's own rate (pellets per fire interval). The bucket holds one shot's
## pellets plus this many extra shots, which absorbs network jitter (two shots
## sent apart can arrive together) but lets a flood through only that far.
const BURST_EXTRA_SHOTS: float = 1.0
## Metres a client's player may be further than the weapon's range, because
## the host's copy of it lags the real one by a few network updates.
const RANGE_SLACK: float = 3.0
## The smallest fire interval (seconds) the token rate is computed from, so a
## weapon with a zero or tiny interval cannot divide by it.
const MIN_FIRE_INTERVAL: float = 0.001
## Milliseconds in one second: the bucket's clock is in ms, the rate per s.
const MSEC_PER_SEC: float = 1000.0

## [tokens left, time of the last hit in milliseconds], per sending machine.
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


## Takes one token from `sender`'s bucket; false when it is empty.
static func spend_token(sender: int, data: WeaponData, now_msec: int) -> bool:
	var pellets: float = maxf(float(data.pellets), 1.0)
	var capacity: float = pellets * (1.0 + BURST_EXTRA_SHOTS)
	var rate: float = pellets / maxf(data.fire_interval, MIN_FIRE_INTERVAL)
	var bucket: Array = _buckets.get(sender, [capacity, now_msec])
	var tokens: float = minf(capacity, float(bucket[0]) + rate * maxf(float(now_msec - int(bucket[1])), 0.0) / MSEC_PER_SEC)
	var paid: bool = tokens >= 1.0
	if paid:
		tokens -= 1.0
	_buckets[sender] = [tokens, now_msec]
	return paid


## Forgets every bucket (tests; a new session).
static func reset() -> void:
	_buckets.clear()
