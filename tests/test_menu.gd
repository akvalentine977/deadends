extends TestCase
## Checks the start menu: the controls exist with the right default texts,
## each button emits (or does not emit) its signal for the right inputs, and
## set_status()/set_busy() do what they promise.


func run() -> void:
	var menu := Menu.new()
	root.add_child(menu)
	await physics_frames(1)

	# Signal recording.
	var solo_count: Array[int] = [0]
	var quit_count: Array[int] = [0]
	var host_ports: Array[int] = []
	var join_addresses: Array[String] = []
	var join_ports: Array[int] = []
	menu.solo_pressed.connect(func() -> void: solo_count[0] += 1)
	menu.quit_pressed.connect(func() -> void: quit_count[0] += 1)
	menu.host_pressed.connect(func(port: int) -> void: host_ports.append(port))
	menu.join_pressed.connect(func(address: String, port: int) -> void:
		join_addresses.append(address)
		join_ports.append(port))

	# The controls exist.
	check(menu.title_label != null, "title label exists")
	check(menu.solo_button != null, "solo button exists")
	check(menu.host_button != null, "host button exists")
	check(menu.address_edit != null, "address edit exists")
	check(menu.port_edit != null, "port edit exists")
	check(menu.join_button != null, "join button exists")
	check(menu.quit_button != null, "quit button exists")
	check(menu.status_label != null, "status label exists")

	# Default texts.
	check(menu.address_edit.text == "127.0.0.1",
		"address edit defaults to \"127.0.0.1\", got \"%s\"" % menu.address_edit.text)
	check(menu.port_edit.text == "24565",
		"port edit defaults to \"24565\", got \"%s\"" % menu.port_edit.text)

	# Solo and quit.
	menu.solo_button.pressed.emit()
	check(solo_count[0] == 1, "solo emits solo_pressed once, got %d" % solo_count[0])
	menu.quit_button.pressed.emit()
	check(quit_count[0] == 1, "quit emits quit_pressed once, got %d" % quit_count[0])

	# Host with the default port.
	menu.host_button.pressed.emit()
	check(host_ports.size() == 1 and host_ports[0] == 24565,
		"host with the default port emits host_pressed(24565), got %s" % host_ports)

	# Host with bad ports emits nothing and sets the status line.
	menu.port_edit.text = "abc"
	menu.host_button.pressed.emit()
	check(host_ports.size() == 1,
		"host with port \"abc\" emits nothing more, got %s" % host_ports)
	check(menu.status_label.text == "Port must be a number from 1024 to 65535",
		"host with port \"abc\" sets the status, got \"%s\"" % menu.status_label.text)
	menu.port_edit.text = "80"
	menu.host_button.pressed.emit()
	check(host_ports.size() == 1,
		"host with port \"80\" emits nothing more, got %s" % host_ports)
	check(menu.status_label.text == "Port must be a number from 1024 to 65535",
		"host with port \"80\" sets the status, got \"%s\"" % menu.status_label.text)
	menu.port_edit.text = "70000"
	menu.host_button.pressed.emit()
	check(host_ports.size() == 1,
		"host with port \"70000\" emits nothing more, got %s" % host_ports)
	check(menu.status_label.text == "Port must be a number from 1024 to 65535",
		"host with port \"70000\" sets the status, got \"%s\"" % menu.status_label.text)

	# Join with a padded address and the default port.
	menu.port_edit.text = "24565"
	menu.address_edit.text = "  10.0.0.5  "
	menu.join_button.pressed.emit()
	check(join_addresses.size() == 1 and join_addresses[0] == "10.0.0.5"
			and join_ports.size() == 1 and join_ports[0] == 24565,
		"join strips the address and emits join_pressed(\"10.0.0.5\", 24565), got %s %s"
			% [join_addresses, join_ports])

	# Join with an empty address emits nothing and sets the status line.
	menu.address_edit.text = "   "
	menu.join_button.pressed.emit()
	check(join_addresses.size() == 1,
		"join with an empty address emits nothing, got %s" % join_addresses)
	check(menu.status_label.text == "Enter the host's address",
		"join with an empty address sets the status, got \"%s\"" % menu.status_label.text)

	# set_status().
	menu.set_status("hello")
	check(menu.status_label.text == "hello",
		"set_status writes the label, got \"%s\"" % menu.status_label.text)

	# set_busy(true) disables the playing controls, not quit.
	menu.set_busy(true)
	check(menu.solo_button.disabled, "set_busy(true) disables solo_button")
	check(menu.host_button.disabled, "set_busy(true) disables host_button")
	check(menu.join_button.disabled, "set_busy(true) disables join_button")
	check(not menu.address_edit.editable, "set_busy(true) makes address_edit not editable")
	check(not menu.port_edit.editable, "set_busy(true) makes port_edit not editable")
	check(not menu.quit_button.disabled, "set_busy(true) leaves quit_button enabled")

	# set_busy(false) reverses it.
	menu.set_busy(false)
	check(not menu.solo_button.disabled and not menu.host_button.disabled
			and not menu.join_button.disabled,
		"set_busy(false) re-enables solo/host/join")
	check(menu.address_edit.editable and menu.port_edit.editable,
		"set_busy(false) re-enables both line edits")
	check(not menu.quit_button.disabled, "quit_button stays enabled")

	# The Options button: present, opens the controls page without emitting
	# a play signal, stays enabled while busy, and the page's Back returns.
	check(menu.options_button != null and menu.options_button.text == "Options", "options button exists with text 'Options'")
	menu.set_busy(true)
	check(not menu.options_button.disabled, "set_busy(true) leaves options_button enabled")
	menu.set_busy(false)
	var plays_before: int = solo_count[0] + host_ports.size() + join_addresses.size() + quit_count[0]
	menu.options_button.pressed.emit()
	check(menu.options_box.visible and not menu.main_box.visible, "Options shows the options box and hides main_box: got %s / %s" % [menu.options_box.visible, menu.main_box.visible])
	check(solo_count[0] + host_ports.size() + join_addresses.size() + quit_count[0] == plays_before, "Options emits no play or quit signal")
	menu.hide_options()
	check(not menu.options_box.visible and menu.main_box.visible, "hide_options() brings main_box back: got %s / %s" % [menu.options_box.visible, menu.main_box.visible])
