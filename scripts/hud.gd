class_name Hud
extends CanvasLayer
## Hud -- the in-game overlay: crosshair, health, ammo, kills, wave, section,
## messages.
##
## Purpose: shows the player's state. Everything is built in code inside
## _ready(); there is no scene file for it. Game code calls the set_* and
## show_message()/hide_message() functions; nothing else.
## Side effects: creates and arranges its own child Label controls. No input
## handling, no signals, no game logic.
## Scope: presentation only. The values shown are whatever the last call to
## set_* passed in; the HUD never reads game state itself.

## Centred on the screen.
var crosshair: Label
## Bottom-left of the screen.
var health_label: Label
## Bottom-right of the screen.
var ammo_label: Label
## Top-right of the screen.
var kills_label: Label
## Top-left of the screen: the wave line.
var wave_label: Label
## Top-middle of the screen: which section of the run ("Section 2 of 5");
## empty in the test room, which has no sections.
var section_label: Label
## Centred, large, hidden until show_message().
var message_label: Label
## Bottom-middle of the screen: what the use key would do here ("E  close
## the door"); empty when nothing is in reach.
var prompt_label: Label
## The scope picture (a stand-in drawn in code): black all round a clear
## circle with a fine cross. Hidden unless set_scope(true).
var scope_overlay: Control

## Font size of every line on the HUD, and of the large centred message.
const FONT_SIZE: int = 28
const MESSAGE_FONT_SIZE: int = 48
## The scope picture: the clear circle's width as a share of the screen's
## height, the cross's line width in pixels, and how many straight pieces the
## circle's edge is drawn with.
const SCOPE_CIRCLE_SHARE: float = 0.9
const SCOPE_LINE_WIDTH: float = 1.5
const SCOPE_SEGMENTS: int = 64

var _reloading: bool = false
## The name of the weapon in hand, written before its rounds ("": none).
var _weapon_name: String = ""
## False for a weapon in hand that uses no rounds (a blade).
var _has_rounds: bool = true
var _last_magazine: int = 0
var _last_reserve: int = 0


func _ready() -> void:
	# First, so that every line of words is drawn over it.
	scope_overlay = Control.new()
	scope_overlay.name = "ScopeOverlay"
	scope_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scope_overlay.visible = false
	add_child(scope_overlay)
	scope_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scope_overlay.draw.connect(_draw_scope)
	scope_overlay.resized.connect(scope_overlay.queue_redraw)
	crosshair = _make_label("+", Control.PRESET_CENTER, FONT_SIZE)
	health_label = _make_label("Health 0 / 0", Control.PRESET_BOTTOM_LEFT, FONT_SIZE)
	ammo_label = _make_label("0 / 0", Control.PRESET_BOTTOM_RIGHT, FONT_SIZE)
	kills_label = _make_label("Kills 0", Control.PRESET_TOP_RIGHT, FONT_SIZE)
	wave_label = _make_label("", Control.PRESET_TOP_LEFT, FONT_SIZE)
	section_label = _make_label("", Control.PRESET_CENTER_TOP, FONT_SIZE)
	section_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	message_label = _make_label("", Control.PRESET_CENTER, MESSAGE_FONT_SIZE)
	message_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	message_label.visible = false
	prompt_label = _make_label("", Control.PRESET_CENTER_BOTTOM, FONT_SIZE)
	prompt_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER


## A Label with the given preset, font size and a 24-pixel edge margin.
## The grow directions make a label whose text gets longer extend away from
## the screen edge it is pinned to (and a centred one stay centred), instead of
## running off the screen.
func _make_label(text: String, preset: Control.LayoutPreset, font_size: int) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	add_child(label)
	label.set_anchors_and_offsets_preset(preset, Control.PRESET_MODE_MINSIZE, 24)
	match preset:
		Control.PRESET_CENTER:
			label.grow_horizontal = Control.GROW_DIRECTION_BOTH
			label.grow_vertical = Control.GROW_DIRECTION_BOTH
		Control.PRESET_BOTTOM_LEFT:
			label.grow_vertical = Control.GROW_DIRECTION_BEGIN
		Control.PRESET_BOTTOM_RIGHT:
			label.grow_horizontal = Control.GROW_DIRECTION_BEGIN
			label.grow_vertical = Control.GROW_DIRECTION_BEGIN
		Control.PRESET_TOP_RIGHT:
			label.grow_horizontal = Control.GROW_DIRECTION_BEGIN
		Control.PRESET_CENTER_TOP:
			label.grow_horizontal = Control.GROW_DIRECTION_BOTH
		Control.PRESET_CENTER_BOTTOM:
			label.grow_horizontal = Control.GROW_DIRECTION_BOTH
			label.grow_vertical = Control.GROW_DIRECTION_BEGIN
	return label


## Shows health as "Health 75 / 100". Both numbers are rounded up.
func set_health(current: float, maximum: float) -> void:
	health_label.text = "Health %d / %d" % [ceili(current), ceili(maximum)]


## Shows ammunition as "12 / 60", or "Reloading...  12 / 60" while reloading.
func set_ammo(in_magazine: int, in_reserve: int) -> void:
	_last_magazine = in_magazine
	_last_reserve = in_reserve
	_rewrite_ammo()


## Names the weapon in hand: the ammunition line becomes "Pistol  12 / 96",
## or only the name for one that uses no rounds (`has_rounds` false). ""
## leaves the name out.
func set_weapon(weapon_name: String, has_rounds: bool = true) -> void:
	_weapon_name = weapon_name
	_has_rounds = has_rounds
	_rewrite_ammo()


## Remembers the reloading flag and rewrites ammo_label with the last numbers.
func set_reloading(reloading: bool) -> void:
	_reloading = reloading
	_rewrite_ammo()


## Shows the kill count as "Kills 3".
func set_kills(count: int) -> void:
	kills_label.text = "Kills %d" % count


## Shows the wave line as given, for example "Wave 3  -  14 left".
func set_wave(text: String) -> void:
	wave_label.text = text


## Shows the section line as given, for example "Section 2 of 5".
func set_section(text: String) -> void:
	section_label.text = text


## Shows `text` in the large centred label.
func show_message(text: String) -> void:
	message_label.text = text
	message_label.visible = true


## Hides the large centred label.
func hide_message() -> void:
	message_label.visible = false


## Shows or hides the scope picture; the usual crosshair is hidden under it.
func set_scope(scoped: bool) -> void:
	scope_overlay.visible = scoped
	crosshair.visible = not scoped
	scope_overlay.queue_redraw()


## Draws the scope: black everywhere but a circle in the middle, and a cross.
func _draw_scope() -> void:
	var size: Vector2 = scope_overlay.size
	var middle: Vector2 = size / 2.0
	var radius: float = size.y * SCOPE_CIRCLE_SHARE / 2.0
	# The black surround as a ring of four-cornered pieces between the
	# circle and a square that covers the screen's corners.
	var far: float = size.length()
	for index: int in SCOPE_SEGMENTS:
		var a: float = TAU * float(index) / float(SCOPE_SEGMENTS)
		var b: float = TAU * float(index + 1) / float(SCOPE_SEGMENTS)
		var from_a := Vector2(cos(a), sin(a))
		var from_b := Vector2(cos(b), sin(b))
		scope_overlay.draw_colored_polygon(PackedVector2Array([
			middle + from_a * radius, middle + from_b * radius, middle + from_b * far, middle + from_a * far]), Color.BLACK)
	scope_overlay.draw_line(middle - Vector2(radius, 0.0), middle + Vector2(radius, 0.0), Color.BLACK, SCOPE_LINE_WIDTH)
	scope_overlay.draw_line(middle - Vector2(0.0, radius), middle + Vector2(0.0, radius), Color.BLACK, SCOPE_LINE_WIDTH)


## Shows what the use key would do here, or nothing for "".
func set_prompt(text: String) -> void:
	prompt_label.text = text


func _rewrite_ammo() -> void:
	if not _has_rounds:
		ammo_label.text = _weapon_name
		return
	# A reserve below zero is a gun whose spare rounds never run out.
	var reserve: String = "∞" if _last_reserve < 0 else str(_last_reserve)
	var rounds: String = "%d / %s" % [_last_magazine, reserve]
	if _reloading:
		rounds = "Reloading...  " + rounds
	ammo_label.text = rounds if _weapon_name == "" else "%s  %s" % [_weapon_name, rounds]
