extends Node
## DevBench -- development aid: the asset bench, every model wrapper at real size.
##
## Purpose: lets the owner judge a new model in the game, at real scale, next to
## a 1.8 m person-sized box. scripts/boot.gd adds this node under the scene root
## only when the game is started with `--bench` (and `--solo`) after a bare `--`:
##     godot --path . -- --solo --bench
## `--bench` also selects the old single room. Once that room is built, the
## bench stands every scene found in scenes/models/ in a row on the floor, 2.5 m
## apart, along the X axis, each with a floating label of its file name and its
## size, beside a grey 1.8 m x 0.5 m x 0.5 m reference box labelled "1.8 m".
## The scenes are found by listing the directory, so a new wrapper scene needs
## no code change to appear. Each one is turned 35 degrees about Y, so a front
## view and a side view are both visible from where the player stands.
## A model whose origin is not at its feet (a gun held by its grip) would sink
## into the floor: it is raised until its lowest point is 1 m above the floor,
## and the label says so.
## A wrapper's own collision is kept on purpose: the couch carries one static
## box so that it can become a solid prop, and walking into it on the bench is
## how its size is judged. That is only safe because the bench is a development
## aid that runs alone: it refuses to build unless the session is solo
## (Net.mode == Net.Mode.SOLO), so it is never part of a networked game, where a
## prop must be placed identically on every machine.
## Side effects: removes the room's crates (a clear backdrop), adds one node "AssetBench" under the level (nothing else is
## changed except the following), sets the spawner's max_alive to 0 (no zombies),
## and moves the local player 6 m south of the row's middle, facing it (north).
## Writes no files; sends no messages. Without `--bench` this script is never
## loaded, so the normal game is untouched.
## Scope: one build per run, as soon as the level has made the local player.

## Directory searched for wrapper scenes.
const MODELS_DIR: String = "res://scenes/models"
## Distance between two things in the row, in metres.
const SPACING: float = 2.5
## How far south of the row the player stands.
const PLAYER_DISTANCE: float = 6.0
## Height of the reference box, and its width and depth.
const REFERENCE_HEIGHT: float = 1.8
const REFERENCE_WIDTH: float = 0.5
## Turn of every model about Y, in degrees.
const MODEL_TURN: float = 35.0
## Models reaching further below their origin than this are raised, and then
## their lowest point is this high above the floor.
const SUNK_LIMIT: float = 0.05
const RAISED_TO: float = 1.0

## The node holding the bench, once built. Group "asset_bench" marks it.
var bench: Node3D = null
var _built: bool = false


func _process(_delta: float) -> void:
	if _built:
		return
	var level: Node = get_tree().current_scene
	# The level creates the local player last in its _ready: wait for it.
	if level == null or level.get("spawner") == null or level.get("player") == null:
		return
	_built = true
	build(level as Node3D)


## Builds the bench in `level` (the room, with its player and spawner).
func build(level: Node3D) -> void:
	_built = true
	if Net.mode != Net.Mode.SOLO:
		push_warning("bench: refused, it runs only in a solo session")
		return
	var spawner: ZombieSpawner = level.get("spawner") as ZombieSpawner
	if spawner != null:
		spawner.max_alive = 0
	bench = Node3D.new()
	bench.name = "AssetBench"
	bench.add_to_group("asset_bench")
	level.add_child(bench)

	# A clear backdrop: the room's crates would stand behind the row.
	for crate: Node in level.find_children("Crate*", "StaticBody3D", false, false):
		crate.queue_free()

	var scenes: Array[String] = scene_files()
	var count: int = scenes.size() + 1
	var left: float = -float(count - 1) * SPACING / 2.0
	_add_reference_box(Vector3(left, 0.0, 0.0))
	for index: int in scenes.size():
		_add_model(scenes[index], Vector3(left + float(index + 1) * SPACING, 0.0, 0.0))

	var player: Player = level.get("player") as Player
	if player != null:
		player.position = Vector3(0.0, 0.0, PLAYER_DISTANCE)
		player.rotation.y = 0.0
		player.head.rotation.x = 0.0
	print("bench: ", scenes.size(), " model scenes: ", scenes)


## The file names (not paths) of every .tscn in MODELS_DIR, sorted. An exported
## game lists them with a ".remap" suffix, which is dropped.
func scene_files() -> Array[String]:
	var result: Array[String] = []
	for file: String in DirAccess.get_files_at(MODELS_DIR):
		var name: String = file.trim_suffix(".remap")
		if name.ends_with(".tscn") and not result.has(name):
			result.append(name)
	result.sort()
	return result


func _add_reference_box(at: Vector3) -> void:
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.6, 0.6, 0.62)
	var box := BoxMesh.new()
	box.size = Vector3(REFERENCE_WIDTH, REFERENCE_HEIGHT, REFERENCE_WIDTH)
	box.material = material
	var mesh := MeshInstance3D.new()
	mesh.name = "Reference"
	mesh.mesh = box
	mesh.position = at + Vector3(0.0, REFERENCE_HEIGHT / 2.0, 0.0)
	bench.add_child(mesh)
	_add_label("1.8 m", at + Vector3(0.0, REFERENCE_HEIGHT + 0.3, 0.0))


func _add_model(file: String, at: Vector3) -> void:
	var scene: PackedScene = load("%s/%s" % [MODELS_DIR, file]) as PackedScene
	if scene == null:
		push_warning("bench: could not load %s" % file)
		return
	var holder := Node3D.new()
	holder.name = file.get_basename()
	bench.add_child(holder)
	# Kept on purpose: a wrapper's own collision (the couch's box) stays, so a solid
	# prop can be walked into. Safe because the bench only runs solo (see build).
	var model: Node3D = scene.instantiate() as Node3D
	holder.add_child(model)
	holder.position = at
	# Measured before the turn, so the size shown is the model's own.
	var bounds: AABB = _bounds_of(holder)
	model.rotation_degrees.y = MODEL_TURN
	var note: String = ""
	if bounds.position.y < -SUNK_LIMIT:
		holder.position.y = RAISED_TO - bounds.position.y
		note = "\n(raised to 1 m)"
	_add_label("%s\n%.2f x %.2f x %.2f m%s" % [file, bounds.size.x, bounds.size.y, bounds.size.z, note],
		at + Vector3(0.0, maxf(bounds.end.y + holder.position.y, 0.0) + 0.3, 0.0))


## The box round every mesh under `node`, in `node`'s own space (its origin is
## where the wrapper's origin is). `node` must be in
## the tree.
func _bounds_of(node: Node3D) -> AABB:
	var result := AABB()
	var first: bool = true
	var inverse: Transform3D = node.global_transform.affine_inverse()
	for mesh: Node in node.find_children("*", "MeshInstance3D", true, false):
		var one: MeshInstance3D = mesh as MeshInstance3D
		var box: AABB = inverse * one.global_transform * one.get_aabb()
		result = box if first else result.merge(box)
		first = false
	return result


func _add_label(text: String, at: Vector3) -> void:
	var label := Label3D.new()
	label.name = "Label"
	label.text = text
	label.font_size = 64
	label.pixel_size = 0.004
	label.outline_size = 16
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.modulate = Color(1.0, 1.0, 0.7)
	label.outline_modulate = Color(0.0, 0.0, 0.0)
	label.position = at
	label.no_depth_test = true
	label.shaded = false
	label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	bench.add_child(label)
