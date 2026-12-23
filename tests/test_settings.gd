extends TestCase
## Checks Settings.load_join()/save_join(): the defaults with no file, a
## saved join coming back, an unusable saved value falling back to its
## default while the other is kept, other sections of the file surviving a
## save, Menu.set_join_defaults() filling both boxes, and the controls section
## (save_controls()/load_controls()/parse_binding()).
##
## Side effects: writes one throwaway settings file under user:// and deletes
## it again, even when a check failed. The real settings file is never read
## or written: Settings.path is pointed elsewhere for the whole test.


func run() -> void:
	var old_path: String = Settings.path
	Settings.path = "user://test_settings_%d.cfg" % Time.get_ticks_usec()

	# With no file at all, the defaults come back.
	var saved: Dictionary = Settings.load_join()
	check(saved["address"] == "127.0.0.1",
		"load_join() with no file defaults the address to \"127.0.0.1\", got \"%s\"" % saved["address"])
	check(saved["port"] == 24565,
		"load_join() with no file defaults the port to 24565, got %s" % saved["port"])

	# Who the player last was: the first name with no file, a saved one after.
	check(Settings.load_player_slot() == 0, "load_player_slot() with no file gives slot 0, got %d" % Settings.load_player_slot())
	check(Settings.save_player_slot(2) == OK and Settings.load_player_slot() == 2,
		"after save_player_slot(2), load_player_slot() gives 2 (Lynette), got %d" % Settings.load_player_slot())
	check(Settings.save_player_slot(9) == ERR_INVALID_PARAMETER and Settings.load_player_slot() == 2,
		"a slot with no name is refused and what was saved stands, got %d" % Settings.load_player_slot())
	var name_file := ConfigFile.new()
	name_file.load(Settings.path)
	check(name_file.get_value("player", "name", "") == "Lynette", "the file holds the name, not the number: '%s'" % name_file.get_value("player", "name", ""))
	name_file.set_value("player", "name", "Nobody")
	name_file.save(Settings.path)
	check(Settings.load_player_slot() == 0, "a saved name that is not one of the four gives slot 0, got %d" % Settings.load_player_slot())
	Settings.save_player_slot(3)
	var name_menu := Menu.new()
	root.add_child(name_menu)
	await physics_frames(1)
	name_menu.set_player_default(Settings.load_player_slot())
	check(name_menu.chosen_slot() == 3, "Menu.set_player_default() selects the saved name, slot %d expected 3" % name_menu.chosen_slot())
	name_menu.show_slot_choice(PackedInt32Array([1, 3]))
	check(name_menu.slot_buttons[3].has_focus(), "offered the saved name, the joiner's choice starts on it: focus on Jessica=%s" % name_menu.slot_buttons[3].has_focus())
	name_menu.show_slot_choice(PackedInt32Array([1, 2]))
	check(name_menu.slot_buttons[1].has_focus(), "not offered it, the choice starts on the first name offered: focus on Jeff=%s" % name_menu.slot_buttons[1].has_focus())
	name_menu.queue_free()
	await physics_frames(1)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(Settings.path))

	# A saved join comes back.
	var error: Error = Settings.save_join("10.1.2.3", 24600)
	check(error == OK, "save_join(\"10.1.2.3\", 24600) returns OK, got %s" % error_string(error))
	saved = Settings.load_join()
	check(saved["address"] == "10.1.2.3",
		"load_join() after saving gives the saved address, got \"%s\"" % saved["address"])
	check(saved["port"] == 24600,
		"load_join() after saving gives the saved port, got %s" % saved["port"])

	# An unusable saved port loads as the default port, the address is kept.
	var config := ConfigFile.new()
	config.load(Settings.path)
	config.set_value("join", "port", 80)
	config.save(Settings.path)
	saved = Settings.load_join()
	check(saved["port"] == 24565,
		"load_join() with saved port 80 falls back to the default port 24565, got %s" % saved["port"])
	check(saved["address"] == "10.1.2.3",
		"load_join() with saved port 80 keeps the saved address, got \"%s\"" % saved["address"])

	# An empty or whitespace address loads as the default address.
	config = ConfigFile.new()
	config.load(Settings.path)
	config.set_value("join", "address", "   ")
	config.save(Settings.path)
	saved = Settings.load_join()
	check(saved["address"] == "127.0.0.1",
		"load_join() with a whitespace address falls back to \"127.0.0.1\", got \"%s\"" % saved["address"])
	config = ConfigFile.new()
	config.load(Settings.path)
	config.set_value("join", "address", "")
	config.save(Settings.path)
	saved = Settings.load_join()
	check(saved["address"] == "127.0.0.1",
		"load_join() with an empty address falls back to \"127.0.0.1\", got \"%s\"" % saved["address"])

	# A key in another section written before save_join() is still there after.
	config = ConfigFile.new()
	config.load(Settings.path)
	config.set_value("other", "name", "keep me")
	config.save(Settings.path)
	error = Settings.save_join("10.9.8.7", 24700)
	check(error == OK, "save_join() over a file with another section returns OK, got %s" % error_string(error))
	config = ConfigFile.new()
	config.load(Settings.path)
	var other_name: Variant = config.get_value("other", "name", "")
	check(other_name == "keep me",
		"save_join() keeps the \"other\" section, got \"%s\"" % other_name)
	saved = Settings.load_join()
	check(saved["address"] == "10.9.8.7" and saved["port"] == 24700,
		"load_join() gives the values of the last save_join(), got %s %s" % [saved["address"], saved["port"]])

	# Menu.set_join_defaults() fills both boxes (as tests/test_menu.gd makes one).
	var menu := Menu.new()
	root.add_child(menu)
	await physics_frames(1)
	menu.set_join_defaults("192.168.0.42", 24800)
	check(menu.address_edit.text == "192.168.0.42",
		"set_join_defaults() fills the address box, got \"%s\"" % menu.address_edit.text)
	check(menu.port_edit.text == "24800",
		"set_join_defaults() fills the port box, got \"%s\"" % menu.port_edit.text)

	# The controls section: only differing bindings, round trip, other sections kept.
	check(Settings.load_controls().is_empty(), "load_controls() with no controls section is empty, got %s" % Settings.load_controls())
	Settings.save_player_slot(3)
	check(Settings.save_controls({"jump": "key:%d" % KEY_Q, "fire": "mouse:%d" % MOUSE_BUTTON_MIDDLE}) == OK, "save_controls() returns OK")
	check(Settings.load_controls() == {"jump": "key:%d" % KEY_Q, "fire": "mouse:%d" % MOUSE_BUTTON_MIDDLE},
		"load_controls() gives back what save_controls() wrote, got %s" % Settings.load_controls())
	check(Settings.load_join()["address"] == "10.9.8.7" and Settings.load_player_slot() == 3,
		"save_controls() keeps the join and player sections: expected 10.9.8.7 and slot 3, got %s and %d" % [Settings.load_join()["address"], Settings.load_player_slot()])
	check(Settings.parse_binding("key:87") == {"kind": "key", "code": 87} and Settings.parse_binding("mouse:2") == {"kind": "mouse", "code": 2},
		"parse_binding reads key:87 and mouse:2, got %s and %s" % [Settings.parse_binding("key:87"), Settings.parse_binding("mouse:2")])
	check(Settings.parse_binding("mouse:0").is_empty() and Settings.parse_binding("key:-4").is_empty() and Settings.parse_binding("key:").is_empty() and Settings.parse_binding(5).is_empty() and Settings.parse_binding("key:1:2").is_empty(),
		"parse_binding refuses mouse:0, key:-4, 'key:', a number and 'key:1:2': expected all empty")
	Settings.save_controls({})
	check(Settings.load_controls().is_empty() and Settings.load_join()["address"] == "10.9.8.7", "save_controls({}) empties the section and keeps the join: got %s" % Settings.load_controls())

	# Clean up, even if a check above failed.
	DirAccess.remove_absolute(ProjectSettings.globalize_path(Settings.path))
	Settings.path = old_path