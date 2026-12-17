class_name TestCase
extends RefCounted
## TestCase -- base class for one headless test file.
##
## Purpose: a test file in res://tests/ named test_*.gd extends this, and puts
## its checks in run(). tests/test_runner.gd finds and runs them.
## Side effects: a test adds nodes under `root` (a fresh Node3D the runner
## creates for it and frees afterwards). Tests write no files.

## Scene node this test may add children to. Freed by the runner after run().
var root: Node3D
var passed: int = 0
var failed: int = 0
var failures: Array[String] = []


## Override. May use `await`.
func run() -> void:
	pass


## Records one check. `what` should say what was expected.
func check(condition: bool, what: String) -> void:
	if condition:
		passed += 1
	else:
		failed += 1
		failures.append(what)
		print("    FAIL: ", what)


## Waits for `count` physics steps (1/60 s each by default).
func physics_frames(count: int) -> void:
	for i in count:
		await root.get_tree().physics_frame


## A flat, solid floor on the world layer, `size` metres square, top at y = 0.
func add_floor(size: float = 60.0) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(size, 1.0, size)
	shape.shape = box
	body.add_child(shape)
	body.position = Vector3(0.0, -0.5, 0.0)
	root.add_child(body)
	return body


## A player that ignores the keyboard, standing at `at`.
func add_player(at: Vector3 = Vector3.ZERO) -> Player:
	var player: Player = (load("res://scenes/player.tscn") as PackedScene).instantiate()
	player.reads_input = false
	player.position = at
	root.add_child(player)
	return player
