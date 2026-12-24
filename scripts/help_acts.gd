class_name HelpActs
extends Node
## HelpActs -- helping a teammate: ONE timed act on the host, the same
## mechanism for every kind of help.
##
## A HELP ACT is: who helps (the helper: a standing player, a person or a bot),
## whom (the target: a teammate in reach), what (a Kind, decided on the host
## from the target's state: REVIVE for a downed one; a med kit used on a
## teammate is the next kind, added to _kind_for, _steps_for and _complete
## and nothing else), how long (physics steps counted on the host, from the
## kind's numbers in scripts/down_rules.gd), what cancels it, and what happens
## at the end. The helper starts it by HOLDING the use action with the target
## in reach, and keeps it going by holding on.
## The rules, on the host, every physics step (_host_tick):
##   - a hold names one target (Player.help_wanted_id); a helper has at most
##     one act (acts are keyed by helper), so nobody helps two at once;
##   - an act starts, at zero, when the helper is standing, the target exists,
##     is not the helper and a kind applies (REVIVE: the target is down), the
##     two stand within DownRules.help_reach of each other (flat, feet to feet,
##     the host's positions), and nobody else is helping that target (the
##     first helper keeps him, so two helpers are never faster than one);
##   - it then counts one step per physics step while all of that still holds;
##   - it is CANCELLED, its progress forgotten (a new hold starts again from
##     zero), when the helper lets go or names another target, moves out of
##     reach, goes down, dies or leaves, or the target dies, gets up some other
##     way or leaves. Taking damage does not cancel it (either of them);
##   - at the kind's number of steps it is complete: REVIVE stands the target
##     up where he lies with DownRules.revive_health (Health.host_get_up; his
##     earlier weapon back in hand: Player).
## While a hold is set the helper neither fires nor shoves (Player.may_attack,
## can_shove); he can look, walk (out of reach cancels), jump, reload and
## change weapon. The use action's priority: a downed teammate in reach wins
## over a safe-room door in reach (scripts/main.gd asks candidate_for first).
## Networking: the machine that moves the helper calls want() each physics
## step with the target it would help (the nearest downed teammate in reach
## while the use action is held) or null. On the host that is host_hold() at
## once (the host's own player, the bots); a client sends `_submit_help`,
## carrying nothing but the target's id, only when it changes (reliable,
## ordered). The host checks the sender's own player and decides everything
## else from its own copies, as above; a request naming the sender itself
## counts as letting go. The host tells every machine when an act starts
## (`_receive_start`, with its progress so far) and ends (`_receive_end`,
## completed or not); between the two each machine counts the steps itself,
## for display only. A late joiner is sent every act under way (send_state_to).
## Signals for the art side: help_progress, every physics step of an act on
## every machine (a hand on the shoulder, a bar), with 1.0 when it completes
## and 0.0 when it is cancelled.
## Side effects: sets Player.help_wanted_id, calls Health.host_get_up, sends
## the messages above. It reads no input, mouse or camera: it reads what
## want() is told, which comes from the players' intent variables.
## Scope: one kind (REVIVE). No healing items yet.

## What kind of help an act is. The next kind (a med kit on a teammate) goes here.
enum Kind { REVIVE }

## Every machine, every physics step of an act: how far it has got (0 to 1);
## 1.0 once when it completes, 0.0 once when it is cancelled.
signal help_progress(helper: Player, target: Player, fraction: float)

## Host: what each helper holds the use action on, by helper id: the target's id.
var _holds: Dictionary = {}
## Every machine: the acts under way, by helper id: [kind, target id, steps
## done, steps needed]. The host's are the true ones.
var _acts: Dictionary = {}
## A client: the target its own player last asked the host about, by helper id.
var _sent: Dictionary = {}


## Any machine: the downed teammate `helper` would help with the use action
## now (the nearest within DownRules.help_reach, this machine's positions),
## or null. Only a standing helper helps.
func candidate_for(helper: Player) -> Player:
	if helper == null or not helper.is_standing() or not is_inside_tree():
		return null
	var best: Player = null
	var best_distance: float = DownRules.current().help_reach
	for node: Node in get_tree().get_nodes_in_group("players"):
		var one := node as Player
		if one == null or one == helper or one.is_queued_for_deletion() or _kind_for(helper, one) < 0:
			continue
		var distance: float = flat_distance(helper, one)
		if distance <= best_distance:
			best_distance = distance
			best = one
	return best


## Metres between two players' feet, on the flat.
static func flat_distance(a: Node3D, b: Node3D) -> float:
	var from: Vector3 = a.global_position
	var to: Vector3 = b.global_position
	return Vector2(to.x - from.x, to.z - from.z).length()


## The machine that moves `helper` (its owner, or the host for a bot), every
## physics step: it holds the use action on `target`, or (null) on nobody.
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


## Host: `helper` holds the use action on the player with id `target_id` (0:
## lets go). A hold naming the helper itself is letting go. The act itself is
## judged every physics step (see the header).
func host_hold(helper: Player, target_id: int) -> void:
	if not multiplayer.is_server() or helper == null:
		return
	if target_id == helper.peer_id:
		target_id = 0
	helper.help_wanted_id = target_id
	if target_id == 0:
		_holds.erase(helper.peer_id)
	else:
		_holds[helper.peer_id] = target_id


## The player `helper` is helping now (an act under way), or null.
func target_of(helper: Player) -> Player:
	if helper == null or not _acts.has(helper.peer_id):
		return null
	return _player(int(_acts[helper.peer_id][1]))


## The player helping `target` now, or null.
func helper_of(target: Player) -> Player:
	if target == null:
		return null
	for helper_id: int in _acts:
		if int(_acts[helper_id][1]) == target.peer_id:
			return _player(helper_id)
	return null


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
		if not _still_holds(helper_id, int(_acts[helper_id][1]), int(_acts[helper_id][0])):
			_end(helper_id, false)
	for helper_id: int in _holds.keys():
		var helper: Player = _player(helper_id)
		if helper == null:
			_holds.erase(helper_id)
			continue
		var target: Player = _player(int(_holds[helper_id]))
		if _acts.has(helper_id):
			var act: Array = _acts[helper_id]
			act[2] = int(act[2]) + 1
			if int(act[2]) >= int(act[3]):
				_complete(helper_id, helper, target, int(act[0]))
			else:
				help_progress.emit(helper, target, progress_of(helper))
		elif target != null and helper_of(target) == null:
			var kind: int = _kind_for(helper, target)
			if kind >= 0 and _still_holds(helper_id, target.peer_id, kind):
				_start(helper, target, kind)


## Host: the conditions an act needs, for helper `helper_id` on `target_id`.
func _still_holds(helper_id: int, target_id: int, kind: int) -> bool:
	var helper: Player = _player(helper_id)
	var target: Player = _player(target_id)
	if helper == null or target == null or helper == target:
		return false
	if int(_holds.get(helper_id, 0)) != target_id:
		return false
	if _kind_for(helper, target) != kind:
		return false
	return flat_distance(helper, target) <= DownRules.current().help_reach


## The kind of help `helper` can give `target` now, or -1: REVIVE when the
## helper stands and the target is down.
func _kind_for(helper: Player, target: Player) -> int:
	if helper == null or target == null or not helper.is_standing():
		return -1
	if target.is_down():
		return Kind.REVIVE
	return -1


## Physics steps an act of `kind` takes.
func _steps_for(kind: int) -> int:
	match kind:
		Kind.REVIVE:
			return DownRules.current().revive_steps()
	return 1


func _start(helper: Player, target: Player, kind: int) -> void:
	var needed: int = _steps_for(kind)
	_acts[helper.peer_id] = [kind, target.peer_id, 0, needed]
	help_progress.emit(helper, target, 0.0)
	Net.send_ready(self, &"_receive_start", [helper.peer_id, target.peer_id, kind, 0, needed])


## Host: the act of `helper_id` has run its time: its effect, then its end.
func _complete(helper_id: int, helper: Player, target: Player, kind: int) -> void:
	match kind:
		Kind.REVIVE:
			if target != null:
				target.health.host_get_up(DownRules.current().revive_health)
	_end(helper_id, true)
	if helper != null:
		help_progress.emit(helper, target, 1.0)


## Ends the act of `helper_id` (completed or cancelled) here and, on the host,
## everywhere.
func _end(helper_id: int, completed: bool) -> void:
	if not _acts.has(helper_id):
		return
	var target: Player = _player(int(_acts[helper_id][1]))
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
			help_progress.emit(helper, _player(int(act[1])), progress_of(helper))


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


## Runs on the other machines: an act has started (or is under way, for a
## late joiner).
@rpc("authority", "call_remote", "reliable")
func _receive_start(helper_id: int, target_id: int, kind: int, done: int, needed: int) -> void:
	_acts[helper_id] = [kind, target_id, done, needed]
	var helper: Player = _player(helper_id)
	if helper != null:
		help_progress.emit(helper, _player(target_id), progress_of(helper))


## Runs on the other machines: an act has ended.
@rpc("authority", "call_remote", "reliable")
func _receive_end(helper_id: int, completed: bool) -> void:
	if not _acts.has(helper_id):
		return
	var target: Player = _player(int(_acts[helper_id][1]))
	_acts.erase(helper_id)
	var helper: Player = _player(helper_id)
	if helper != null:
		help_progress.emit(helper, target, 1.0 if completed else 0.0)
