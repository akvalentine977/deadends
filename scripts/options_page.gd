class_name OptionsPage
extends VBoxContainer
## OptionsPage -- the controls page of the start menu: one row per action,
## a label and a button showing what it is bound to.
##
## Purpose: lets the player remap every key and mouse button the game uses.
## Pressing a row's button shows "Press a key or button..."; the next key or
## mouse button press (the wheel included) becomes the binding, and Esc
## cancels. So Esc can never be picked while waiting; "Free the mouse pointer"
## starts on Esc, and gives it up when another action takes its key (the swap
## rule) or after another key is chosen for it.
## Side effects: changes the InputMap through GameInput and writes the
## settings file after every change (GameInput.save_bindings). While waiting
## for a press it consumes input events so the press does not also click.
## Scope: reachable only from the start menu (Menu), never in a game. Keyboard
## and mouse only: the game has no gamepad support and this page adds none.

## Emitted when the player presses Back.
signal back_pressed

## Layout: the tallest the list may grow before it scrolls (the page must fit
## a 1280x720 window under the menu's title picture), the label column's width
## and the fonts.
const LIST_MAX_HEIGHT: float = 270.0
const LABEL_WIDTH: float = 420.0
const BUTTON_WIDTH: float = 220.0
const ROW_FONT_SIZE: int = 20
const HEADER_FONT_SIZE: int = 28
const BUTTON_FONT_SIZE: int = 24
const SEPARATION: int = 8
const ROW_SEPARATION: int = 12
const PAGE_WIDTH: float = 700.0

## The words on a button that is waiting for a press.
const CAPTURE_TEXT: String = "Press a key or button..."
## The line under the header.
const HINT_TEXT: String = "Click a binding, then press the new key or mouse button. Esc cancels."

## The scrolling list of rows.
var scroll: ScrollContainer
## Action name -> the button showing its binding.
var binding_buttons: Dictionary = {}
## "Reset to defaults".
var reset_button: Button
## "Back".
var back_button: Button
## A line saying what the last change did (for instance a swap).
var note_label: Label
## The action waiting for a press, or "" when none is.
var capturing: String = ""


func _ready() -> void:
	custom_minimum_size = Vector2(PAGE_WIDTH, 0.0)
	add_theme_constant_override("separation", SEPARATION)
	var header := Label.new()
	header.text = "Controls"
	header.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	header.add_theme_font_size_override("font_size", HEADER_FONT_SIZE)
	add_child(header)
	var hint := Label.new()
	hint.text = HINT_TEXT
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.add_theme_font_size_override("font_size", ROW_FONT_SIZE)
	add_child(hint)

	scroll = ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(0.0, LIST_MAX_HEIGHT)
	add_child(scroll)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", SEPARATION)
	scroll.add_child(list)
	for action: String in GameInput.ACTIONS:
		list.add_child(_build_row(action))

	note_label = Label.new()
	note_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	note_label.add_theme_font_size_override("font_size", ROW_FONT_SIZE)
	add_child(note_label)
	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", ROW_SEPARATION)
	add_child(bottom)
	reset_button = _make_button("Reset to defaults")
	reset_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	reset_button.pressed.connect(reset_to_defaults)
	bottom.add_child(reset_button)
	back_button = _make_button("Back")
	back_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	back_button.pressed.connect(func() -> void:
		cancel_capture()
		back_pressed.emit())
	bottom.add_child(back_button)
	refresh()


## One row: the action's label and the button that shows and changes its binding.
func _build_row(action: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", ROW_SEPARATION)
	var label := Label.new()
	label.text = GameInput.action_label(action)
	label.custom_minimum_size = Vector2(LABEL_WIDTH, 0.0)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.add_theme_font_size_override("font_size", ROW_FONT_SIZE)
	row.add_child(label)
	var button := _make_button("")
	button.custom_minimum_size = Vector2(BUTTON_WIDTH, 0.0)
	button.add_theme_font_size_override("font_size", ROW_FONT_SIZE)
	button.pressed.connect(func() -> void: start_capture(action))
	row.add_child(button)
	binding_buttons[action] = button
	return row


## A button with the given text in the menu's font size.
func _make_button(text: String) -> Button:
	var button := Button.new()
	button.text = text
	button.add_theme_font_size_override("font_size", BUTTON_FONT_SIZE)
	return button


## Sets every row's button to the action's current binding, and the one that
## is waiting for a press to CAPTURE_TEXT.
func refresh() -> void:
	for action: String in binding_buttons:
		var button: Button = binding_buttons[action] as Button
		button.text = CAPTURE_TEXT if action == capturing else GameInput.action_binding_name(action)


## Starts waiting for a press for `action` (any other wait is dropped).
func start_capture(action: String) -> void:
	if not binding_buttons.has(action):
		return
	capturing = action
	note_label.text = ""
	refresh()


## Stops waiting, changing nothing.
func cancel_capture() -> void:
	capturing = ""
	refresh()


## Offers `event` to the page. While waiting for a press: Esc cancels, a key
## press or mouse button press becomes the binding (swapping with whichever
## action had it), is saved and ends the wait. Returns true when the event was
## used. Releases, repeats, mouse movement and everything else are not used.
func handle_capture(event: InputEvent) -> bool:
	if capturing == "":
		return false
	if event is InputEventKey:
		var key_event: InputEventKey = event as InputEventKey
		if not key_event.pressed or key_event.echo:
			return false
		if key_event.physical_keycode == KEY_ESCAPE:
			cancel_capture()
			return true
	elif event is InputEventMouseButton:
		if not (event as InputEventMouseButton).pressed:
			return false
	else:
		return false
	if GameInput.binding_of(event) == "":
		return false
	var action: String = capturing
	var swapped: String = GameInput.bind(action, event)
	capturing = ""
	var error: Error = GameInput.save_bindings()
	note_label.text = ""
	if swapped != "":
		note_label.text = "%s had that: it now has %s." % [GameInput.action_label(swapped), GameInput.action_binding_name(swapped)]
	if error != OK:
		note_label.text = "Could not save the controls (%s)." % error_string(error)
	refresh()
	return true


## Puts every action back to its default binding and saves.
func reset_to_defaults() -> void:
	capturing = ""
	GameInput.reset_all()
	var error: Error = GameInput.save_bindings()
	note_label.text = "Controls are back to the defaults." if error == OK else "Could not save the controls (%s)." % error_string(error)
	refresh()


func _input(event: InputEvent) -> void:
	if capturing != "" and handle_capture(event):
		get_viewport().set_input_as_handled()
