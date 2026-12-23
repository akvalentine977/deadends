extends TestCase
## Checks the rebinding of keys and mouse buttons: the defaults of every
## action, bind() changing the InputMap, the swap rule for a binding another
## action has, reset of one and of all, the readable names, saving and loading
## through the settings file, unusable saved values, the headless start not
## reading the file, and the options page (open, capture, Esc, reset, back).
##
## Side effects: changes the InputMap and writes one throwaway settings file
## under user://. Every section puts the bindings back to the defaults and the
## file is deleted at the end, with Settings.path restored, even when a check
## failed. The real settings file is never read or written.

var _old_path: String = ""
var _temp_path: String = ""


func run() -> void:
	_old_path = Settings.path
	_temp_path = "user://test_options_%d.cfg" % Time.get_ticks_usec()
	Settings.path = _temp_path

	_test_defaults()
	_test_bind()
	_test_conflict()
	_test_reset()
	_test_names()
	_test_save_load()
	_test_unusable()
	_test_headless_start()
	await _test_page()

	GameInput.reset_all()
	Settings.path = _old_path
	if FileAccess.file_exists(_temp_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(_temp_path))
	check(not FileAccess.file_exists(_temp_path), "the temp settings file is deleted: exists=%s, expected false" % FileAccess.file_exists(_temp_path))
	check(Settings.path == _old_path, "Settings.path is restored to '%s', measured '%s'" % [_old_path, Settings.path])
	check(GameInput.changed_bindings().is_empty(), "the InputMap ends at the defaults: expected no changed binding, measured %s" % GameInput.changed_bindings())


func _key(code: int) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code as Key
	event.pressed = true
	return event


func _mouse(button: int) -> InputEventMouseButton:
	var event := InputEventMouseButton.new()
	event.button_index = button as MouseButton
	event.pressed = true
	return event


func _file_text() -> String:
	return FileAccess.get_file_as_string(_temp_path) if FileAccess.file_exists(_temp_path) else ""


func _test_defaults() -> void:
	GameInput.reset_all()
	check(GameInput.ACTIONS.size() == 17, "17 actions are listed, measured %d" % GameInput.ACTIONS.size())
	for action: String in GameInput.ACTIONS:
		check(InputMap.has_action(action), "action %s exists in the InputMap: expected true, measured false" % action)
		check(GameInput.LABELS.has(action), "action %s has a label: expected true, measured false" % action)
		var events: Array[InputEvent] = InputMap.action_get_events(action)
		check(events.size() == 1, "action %s has one event, measured %d" % [action, events.size()])
		var expected: String = Settings.binding_text(Settings.KIND_KEY, GameInput.KEY_ACTIONS[action] as int) if GameInput.KEY_ACTIONS.has(action) else Settings.binding_text(Settings.KIND_MOUSE, GameInput.MOUSE_ACTIONS[action] as int)
		check(GameInput.binding_text_of(action) == expected, "action %s default is %s, measured %s" % [action, expected, GameInput.binding_text_of(action)])
	check(GameInput.binding_text_of("move_forward") == "key:%d" % KEY_W, "move_forward is key:%d, measured %s" % [KEY_W, GameInput.binding_text_of("move_forward")])
	check(GameInput.binding_text_of("fire") == "mouse:%d" % MOUSE_BUTTON_LEFT, "fire is mouse:%d, measured %s" % [MOUSE_BUTTON_LEFT, GameInput.binding_text_of("fire")])
	check(GameInput.action_label("shove") == "Shove", "label of shove is 'Shove', measured '%s'" % GameInput.action_label("shove"))
	check(GameInput.action_label("weapon_secondary") == "Secondary weapon (pistol or machete)", "label of weapon_secondary, measured '%s'" % GameInput.action_label("weapon_secondary"))
	check(GameInput.action_label("release_mouse") == "Free the mouse pointer", "label of release_mouse, measured '%s'" % GameInput.action_label("release_mouse"))
	check(GameInput.changed_bindings().is_empty(), "no binding differs at the defaults: expected {}, measured %s" % GameInput.changed_bindings())


func _test_bind() -> void:
	# A key for a mouse action and a mouse button for a key action.
	var swapped: String = GameInput.bind("fire", _key(KEY_G))
	check(swapped == "", "binding fire to the unused G swaps nothing: expected '', measured '%s'" % swapped)
	check(InputMap.action_has_event("fire", _key(KEY_G)), "fire has the G event: expected true, measured false")
	check(not InputMap.action_has_event("fire", _mouse(MOUSE_BUTTON_LEFT)), "fire no longer has the left button: expected false, measured true")
	check(InputMap.action_get_events("fire").size() == 1, "fire has exactly one event, measured %d" % InputMap.action_get_events("fire").size())
	check(InputMap.event_is_action(_key(KEY_G), "fire"), "a G press is the fire action: expected true, measured false")
	check(not InputMap.event_is_action(_mouse(MOUSE_BUTTON_LEFT), "fire"), "a left click is no longer the fire action: expected false, measured true")
	GameInput.bind("jump", _mouse(MOUSE_BUTTON_MIDDLE))
	check(InputMap.event_is_action(_mouse(MOUSE_BUTTON_MIDDLE), "jump") and not InputMap.event_is_action(_key(KEY_SPACE), "jump"),
		"jump is the middle button and no longer Space: measured %s" % GameInput.binding_text_of("jump"))
	GameInput.bind("weapon_next", _mouse(MOUSE_BUTTON_WHEEL_DOWN))
	GameInput.bind("move_back", _key(KEY_Z))
	check(InputMap.event_is_action(_mouse(MOUSE_BUTTON_WHEEL_DOWN), "weapon_next"), "weapon_next is the wheel down: expected true, measured %s" % GameInput.binding_text_of("weapon_next"))
	check(GameInput.bind("nonsense", _key(KEY_Q)) == "" and not InputMap.has_action("nonsense"), "an unknown action is not created: expected false, measured %s" % InputMap.has_action("nonsense"))
	var before: String = GameInput.binding_text_of("reload")
	GameInput.bind("reload", InputEventMouseMotion.new())
	check(GameInput.binding_text_of("reload") == before, "a mouse motion does not bind: expected %s, measured %s" % [before, GameInput.binding_text_of("reload")])
	GameInput.reset_all()


func _test_conflict() -> void:
	# The rule: the two actions swap. reload (R) and use (E).
	var swapped: String = GameInput.bind("reload", _key(KEY_E))
	check(swapped == "use", "binding reload to E swaps with use: expected 'use', measured '%s'" % swapped)
	check(GameInput.binding_text_of("reload") == "key:%d" % KEY_E, "reload is now E: expected key:%d, measured %s" % [KEY_E, GameInput.binding_text_of("reload")])
	check(GameInput.binding_text_of("use") == "key:%d" % KEY_R, "use took reload's old key R: expected key:%d, measured %s" % [KEY_R, GameInput.binding_text_of("use")])
	check(InputMap.event_is_action(_key(KEY_R), "use") and not InputMap.event_is_action(_key(KEY_R), "reload"), "R is use and not reload: expected true/false")
	# A key given to a mouse action that holds it: fire <-> shove (F).
	GameInput.reset_all()
	swapped = GameInput.bind("fire", _key(KEY_F))
	check(swapped == "shove" and GameInput.binding_text_of("shove") == "mouse:%d" % MOUSE_BUTTON_LEFT,
		"fire takes F, shove gets the left button: expected 'shove' and mouse:%d, measured '%s' and %s" % [MOUSE_BUTTON_LEFT, swapped, GameInput.binding_text_of("shove")])
	# Binding an action to its own binding changes nothing.
	check(GameInput.bind("shove", _mouse(MOUSE_BUTTON_LEFT)) == "" and GameInput.binding_text_of("shove") == "mouse:%d" % MOUSE_BUTTON_LEFT, "rebinding to the same binding changes nothing, measured %s" % GameInput.binding_text_of("shove"))
	# Nothing is ever shared or unbound after a pile of rebinds.
	GameInput.bind("move_left", _key(KEY_W))
	GameInput.bind("release_mouse", _mouse(MOUSE_BUTTON_RIGHT))
	var seen: Dictionary = {}
	var shared: int = 0
	var unbound: int = 0
	for action: String in GameInput.ACTIONS:
		var text: String = GameInput.binding_text_of(action)
		unbound += 1 if text == "" else 0
		shared += 1 if seen.has(text) else 0
		seen[text] = action
	check(shared == 0 and unbound == 0, "after several swaps no binding is shared or missing: expected 0/0, measured %d/%d" % [shared, unbound])
	check(GameInput.binding_text_of("aim") == "key:%d" % KEY_ESCAPE, "aim (right button) took release_mouse's Esc: expected key:%d, measured %s" % [KEY_ESCAPE, GameInput.binding_text_of("aim")])
	GameInput.reset_all()


func _test_reset() -> void:
	GameInput.bind("jump", _key(KEY_Q))
	GameInput.bind("fire", _key(KEY_X))
	GameInput.reset_action("jump")
	check(GameInput.binding_text_of("jump") == "key:%d" % KEY_SPACE, "reset_action(jump) gives Space back: expected key:%d, measured %s" % [KEY_SPACE, GameInput.binding_text_of("jump")])
	check(GameInput.binding_text_of("fire") == "key:%d" % KEY_X, "reset_action(jump) leaves fire alone: expected key:%d, measured %s" % [KEY_X, GameInput.binding_text_of("fire")])
	# Resetting an action whose default another action took swaps back.
	GameInput.bind("sprint", _key(KEY_SPACE))
	GameInput.reset_action("jump")
	check(GameInput.binding_text_of("jump") == "key:%d" % KEY_SPACE and GameInput.binding_text_of("sprint") == "key:%d" % KEY_SHIFT,
		"reset_action(jump) after sprint took Space: expected Space/Shift, measured %s/%s" % [GameInput.binding_text_of("jump"), GameInput.binding_text_of("sprint")])
	GameInput.reset_all()
	check(GameInput.changed_bindings().is_empty(), "reset_all() leaves no changed binding: measured %s" % GameInput.changed_bindings())
	check(InputMap.event_is_action(_mouse(MOUSE_BUTTON_LEFT), "fire"), "after reset_all the left button fires: expected true, measured false")


func _test_names() -> void:
	check(GameInput.binding_name(_key(KEY_W)) == "W", "name of W is 'W', measured '%s'" % GameInput.binding_name(_key(KEY_W)))
	check(GameInput.binding_name(_key(KEY_SPACE)) == "Space", "name of Space is 'Space', measured '%s'" % GameInput.binding_name(_key(KEY_SPACE)))
	check(GameInput.binding_name(_mouse(MOUSE_BUTTON_LEFT)) == "Left mouse button", "name of the left button, measured '%s'" % GameInput.binding_name(_mouse(MOUSE_BUTTON_LEFT)))
	check(GameInput.binding_name(_mouse(MOUSE_BUTTON_WHEEL_UP)) == "Wheel up", "name of wheel up, measured '%s'" % GameInput.binding_name(_mouse(MOUSE_BUTTON_WHEEL_UP)))
	check(GameInput.binding_name(_mouse(MOUSE_BUTTON_WHEEL_DOWN)) == "Wheel down", "name of wheel down, measured '%s'" % GameInput.binding_name(_mouse(MOUSE_BUTTON_WHEEL_DOWN)))
	check(GameInput.binding_name(_mouse(MOUSE_BUTTON_XBUTTON1)) == "Mouse button %d" % MOUSE_BUTTON_XBUTTON1, "name of a side button, measured '%s'" % GameInput.binding_name(_mouse(MOUSE_BUTTON_XBUTTON1)))
	check(GameInput.binding_name(InputEventMouseMotion.new()) == "", "a mouse motion has no name: expected '', measured '%s'" % GameInput.binding_name(InputEventMouseMotion.new()))
	check(GameInput.action_binding_name("fire") == "Left mouse button", "fire reads 'Left mouse button', measured '%s'" % GameInput.action_binding_name("fire"))
	check(GameInput.action_binding_name("nonsense") == "", "an unknown action has no name: expected '', measured '%s'" % GameInput.action_binding_name("nonsense"))


func _test_save_load() -> void:
	check(Settings.load_controls().is_empty(), "no file: no saved bindings, measured %s" % Settings.load_controls())
	GameInput.bind("jump", _key(KEY_Q))
	GameInput.bind("aim", _mouse(MOUSE_BUTTON_WHEEL_UP))
	check(GameInput.save_bindings() == OK, "save_bindings() returns OK")
	var saved: Dictionary = Settings.load_controls()
	check(saved == {"jump": "key:%d" % KEY_Q, "aim": "mouse:%d" % MOUSE_BUTTON_WHEEL_UP, "weapon_next": "mouse:%d" % MOUSE_BUTTON_RIGHT},
		"the saved bindings are only the changed ones (jump, aim and weapon_next, which swapped): measured %s" % saved)
	Settings.save_join("10.1.2.3", 30000)
	GameInput.save_bindings()
	check(Settings.load_join()["port"] == 30000, "saving controls keeps the join section: expected 30000, measured %s" % Settings.load_join()["port"])
	GameInput.reset_all()
	var applied: int = GameInput.apply_saved_bindings()
	check(applied == 3, "apply_saved_bindings() changes 3 actions, measured %d" % applied)
	check(GameInput.binding_text_of("jump") == "key:%d" % KEY_Q and GameInput.binding_text_of("aim") == "mouse:%d" % MOUSE_BUTTON_WHEEL_UP and GameInput.binding_text_of("weapon_next") == "mouse:%d" % MOUSE_BUTTON_RIGHT,
		"the saved bindings round-trip into the InputMap: measured %s" % GameInput.changed_bindings())
	GameInput.reset_all()
	GameInput.save_bindings()
	check(Settings.load_controls().is_empty() and not _file_text().contains("[controls]"), "saving the defaults removes the controls section: measured '%s'" % Settings.load_controls())
	check(Settings.load_join()["address"] == "10.1.2.3", "...and keeps the join section: expected 10.1.2.3, measured %s" % Settings.load_join()["address"])
	DirAccess.remove_absolute(ProjectSettings.globalize_path(_temp_path))


func _test_unusable() -> void:
	var config := ConfigFile.new()
	config.set_value("controls", "jump", "key:%d" % KEY_Q)
	config.set_value("controls", "fly", "key:%d" % KEY_Q)
	config.set_value("controls", "reload", "key:banana")
	config.set_value("controls", "use", "mouse:99")
	config.set_value("controls", "shove", 17)
	config.set_value("controls", "sprint", "pad:3")
	config.set_value("controls", "fire", "key:0")
	config.set_value("controls", "aim", "")
	config.set_value("controls", "weapon_next", "key:%d" % (KEY_W | KEY_MASK_SHIFT))
	config.save(_temp_path)
	var saved: Dictionary = Settings.load_controls()
	check(saved == {"jump": "key:%d" % KEY_Q}, "only the usable entry (jump) is kept: measured %s" % saved)
	GameInput.apply_saved_bindings()
	check(GameInput.changed_bindings() == {"jump": "key:%d" % KEY_Q}, "only jump changed in the InputMap: measured %s" % GameInput.changed_bindings())
	GameInput.reset_all()
	# A hand-edited file giving two actions one key is cut back, never shared.
	config = ConfigFile.new()
	config.set_value("controls", "jump", "key:%d" % KEY_W)
	config.save(_temp_path)
	GameInput.apply_saved_bindings()
	var holders: int = 0
	for action: String in GameInput.ACTIONS:
		holders += 1 if GameInput.binding_text_of(action) == "key:%d" % KEY_W else 0
	check(holders == 1, "a saved key already used by an unchanged action is not shared: expected 1 holder of W, measured %d" % holders)
	GameInput.reset_all()
	check(Settings.parse_binding(" key:%d " % KEY_A) == {"kind": "key", "code": KEY_A}, "parse_binding trims spaces: measured %s" % Settings.parse_binding(" key:%d " % KEY_A))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(_temp_path))


func _test_headless_start() -> void:
	check(DisplayServer.get_name() == "headless", "the test suite runs headless: expected 'headless', measured '%s'" % DisplayServer.get_name())
	check(not GameInput.loaded_saved, "the headless start did not read the settings file: expected loaded_saved=false, measured %s" % GameInput.loaded_saved)
	# A file with a saved binding, offered to a headless start and a display start.
	Settings.save_controls({"jump": "key:%d" % KEY_Q})
	check(GameInput.start_up("headless") == false and GameInput.binding_text_of("jump") == "key:%d" % KEY_SPACE,
		"start_up('headless') ignores the file: expected Space, measured %s" % GameInput.binding_text_of("jump"))
	check(GameInput.start_up("x11") == true and GameInput.binding_text_of("jump") == "key:%d" % KEY_Q,
		"start_up('x11') applies the file: expected key:%d, measured %s" % [KEY_Q, GameInput.binding_text_of("jump")])
	GameInput.loaded_saved = false
	GameInput.reset_all()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(_temp_path))


func _test_page() -> void:
	var menu := Menu.new()
	root.add_child(menu)
	await physics_frames(1)
	var page: OptionsPage = menu.options_box
	check(menu.options_button != null and not page.visible and menu.main_box.visible, "the menu starts on the main box: expected options hidden, measured page visible=%s" % page.visible)
	check(menu.options_button.get_parent() == menu.main_box and menu.options_button.get_index() == menu.quit_button.get_index() - 1,
		"the Options button sits directly above Quit: expected index %d, measured %d" % [menu.quit_button.get_index() - 1, menu.options_button.get_index()])
	menu.options_button.pressed.emit()
	check(page.visible and not menu.main_box.visible, "Options opens the page: expected page visible and main hidden, measured %s/%s" % [page.visible, menu.main_box.visible])
	check(page.binding_buttons.size() == GameInput.ACTIONS.size(), "one row per action: expected %d, measured %d" % [GameInput.ACTIONS.size(), page.binding_buttons.size()])
	check((page.binding_buttons["move_forward"] as Button).text == "W", "the move_forward button shows 'W', measured '%s'" % (page.binding_buttons["move_forward"] as Button).text)
	check(page.scroll.custom_minimum_size.y <= OptionsPage.LIST_MAX_HEIGHT and page.scroll.size.y <= OptionsPage.LIST_MAX_HEIGHT, "the list is capped: expected <= %.0f, measured %.0f" % [OptionsPage.LIST_MAX_HEIGHT, page.scroll.size.y])
	await physics_frames(2)
	check(page.get_global_rect().end.y <= 720.0 + 0.5, "the page ends inside a 720 px window: measured bottom %.0f" % page.get_global_rect().end.y)

	# Capture a key.
	(page.binding_buttons["jump"] as Button).pressed.emit()
	check(page.capturing == "jump" and (page.binding_buttons["jump"] as Button).text == "Press a key or button...", "pressing the button waits: expected 'Press a key or button...', measured '%s'" % (page.binding_buttons["jump"] as Button).text)
	check(not page.handle_capture(InputEventMouseMotion.new()) and page.capturing == "jump", "a mouse motion is not a binding: still waiting")
	var release := _key(KEY_Q)
	release.pressed = false
	check(not page.handle_capture(release) and page.capturing == "jump", "a key release is not a binding: still waiting")
	check(page.handle_capture(_key(KEY_Q)), "a key press is used")
	check(page.capturing == "" and GameInput.binding_text_of("jump") == "key:%d" % KEY_Q and (page.binding_buttons["jump"] as Button).text == "Q",
		"jump is bound to Q and shows 'Q': measured %s / '%s'" % [GameInput.binding_text_of("jump"), (page.binding_buttons["jump"] as Button).text])
	check(Settings.load_controls() == {"jump": "key:%d" % KEY_Q}, "the change was saved at once: expected jump=key:%d, measured %s" % [KEY_Q, Settings.load_controls()])

	# Capture a mouse button and the wheel; a swap is announced.
	page.start_capture("shove")
	page.handle_capture(_mouse(MOUSE_BUTTON_MIDDLE))
	check(GameInput.binding_text_of("shove") == "mouse:%d" % MOUSE_BUTTON_MIDDLE and (page.binding_buttons["shove"] as Button).text == "Middle mouse button", "shove is the middle button: measured '%s'" % (page.binding_buttons["shove"] as Button).text)
	page.start_capture("reload")
	page.handle_capture(_mouse(MOUSE_BUTTON_WHEEL_UP))
	check(GameInput.binding_text_of("reload") == "mouse:%d" % MOUSE_BUTTON_WHEEL_UP and GameInput.binding_text_of("weapon_next") == "key:%d" % KEY_R,
		"the wheel up goes to reload and weapon_next gets R: measured %s / %s" % [GameInput.binding_text_of("reload"), GameInput.binding_text_of("weapon_next")])
	check(page.note_label.text.contains("Next weapon") and (page.binding_buttons["weapon_next"] as Button).text == "R", "the swap is announced and shown: measured note '%s', button '%s'" % [page.note_label.text, (page.binding_buttons["weapon_next"] as Button).text])

	# Esc cancels and changes nothing.
	var before: Dictionary = GameInput.changed_bindings()
	page.start_capture("sprint")
	check(page.handle_capture(_key(KEY_ESCAPE)) and page.capturing == "", "Esc ends the wait: expected capturing '', measured '%s'" % page.capturing)
	check(GameInput.changed_bindings() == before and GameInput.binding_text_of("sprint") == "key:%d" % KEY_SHIFT, "Esc binds nothing: expected sprint Shift, measured %s" % GameInput.binding_text_of("sprint"))
	# Esc cancels even for the action that is Esc.
	page.start_capture("release_mouse")
	page.handle_capture(_key(KEY_ESCAPE))
	check(GameInput.binding_text_of("release_mouse") == "key:%d" % KEY_ESCAPE, "Esc cancels the capture for release_mouse too: expected Esc kept, measured %s" % GameInput.binding_text_of("release_mouse"))
	# release_mouse can be rebound.
	page.start_capture("release_mouse")
	page.handle_capture(_key(KEY_TAB))
	check(GameInput.binding_text_of("release_mouse") == "key:%d" % KEY_TAB, "release_mouse can be bound to Tab: measured %s" % GameInput.binding_text_of("release_mouse"))
	# While nothing is awaited the page uses nothing.
	check(not page.handle_capture(_key(KEY_Q)), "with no wait, a key press is not used")

	# Reset.
	page.reset_button.pressed.emit()
	check(GameInput.changed_bindings().is_empty() and Settings.load_controls().is_empty() and (page.binding_buttons["jump"] as Button).text == "Space",
		"Reset to defaults restores, saves and refreshes: measured changed %s, saved %s, jump button '%s'" % [GameInput.changed_bindings(), Settings.load_controls(), (page.binding_buttons["jump"] as Button).text])

	# Back: drops a wait and shows the menu.
	var backs: Array[int] = [0]
	page.back_pressed.connect(func() -> void: backs[0] += 1)
	page.start_capture("jump")
	page.back_button.pressed.emit()
	check(backs[0] == 1 and page.capturing == "" and not page.visible and menu.main_box.visible,
		"Back leaves the page: expected 1 signal, no wait, main visible; measured %d, '%s', page %s, main %s" % [backs[0], page.capturing, page.visible, menu.main_box.visible])
	menu.queue_free()
	GameInput.reset_all()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(_temp_path))
