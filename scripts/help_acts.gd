class_name HelpActs
extends Node
## HelpActs -- helping a teammate: ONE timed act on the host, the same
## mechanism for every kind of help.
##
## A HELP ACT is: who helps (the helper: a standing player, a person or a bot),
## whom (the target: a teammate in reach, or for a med kit the helper
## himself), what (a Kind, decided on the host from its own copies: REVIVE
## for a downed teammate; HEAL, a med kit, for a standing hurt one the helper
## faces, or for the helper himself), how long (physics steps counted on the
## host: the revive's from scripts/down_rules.gd, a kit's from the level's
## kit_heal_seconds), what cancels it, and what happens at the end. The
## helper starts it by HOLDING the use action with the target in reach, and
## keeps it going by holding on.
## The rules, on the host, every physics step (_host_tick):
##   - a hold names one target (Player.help_wanted_id; the helper's own id
##     for a self-heal); a helper has at most one act (acts are keyed by
##     helper), so nobody helps two at once and one kit is never used twice
##     at once;
##   - an act starts, at zero, when the helper is standing, the target exists,
##     a kind applies (_kind_for), the two stand within DownRules.help_reach
##     of each other (flat, feet to feet, the host's positions), and nobody
##     else is helping that target (the first helper keeps him, so two
##     helpers are never faster than one). REVIVE: the target (another) is
##     down. HEAL: the helper carries a med kit ON THE HOST
##     (Player.med_kits), no downed teammate, no pickup he may take and no
##     safe-room door is in his reach (they come first in the use action), and either the target is
##     a standing teammate below full health within HEAL_FACING_HALF_ANGLE of
##     where the helper faces, or the target is the helper himself, below
##     full health, with no such teammate in reach (can_heal_self);
##   - it then counts one step per physics step while all of that still holds;
##   - it is CANCELLED, its progress forgotten (a new hold starts again from
##     zero), when the helper lets go or names another target (at once, in
##     host_hold, even when a fresh hold follows before the next step), moves out of
##     reach, goes down, dies or leaves, or the target dies, gets up some other
##     way, goes down (a heal; the hold then means the revive), reaches full
##     health some other way (a heal) or leaves; a heal also when the helper
##     turns away from the teammate, or when a downed teammate or a door
##     comes into his reach (the use action then means that); any act when
##     the section completes or the run is over (acts_allowed, set by the
##     level), after which none starts. Taking damage
##     does not cancel it (either of them);
##   - at the kind's number of steps it is complete: REVIVE stands the target
##     up where he lies with DownRules.revive_health (Health.host_get_up; his
##     earlier weapon back in hand: Player), free; HEAL spends the helper's
##     kit (only here: nothing is spent before the hold completes, and
##     letting go costs nothing) and gives the target the level's
##     kit_heal_amount (Health.heal, capped at full). A kit does not stand a
##     downed player up.
## While a hold is set the helper neither fires nor shoves (Player.may_attack,
## can_shove); he can look, walk (out of reach cancels), jump, reload and
## change weapon. The use action's order (scripts/main.gd use_choice): a
## downed teammate in reach (the nearest nobody else is helping:
## candidate_for), a pickup he may take (scripts/pickups.gd), a safe-room
## door in reach, a faced hurt teammate (a kit), oneself (a kit).
## TAKING A PICKUP is the third kind, PICKUP, of the same act (same table,
## same one-act-per-player rule, same start, end and progress messages): the
## "target" is a pickup's id instead of a player's, and the hold names no
## target at all: a TAKE hold (host_hold_take; a client's `_submit_take`
## carries nothing). The host picks the pickup from its own copy of the
## player (Pickups.choice_for: the nearest he reaches, faces and may take,
## leaving out a single item someone else is taking), only when no downed
## teammate is in his reach; it counts the level's pickup_steps while he
## stands, still reaches, faces and may take that pickup and no downed
## teammate comes into reach; letting go, naming a player instead, or any of
## those failing cancels it (progress forgotten); at the end
## Pickups.host_take gives it (refused, spending nothing, if it would give
## nothing). A take hold does not stop the player firing (help_wanted_id
## stays 0).
## Networking: the machine that moves the helper calls want() each physics
## step with the target it would help (use_choice's, while the use action is
## held) or null. On the host that is host_hold() at once (the host's own
## player, the bots); a client sends `_submit_help`, carrying nothing but
## the target's id (its own id for a self-heal), only when it changes
## (reliable, ordered). The host checks the sender's own player and decides
## everything else from its own copies, as above: no request heals without a
## kit the host knows of, from out of reach, by more than the kit's amount,
## or twice with one kit. The host tells every machine when an act starts
## (`_receive_start`, with its kind and progress so far) and ends
## (`_receive_end`, completed or not); between the two each machine counts
## the steps itself, for display only. A late joiner is sent every act under
## way (send_state_to). Who carries a kit is told to its owner only
## (Player._receive_med_kits).
## Signals for the art side: help_progress, every physics step of an act on
## every machine (a hand on the shoulder, a bar), with 1.0 when it completes
## and 0.0 when it is cancelled (its target null for a PICKUP act);
## heal_completed when a kit's heal completes.
## Side effects: sets Player.help_wanted_id, calls Health.host_get_up and
## Health.heal, spends a Player's med kit, calls Pickups.host_take, sends the
## messages above. It reads no input, mouse or camera: it reads what want()
## and want_take() are told, which comes from the players' intent variables.
## Scope: three kinds (REVIVE, HEAL, PICKUP).

## What kind of act it is.
enum Kind { REVIVE, HEAL, PICKUP }

## Every machine, every physics step of an act: how far it has got (0 to 1);
## 1.0 once when it completes, 0.0 once when it is cancelled.
signal help_progress(helper: Player, target: Player, fraction: float)
## Every machine: a med kit's heal has completed (`target` is `helper` for a
## self-heal). For the art side: the kit used, the bandage, a sound.
signal heal_completed(helper: Player, target: Player)

## A helper heals a teammate only while facing him: the teammate's feet
## within this many degrees, either side, of where the helper's body faces
## (the host's copy of it). First guess, cheap to change.
const HEAL_FACING_HALF_ANGLE: float = 45.0
## A teammate nearer than this (metres, flat) counts as faced whatever the
## angle: one standing on the helper's feet.
const FACING_MIN_DISTANCE: float = 0.01

## Set by the level: whether a safe room's door is in reach of a player now
## (true makes the door the use action, above a kit). Empty: never.
var door_in_reach: Callable = Callable()
## Set by the level: whether help acts may run at all now (false once the
## section is complete or the run is over: an act under way then ends,
## cancelled, and none starts, so nothing is spent or healed after the
## end). Empty: always.
var acts_allowed: Callable = Callable()
## Set by the level: the pickups lying in the street (null: none, as in a
## test without a level).
var pickups: Pickups = null

## Host: what each helper holds the use action on, by helper id: the target's id.
var _holds: Dictionary = {}
## Host: the helpers holding the use action to take a pickup, by helper id.
var _takes: Dictionary = {}
## Every machine: the acts under way, by helper id: [kind, target id (a
## pickup's id for PICKUP), steps done, steps needed]. The host's are the
## true ones.
var _acts: Dictionary = {}
## A client: what its own player last asked the host about, by helper id: a
## target's id, or SENT_TAKE.
var _sent: Dictionary = {}
## In _sent: a take hold was sent (no player has this id: ids are 32-bit).
const SENT_TAKE: int = -(1 << 40)


## Any machine: the downed teammate `helper` would help with the use action
## now (the nearest within DownRules.help_reach, this machine's positions),
## or null. Only a standing helper helps. Kit or no kit, this is the revive.
## One that somebody else is helping up already is passed over for one that
## nobody is (a second helper would wait for nothing: one act per target);
## with only such ones in reach, the nearest of them (the HUD then says who
## is helping him, and the use action still means him, not a kit or a door).
func candidate_for(helper: Player) -> Player:
	if helper == null or not helper.is_standing() or not is_inside_tree():
		return null
	var best: Player = null
	var best_distance: float = DownRules.current().help_reach
	var taken: Player = null
	var taken_distance: float = best_distance
	for node: Node in get_tree().get_nodes_in_group("players"):
		var one := node as Player
		if one == null or one == helper or one.is_queued_for_deletion() or not one.is_down():
			continue
		var distance: float = flat_distance(helper, one)
		var other: Player = helper_of(one)
		if other != null and other != helper:
			if distance <= taken_distance:
				taken_distance = distance
				taken = one
		elif distance <= best_distance:
			best_distance = distance
			best = one
	return best if best != null else taken


## Any machine: the teammate `helper` would heal with a med kit by holding
## the use action now, or null: the helper stands and carries a kit, no
## downed teammate, no pickup he may take and no door is in reach (they come first), and the
## teammate is the nearest that stands, is hurt (below full health), is
## within DownRules.help_reach and is faced (HEAL_FACING_HALF_ANGLE). This
## machine's copies: on a client, its own player's kits as the host told it.
func heal_candidate_for(helper: Player) -> Player:
	if not _may_use_kit(helper):
		return null
	var best: Player = null
	var best_distance: float = DownRules.current().help_reach
	for node: Node in get_tree().get_nodes_in_group("players"):
		var one := node as Player
		if one == null or one == helper or one.is_queued_for_deletion() or not _heals(helper, one):
			continue
		var distance: float = flat_distance(helper, one)
		if distance <= best_distance:
			best_distance = distance
			best = one
	return best


## Any machine: true when holding the use action would make `helper` heal
## himself with a med kit now: he stands, carries one, is hurt, and nothing
## above it in the use action's order is in reach (a downed teammate, a
## pickup he may take, a door, a faced hurt teammate).
func can_heal_self(helper: Player) -> bool:
	return _may_use_kit(helper) and _hurt(helper) and heal_candidate_for(helper) == null


## True when `helper` may use a kit at all now: standing, carrying one, and
## neither a downed teammate, nor a pickup he may take, nor a door in reach.
func _may_use_kit(helper: Player) -> bool:
	if helper == null or not helper.is_standing() or helper.med_kits <= 0 or not is_inside_tree():
		return false
	if candidate_for(helper) != null or pickup_for(helper) >= 0:
		return false
	return not (door_in_reach.is_valid() and bool(door_in_reach.call(helper)))


## Any machine: the pickup `helper` would take by holding the use action now
## (Pickups.choice_for, leaving out a single item someone else is taking),
## or -1: none, nothing lying, no downed teammate in reach first, standing,
## and acts allowed.
func pickup_for(helper: Player) -> int:
	if pickups == null or helper == null or not helper.is_standing() or not is_inside_tree():
		return -1
	if acts_allowed.is_valid() and not bool(acts_allowed.call()):
		return -1
	if candidate_for(helper) != null:
		return -1
	return pickups.choice_for(helper, _busy_pickups(helper))


## The single-item pickups (kits) someone other than `helper` is taking now.
func _busy_pickups(helper: Player) -> Array:
	var busy: Array = []
	for helper_id: int in _acts:
		var act: Array = _acts[helper_id]
		if int(act[0]) == Kind.PICKUP and helper_id != helper.peer_id and Pickups.is_single(pickups.kind_of(int(act[1]))):
			busy.append(int(act[1]))
	return busy


## True when `target` is a standing, hurt teammate within reach whom `helper` faces.
func _heals(helper: Player, target: Player) -> bool:
	if target == helper or not target.is_standing() or not _hurt(target):
		return false
	if flat_distance(helper, target) > DownRules.current().help_reach:
		return false
	return faces(helper, target)


static func _hurt(one: Player) -> bool:
	return one.health.health < one.health.max_health


## True when `target`'s feet are within HEAL_FACING_HALF_ANGLE of where
## `helper`'s body faces, on the flat (this machine's copies).
static func faces(helper: Player, target: Player) -> bool:
	var forward: Vector3 = -helper.global_transform.basis.z
	var to: Vector3 = target.global_position - helper.global_position
	var flat_forward := Vector2(forward.x, forward.z)
	var flat_to := Vector2(to.x, to.z)
	if flat_to.length() < FACING_MIN_DISTANCE:
		return true
	return absf(flat_forward.angle_to(flat_to)) <= deg_to_rad(HEAL_FACING_HALF_ANGLE)


## Metres between two players' feet, on the flat.
static func flat_distance(a: Node3D, b: Node3D) -> float:
	var from: Vector3 = a.global_position
	var to: Vector3 = b.global_position
	return Vector2(to.x - from.x, to.z - from.z).length()


## The machine that moves `helper` (its owner, or the host for a bot), every
## physics step: it holds the use action on `target` (the helper himself for
## a self-heal), or (null) on nobody.
func want(helper: Player, target: Player) -> void:
	if helper == null:
		return
	var id: int = target.peer_id if target != null else 0
	if multiplayer.is_server():
		host_hold(helper, id)
		return
	helper.help_wanted_id = id
	if int(_sent.get(helper.peer_id, 0)) != id:
		_sent[helper.peer_id] = id
		_submit_help.rpc_id(1, id)


## The machine that moves `helper`, every physics step: it holds the use
## action to take a pickup (which one is the host's to work out). Letting go
## is want(helper, null).
func want_take(helper: Player) -> void:
	if helper == null:
		return
	if multiplayer.is_server():
		host_hold_take(helper)
		return
	helper.help_wanted_id = 0
	if int(_sent.get(helper.peer_id, 0)) != SENT_TAKE:
		_sent[helper.peer_id] = SENT_TAKE
		_submit_take.rpc_id(1)


## Host: `helper` holds the use action on the player with id `target_id` (0:
## lets go). A hold naming the helper itself is a hold to heal himself with a
## med kit (nothing comes of it unless he may: can_heal_self). The act
## itself is judged every physics step (see the header); but letting go, or
## naming another target, ends an act under way AT ONCE, so that a release
## and a fresh hold arriving together (between two host steps) still start
## again from zero. A repeated hold on the same target changes nothing. It
## ends a take hold (and a PICKUP act) too.
func host_hold(helper: Player, target_id: int) -> void:
	if not multiplayer.is_server() or helper == null:
		return
	helper.help_wanted_id = target_id
	_takes.erase(helper.peer_id)
	if _acts.has(helper.peer_id) and (int(_acts[helper.peer_id][0]) == Kind.PICKUP or int(_acts[helper.peer_id][1]) != target_id):
		_end(helper.peer_id, false)
	if target_id == 0:
		_holds.erase(helper.peer_id)
	else:
		_holds[helper.peer_id] = target_id


## Host: `helper` holds the use action to take a pickup. Any other hold, and
## an act that is not a PICKUP, ends at once; a repeated take hold changes
## nothing (a PICKUP act under way goes on).
func host_hold_take(helper: Player) -> void:
	if not multiplayer.is_server() or helper == null:
		return
	helper.help_wanted_id = 0
	_holds.erase(helper.peer_id)
	if _acts.has(helper.peer_id) and int(_acts[helper.peer_id][0]) != Kind.PICKUP:
		_end(helper.peer_id, false)
	_takes[helper.peer_id] = true


## The player `helper` is helping now (an act under way), or null (also for
## a PICKUP act: its target is a pickup).
func target_of(helper: Player) -> Player:
	if helper == null or not _acts.has(helper.peer_id) or int(_acts[helper.peer_id][0]) == Kind.PICKUP:
		return null
	return _player(int(_acts[helper.peer_id][1]))


## The pickup `helper` is taking now (a PICKUP act under way), or -1.
func pickup_of(helper: Player) -> int:
	if helper == null or not _acts.has(helper.peer_id) or int(_acts[helper.peer_id][0]) != Kind.PICKUP:
		return -1
	return int(_acts[helper.peer_id][1])


## The player helping `target` now, or null.
func helper_of(target: Player) -> Player:
	if target == null:
		return null
	for helper_id: int in _acts:
		if int(_acts[helper_id][0]) != Kind.PICKUP and int(_acts[helper_id][1]) == target.peer_id:
			return _player(helper_id)
	return null


## The Kind of the act `helper` is doing, or -1 when none.
func kind_of(helper: Player) -> int:
	return int(_acts[helper.peer_id][0]) if helper != null and _acts.has(helper.peer_id) else -1


## How far the act `helper` is doing has got, 0 to 1, or -1 when none.
func progress_of(helper: Player) -> float:
	if helper == null or not _acts.has(helper.peer_id):
		return -1.0
	var act: Array = _acts[helper.peer_id]
	return float(act[2]) / maxf(float(act[3]), 1.0)


## Steps done of the act `helper` is doing (-1 when none). Tests read it.
func steps_of(helper: Player) -> int:
	return int(_acts[helper.peer_id][2]) if helper != null and _acts.has(helper.peer_id) else -1


## Host: every hold and act forgotten (a new round, a new section), on every
## machine.
func reset() -> void:
	if not multiplayer.is_server():
		return
	for helper_id: int in _acts.keys():
		_end(helper_id, false)
	for helper_id: int in _holds:
		var helper: Player = _player(helper_id)
		if helper != null:
			helper.help_wanted_id = 0
	_holds.clear()
	_takes.clear()


## Host: tells machine `peer` (joining) every act under way.
func send_state_to(peer: int) -> void:
	if not multiplayer.is_server():
		return
	for helper_id: int in _acts:
		var act: Array = _acts[helper_id]
		_receive_start.rpc_id(peer, helper_id, int(act[1]), int(act[0]), int(act[2]), int(act[3]))


func _physics_process(_delta: float) -> void:
	if multiplayer.is_server():
		_host_tick()
	else:
		_mirror_tick()


## Host, one physics step: cancels what no longer holds, advances the rest,
## completes what is done, starts what may start.
func _host_tick() -> void:
	for helper_id: int in _acts.keys():
		var kind_now: int = int(_acts[helper_id][0])
		var holds: bool = _still_takes(helper_id, int(_acts[helper_id][1])) if kind_now == Kind.PICKUP else _still_holds(helper_id, int(_acts[helper_id][1]), kind_now)
		if not holds:
			_end(helper_id, false)
	for helper_id: int in _holds.keys():
		var helper: Player = _player(helper_id)
		if helper == null:
			_holds.erase(helper_id)
			continue
		var target: Player = _player(int(_holds[helper_id]))
		if _acts.has(helper_id):
			_advance(helper_id, helper, target)
		elif target != null and helper_of(target) == null:
			var kind: int = _kind_for(helper, target)
			if kind >= 0 and _still_holds(helper_id, target.peer_id, kind):
				_start(helper, target.peer_id, kind)
	for helper_id: int in _takes.keys():
		var helper: Player = _player(helper_id)
		if helper == null:
			_takes.erase(helper_id)
			continue
		if _acts.has(helper_id):
			_advance(helper_id, helper, null)
		else:
			var id: int = pickup_for(helper)
			if id >= 0:
				_start(helper, id, Kind.PICKUP)


## Host: one more step of the act of `helper_id`; completes it at its end.
func _advance(helper_id: int, helper: Player, target: Player) -> void:
	var act: Array = _acts[helper_id]
	act[2] = int(act[2]) + 1
	if int(act[2]) >= int(act[3]):
		_complete(helper_id, helper, target, int(act[0]))
	else:
		help_progress.emit(helper, target, progress_of(helper))


## Host: the conditions an act needs, for helper `helper_id` on `target_id`.
func _still_holds(helper_id: int, target_id: int, kind: int) -> bool:
	var helper: Player = _player(helper_id)
	var target: Player = _player(target_id)
	if helper == null or target == null:
		return false
	if int(_holds.get(helper_id, 0)) != target_id:
		return false
	if _kind_for(helper, target) != kind:
		return false
	return flat_distance(helper, target) <= DownRules.current().help_reach


## Host: the conditions a PICKUP act needs, for helper `helper_id` on pickup
## `id`: he still holds to take, acts are allowed, no downed teammate is in
## his reach, and he still reaches, faces and may take it.
func _still_takes(helper_id: int, id: int) -> bool:
	var helper: Player = _player(helper_id)
	if helper == null or pickups == null or not _takes.has(helper_id):
		return false
	if acts_allowed.is_valid() and not bool(acts_allowed.call()):
		return false
	if candidate_for(helper) != null:
		return false
	return pickups.may_take_now(helper, id)


## The kind of help `helper` can give `target` now, or -1: REVIVE when the
## helper stands and the target (another) is down; HEAL when the helper may
## use a med kit on him (heal_candidate_for's rules for one teammate: he
## stands, is hurt, in reach and faced) or, `target` being the helper,
## on himself (can_heal_self). The host's copies decide.
func _kind_for(helper: Player, target: Player) -> int:
	if helper == null or target == null or not helper.is_standing():
		return -1
	if acts_allowed.is_valid() and not bool(acts_allowed.call()):
		return -1
	if target == helper:
		return Kind.HEAL if can_heal_self(helper) else -1
	if target.is_down():
		return Kind.REVIVE
	if _may_use_kit(helper) and _heals(helper, target):
		return Kind.HEAL
	return -1


## Physics steps an act of `kind` takes.
func _steps_for(kind: int) -> int:
	match kind:
		Kind.REVIVE:
			return DownRules.current().revive_steps()
		Kind.HEAL:
			return Difficulties.current().kit_heal_steps()
		Kind.PICKUP:
			return Difficulties.current().pickup_steps()
	return 1


## Host: starts an act of `kind` by `helper` on `target_id` (a player's id,
## or a pickup's for PICKUP).
func _start(helper: Player, target_id: int, kind: int) -> void:
	var needed: int = _steps_for(kind)
	_acts[helper.peer_id] = [kind, target_id, 0, needed]
	help_progress.emit(helper, _target_player(kind, target_id), 0.0)
	Net.send_ready(self, &"_receive_start", [helper.peer_id, target_id, kind, 0, needed])


## Host: the act of `helper_id` has run its time: its effect, then its end.
func _complete(helper_id: int, helper: Player, target: Player, kind: int) -> void:
	var healed: bool = false
	var pickup: int = int(_acts[helper_id][1])
	match kind:
		Kind.REVIVE:
			if target != null:
				target.health.host_get_up(DownRules.current().revive_health)
		Kind.HEAL:
			# The kit is spent here and only here: one kit, one heal.
			if helper != null and target != null and helper.med_kits > 0 and target.is_standing():
				helper.host_set_med_kits(helper.med_kits - 1)
				target.health.heal(Difficulties.current().kit_heal_amount)
				healed = true
		Kind.PICKUP:
			# Taken here and only here (refused, spending nothing, if it
			# would give nothing now).
			if helper != null and pickups != null:
				pickups.host_take(pickup, helper)
	_end(helper_id, true)
	if helper != null:
		help_progress.emit(helper, target, 1.0)
	if healed:
		heal_completed.emit(helper, target)


## The player an act of `kind` on `target_id` is on (null for a PICKUP act).
func _target_player(kind: int, target_id: int) -> Player:
	return null if kind == Kind.PICKUP else _player(target_id)


## Ends the act of `helper_id` (completed or cancelled) here and, on the host,
## everywhere.
func _end(helper_id: int, completed: bool) -> void:
	if not _acts.has(helper_id):
		return
	var target: Player = _target_player(int(_acts[helper_id][0]), int(_acts[helper_id][1]))
	_acts.erase(helper_id)
	if not completed:
		var helper: Player = _player(helper_id)
		if helper != null:
			help_progress.emit(helper, target, 0.0)
	if multiplayer.is_server():
		Net.send_ready(self, &"_receive_end", [helper_id, completed])


## Other machines, one physics step: each act counts on, short of its end
## (only the host ends it).
func _mirror_tick() -> void:
	for helper_id: int in _acts:
		var act: Array = _acts[helper_id]
		act[2] = mini(int(act[2]) + 1, int(act[3]) - 1)
		var helper: Player = _player(helper_id)
		if helper != null:
			help_progress.emit(helper, _target_player(int(act[0]), int(act[1])), progress_of(helper))


## The player node with network id `id`, or null.
func _player(id: int) -> Player:
	if id == 0 or not is_inside_tree():
		return null
	for node: Node in get_tree().get_nodes_in_group("players"):
		var one := node as Player
		if one != null and one.peer_id == id and not one.is_queued_for_deletion():
			return one
	return null


# --- Network ---------------------------------------------------------------

## Runs on the host: a client's own player holds the use action on the player
## with id `target_id` (0: lets go). Carries nothing else; see host_hold.
@rpc("any_peer", "call_remote", "reliable")
func _submit_help(target_id: int) -> void:
	if not multiplayer.is_server():
		return
	var helper: Player = _player(multiplayer.get_remote_sender_id())
	if helper == null or helper.is_bot():
		return
	host_hold(helper, target_id)


## Runs on the host: a client's own player holds the use action to take a
## pickup. Carries nothing: the host works out which from its own copy of
## the player (see host_hold_take); repeating it changes nothing.
@rpc("any_peer", "call_remote", "reliable")
func _submit_take() -> void:
	if not multiplayer.is_server():
		return
	var helper: Player = _player(multiplayer.get_remote_sender_id())
	if helper == null or helper.is_bot():
		return
	host_hold_take(helper)


## Runs on the other machines: an act has started (or is under way, for a
## late joiner).
@rpc("authority", "call_remote", "reliable")
func _receive_start(helper_id: int, target_id: int, kind: int, done: int, needed: int) -> void:
	_acts[helper_id] = [kind, target_id, done, needed]
	var helper: Player = _player(helper_id)
	if helper != null:
		help_progress.emit(helper, _target_player(kind, target_id), progress_of(helper))


## Runs on the other machines: an act has ended.
@rpc("authority", "call_remote", "reliable")
func _receive_end(helper_id: int, completed: bool) -> void:
	if not _acts.has(helper_id):
		return
	var kind: int = int(_acts[helper_id][0])
	var target: Player = _target_player(kind, int(_acts[helper_id][1]))
	_acts.erase(helper_id)
	var helper: Player = _player(helper_id)
	if helper != null:
		help_progress.emit(helper, target, 1.0 if completed else 0.0)
		if completed and kind == Kind.HEAL:
			heal_completed.emit(helper, target)
