class_name StatusBlock
extends Control
## StatusBlock -- one other player's status block in the HUD's right-hand
## column: health bar, portrait, the rounds of both weapons, item icons, and a
## skull growing over the portrait while he bleeds out.
##
## Purpose: draws a PlayerStatus (scripts/player_status.gd) and nothing else;
## it reads the status and never changes it. Top to bottom: the health bar
## (empty, in DOWN_COLOR, while down); the portrait (StatusLooks.portrait)
## with the place's name under it; one line per carried weapon, short name
## then "magazine / spare" (an infinity mark for spare rounds that never run
## out, the name only for a blade, a dash for rounds not told yet), the one in
## hand brighter; a row of item icons (StatusLooks.item_icon), one per item
## carried. Down: a skull (StatusLooks.skull) over the portrait, its size
## from the bleed-out left (skull_rect): small at first, covering the
## portrait at the moment of death, jumping when a hit takes time off; no
## numbers. Dead: the skull covers the portrait and the block is dimmed.
## Protected after getting up: a small gold shield (StatusLooks.protected_mark).
## Size: BLOCK_SIZE pixels on a 720-pixel-high screen, scaled with the
## screen's height (Hud places the blocks: Hud.column_rects).
## Side effects: redraws itself when its status says status_changed.
## Scope: looks only. The pictures are stand-ins in scripts/status_looks.gd.

## A block's size on a screen 720 pixels high (BASE_HEIGHT); everything below
## is in the same pixels and scales with the screen's height.
const BASE_HEIGHT: float = 720.0
const BLOCK_SIZE: Vector2 = Vector2(150.0, 172.0)
## Inside the block, from the top: the health bar's height, the gap under it,
## the portrait's side (a square, centred), the name's line, each weapon's
## line, the gap above the icon row, and an icon's side and the gap between two.
const PAD: float = 5.0
const BAR_HEIGHT: float = 9.0
const BAR_GAP: float = 4.0
const PORTRAIT_SIDE: float = 72.0
const NAME_LINE: float = 17.0
const WEAPON_LINE: float = 18.0
const ICON_GAP: float = 3.0
const ICON_SIDE: float = 15.0
const ICON_SPACING: float = 4.0
## Font sizes of the name and of the weapon lines, and where in its line each
## sits (its baseline, as a share of the line's height from the top).
const NAME_FONT: int = 13
const WEAPON_FONT: int = 15
const NAME_BASELINE: float = 0.8
const WEAPON_BASELINE: float = 0.8
## The panel behind the block, the health bar's colours (empty, full, low
## below LOW_HEALTH of the maximum, down), the name's colour, and the weapon
## lines' colours, in hand and put away.
const PANEL_COLOR: Color = Color(0.0, 0.0, 0.0, 0.6)
const BAR_BACK: Color = Color(0.2, 0.2, 0.2, 0.9)
const BAR_COLOR: Color = Color(0.3, 0.8, 0.35)
const BAR_LOW_COLOR: Color = Color(0.9, 0.7, 0.2)
const LOW_HEALTH: float = 0.35
const DOWN_COLOR: Color = Color(1.0, 0.45, 0.35)
const NAME_COLOR: Color = Color(0.85, 0.85, 0.85)
const IN_HAND_COLOR: Color = Color(1.0, 1.0, 1.0)
const PUT_AWAY_COLOR: Color = Color(0.6, 0.6, 0.6)
## The whole block, dimmed while its player is dead.
const DEAD_DIM: Color = Color(0.55, 0.55, 0.55, 1.0)
## The skull's side when its player has just gone down, as a share of the
## portrait's (it grows from here to the whole portrait at death). First
## guess, cheap to change.
const SKULL_START: float = 0.2
## The protected mark's side, as a share of the portrait's, in its top right corner.
const MARK_SHARE: float = 0.26
## What a weapon line shows for spare rounds that never run out, and for
## rounds this machine has not been told yet.
const ENDLESS_TEXT: String = "∞"
const UNKNOWN_TEXT: String = "-"

## The status drawn, or null.
var status: PlayerStatus = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


## Shows `shown` (another player's status) from now on.
func show_status(shown: PlayerStatus) -> void:
	if shown == status:
		return
	if status != null and status.status_changed.is_connected(_on_changed):
		status.status_changed.disconnect(_on_changed)
	status = shown
	if status != null:
		status.status_changed.connect(_on_changed)
	_on_changed()


func _on_changed() -> void:
	modulate = DEAD_DIM if status != null and status.dead else Color.WHITE
	queue_redraw()


## The scale of a block on this block's screen size.
func _scale() -> float:
	return size.y / BLOCK_SIZE.y if size.y > 0.0 else 1.0


## The portrait's rectangle inside a block of `block_size` pixels.
static func portrait_rect(block_size: Vector2) -> Rect2:
	var k: float = block_size.y / BLOCK_SIZE.y
	var side: float = PORTRAIT_SIDE * k
	return Rect2((block_size.x - side) / 2.0, (PAD + BAR_HEIGHT + BAR_GAP) * k, side, side)


## The skull's rectangle over `portrait` for a player `down` (or `dead`) with
## `bleed_fraction` of the bleed-out left: none while standing; centred on the
## portrait, SKULL_START of its side when the bleed-out has just begun and
## growing as it runs down, the whole portrait at 0 and when dead.
static func skull_rect(portrait: Rect2, down: bool, dead: bool, bleed_fraction: float) -> Rect2:
	if dead:
		return portrait
	if not down:
		return Rect2(portrait.get_center(), Vector2.ZERO)
	var share: float = lerpf(SKULL_START, 1.0, 1.0 - clampf(bleed_fraction, 0.0, 1.0))
	var side: Vector2 = portrait.size * share
	return Rect2(portrait.get_center() - side / 2.0, side)


## The text of the weapon line for carried place `carry` of `of`: "Rifle  30 /
## 150", "Pistol  12 / ∞", "Machete", or "Rifle  - / -" before the rounds are
## known; "" for a place with no weapon.
static func weapon_line(of: PlayerStatus, carry: int) -> String:
	var kind: int = of.kinds[carry]
	if kind < 0:
		return ""
	var named: String = Weapons.NAMES[kind]
	named = named.left(1).to_upper() + named.substr(1)
	if of.is_melee(carry):
		return named
	if not of.rounds_known(carry):
		return "%s  %s / %s" % [named, UNKNOWN_TEXT, UNKNOWN_TEXT]
	var spare: String = ENDLESS_TEXT if of.is_endless(carry) else str(of.spares[carry])
	return "%s  %d / %s" % [named, of.magazines[carry], spare]


## The icons' rectangles inside a block of `block_size` for `count` items.
static func icon_rects(block_size: Vector2, count: int) -> Array[Rect2]:
	var k: float = block_size.y / BLOCK_SIZE.y
	var top: float = (PAD + BAR_HEIGHT + BAR_GAP + PORTRAIT_SIDE + NAME_LINE + WEAPON_LINE * 2.0 + ICON_GAP) * k
	var result: Array[Rect2] = []
	for i in count:
		result.append(Rect2((PAD + i * (ICON_SIDE + ICON_SPACING)) * k, top, ICON_SIDE * k, ICON_SIDE * k))
	return result


## The rectangles of the item icons this block draws now.
func shown_icon_rects() -> Array[Rect2]:
	return icon_rects(size, status.items().size() if status != null else 0)


## The skull's rectangle this block draws now.
func shown_skull_rect() -> Rect2:
	var portrait: Rect2 = portrait_rect(size)
	if status == null:
		return Rect2(portrait.get_center(), Vector2.ZERO)
	return skull_rect(portrait, status.down, status.dead, status.bleed_fraction)


func _draw() -> void:
	if status == null:
		return
	var k: float = _scale()
	var font: Font = ThemeDB.fallback_font
	draw_rect(Rect2(Vector2.ZERO, size), PANEL_COLOR)
	# The health bar.
	var bar := Rect2(PAD * k, PAD * k, size.x - 2.0 * PAD * k, BAR_HEIGHT * k)
	if status.down or status.dead:
		draw_rect(bar, DOWN_COLOR if status.down else BAR_BACK)
	else:
		draw_rect(bar, BAR_BACK)
		var share: float = clampf(status.health / status.max_health, 0.0, 1.0) if status.max_health > 0.0 else 0.0
		draw_rect(Rect2(bar.position, Vector2(bar.size.x * share, bar.size.y)), BAR_LOW_COLOR if share < LOW_HEALTH else BAR_COLOR)
	# The portrait, the skull over it, the protected mark.
	var portrait: Rect2 = portrait_rect(size)
	StatusLooks.portrait(self, portrait, status.slot)
	var skull: Rect2 = shown_skull_rect()
	if skull.size.x > 0.0:
		StatusLooks.skull(self, skull, status.dead)
	if status.protected:
		var side: float = portrait.size.x * MARK_SHARE
		StatusLooks.protected_mark(self, Rect2(portrait.end.x - side, portrait.position.y, side, side))
	# The name under the portrait.
	var name_size: int = int(NAME_FONT * k)
	var y: float = portrait.end.y + NAME_LINE * k * NAME_BASELINE
	draw_string(font, Vector2(0.0, y), status.name, HORIZONTAL_ALIGNMENT_CENTER, size.x, name_size, NAME_COLOR)
	# The weapons, the one in hand brighter.
	var weapon_size: int = int(WEAPON_FONT * k)
	y = portrait.end.y + NAME_LINE * k
	for carry: int in status.kinds.size():
		var line: String = weapon_line(status, carry)
		if line != "":
			draw_string(font, Vector2(PAD * k, y + WEAPON_LINE * k * WEAPON_BASELINE), line, HORIZONTAL_ALIGNMENT_LEFT, size.x - 2.0 * PAD * k,
				weapon_size, IN_HAND_COLOR if carry == status.in_hand else PUT_AWAY_COLOR)
		y += WEAPON_LINE * k
	# The items.
	var items: Array[int] = status.items()
	var rects: Array[Rect2] = icon_rects(size, items.size())
	for i in items.size():
		StatusLooks.item_icon(self, rects[i], items[i])
