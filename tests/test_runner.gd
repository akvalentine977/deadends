extends Node
## Test runner -- runs every res://tests/test_*.gd and exits.
##
## Run it headless from the project directory:
##     godot --headless --path . res://tests/test_runner.tscn
## Add `-- name` to run only test files whose name contains `name`.
## Exit status: 0 when every check passed, 1 otherwise (also 1 when no test
## file was found, so an empty run cannot look like a pass).
## Side effects: prints results to standard output. Writes no files. It runs
## as an ordinary scene so the project's autoloads (GameInput) are present.

const TEST_DIR: String = "res://tests"


func _ready() -> void:
	var only: String = ""
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if args.size() > 0:
		only = args[0]

	var files: Array[String] = []
	for file_name: String in DirAccess.get_files_at(TEST_DIR):
		if file_name.begins_with("test_") and file_name.ends_with(".gd") \
				and file_name != "test_case.gd" and file_name != "test_runner.gd":
			if only == "" or file_name.contains(only):
				files.append(file_name)
	files.sort()

	var total_passed: int = 0
	var total_failed: int = 0
	for file_name: String in files:
		print("== ", file_name)
		var script: GDScript = load(TEST_DIR + "/" + file_name)
		if script == null:
			print("    FAIL: script did not load")
			total_failed += 1
			continue
		var test: TestCase = script.new()
		var test_root := Node3D.new()
		test_root.name = file_name.get_basename()
		add_child(test_root)
		test.root = test_root
		await test.run()
		total_passed += test.passed
		total_failed += test.failed
		print("    ", test.passed, " passed, ", test.failed, " failed")
		test_root.queue_free()
		# Let the freed nodes and their physics bodies go before the next test.
		await get_tree().physics_frame
		await get_tree().physics_frame

	print("TOTAL: ", total_passed, " passed, ", total_failed, " failed, ", files.size(), " files")
	var ok: bool = total_failed == 0 and total_passed > 0 and files.size() > 0
	print("RESULT: ", "PASS" if ok else "FAIL")
	get_tree().quit(0 if ok else 1)
