class_name StatusLooks
extends RefCounted
## StatusLooks -- the stand-in pictures of a status block, drawn in code from
## plain shapes: the portrait, the skull, the protected mark and the item
## icons.
##
## Purpose: the ONE place the art side replaces them. Each picture is one
## static function drawing into `canvas` (the block, a CanvasItem, inside its
## own _draw) within `rect`; a real look replaces the function's body (a
## texture drawn with canvas.draw_texture_rect, say) and nothing else
## changes:
##     portrait(canvas, rect, slot)   the character's picture, per place
##     skull(canvas, rect)            the skull over the portrait while down
##     protected_mark(canvas, rect)   the mark of the protection after getting up
##     item_icon(canvas, rect, item)  one carried item (PlayerStatus.Item)
## Side effects: draw calls on `canvas` only; must be called from its _draw.
## Scope: looks only; nothing here is read by any rule. Headless runs never
## draw, so none of this is needed there. The decimals inside each function
## are the shapes' proportions, as shares of `rect`: they are the drawing
## itself, not numbers any rule or test reads.

## The portrait's tile behind the silhouette.
const TILE_COLOR: Color = Color(0.12, 0.13, 0.15)
## The silhouette's colour per place (Net.SLOT_NAMES order). Stand-ins.
const SLOT_TINTS: Array[Color] = [
	Color(0.35, 0.55, 0.85), Color(0.85, 0.55, 0.3),
	Color(0.45, 0.75, 0.4), Color(0.75, 0.45, 0.75),
]
## The silhouette: the head's radius and centre height, and the shoulders'
## top, as shares of the tile's size.
const HEAD_RADIUS: float = 0.2
const HEAD_HEIGHT: float = 0.38
const SHOULDERS_TOP: float = 0.62
## The skull's bone and its holes, and the veil drawn over the portrait
## behind a full skull (dead), so it covers it.
const BONE_COLOR: Color = Color(0.92, 0.9, 0.82)
const HOLE_COLOR: Color = Color(0.08, 0.06, 0.06)
const VEIL_COLOR: Color = Color(0.05, 0.04, 0.04)
## How many straight pieces a round shape is drawn with.
const ROUND_POINTS: int = 24
## The protected mark: a gold shield.
const MARK_COLOR: Color = Color(1.0, 0.82, 0.25)
## Each item's icon: [tile colour, mark colour, mark shape]. A new item (a
## grenade) is one more entry and one more PlayerStatus.Item value.
enum Mark { CROSS, ROUND }
const ITEM_ICONS: Dictionary = {
	PlayerStatus.Item.MED_KIT: [Color(0.95, 0.95, 0.95), Color(0.85, 0.1, 0.1), Mark.CROSS],
}


## The character's picture: a plain head-and-shoulders silhouette, tinted by
## place, on a dark tile.
static func portrait(canvas: CanvasItem, rect: Rect2, slot: int) -> void:
	canvas.draw_rect(rect, TILE_COLOR)
	var tint: Color = SLOT_TINTS[slot % SLOT_TINTS.size()] if slot >= 0 else SLOT_TINTS[0]
	var size: float = minf(rect.size.x, rect.size.y)
	var middle: float = rect.position.x + rect.size.x / 2.0
	canvas.draw_circle(Vector2(middle, rect.position.y + rect.size.y * HEAD_HEIGHT), size * HEAD_RADIUS, tint)
	var top: float = rect.position.y + rect.size.y * SHOULDERS_TOP
	var bottom: float = rect.end.y
	var half: float = rect.size.x * 0.38
	canvas.draw_colored_polygon(PackedVector2Array([
		Vector2(middle - half * 0.45, top), Vector2(middle + half * 0.45, top),
		Vector2(middle + half, top + (bottom - top) * 0.45), Vector2(middle + half, bottom),
		Vector2(middle - half, bottom), Vector2(middle - half, top + (bottom - top) * 0.45)]), tint)


## The skull, filling `rect`: a round cranium, two dark eyes, a nose and a jaw
## with teeth. With `veil` the whole rect is darkened first (dead).
static func skull(canvas: CanvasItem, rect: Rect2, veil: bool = false) -> void:
	if rect.size.x <= 0.0 or rect.size.y <= 0.0:
		return
	if veil:
		canvas.draw_rect(rect, VEIL_COLOR)
	var w: float = rect.size.x
	var h: float = rect.size.y
	var p: Vector2 = rect.position
	var cranium := Vector2(p.x + w * 0.5, p.y + h * 0.42)
	_ellipse(canvas, cranium, Vector2(w * 0.46, h * 0.4), BONE_COLOR)
	canvas.draw_rect(Rect2(p.x + w * 0.27, p.y + h * 0.62, w * 0.46, h * 0.3), BONE_COLOR)
	_ellipse(canvas, Vector2(p.x + w * 0.33, p.y + h * 0.45), Vector2(w * 0.11, h * 0.11), HOLE_COLOR)
	_ellipse(canvas, Vector2(p.x + w * 0.67, p.y + h * 0.45), Vector2(w * 0.11, h * 0.11), HOLE_COLOR)
	canvas.draw_colored_polygon(PackedVector2Array([
		Vector2(p.x + w * 0.5, p.y + h * 0.56), Vector2(p.x + w * 0.45, p.y + h * 0.66),
		Vector2(p.x + w * 0.55, p.y + h * 0.66)]), HOLE_COLOR)
	for i in 4:
		var x: float = p.x + w * (0.34 + 0.08 * float(i + 1))
		canvas.draw_line(Vector2(x, p.y + h * 0.76), Vector2(x, p.y + h * 0.92), HOLE_COLOR, maxf(w * 0.02, 1.0))


## The protection after getting up: a small gold shield in `rect`.
static func protected_mark(canvas: CanvasItem, rect: Rect2) -> void:
	var p: Vector2 = rect.position
	var s: Vector2 = rect.size
	canvas.draw_colored_polygon(PackedVector2Array([
		p, Vector2(p.x + s.x, p.y), Vector2(p.x + s.x, p.y + s.y * 0.55),
		Vector2(p.x + s.x * 0.5, p.y + s.y), Vector2(p.x, p.y + s.y * 0.55)]), MARK_COLOR)


## One carried item's icon (ITEM_ICONS): a small tile with its mark.
static func item_icon(canvas: CanvasItem, rect: Rect2, item: int) -> void:
	var look: Array = ITEM_ICONS.get(item, [Color.GRAY, Color.BLACK, Mark.ROUND])
	canvas.draw_rect(rect, look[0])
	var middle: Vector2 = rect.get_center()
	var arm: float = rect.size.x * 0.32
	var thick: float = rect.size.x * 0.2
	match int(look[2]):
		Mark.CROSS:
			canvas.draw_rect(Rect2(middle.x - arm, middle.y - thick / 2.0, arm * 2.0, thick), look[1])
			canvas.draw_rect(Rect2(middle.x - thick / 2.0, middle.y - arm, thick, arm * 2.0), look[1])
		_:
			canvas.draw_circle(middle, arm, look[1])


static func _ellipse(canvas: CanvasItem, centre: Vector2, radii: Vector2, color: Color) -> void:
	var points := PackedVector2Array()
	for i in ROUND_POINTS:
		var a: float = TAU * float(i) / float(ROUND_POINTS)
		points.append(centre + Vector2(cos(a) * radii.x, sin(a) * radii.y))
	canvas.draw_colored_polygon(points, color)
