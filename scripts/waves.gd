class_name Waves
extends Node
## Waves -- sends the zombies in hordes: a wave, a short break, a bigger wave.
##
## Purpose: paces the game. During a break nothing spawns. When the break ends
## the next wave starts: the spawner is given that wave's number of zombies to
## release, a few a second. When all of them have been released and killed the
## next break begins. Each wave is larger than the last, and larger again for
## every extra player.
## Networking: only the host runs the waves. It tells the other machines the
## wave number, whether a wave is on, and how many zombies are left, so every
## screen shows the same line. Each machine counts the break down by itself.
## Side effects: writes `budget` and `spawn_interval` on its spawner (never
## `max_alive` or `enabled`), emits `wave_changed`, sends those messages.
## Scope: fixed arithmetic, no reading of how the players are doing. A
## "director" that paces by how hard-pressed the players are replaces this
## later; the spawner's `budget` is the handle it will use too.

enum Phase { BREAK, FIGHT }

## Every machine: the wave number, phase, zombies left or break seconds
## changed. status_text() gives the words to show.
signal wave_changed
## Host only: every zombie of wave `finished` is dead and the break has begun.
signal wave_finished(finished: int)

## Seconds before the first wave of a round.
@export var first_break: float = 5.0
## Seconds between the end of one wave and the start of the next.
@export var break_time: float = 8.0
## Zombies in wave 1 with one player.
@export var base_size: int = 10
## Extra zombies in each wave after the first.
@export var growth: int = 6
## Seconds between zombies being released during a wave.
@export var spawn_gap: float = 0.3
## Share of a wave's size added for each player beyond the first.
@export var per_extra_player: float = 0.5

## The spawner this drives. Set before the node enters the scene.
var spawner: ZombieSpawner

## The wave in progress, or the last one finished; 0 before the first.
var number: int = 0
var phase: Phase = Phase.BREAK
## Seconds of break remaining. Counted down on every machine.
var break_left: float = 0.0

## Other machines only: zombies left, as last told by the host.
var _left_from_host: int = 0
var _shown_seconds: int = -1
var _shown_left: int = -1


func _ready() -> void:
	break_left = first_break


## Zombies in wave `wave` (1 or more) for `players` people. Fewer than one
## player counts as one.
func wave_size(wave: int, players: int) -> int:
	var solo: int = base_size + growth * maxi(wave - 1, 0)
	return roundi(solo * (1.0 + per_extra_player * (maxi(players, 1) - 1)))


## Zombies still to be killed before this wave is over; 0 during a break.
func left() -> int:
	if phase != Phase.FIGHT:
		return 0
	if not multiplayer.is_server():
		return _left_from_host
	return maxi(spawner.budget, 0) + spawner.alive_count()


## The line for the HUD: "Wave 1 in 5" during a break, "Wave 3  -  14 left"
## during a wave.
func status_text() -> String:
	if phase == Phase.BREAK:
		return "Wave %d in %d" % [number + 1, ceili(break_left)]
	return "Wave %d  -  %d left" % [number, left()]


## Host only: back to the break before wave 1, for a new round. Stops the
## spawner releasing anything until that wave starts.
func reset() -> void:
	if not multiplayer.is_server():
		return
	number = 0
	phase = Phase.BREAK
	break_left = first_break
	spawner.budget = 0
	_announce()


## Host only: sends the current state to one machine that has just joined.
func send_state_to(peer: int) -> void:
	if multiplayer.is_server() and peer != multiplayer.get_unique_id():
		_receive_state.rpc_id(peer, number, phase, break_left, left())


func _physics_process(delta: float) -> void:
	if phase == Phase.BREAK:
		# Every machine counts the break down; only the host acts on it. With
		# nobody alive (the spawner is switched off) the count stands still.
		if spawner == null or spawner.enabled:
			break_left = maxf(break_left - delta, 0.0)
		if ceili(break_left) != _shown_seconds:
			_shown_seconds = ceili(break_left)
			wave_changed.emit()
	if spawner == null or not multiplayer.is_server():
		return
	if number == 0 and phase == Phase.BREAK and spawner.budget != 0:
		# Nothing is released before the first wave.
		spawner.budget = 0
	if phase == Phase.BREAK:
		if break_left <= 0.0 and spawner.enabled:
			_start_wave()
	else:
		var now_left: int = left()
		if now_left == 0:
			phase = Phase.BREAK
			break_left = break_time
			_announce()
			wave_finished.emit(number)
		elif now_left != _shown_left:
			_announce()


func _start_wave() -> void:
	number += 1
	phase = Phase.FIGHT
	spawner.spawn_interval = spawn_gap
	spawner.budget = wave_size(number, get_tree().get_nodes_in_group("players").size())
	_announce()


## Host: tells this machine's HUD and every other machine what changed.
func _announce() -> void:
	_shown_left = left()
	_shown_seconds = ceili(break_left)
	wave_changed.emit()
	Net.send_ready(self, &"_receive_state", [number, phase, break_left, _shown_left])


@rpc("authority", "call_remote", "reliable")
func _receive_state(new_number: int, new_phase: int, new_break_left: float, new_left: int) -> void:
	number = new_number
	phase = new_phase as Phase
	break_left = new_break_left
	_left_from_host = new_left
	_shown_seconds = ceili(break_left)
	wave_changed.emit()
