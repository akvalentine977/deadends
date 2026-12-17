extends TestCase
## Checks CityPlan: determinism, start/finish placement, route shape,
## no rubble on the route, barricades (count, place, determinism), reachability, no 2 x 2 street blocks, lot
## rectangles and heights, edge agreement, edge kinds, and the text form.

## Seeds the barricade sweep covers.
const SAMPLE_SEEDS: int = 500
## Most barricades one map may have.
const MAX_BARRICADES_EXPECTED: int = 2
## Barricades that may be walked round: none.
const MOST_BYPASSABLE: int = 0
## First route steps that get no barricade.
const PROTECTED_FIRST_STEPS: int = 2
## Steps at the end of the route that get no barricade.
const EXCLUDED_LAST_STEPS: int = 2


func run() -> void:
	_test_determinism()
	_test_start_finish_and_routes()
	_test_reachability_and_squares()
	_test_street_coverage()
	_test_other_sizes()
	_test_lots_and_heights()
	_test_edges()
	_test_edge_kinds_and_totals()
	_test_big_grid()
	_test_to_text()
	_test_barricades()


func _test_determinism() -> void:
	var a := CityPlan.generate(12345)
	var b := CityPlan.generate(12345)
	check(a.signature() == b.signature() and a.to_text() == b.to_text(), "same seed gives equal signature() and to_text(), got %s vs %s" % [a.signature(), b.signature()])
	var c := CityPlan.generate(2)
	check(c.signature() != a.signature(), "seeds 2 and 12345 give different signatures")


func _test_start_finish_and_routes() -> void:
	var bad_ends := 0
	var bad_route := 0
	var bad_rubble_on_route := 0
	var first_end: String = ""
	var first_route: String = ""
	var first_rubble: String = ""
	for seed: int in range(1, 501):
		var plan := CityPlan.generate(seed)
		var start_ok: bool = plan.is_road(plan.start) and plan.start.y == plan.height - 1
		var finish_ok: bool = plan.is_road(plan.finish) and plan.finish.y == 0
		if not (start_ok and finish_ok):
			bad_ends += 1
			if first_end == "":
				first_end = "seed %d start=%s finish=%s" % [seed, plan.start, plan.finish]
		if plan.route[0] != plan.start or plan.route[plan.route.size() - 1] != plan.finish:
			bad_route += 1
			if first_route == "":
				first_route = "seed %d route ends %s/%s want %s/%s" % [seed, plan.route[0], plan.route[plan.route.size() - 1], plan.start, plan.finish]
			continue
		var step_ok: bool = true
		for i in range(1, plan.route.size()):
			var from: Vector2i = plan.route[i - 1]
			var to: Vector2i = plan.route[i]
			if not plan.is_road(to):
				step_ok = false
				break
			var matched := false
			for dir in 4:
				if from + CityPlan.DIRS[dir] == to:
					matched = true
					if plan.edge(from, dir) == CityPlan.Edge.RUBBLE:
						bad_rubble_on_route += 1
						if first_rubble == "":
							first_rubble = "seed %d rubble between %s and %s" % [seed, from, to]
			if not matched:
				step_ok = false
				break
		if not step_ok:
			bad_route += 1
			if first_route == "":
				first_route = "seed %d route not step by step" % seed
	check(bad_ends == 0, "start on south row, finish on north row in 500 seeds, %d bad (%s)" % [bad_ends, first_end])
	check(bad_route == 0, "route runs start to finish one step at a time in 500 seeds, %d bad (%s)" % [bad_route, first_route])
	check(bad_rubble_on_route == 0, "no rubble on the route in 500 seeds, %d found (%s)" % [bad_rubble_on_route, first_rubble])


func _test_reachability_and_squares() -> void:
	var bad_reach := 0
	var bad_square := 0
	var first_reach: String = ""
	var first_square: String = ""
	for seed: int in range(1, 501):
		var plan := CityPlan.generate(seed)
		var reached: Array[Vector2i] = plan.reachable_from(plan.start)
		if reached.size() != plan.road_cells().size() or not reached.has(plan.finish):
			bad_reach += 1
			if first_reach == "":
				first_reach = "seed %d reached %d of %d roads" % [seed, reached.size(), plan.road_cells().size()]
		var block_found := false
		var block_at := Vector2i.ZERO
		for y in plan.height - 1:
			for x in plan.width - 1:
				if plan.is_road(Vector2i(x, y)) and plan.is_road(Vector2i(x + 1, y)) \
						and plan.is_road(Vector2i(x, y + 1)) and plan.is_road(Vector2i(x + 1, y + 1)):
					block_found = true
					block_at = Vector2i(x, y)
		if block_found:
			bad_square += 1
			if first_square == "":
				first_square = "seed %d has a 2 x 2 street block at %s" % [seed, block_at]
	check(bad_reach == 0, "every street square reachable from start in 500 seeds, %d bad (%s)" % [bad_reach, first_reach])
	check(bad_square == 0, "no 2 x 2 block of street squares in 500 seeds, %d bad (%s)" % [bad_square, first_square])


func _has_empty_window(plan: CityPlan) -> bool:
	for y in range(plan.height - 3):
		for x in range(plan.width - 3):
			var found := false
			for dy in 4:
				for dx in 4:
					if plan.is_road(Vector2i(x + dx, y + dy)):
						found = true
						break
				if found:
					break
			if not found:
				return true
	return false


func _test_street_coverage() -> void:
	var bad := 0
	var first := 0
	for seed: int in range(1, 501):
		if _has_empty_window(CityPlan.generate(seed, 10, 10)):
			bad += 1
			if first == 0:
				first = seed
	check(bad == 0, "street in every 4 x 4 window: %d bad seeds of 500, first bad seed %d" % [bad, first])


func _test_other_sizes() -> void:
	var bad := 0
	for size: int in [6, 14]:
		var count: int = 300 if size == 6 else 50
		for seed: int in range(1, count + 1):
			var plan := CityPlan.generate(seed, size, size)
			if plan.width != size or plan.height != size or plan.reachable_from(plan.start).size() != plan.road_cells().size():
				bad += 1
	check(bad == 0, "all streets reachable on 6 x 6 (300 seeds) and 14 x 14 (50 seeds), %d bad" % bad)


func _test_lots_and_heights() -> void:
	var bad_lots := 0
	var bad_heights := 0
	var first_lot: String = ""
	var first_height: String = ""
	for seed: int in range(1, 501):
		var plan := CityPlan.generate(seed)
		for c: Vector2i in plan.road_cells():
			if plan.lot_ids[plan.index_of(c)] != -1:
				bad_lots += 1
				if first_lot == "":
					first_lot = "seed %d street square %s has lot id %d" % [seed, c, plan.lot_ids[plan.index_of(c)]]
		for y in plan.height:
			for x in plan.width:
				var c := Vector2i(x, y)
				if plan.is_road(c):
					continue
				var id: int = plan.lot_ids[plan.index_of(c)]
				if id < 0 or not plan.lots[id].has_point(c):
					bad_lots += 1
					if first_lot == "":
						first_lot = "seed %d lot square %s has id %d" % [seed, c, id]
		for rect: Rect2i in plan.lots:
			var s: Vector2i = rect.size
			if not ((s.x == 1 and s.y == 1) or (s.x == 2 and s.y == 1) or (s.x == 1 and s.y == 2) or (s.x == 2 and s.y == 2)):
				bad_lots += 1
				if first_lot == "":
					first_lot = "seed %d lot of size %s" % [seed, s]
		if plan.lot_heights.size() != plan.lots.size():
			bad_heights += 1
			if first_height == "":
				first_height = "seed %d %d heights for %d lots" % [seed, plan.lot_heights.size(), plan.lots.size()]
			continue
		for h: float in plan.lot_heights:
			if h < 2.0 * CityPlan.STOREY or h > 6.0 * CityPlan.STOREY:
				bad_heights += 1
				if first_height == "":
					first_height = "seed %d height %.1f out of range" % [seed, h]
	check(bad_lots == 0, "lot squares in lots of size 1x1, 2x1, 1x2 or 2x2 in 500 seeds, %d bad (%s)" % [bad_lots, first_lot])
	check(bad_heights == 0, "one height per lot between 2 and 6 storeys in 500 seeds, %d bad (%s)" % [bad_heights, first_height])


func _test_edges() -> void:
	var bad := 0
	var first: String = ""
	for seed: int in range(1, 501):
		var plan := CityPlan.generate(seed)
		for y in plan.height:
			for x in plan.width:
				var c := Vector2i(x, y)
				for dir in 4:
					var other: Vector2i = c + CityPlan.DIRS[dir]
					if not plan.in_bounds(other):
						continue
					if plan.edge(c, dir) != plan.edge(other, (dir + 2) % 4):
						bad += 1
						if first == "":
							first = "seed %d edge %s dir %d is %d but %s dir %d is %d" % [seed, c, dir, plan.edge(c, dir), other, (dir + 2) % 4, plan.edge(other, (dir + 2) % 4)]
	check(bad == 0, "edge() agrees from both sides in 500 seeds, %d bad (%s)" % [bad, first])


func _test_edge_kinds_and_totals() -> void:
	var bad_kinds := 0
	var first: String = ""
	var any_doors := 0
	var any_wall_lot := 0
	var any_rubble := 0
	for seed: int in range(1, 501):
		var plan := CityPlan.generate(seed)
		for y in plan.height:
			for x in plan.width:
				var c := Vector2i(x, y)
				for dir in 4:
					var other: Vector2i = c + CityPlan.DIRS[dir]
					var e: int = plan.edge(c, dir)
					if not plan.in_bounds(other):
						if plan.is_road(c) and e != CityPlan.Edge.WALL:
							bad_kinds += 1
							if first == "":
								first = "seed %d off-grid side %s dir %d is %d" % [seed, c, dir, e]
						continue
					if plan.is_road(c) and plan.is_road(other):
						if e != CityPlan.Edge.OPEN and e != CityPlan.Edge.RUBBLE and e != CityPlan.Edge.BARRICADE:
							bad_kinds += 1
							if first == "":
								first = "seed %d street-street side %s dir %d is %d" % [seed, c, dir, e]
						if e == CityPlan.Edge.RUBBLE:
							any_rubble += 1
					elif plan.is_road(c) or plan.is_road(other):
						if e != CityPlan.Edge.WALL and e != CityPlan.Edge.DOORS:
							bad_kinds += 1
							if first == "":
								first = "seed %d street-lot side %s dir %d is %d" % [seed, c, dir, e]
						if e == CityPlan.Edge.DOORS:
							any_doors += 1
						if e == CityPlan.Edge.WALL:
							any_wall_lot += 1
	check(bad_kinds == 0, "off-grid sides are WALL, street-lot sides WALL or DOORS, street-street OPEN, RUBBLE or BARRICADE, in 500 seeds, %d bad (%s)" % [bad_kinds, first])
	check(any_doors > 0, "at least one DOORS side in 500 seeds, found %d" % any_doors)
	check(any_wall_lot > 0, "at least one WALL side between street and lot in 500 seeds, found %d" % any_wall_lot)
	check(any_rubble > 0, "at least one RUBBLE pile in 500 seeds, found %d" % any_rubble)


func _test_big_grid() -> void:
	var bad := 0
	var first: String = ""
	var checked := 0
	for seed: int in range(1, 51):
		var plan := CityPlan.generate(seed, 10, 8)
		checked += 1
		if plan.width != 10 or plan.height != 8:
			bad += 1
			if first == "":
				first = "seed %d grid is %d x %d" % [seed, plan.width, plan.height]
			continue
		var reached: Array[Vector2i] = plan.reachable_from(plan.start)
		if reached.size() != plan.road_cells().size() or not reached.has(plan.finish):
			bad += 1
			if first == "":
				first = "seed %d reached %d of %d roads" % [seed, reached.size(), plan.road_cells().size()]
	check(bad == 0, "10 x 8 grid over 50 seeds: size and reachability hold, %d bad of %d (%s)" % [bad, checked, first])


func _test_to_text() -> void:
	var plan := CityPlan.generate(7)
	var text := plan.to_text()
	var lines := text.split("\n")
	var shape_ok: bool = lines.size() == plan.height
	for line: String in lines:
		if line.length() != plan.width:
			shape_ok = false
	var s_count := 0
	var f_count := 0
	for ch: String in text:
		if ch == "S":
			s_count += 1
		elif ch == "F":
			f_count += 1
	check(shape_ok and s_count == 1 and f_count == 1, "seed 7 to_text() is %d lines of %d characters with one S and one F, got %d lines, S=%d F=%d" % [plan.height, plan.width, lines.size(), s_count, f_count])



func _test_barricades() -> void:
	var counts: Array[int] = [0, 0, 0]
	var bad_count := 0
	var bad_place := 0
	var bad_early := 0
	var bad_adjacent := 0
	var bad_rubble := 0
	var bad_edge := 0
	var bad_repeat := 0
	var bad_reach := 0
	var bad_text := 0
	var cut_by_barricade := 0
	var bypassable := 0
	var first_bypass := 0
	var first: String = ""
	for seed: int in range(1, SAMPLE_SEEDS + 1):
		var plan := CityPlan.generate(seed)
		var found: Array[Array] = plan.barricade_edges()
		if found.size() > MAX_BARRICADES_EXPECTED:
			bad_count += 1
			continue
		counts[found.size()] += 1
		if str(found) != str(CityPlan.generate(seed).barricade_edges()):
			bad_repeat += 1
		var total: int = plan.road_cells().size()
		if plan.reachable_from(plan.start).size() != total:
			bad_reach += 1
		var without: Array[Vector2i] = plan.reachable_from(plan.start, false)
		if without.size() > total:
			bad_reach += 1
		if without.size() < total:
			cut_by_barricade += 1
		if ("b" in plan.to_text()) != (found.size() > 0):
			bad_text += 1
		var steps: Array[int] = []
		for pair: Array in found:
			if _can_walk_round(plan, pair[0], pair[1]):
				bypassable += 1
				if first_bypass == 0:
					first_bypass = seed
			var c: Vector2i = pair[0]
			var other: Vector2i = c + CityPlan.DIRS[pair[1]]
			var i: int = plan.route.find(c)
			var j: int = plan.route.find(other)
			if i < 0 or j < 0 or absi(i - j) != 1:
				bad_place += 1
				if first == "":
					first = "seed %d barricade %s-%s is not between consecutive route squares" % [seed, c, other]
				continue
			var k: int = mini(i, j)
			steps.append(k)
			if k < PROTECTED_FIRST_STEPS or k > plan.route.size() - EXCLUDED_LAST_STEPS - 1:
				bad_early += 1
				if first == "":
					first = "seed %d barricade on route step %d of %d" % [seed, k, plan.route.size() - 1]
			for rubble: Array in plan.rubble_edges():
				if rubble[0] == c and rubble[1] == pair[1]:
					bad_rubble += 1
			if plan.edge(c, pair[1]) != CityPlan.Edge.BARRICADE \
					or plan.edge(other, (int(pair[1]) + 2) % 4) != CityPlan.Edge.BARRICADE:
				bad_edge += 1
		steps.sort()
		for n in range(1, steps.size()):
			if steps[n] - steps[n - 1] < 2:
				bad_adjacent += 1
	check(bad_count == 0 and counts[0] > 0 and counts[1] > 0 and counts[2] > 0,
		"0, 1 or 2 barricades a map and each count occurs in %d seeds: %d, %d, %d (%d with more than 2)" % [SAMPLE_SEEDS, counts[0], counts[1], counts[2], bad_count])
	check(bad_place == 0 and bad_early == 0, "every barricade lies between consecutive route squares, not on the first two steps or the last, %d + %d bad (%s)" % [bad_place, bad_early, first])
	check(bad_adjacent == 0, "no two barricades on adjacent route steps, %d bad" % bad_adjacent)
	check(bad_rubble == 0, "no barricade on a rubble edge, %d bad" % bad_rubble)
	check(bad_edge == 0, "edge() says BARRICADE from both sides, %d bad" % bad_edge)
	check(bad_repeat == 0, "the same seed gives the same barricades, %d bad" % bad_repeat)
	check(bad_reach == 0, "every street square is still reachable with barricades counted as passable, %d bad" % bad_reach)
	check(cut_by_barricade > 0, "without breaking barricades some streets are cut off (%d of %d seeds)" % [cut_by_barricade, SAMPLE_SEEDS])
	check(bad_text == 0, "to_text() shows a b exactly on maps with a barricade, %d bad" % bad_text)
	check(bypassable == 0, "no barricade can be walked round in %d seeds (expected %d bypassable, got %d; first bad seed %d)" % [SAMPLE_SEEDS, MOST_BYPASSABLE, bypassable, first_bypass])


## True if the finish can be reached from the start without crossing the one
## edge from `blocked_square` in direction `blocked_dir`, never crossing
## rubble, and crossing every other barricade (they can be shot down). It does
## its own flood fill on edge(), so it does not trust CityPlan's own gate test.
func _can_walk_round(plan: CityPlan, blocked_square: Vector2i, blocked_dir: int) -> bool:
	var blocked_other: Vector2i = blocked_square + CityPlan.DIRS[blocked_dir]
	var seen: Dictionary[Vector2i, bool] = {plan.start: true}
	var queue: Array[Vector2i] = [plan.start]
	var next: int = 0
	while next < queue.size():
		var c: Vector2i = queue[next]
		next += 1
		for dir in 4:
			var other: Vector2i = c + CityPlan.DIRS[dir]
			if not plan.is_road(other) or seen.has(other):
				continue
			var kind: CityPlan.Edge = plan.edge(c, dir)
			if kind == CityPlan.Edge.RUBBLE:
				continue
			if (c == blocked_square and other == blocked_other) or (c == blocked_other and other == blocked_square):
				continue
			if kind == CityPlan.Edge.OPEN or kind == CityPlan.Edge.BARRICADE:
				seen[other] = true
				queue.append(other)
	return seen.has(plan.finish)
