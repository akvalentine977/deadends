class_name Hud
extends CanvasLayer
## Hud -- the in-game overlay: crosshair, health, the med kit carried, ammo,
## kills, wave, section, the difficulty level, messages, the DOWN state, a
## help act's progress (helping up, a med kit's heal, taking a pickup), and a
## column of status blocks for the other players.
##
## Purpose: shows the player's state. Everything is built in code inside
## _ready(); there is no scene file for it. Game code calls the set_* and
## show_message()/hide_message() functions; nothing else.
## The use prompt is hidden while the help act's bar shows (the hold under
## way says what it does; the offer under it was the same words twice).
## Status column (set_others): one StatusBlock (scripts/status_block.gd) per
## PlayerStatus given, top to bottom down the right edge (column_rects),
## between the kills line at the top and the ammunition line at the bottom,
## sized with the screen's height. Each block reads its PlayerStatus only.
## Side effects: creates and arranges its own child Label controls and the
## status blocks. No input handling, no signals, no game logic.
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
## Under the crosshair: the owner's DOWN state with its bleed-out left
## (set_down); hidden while standing. The flat-screen display of it: in a
## headset it would be a label fixed in the view or on the wrist.
var down_label: Label
## Above the use prompt: the help act's progress, a line and a bar
## (set_help); hidden when no act is under way.
var help_label: Label
var help_bar: ProgressBar
## The scope picture (drawn in code): black all round a clear lens circle with a
## soft dark edge and a duplex reticle. Hidden unless set_scope(true).
var scope_overlay: Control
## Top-middle, under the section line, small: the difficulty level in play
## ("Difficulty: Hard"), from the start of the run; hidden with no level named
## (set_difficulty). The flat-screen display of it: in a headset it would be a
## line on the wrist panel or a sign on the safe room's wall.
var difficulty_label: Label
## Bottom-left, above the health line: the med kit carried ("Med kit");
## hidden when none (set_med_kits). The flat-screen display of it: in a
## headset it would be a kit on the belt or a line on the wrist panel.
var med_kit_label: Label
## The med kit line: its words, its colour, and pixels above the health line.
const MED_KIT_TEXT: String = "Med kit"
const MED_KIT_COLOR: Color = Color(1.0, 0.55, 0.55)
const MED_KIT_RAISE: float = 40.0

## Font size of every line on the HUD, and of the large centred message.
const FONT_SIZE: int = 28
const MESSAGE_FONT_SIZE: int = 48
## The difficulty line: its font size, its colour, how far below the top
## edge (under the section line), and its words.
const DIFFICULTY_FONT_SIZE: int = 18
const DIFFICULTY_COLOR: Color = Color(0.8, 0.8, 0.8, 0.75)
const DIFFICULTY_DROP: float = 40.0
const DIFFICULTY_TEXT: String = "Difficulty: %s"
## The DOWN state: pixels below the screen's middle, and its colour.
const DOWN_OFFSET: float = 120.0
const DOWN_COLOR: Color = Color(1.0, 0.45, 0.35)
## The help act's line and bar: pixels above the bottom edge (above the use
## prompt), and the bar's size in pixels.
const HELP_RAISE: float = 90.0
const HELP_BAR_RAISE: float = 60.0
const HELP_BAR_SIZE: Vector2 = Vector2(320.0, 18.0)
## The scope picture. The lens circle's width as a share of the screen's height,
## and how many straight pieces its edge is drawn with.
const SCOPE_CIRCLE_SHARE: float = 0.9
const SCOPE_SEGMENTS: int = 64
## The soft edge: the dark gradient just inside the lens edge is this share of the
## lens radius wide (clear inside, black at the rim), in this many rings.
const SCOPE_EDGE_SHARE: float = 0.07
const SCOPE_EDGE_RINGS: int = 5
## Seconds the picture takes to fade in from the dark iris, and how dark the whole
## lens is at the start of it (0 clear .. 1 black); it clears while the black
## surround comes in.
const SCOPE_FADE_SECONDS: float = 0.1
const SCOPE_IRIS_DARK: float = 0.85
## The reticle (a duplex: thick posts from the lens edge thinning to a fine cross).
## All as shares of the lens radius, so it scales with the screen. The thick posts
## run from the edge in to POST_END; the fine lines from there to GAP of the
## centre (the small gap at the very middle); post and line widths are shares of
## the screen height, with a pixel floor; the holdover marks are short ticks
## below the centre on the vertical line, at these depths, each tick HOLD_WIDTH
## half wide (the further down, the wider). All four posts are drawn, as on a
## classic duplex.
const SCOPE_POST_END: float = 0.30
const SCOPE_GAP: float = 0.025
const SCOPE_POST_WIDTH_SHARE: float = 0.010
const SCOPE_LINE_WIDTH_SHARE: float = 0.0016
const SCOPE_POST_MIN_PIXELS: float = 3.0
const SCOPE_LINE_MIN_PIXELS: float = 1.5
const SCOPE_HOLDOVER: Array[float] = [0.09, 0.16, 0.23]
const SCOPE_HOLD_WIDTH: Array[float] = [0.016, 0.022, 0.03]
## The reticle's colour (near black) and a pale halo drawn under every line, this
## much wider each side in pixels, so it still reads against a dark scene.
const SCOPE_INK: Color = Color(0.0, 0.0, 0.0, 0.95)
const SCOPE_HALO: Color = Color(1.0, 1.0, 1.0, 0.6)
const SCOPE_HALO_PIXELS: float = 2.0

## The status column, on a screen 720 pixels high and scaled with its height:
## pixels from the top edge to the first block (under the kills line), from
## the right edge, and between two blocks.
const COLUMN_TOP: float = 80.0
const COLUMN_EDGE: float = 24.0
const COLUMN_GAP: float = 10.0

## The other players' status blocks, top to bottom (set_others).
var status_blocks: Array[StatusBlock] = []

var _reloading: bool = false
## The name of the weapon in hand, written before its rounds ("": none).
var _weapon_name: String = ""
## False for a weapon in hand that uses no rounds (a blade).
var _has_rounds: bool = true
var _last_magazine: int = 0
var _last_reserve: int = 0
## How much of the scope picture shows, 0 (the dark iris) to 1 (the full lens).
var _scope_fade: float = 0.0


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
	set_process(false)
	crosshair = _make_label("+", Control.PRESET_CENTER, FONT_SIZE)
	health_label = _make_label("Health 0 / 0", Control.PRESET_BOTTOM_LEFT, FONT_SIZE)
	med_kit_label = _make_label(MED_KIT_TEXT, Control.PRESET_BOTTOM_LEFT, FONT_SIZE)
	med_kit_label.position.y -= MED_KIT_RAISE
	med_kit_label.add_theme_color_override("font_color", MED_KIT_COLOR)
	med_kit_label.visible = false
	ammo_label = _make_label("0 / 0", Control.PRESET_BOTTOM_RIGHT, FONT_SIZE)
	kills_label = _make_label("Kills 0", Control.PRESET_TOP_RIGHT, FONT_SIZE)
	wave_label = _make_label("", Control.PRESET_TOP_LEFT, FONT_SIZE)
	section_label = _make_label("", Control.PRESET_CENTER_TOP, FONT_SIZE)
	section_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	difficulty_label = _make_label("", Control.PRESET_CENTER_TOP, DIFFICULTY_FONT_SIZE)
	difficulty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	difficulty_label.position.y += DIFFICULTY_DROP
	difficulty_label.add_theme_color_override("font_color", DIFFICULTY_COLOR)
	difficulty_label.visible = false
	message_label = _make_label("", Control.PRESET_CENTER, MESSAGE_FONT_SIZE)
	message_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	message_label.visible = false
	prompt_label = _make_label("", Control.PRESET_CENTER_BOTTOM, FONT_SIZE)
	prompt_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	down_label = _make_label("", Control.PRESET_CENTER, FONT_SIZE)
	down_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	down_label.position.y += DOWN_OFFSET
	down_label.add_theme_color_override("font_color", DOWN_COLOR)
	down_label.visible = false
	help_label = _make_label("", Control.PRESET_CENTER_BOTTOM, FONT_SIZE)
	help_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	help_label.position.y -= HELP_RAISE
	help_label.visible = false
	help_bar = ProgressBar.new()
	help_bar.show_percentage = false
	help_bar.min_value = 0.0
	help_bar.max_value = 1.0
	help_bar.custom_minimum_size = HELP_BAR_SIZE
	help_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(help_bar)
	help_bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 24)
	help_bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	help_bar.position.y -= HELP_BAR_RAISE
	help_bar.visible = false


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


## Shows the difficulty level's display name ("Difficulty: Hard"), or hides
## the line for "" (no level named).
func set_difficulty(display_name: String) -> void:
	difficulty_label.text = DIFFICULTY_TEXT % display_name if display_name != "" else ""
	difficulty_label.visible = display_name != ""


## Shows the med kits carried: "Med kit" (with the count when more than one
## can be carried and more are), or nothing for none.
func set_med_kits(count: int) -> void:
	med_kit_label.text = MED_KIT_TEXT if count <= 1 else "%s x%d" % [MED_KIT_TEXT, count]
	med_kit_label.visible = count > 0


## Shows `text` in the large centred label.
func show_message(text: String) -> void:
	message_label.text = text
	message_label.visible = true


## Hides the large centred label.
func hide_message() -> void:
	message_label.visible = false


## Shows or hides the scope picture; the usual crosshair is hidden under it.
## Showing starts the fade from the dark iris (SCOPE_FADE_SECONDS); hiding is
## at once. Presentation only: nothing reads this.
func set_scope(scoped: bool) -> void:
	if scoped and not scope_overlay.visible:
		_scope_fade = 0.0
	scope_overlay.visible = scoped
	crosshair.visible = not scoped
	if not scoped:
		_scope_fade = 0.0
	set_process(scoped)
	scope_overlay.queue_redraw()


## How much of the scope picture shows now: 0 (the dark iris, as it goes up) to 1
## (the full lens). 0 while it is hidden.
func scope_fade() -> float:
	return _scope_fade


func _process(delta: float) -> void:
	if not scope_overlay.visible or _scope_fade >= 1.0:
		set_process(false)
		return
	_scope_fade = minf(_scope_fade + delta / SCOPE_FADE_SECONDS, 1.0)
	scope_overlay.queue_redraw()


## Where the scope's reticle is centred, in pixels, for an overlay of `size`:
## exactly the middle of the screen, where the shots go. Nothing moves it.
static func scope_reticle_centre(size: Vector2) -> Vector2:
	return size / 2.0


## The lens circle's radius in pixels for an overlay of `size`.
static func scope_lens_radius(size: Vector2) -> float:
	return size.y * SCOPE_CIRCLE_SHARE / 2.0


## Draws the scope: a dark veil that clears as the picture fades in, the black
## surround with a soft-edged lens circle, and the duplex reticle.
func _draw_scope() -> void:
	var size: Vector2 = scope_overlay.size
	var middle: Vector2 = scope_reticle_centre(size)
	var radius: float = scope_lens_radius(size)
	var fade: float = _scope_fade
	var far: float = size.length()
	# The dark iris: the whole lens is dark and clears as the fade runs.
	if fade < 1.0:
		scope_overlay.draw_rect(Rect2(Vector2.ZERO, size), Color(0.0, 0.0, 0.0, (1.0 - fade) * SCOPE_IRIS_DARK))
	# The black surround: a ring of four-cornered pieces between the lens and a
	# circle that covers the screen's corners; the soft edge rings just inside it.
	var edge_start: float = radius * (1.0 - SCOPE_EDGE_SHARE)
	for index: int in SCOPE_SEGMENTS:
		var a: float = TAU * float(index) / float(SCOPE_SEGMENTS)
		var b: float = TAU * float(index + 1) / float(SCOPE_SEGMENTS)
		var dir_a := Vector2(cos(a), sin(a))
		var dir_b := Vector2(cos(b), sin(b))
		scope_overlay.draw_colored_polygon(PackedVector2Array([
			middle + dir_a * radius, middle + dir_b * radius, middle + dir_b * far, middle + dir_a * far]), Color(0.0, 0.0, 0.0, fade))
		for ring: int in SCOPE_EDGE_RINGS:
			var inner: float = float(ring) / float(SCOPE_EDGE_RINGS)
			var outer: float = float(ring + 1) / float(SCOPE_EDGE_RINGS)
			var r_in: float = lerpf(edge_start, radius, inner)
			var r_out: float = lerpf(edge_start, radius, outer)
			var alpha_in: float = smoothstep(0.0, 1.0, inner) * fade
			var alpha_out: float = smoothstep(0.0, 1.0, outer) * fade
			scope_overlay.draw_polygon(PackedVector2Array([
				middle + dir_a * r_in, middle + dir_b * r_in, middle + dir_b * r_out, middle + dir_a * r_out]), PackedColorArray([
				Color(0.0, 0.0, 0.0, alpha_in), Color(0.0, 0.0, 0.0, alpha_in), Color(0.0, 0.0, 0.0, alpha_out), Color(0.0, 0.0, 0.0, alpha_out)]))
	_draw_reticle(middle, radius, size.y, fade)


## The duplex reticle on `middle`: a pale halo under each line, drawn first.
func _draw_reticle(middle: Vector2, radius: float, screen_height: float, fade: float) -> void:
	var lines: Array[Array] = scope_reticle_lines(middle, radius, screen_height)
	var halo := Color(SCOPE_HALO.r, SCOPE_HALO.g, SCOPE_HALO.b, SCOPE_HALO.a * fade)
	var ink := Color(SCOPE_INK.r, SCOPE_INK.g, SCOPE_INK.b, SCOPE_INK.a * fade)
	for line: Array in lines:
		scope_overlay.draw_line(line[0], line[1], halo, (line[2] as float) + 2.0 * SCOPE_HALO_PIXELS, true)
	for line: Array in lines:
		scope_overlay.draw_line(line[0], line[1], ink, line[2], true)


## The reticle's lines, each [from, to, width in pixels], for a lens of `radius`
## pixels centred on `middle` on a screen `screen_height` pixels high: thick
## posts from the lens edge in to SCOPE_POST_END, fine lines from there to the
## small gap at the centre, and the holdover ticks below the centre. Separate
## from the drawing so a test can read it.
static func scope_reticle_lines(middle: Vector2, radius: float, screen_height: float) -> Array[Array]:
	var thick: float = maxf(screen_height * SCOPE_POST_WIDTH_SHARE, SCOPE_POST_MIN_PIXELS)
	var fine: float = maxf(screen_height * SCOPE_LINE_WIDTH_SHARE, SCOPE_LINE_MIN_PIXELS)
	var lines: Array[Array] = []
	for dir: Vector2 in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
		lines.append([middle + dir * radius * SCOPE_POST_END, middle + dir * radius, thick])
		lines.append([middle + dir * radius * SCOPE_GAP, middle + dir * radius * SCOPE_POST_END, fine])
	for index: int in SCOPE_HOLDOVER.size():
		var tick_at: Vector2 = middle + Vector2.DOWN * radius * SCOPE_HOLDOVER[index]
		var half: Vector2 = Vector2.RIGHT * radius * SCOPE_HOLD_WIDTH[index]
		lines.append([tick_at - half, tick_at + half, fine])
	return lines


## Shows what the use key would do here, or nothing for "". Hidden while the
## help act's bar shows (set_help).
func set_prompt(text: String) -> void:
	prompt_label.text = text
	prompt_label.visible = not help_bar.visible


## The other players' status blocks: one per status in `others`, top to bottom
## in that order (the caller gives them in slot order, without the screen's
## own player). A block whose status changes object (a place taken over)
## shows the new one at once.
func set_others(others: Array[PlayerStatus]) -> void:
	while status_blocks.size() > others.size():
		status_blocks.pop_back().queue_free()
	while status_blocks.size() < others.size():
		var block := StatusBlock.new()
		block.name = "StatusBlock%d" % status_blocks.size()
		add_child(block)
		status_blocks.append(block)
	var rects: Array[Rect2] = column_rects(_screen_size(), others.size())
	for i in others.size():
		status_blocks[i].position = rects[i].position
		status_blocks[i].size = rects[i].size
		status_blocks[i].show_status(others[i])


## The status blocks' rectangles, top to bottom, for `count` blocks on a
## screen of `screen` pixels: StatusBlock.BLOCK_SIZE scaled by the screen's
## height, COLUMN_EDGE from the right edge, from COLUMN_TOP down.
static func column_rects(screen: Vector2, count: int) -> Array[Rect2]:
	var k: float = screen.y / StatusBlock.BASE_HEIGHT
	var block: Vector2 = StatusBlock.BLOCK_SIZE * k
	var result: Array[Rect2] = []
	for i in count:
		result.append(Rect2(screen.x - COLUMN_EDGE * k - block.x, (COLUMN_TOP + i * (StatusBlock.BLOCK_SIZE.y + COLUMN_GAP)) * k, block.x, block.y))
	return result


func _screen_size() -> Vector2:
	return get_viewport().get_visible_rect().size if is_inside_tree() else Vector2.ZERO


## Shows the owner's DOWN state (the words given), or hides it for "".
func set_down(text: String) -> void:
	down_label.text = text
	down_label.visible = text != ""


## Shows the help act's progress: `text` and a bar filled to `fraction` (0 to
## 1); hides both for a fraction below 0. The use prompt is hidden while
## they show, and shown again after.
func set_help(text: String, fraction: float) -> void:
	var shown: bool = fraction >= 0.0
	help_label.text = text
	help_label.visible = shown
	help_bar.visible = shown
	help_bar.value = clampf(fraction, 0.0, 1.0)
	prompt_label.visible = not shown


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
