class_name NetDriver
extends Node
## NetDriver -- shared helpers for the two halves of the network test.
##
## Purpose: tests/net/host_driver.gd and client_driver.gd extend this. Each is
## added under the scene root by `--driver=` (see scripts/boot.gd) and plays
## one side of a real two-process game, checking what it sees.
## Side effects: prints results to standard output and quits the program with
## exit status 0 (every check passed) or 1. Writes no files.

## Shown at the start of every line, so the two processes can be told apart.
var label: String = "net"
var passed: int = 0
var failed: int = 0


func say(text: String) -> void:
	print("[", label, "] ", text)


## Records one check.
func check(condition: bool, what: String) -> void:
	if condition:
		passed += 1
		say("ok    " + what)
	else:
		failed += 1
		say("FAIL  " + what)


## Waits until `condition` returns true or `timeout` seconds pass. Returns
## whether it became true.
func wait_until(condition: Callable, timeout: float) -> bool:
	var deadline: int = Time.get_ticks_msec() + int(timeout * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if condition.call():
			return true
		await get_tree().physics_frame
	return bool(condition.call())


func wait_seconds(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


## Host only, inside an RPC handler: true when the message came from the one
## client this two-process test expects (exactly one peer is connected and it
## is the sender). Anything else, or a call on a client, is not to be believed.
func from_the_client() -> bool:
	if not multiplayer.has_multiplayer_peer() or not multiplayer.is_server():
		return false
	var peers: PackedInt32Array = multiplayer.get_peers()
	return peers.size() == 1 and multiplayer.get_remote_sender_id() == peers[0]


## The level scene once it is loaded, else null.
func level() -> Node:
	var scene: Node = get_tree().current_scene
	if scene != null and scene.has_method("all_players"):
		return scene
	return null


## Prints the totals and quits with the matching exit status.
func finish() -> void:
	var ok: bool = failed == 0 and passed > 0
	say("%d passed, %d failed -> %s" % [passed, failed, "PASS" if ok else "FAIL"])
	get_tree().quit(0 if ok else 1)
