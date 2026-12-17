class_name Health
extends Node
## Health -- hit points for anything that can be hurt (player, zombie, later
## barricades).
##
## Purpose: the single place damage is applied. Anything damageable has a child
## node NAMED "Health" carrying this script; weapons and zombie attacks find it
## with Health.find_on().
## Networking: only the host changes hit points. apply_damage() is the host's
## own call (zombie attacks, tests). request_damage() is for a hit a player
## made on its own screen: on the host it applies at once, on any other machine
## it asks the host. After every change the host sends the new value to the
## other machines, which then emit the same signals locally.
## Side effects: changes its own values, emits signals, and sends those network
## messages. It never frees or moves its parent; the parent reacts to `died`.
## Damage kinds: every hit carries a kind (KIND_BULLET, KIND_MELEE, ...). An
## empty `accepts` list takes every kind; a non-empty one takes only those
## kinds, so a barricade can later ignore bullets and need fire or an explosion.
## Scope: no armour, and players cannot hurt players.

## Largest single hit a client may ask for. A request above it is ignored.
const MAX_REQUEST: float = 1000.0

## Damage kinds. A caller that names none is a bullet.
const KIND_BULLET: StringName = &"bullet"
const KIND_MELEE: StringName = &"melee"

## Emitted after health drops. `source` is the node that caused it, or null
## (always null on machines other than the host).
signal damaged(amount: float, source: Node)
## Emitted once, when health first reaches zero.
signal died(source: Node)
## Emitted whenever the value changes, for the HUD.
signal health_changed(current: float, maximum: float)
## Emitted when reset() brings a dead owner back.
signal revived

@export var max_health: float = 100.0
## The damage kinds that hurt this owner. Empty: all of them.
@export var accepts: Array[StringName] = []

var health: float = 0.0
var is_dead: bool = false
## Clients only, optional: called with the amount instead of messaging this
## node's copy on the host. The zombie spawner sets it on its zombies, because
## a zombie may already be gone on the host when a hit on it arrives, and a
## message for a node that no longer exists is an error; the spawner is
## always there to take it.
var request_relay: Callable = Callable()


func _ready() -> void:
	health = max_health


## Returns the Health node of `node`, or null if it has none.
static func find_on(node: Node) -> Health:
	if node == null:
		return null
	return node.get_node_or_null("Health") as Health


## Host only: removes `amount` hit points. Does nothing on a client, when
## already dead, when the amount is not positive, or when `accepts` is not
## empty and does not list `kind`. Emits `died` exactly once.
func apply_damage(amount: float, source: Node = null, kind: StringName = KIND_BULLET) -> void:
	if not multiplayer.is_server() or is_dead or amount <= 0.0 or not takes(kind):
		return
	health = maxf(health - amount, 0.0)
	damaged.emit(amount, source)
	health_changed.emit(health, max_health)
	if health <= 0.0:
		is_dead = true
		died.emit(source)
	Net.send_ready(self, &"_receive_state", [health, is_dead])


## True if a hit of this kind hurts (see `accepts`).
func takes(kind: StringName) -> bool:
	return accepts.is_empty() or accepts.has(kind)


## Any machine: a local player's shot hit this. The host applies it; a client
## sends the request to the host and changes nothing itself. With a
## `request_relay` set the request goes through that instead of this node.
## `kind` is used on the host; a client's request always arrives as a bullet.
func request_damage(amount: float, source: Node = null, kind: StringName = KIND_BULLET) -> void:
	if multiplayer.is_server():
		apply_damage(amount, source, kind)
	elif request_relay.is_valid():
		request_relay.call(amount)
	else:
		_request_damage.rpc_id(1, amount)


## Host only: restores hit points up to the maximum. Does nothing when dead.
func heal(amount: float) -> void:
	if not multiplayer.is_server() or is_dead or amount <= 0.0:
		return
	health = minf(health + amount, max_health)
	health_changed.emit(health, max_health)
	Net.send_ready(self, &"_receive_state", [health, is_dead])


## Host only: back to full health and alive, for a new round.
func reset() -> void:
	if not multiplayer.is_server():
		return
	var was_dead: bool = is_dead
	health = max_health
	is_dead = false
	health_changed.emit(health, max_health)
	if was_dead:
		revived.emit()
	Net.send_ready(self, &"_receive_state", [health, is_dead])


## Host only: sends the current values to one machine that has just joined.
func send_state_to(peer: int) -> void:
	if multiplayer.is_server() and peer != multiplayer.get_unique_id():
		_receive_state.rpc_id(peer, health, is_dead)


## Runs on the host when a client reports a hit. Players are never damaged this
## way, so a client can only hurt zombies.
@rpc("any_peer", "call_remote", "reliable")
func _request_damage(amount: float) -> void:
	if not multiplayer.is_server():
		return
	# A node with a relay (a barricade) takes hits only through it, and a zombie
	# only through the spawner (the host's zombies have no relay of their own,
	# so they are named here): there the amount is worked out on the host, and
	# this path would let a client name it.
	if amount <= 0.0 or amount > MAX_REQUEST or get_parent() is Player or get_parent() is Zombie or request_relay.is_valid():
		return
	apply_damage(amount, null)


## Runs on the other machines when the host's value changed.
@rpc("authority", "call_remote", "reliable")
func _receive_state(new_health: float, dead: bool) -> void:
	var old_health: float = health
	var was_dead: bool = is_dead
	health = new_health
	is_dead = dead
	if new_health < old_health:
		damaged.emit(old_health - new_health, null)
	health_changed.emit(health, max_health)
	if dead and not was_dead:
		died.emit(null)
	elif was_dead and not dead:
		revived.emit()
