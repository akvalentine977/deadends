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
## it asks the host. After every change the host sends the new state (hit
## points, dead, down, bleed-out left, protection left) to the other
## machines, which then emit the same signals locally; a late joiner is sent
## it too (send_state_to).
## Going down (an owner given `down_rules`: the players): at zero hit points
## the owner goes DOWN instead of dying: `is_down`, still not dead, with a
## bleed-out of DownRules.bleed_out_seconds counted in physics steps on the
## host (`bleed_steps_left`). Every hit while down takes the fixed slice
## DownRules.hit_slice_seconds off it, whatever its damage. When it runs out
## the owner is dead, exactly as a death without the rule (died, once). A
## player can go down again after being helped up, with no limit. The host
## ends it early by host_get_up() (helped up: scripts/help_acts.gd) or kill()
## (the direct way to dead, used when a run fails and when a dead place is
## taken over). Other machines count the bleed-out down for display only and
## take the host's number with every message. An owner without rules (a
## zombie, a barricade) dies at zero as always.
## Protection (players): helped up (host_get_up, however it came about) the
## owner takes no damage of any kind for DownRules.protect_steps() physics
## steps, the step of getting up counted, decided on the host (apply_damage
## does nothing; a zombie may still swing). It simply runs out
## (protection_changed false); death, a new round (reset) and the host
## putting the place down (host_go_down) clear it, and a place taken over
## keeps what was left (host_protect). The steps left travel with the rest of
## the state, a late joiner's too; other machines count them down from the
## host's number. No client message can set it (_receive_state is the
## host's message only).
## Side effects: changes its own values, emits signals, and sends those network
## messages. It never frees or moves its parent; the parent reacts to `died`,
## `went_down` and `got_up`.
## Damage kinds: every hit carries a kind (KIND_BULLET, KIND_MELEE, ...). An
## empty `accepts` list takes every kind; a non-empty one takes only those
## kinds, so a barricade can later ignore bullets and need fire or an explosion.
## Scope: no armour, and players cannot hurt players.

## Largest single hit a client may ask for. A request above it is ignored.
const MAX_REQUEST: float = 1000.0

## Damage kinds. A caller that names none is a bullet.
const KIND_BULLET: StringName = &"bullet"
const KIND_MELEE: StringName = &"melee"

## Emitted after health drops, and after a hit while down. `source` is the
## node that caused it, or null (always null on machines other than the host).
signal damaged(amount: float, source: Node)
## Emitted once, when the owner is dead (at zero hit points, or bled out).
signal died(source: Node)
## Emitted whenever the value changes, for the HUD.
signal health_changed(current: float, maximum: float)
## Emitted when reset() brings a dead owner back.
signal revived
## Emitted once each time the owner goes down (owners with down_rules only).
signal went_down
## Emitted when a downed owner is up again (helped up, or reset()).
signal got_up
## Emitted when the protection after being helped up starts (true) and ends
## (false), on every machine.
signal protection_changed(protected: bool)

@export var max_health: float = 100.0
## The damage kinds that hurt this owner. Empty: all of them.
@export var accepts: Array[StringName] = []
## The rules of going down, or null: dies at zero hit points. Players set it.
var down_rules: DownRules = null

var health: float = 0.0
var is_dead: bool = false
## True while the owner is down (alive, at zero hit points, bleeding out).
var is_down: bool = false
## Physics steps of bleed-out left while down (0 otherwise). The host's is the
## true count; other machines count down from the host's last message.
var bleed_steps_left: int = 0
## The physics frame (Engine.get_physics_frames) from which the owner is no
## longer protected, or 0 when not protected. The host's is the true one;
## other machines set theirs from the steps left in the host's last message.
var _protected_until: int = 0
## Clients only, optional: called with the amount instead of messaging this
## node's copy on the host. The zombie spawner sets it on its zombies, because
## a zombie may already be gone on the host when a hit on it arrives, and a
## message for a node that no longer exists is an error; the spawner is
## always there to take it.
var request_relay: Callable = Callable()


func _ready() -> void:
	health = max_health
	set_physics_process(false)


## Returns the Health node of `node`, or null if it has none.
static func find_on(node: Node) -> Health:
	if node == null:
		return null
	return node.get_node_or_null("Health") as Health


## Host only: removes `amount` hit points. Does nothing on a client, when
## already dead, when the amount is not positive, or when `accepts` is not
## empty and does not list `kind`. At zero: down (with down_rules), else dead
## (`died` exactly once). While down: a slice off the bleed-out instead.
func apply_damage(amount: float, source: Node = null, kind: StringName = KIND_BULLET) -> void:
	if not multiplayer.is_server() or is_dead or amount <= 0.0 or not takes(kind):
		return
	if is_protected():
		# Just helped up: nothing of any kind lands (zombies may still swing).
		return
	if is_down:
		bleed_steps_left = maxi(bleed_steps_left - down_rules.hit_slice_steps(), 0)
		damaged.emit(amount, source)
		if bleed_steps_left <= 0:
			_die(source)
		_send_state()
		return
	health = maxf(health - amount, 0.0)
	damaged.emit(amount, source)
	health_changed.emit(health, max_health)
	if health <= 0.0:
		if down_rules != null:
			_go_down(down_rules.bleed_out_steps())
		else:
			_die(source)
	_send_state()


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


## Host only: restores hit points up to the maximum. Does nothing when dead
## or down (a downed owner is helped up: host_get_up).
func heal(amount: float) -> void:
	if not multiplayer.is_server() or is_dead or is_down or amount <= 0.0:
		return
	health = minf(health + amount, max_health)
	health_changed.emit(health, max_health)
	_send_state()


## Host only: back to full health, alive and standing, for a new round.
func reset() -> void:
	if not multiplayer.is_server():
		return
	var was_dead: bool = is_dead
	var was_down: bool = is_down
	health = max_health
	is_dead = false
	_set_down(false, 0)
	_set_protected(0)
	health_changed.emit(health, max_health)
	if was_dead:
		revived.emit()
	if was_down:
		got_up.emit()
	_send_state()


## Host only: dead at once, from standing or down (the direct way: a failed
## run, a dead place taken over, tests about death). Nothing when dead.
func kill(source: Node = null) -> void:
	if not multiplayer.is_server() or is_dead:
		return
	health = 0.0
	health_changed.emit(health, max_health)
	_die(source)
	_send_state()


## Host only: down at once with `bleed_steps` of bleed-out left (-1: the
## whole of it), from standing (a downed place taken over). Nothing without
## down_rules, when dead, or when already down.
func host_go_down(bleed_steps: int = -1) -> void:
	if not multiplayer.is_server() or down_rules == null or is_dead or is_down:
		return
	health = 0.0
	_set_protected(0)
	health_changed.emit(health, max_health)
	_go_down(bleed_steps if bleed_steps > 0 else down_rules.bleed_out_steps())
	_send_state()


## Host only: a downed owner is up again with `amount` hit points (helped up).
## Nothing unless down.
func host_get_up(amount: float) -> void:
	if not multiplayer.is_server() or not is_down:
		return
	health = clampf(amount, 1.0, max_health)
	_set_down(false, 0)
	health_changed.emit(health, max_health)
	got_up.emit()
	_set_protected(down_rules.protect_steps() if down_rules != null else 0)
	_send_state()


## Host only: protected for `steps` more physics steps (a place taken over
## from a player or bot who was: it keeps what was left). Nothing when dead
## or down, or for no steps.
func host_protect(steps: int) -> void:
	if not multiplayer.is_server() or is_dead or is_down or steps <= 0:
		return
	_set_protected(steps)
	_send_state()


## True while the owner, just helped up, takes no damage (see the header).
func is_protected() -> bool:
	return _protected_until > Engine.get_physics_frames()


## Physics steps of protection left, this one counted (0: none).
func protect_steps_left() -> int:
	return maxi(_protected_until - Engine.get_physics_frames(), 0)


## Seconds of bleed-out left while down (0 otherwise).
func bleed_seconds_left() -> float:
	return float(bleed_steps_left) / Engine.physics_ticks_per_second


## Host only: sends the current values to one machine that has just joined.
func send_state_to(peer: int) -> void:
	if multiplayer.is_server() and peer != multiplayer.get_unique_id():
		_receive_state.rpc_id(peer, health, is_dead, is_down, bleed_steps_left, protect_steps_left())


func _physics_process(_delta: float) -> void:
	if _protected_until > 0 and not is_protected():
		# The protection has run out (on every machine, by its own count;
		# the host then sends the state, so all agree it is over).
		_set_protected(0)
		if multiplayer.is_server():
			_send_state()
	if not is_down:
		if _protected_until == 0:
			set_physics_process(false)
		return
	bleed_steps_left = maxi(bleed_steps_left - 1, 0)
	if bleed_steps_left <= 0 and multiplayer.is_server():
		_die(null)
		_send_state()


func _go_down(bleed_steps: int) -> void:
	_set_down(true, bleed_steps)
	went_down.emit()


func _die(source: Node) -> void:
	_set_down(false, 0)
	_set_protected(0)
	is_dead = true
	died.emit(source)


func _set_down(down: bool, bleed_steps: int) -> void:
	is_down = down
	bleed_steps_left = bleed_steps if down else 0
	set_physics_process(down or _protected_until > 0)


## Protected for `steps` physics steps from this one (0: not protected);
## protection_changed when that changes.
func _set_protected(steps: int) -> void:
	var was: bool = _protected_until > 0
	_protected_until = Engine.get_physics_frames() + steps if steps > 0 else 0
	set_physics_process(is_down or _protected_until > 0)
	if was != (_protected_until > 0):
		protection_changed.emit(_protected_until > 0)


func _send_state() -> void:
	Net.send_ready(self, &"_receive_state", [health, is_dead, is_down, bleed_steps_left, protect_steps_left()])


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
func _receive_state(new_health: float, dead: bool, down: bool = false, bleed_steps: int = 0, protect_steps: int = 0) -> void:
	var old_health: float = health
	var was_dead: bool = is_dead
	var was_down: bool = is_down
	var old_bleed: int = bleed_steps_left
	health = new_health
	is_dead = dead
	_set_down(down and not dead, bleed_steps)
	if new_health < old_health or (was_down and is_down and bleed_steps < old_bleed - 1):
		damaged.emit(maxf(old_health - new_health, 0.0), null)
	health_changed.emit(health, max_health)
	if is_down and not was_down:
		went_down.emit()
	elif was_down and not is_down and not dead:
		got_up.emit()
	if dead and not was_dead:
		died.emit(null)
	elif was_dead and not dead:
		revived.emit()
	_set_protected(protect_steps if not dead and not down else 0)
