class_name Menu
extends Control
## Menu -- the start menu: the title, the four ways to play, and a status line.
##
## Purpose: shows the start-menu controls and emits signals when they are
## pressed. It does NOT start a game, open a network connection or change
## scene itself; game code connects the signals and does the work.
## Side effects: creates and arranges its own child controls in _ready().
## Scope: presentation and signal emission only. The status line is written
## by set_status()/set_busy(), which game code calls.

## Emitted when the player chooses to play alone.
signal solo_pressed
## Emitted when the player asks to host, with the chosen port.
signal host_pressed(port: int)
## Emitted when the player asks to join, with the host address and port.
signal join_pressed(address: String, port: int)
## Emitted when the player asks to quit.
signal quit_pressed

## The picture behind the menu. It has the game's title painted across its top.
const BACKGROUND_PATH: String = "res://assets/menu/menu-background-2x.png"
## Share of the window's height the picture's title takes, kept clear of controls.
const TITLE_FRACTION: float = 0.26

## The background picture, or null if its file is missing.
var background: TextureRect
## The text title "Dead Ends". Hidden when the picture, which has its own, is shown.
var title_label: Label
## "Play alone".
var solo_button: Button
## "Host a game".
var host_button: Button
## The host address the player types, default "127.0.0.1".
var address_edit: LineEdit
## The port the player types, default "24565".
var port_edit: LineEdit
## "Join a game".
var join_button: Button
## "Quit". Never disabled by set_busy().
var quit_button: Button
## Centred, wrapping status line below the controls.
var status_label: Label


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	# The picture fills the window, cropped at the edges rather than stretched.
	var picture: Texture2D = null
	if ResourceLoader.exists(BACKGROUND_PATH):
		picture = load(BACKGROUND_PATH) as Texture2D
	if picture != null:
		background = TextureRect.new()
		background.texture = picture
		background.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		background.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		background.mouse_filter = Control.MOUSE_FILTER_IGNORE
		background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		add_child(background)

	# The controls sit in the part of the window below the picture's title.
	var centre := CenterContainer.new()
	centre.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if picture != null:
		centre.anchor_top = TITLE_FRACTION
	add_child(centre)

	# A dark see-through panel keeps the controls readable over the picture.
	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.03, 0.04, 0.05, 0.6)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(20.0)
	panel.add_theme_stylebox_override("panel", style)
	centre.add_child(panel)

	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(360, 0)
	box.add_theme_constant_override("separation", 12)
	panel.add_child(box)

	title_label = Label.new()
	title_label.text = "Dead Ends"
	title_label.add_theme_font_size_override("font_size", 64)
	title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	# The picture carries the title; the text one is the fallback without it.
	title_label.visible = picture == null
	box.add_child(title_label)

	solo_button = _make_button("Play alone")
	solo_button.pressed.connect(func() -> void: solo_pressed.emit())
	box.add_child(solo_button)

	host_button = _make_button("Host a game")
	host_button.pressed.connect(func() -> void: _emit_host())
	box.add_child(host_button)

	address_edit = _make_line_edit("127.0.0.1", "Host address")
	box.add_child(address_edit)

	port_edit = _make_line_edit("24565", "Port")
	box.add_child(port_edit)

	join_button = _make_button("Join a game")
	join_button.pressed.connect(func() -> void: _emit_join())
	box.add_child(join_button)

	quit_button = _make_button("Quit")
	quit_button.pressed.connect(func() -> void: quit_pressed.emit())
	box.add_child(quit_button)

	status_label = Label.new()
	status_label.text = ""
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.add_theme_font_size_override("font_size", 20)
	box.add_child(status_label)


## A 24-pixel-font button with the given text.
func _make_button(text: String) -> Button:
	var button := Button.new()
	button.text = text
	button.add_theme_font_size_override("font_size", 24)
	return button


## A 24-pixel-font line edit with the given text and placeholder.
func _make_line_edit(text: String, placeholder: String) -> LineEdit:
	var edit := LineEdit.new()
	edit.text = text
	edit.placeholder_text = placeholder
	edit.add_theme_font_size_override("font_size", 24)
	return edit


## The port from port_edit, if it is a whole number from 1024 to 65535;
## otherwise -1 and the status line explains the rule.
func _read_port() -> int:
	var text: String = port_edit.text.strip_edges()
	if not text.is_valid_int():
		set_status("Port must be a number from 1024 to 65535")
		return -1
	var port: int = text.to_int()
	if port < 1024 or port > 65535:
		set_status("Port must be a number from 1024 to 65535")
		return -1
	return port


## Emits host_pressed(port) when the port is valid, otherwise nothing.
func _emit_host() -> void:
	var port: int = _read_port()
	if port >= 0:
		host_pressed.emit(port)


## Emits join_pressed(address, port) when both are valid, otherwise nothing.
func _emit_join() -> void:
	var port: int = _read_port()
	if port < 0:
		return
	var address: String = address_edit.text.strip_edges()
	if address.is_empty():
		set_status("Enter the host's address")
		return
	join_pressed.emit(address, port)


## Fills the address and port boxes with the given values. Game code calls
## this (from the settings file) before showing the menu; the menu itself
## never reads or writes any file.
func set_join_defaults(address: String, port: int) -> void:
	address_edit.text = address
	port_edit.text = str(port)


## Shows `text` in the status line.
func set_status(text: String) -> void:
	status_label.text = text


## Disables the playing buttons and the line edits while `busy` is true.
## quit_button is never disabled.
func set_busy(busy: bool) -> void:
	solo_button.disabled = busy
	host_button.disabled = busy
	join_button.disabled = busy
	address_edit.editable = not busy
	port_edit.editable = not busy