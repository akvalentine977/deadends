extends TestCase
## The other players' status blocks, without a network: the data
## (scripts/player_status.gd, kept by scripts/status_board.gd), the drawing's
## sums (scripts/status_block.gd) and the column's layout (scripts/hud.gd).
## The two-machine side is tests/net/status_driver.gd.
##
## What it pins, every number read from the data files, the rules or the
## scripts' constants, never a literal:
##   G1. on the host the status of a player set up here reports his health
##      and maximum, down and the bleed-out fraction (the host's steps over
##      the level's), the rounds of both weapons (magazine and spare), an
##      endless spare, a blade's NO_ROUNDS, the weapon in hand, the med kits
##      and the protection after getting up; status_changed says a change
##      and is quiet when nothing changed.
##   G2. with N other players (0 to 3) the HUD has N blocks, in slot order,
##      none for the screen's own player (whose slot sits between theirs);
##      the skull is no size while standing, strictly larger at each lower
##      bleed fraction, the portrait's whole rectangle at 0 and when dead; a
##      real downed player's skull grows as he bleeds and jumps when hit; an
##      endless spare prints no number; a machete prints its name only; the
##      kit icons are as many as the kits carried (0, 1, and 2 by hand).
##   G3. at 1280x720, 1920x1080 and 2560x1440 no block's rectangle meets a
##      HUD label's (filled with long texts and shown) or the help bar's,
##      every block lies wholly on screen in the right-hand quarter, and none
##      reaches the scope's lens circle.
##   X1. a bot taking over a leaver's place keeps the protection he had
##      left (Main._on_peer_left through Health.host_protect): the same end
##      step, and still protected.
##   X2. while the help act's bar shows (taking a med kit, the real hold) the
##      use prompt is hidden, and it shows again when the bar goes.
## Side effects: builds the test-room level several times and frees it;
## sets Net's level, difficulty, bots and places for a while and puts them back.

const SETTLE_FRAMES: int = 3
## Made-up client machines whose players the host keeps.
const A_ID: int = 91
const LEAVER_ID: int = 92
## Where players stand out of each other's way.
const SPOTS: Array[Vector3] = [Vector3(-8.0, 0.05, 8.0), Vector3(-4.0, 0.05, 8.0), Vector3(4.0, 0.05, 8.0), Vector3(8.0, 0.05, 8.0)]
## Hit points taken off a hurt player, and rounds fired off a rifle.
const HURT: float = 37.0
const FIRED: int = 7
## Spare rifle rounds set on a player.
const SPARE: int = 41
## The bleed fractions the skull is measured at, highest first.
const FRACTIONS: Array[float] = [1.0, 0.8, 0.6, 0.4, 0.2, 0.0]
## Steps a downed player bleeds between two looks at his skull.
const BLEED_FRAMES: int = 30
## The screens of G3.
const SCREENS: Array[Vector2] = [Vector2(1280.0, 720.0), Vector2(1920.0, 1080.0), Vector2(2560.0, 1440.0)]
## Long texts for the labels, as long as play makes them.
const LONG_AMMO: String = "Reloading...  30 / 150"
const LONG_WEAPON: String = "Assault rifle"
const LONG_WAVE: String = "Wave 12  -  140 left"
const LONG_PROMPT: String = "Hold E  help Lynette up"
const LONG_HELP: String = "Lynette is helping you up"
const LONG_DOWN: String = "DOWN\nBleeding out: 45 s\nWait for a teammate to help you up\nYou carry no pistol: you cannot fight while down"
const LONG_MESSAGE: String = "You died\nWave 12   Kills: 999\nWaiting for the host to restart"
## The pickup of X2: where it lies and the player's feet height.
const SPOT := Vector3(0.0, 0.0, 3.0)
const LIFT: float = 0.05

var _saved: Array = []


func run() -> void:
	_saved = [Net.level, Net.difficulty, Net.bots, Net.slots_in_play.duplicate(), Net.wanted_weapon, Net.wanted_primary, Net.wanted_secondary, Net.room_pickups]
	Net.level = Net.Level.ROOM
	Net.wanted_weapon = Weapons.Kind.PISTOL
	Net.wanted_primary = Weapons.Kind.RIFLE
	Net.wanted_secondary = Weapons.Kind.PISTOL
	Net.room_pickups = false
	add_floor()
	await _check_g1()
	await _check_g2_blocks()
	await _check_g2_drawing()
	await _check_g3()
	await _check_x1()
	await _check_x2()
	Net.level = _saved[0]
	Net.difficulty = _saved[1]
	Net.bots = _saved[2]
	Net.slots_in_play.assign(_saved[3])
	Net.wanted_weapon = _saved[4]
	Net.wanted_primary = _saved[5]
	Net.wanted_secondary = _saved[6]
	Net.room_pickups = _saved[7]
	HitRules.reset()


func _new_level(level: int = Difficulties.BASELINE) -> Node3D:
	Net.difficulty = level
	HitRules.reset()
	var main: Node3D = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	main.spawner.max_alive = 0
	await physics_frames(SETTLE_FRAMES)
	main.player.reads_input = false
	return main


func _free_level(main: Node3D) -> void:
	main.queue_free()
	await physics_frames(SETTLE_FRAMES)
	Net.difficulty = Difficulties.BASELINE


func _place(one: Player, at: Vector3) -> void:
	one.global_position = at
	one.velocity = Vector3.ZERO
	one._net_position = at


# --- G1 ----------------------------------------------------------------------------

func _check_g1() -> void:
	var main: Node3D = await _new_level(Difficulties.Level.NORMAL)
	var me: Player = main.player
	_place(me, SPOTS[0])
	var a: Player = main._create_player(A_ID, SPOTS[1], 1, 0.0, Weapons.Kind.RIFLE, Weapons.Kind.PISTOL)
	var blade: Player = main._create_player(Net.bot_id(2), SPOTS[2], 2, 0.0, Weapons.Kind.SHOTGUN, Weapons.Kind.MACHETE)
	await physics_frames(SETTLE_FRAMES)
	var rifle: Weapon = a.guns[Weapons.Carry.PRIMARY]
	var pistol: Weapon = a.guns[Weapons.Carry.SECONDARY]
	var said: Array[int] = [0]
	var status: PlayerStatus = main.status.status_of(a)
	status.status_changed.connect(func() -> void: said[0] += 1)
	a.health.apply_damage(HURT)
	rifle.set_rounds(rifle.data.magazine_size - FIRED, SPARE)
	a.host_set_med_kits(1)
	status = main.status.status_of(a)
	check(status.name == Net.slot_name(1) and status.slot == 1 and status.peer_id == A_ID, "G1: name '%s', slot %d, id %d" % [status.name, status.slot, status.peer_id])
	check(is_equal_approx(status.health, a.health.max_health - HURT) and is_equal_approx(status.max_health, a.health.max_health),
		"G1: health %.1f of %.1f (expected %.1f)" % [status.health, status.max_health, a.health.max_health - HURT])
	check(not status.down and not status.dead and is_equal_approx(status.bleed_fraction, 1.0), "G1: standing: down %s, dead %s, bleed %.2f" % [status.down, status.dead, status.bleed_fraction])
	var p: int = Weapons.Carry.PRIMARY
	var s: int = Weapons.Carry.SECONDARY
	check(status.kinds[p] == Weapons.Kind.RIFLE and status.magazines[p] == rifle.data.magazine_size - FIRED and status.spares[p] == SPARE,
		"G1: the rifle: kind %d, %d / %d (expected %d / %d)" % [status.kinds[p], status.magazines[p], status.spares[p], rifle.data.magazine_size - FIRED, SPARE])
	var endless: bool = pistol.in_reserve == Player.ENDLESS
	check(endless and status.kinds[s] == Weapons.Kind.PISTOL and status.magazines[s] == pistol.in_magazine and status.is_endless(s),
		"G1: the pistol on the normal level: %d / endless %s (host's %d / %d)" % [status.magazines[s], status.is_endless(s), pistol.in_magazine, pistol.in_reserve])
	check(status.in_hand == p and a.held == p, "G1: the rifle in hand: %d" % status.in_hand)
	check(status.med_kits == 1 and status.items() == [PlayerStatus.Item.MED_KIT], "G1: one med kit: %d, items %s" % [status.med_kits, status.items()])
	check(said[0] == 1, "G1: status_changed said the changes once: %d" % said[0])
	main.status.status_of(a)
	check(said[0] == 1, "G1: and nothing when nothing changed: %d" % said[0])
	a.hold(s)
	check(main.status.status_of(a).in_hand == s and said[0] == 2, "G1: the pistol taken in hand: in hand %d, said %d" % [status.in_hand, said[0]])
	# A blade: no rounds at all.
	var blade_status: PlayerStatus = main.status.status_of(blade)
	check(blade_status.kinds[s] == Weapons.Kind.MACHETE and blade_status.is_melee(s) and blade_status.magazines[s] == PlayerStatus.NO_ROUNDS and blade_status.spares[s] == PlayerStatus.NO_ROUNDS,
		"G1: the machete: kind %d, melee %s, %d / %d" % [blade_status.kinds[s], blade_status.is_melee(s), blade_status.magazines[s], blade_status.spares[s]])
	check(blade_status.kinds[p] == Weapons.Kind.SHOTGUN and blade_status.is_endless(p), "G1: a bot's shotgun spare is endless: %d" % blade_status.spares[p])
	# Down, and the bleed-out fraction.
	a.health.apply_damage(a.health.health)
	await physics_frames(BLEED_FRAMES)
	var rules: DownRules = a.health.down_rules
	status = main.status.status_of(a)
	var expected: float = float(a.health.bleed_steps_left) / float(rules.bleed_out_steps())
	check(status.down and not status.dead and is_equal_approx(status.bleed_fraction, expected) and status.bleed_fraction < 1.0,
		"G1: down: %s, bleed %.4f (host's %d of %d steps: %.4f)" % [status.down, status.bleed_fraction, a.health.bleed_steps_left, rules.bleed_out_steps(), expected])
	# Helped up: protected.
	a.health.host_get_up(rules.revive_health)
	status = main.status.status_of(a)
	check(status.protected and not status.down and is_equal_approx(status.health, rules.revive_health),
		"G1: helped up: protected %s, health %.1f" % [status.protected, status.health])
	a.health.kill()
	status = main.status.status_of(a)
	check(status.dead and not status.down and not status.protected and status.bleed_fraction == 0.0,
		"G1: dead: %s, down %s, protected %s, bleed %.2f" % [status.dead, status.down, status.protected, status.bleed_fraction])
	await _free_level(main)


# --- G2: the column ---------------------------------------------------------------

func _check_g2_blocks() -> void:
	var main: Node3D = await _new_level()
	var me: Player = main.player
	me.slot = 2
	_place(me, SPOTS[2])
	await physics_frames(SETTLE_FRAMES)
	check(main.hud.status_blocks.is_empty(), "G2: alone, no block: %d" % main.hud.status_blocks.size())
	var made: Array[Player] = []
	for slot: int in [3, 0, 1]:
		made.append(main._create_player(Net.bot_id(slot), SPOTS[slot], slot, 0.0, main.BOT_WEAPON, main.BOT_OTHER))
		await physics_frames(SETTLE_FRAMES)
		var names: Array[String] = []
		for block: StatusBlock in main.hud.status_blocks:
			names.append(block.status.name if block.status != null else "?")
		var wanted: Array[String] = []
		for slot_name: int in [0, 1, 3]:
			if made.any(func(one: Player) -> bool: return one.slot == slot_name):
				wanted.append(Net.slot_name(slot_name))
		check(names == wanted and not names.has(Net.slot_name(me.slot)),
			"G2: with %d others the column shows %s in slot order, none for the own player %s: %s" % [made.size(), wanted, Net.slot_name(me.slot), names])
	# A player leaving: the column follows.
	main._remove_player(Net.bot_id(1))
	await physics_frames(SETTLE_FRAMES)
	var left: Array[String] = []
	for block: StatusBlock in main.hud.status_blocks:
		left.append(block.status.name)
	check(left == [Net.slot_name(0), Net.slot_name(3)], "G2: one leaves: %s" % [left])
	await _free_level(main)


# --- G2: the drawing's sums ---------------------------------------------------------

func _check_g2_drawing() -> void:
	var portrait: Rect2 = StatusBlock.portrait_rect(StatusBlock.BLOCK_SIZE)
	check(StatusBlock.skull_rect(portrait, false, false, 1.0).get_area() == 0.0, "G2: standing, the skull has no size: %s" % StatusBlock.skull_rect(portrait, false, false, 1.0))
	var areas: Array[float] = []
	for fraction: float in FRACTIONS:
		areas.append(StatusBlock.skull_rect(portrait, true, false, fraction).get_area())
	var growing: bool = true
	for i in range(1, areas.size()):
		growing = growing and areas[i] > areas[i - 1]
	check(growing and areas[0] > 0.0, "G2: down, the skull is strictly larger at each lower bleed fraction %s: areas %s" % [FRACTIONS, areas])
	check(StatusBlock.skull_rect(portrait, true, false, 0.0) == portrait and StatusBlock.skull_rect(portrait, false, true, 0.0) == portrait,
		"G2: at fraction 0, and dead, the skull is the portrait's whole rectangle %s: %s, %s" % [portrait, StatusBlock.skull_rect(portrait, true, false, 0.0), StatusBlock.skull_rect(portrait, false, true, 0.0)])
	# The lines: endless, a blade, rounds not known.
	var line_status := PlayerStatus.new()
	line_status.kinds = [Weapons.Kind.PISTOL, Weapons.Kind.RIFLE]
	line_status.magazines = [12, 30]
	line_status.spares = [Player.ENDLESS, 150]
	var pistol_line: String = StatusBlock.weapon_line(line_status, Weapons.Carry.SECONDARY)
	var spare_part: String = pistol_line.get_slice("/", 1)
	check(pistol_line.contains(StatusBlock.ENDLESS_TEXT) and not _has_digit(spare_part), "G2: an endless spare prints no number: '%s'" % pistol_line)
	check(StatusBlock.weapon_line(line_status, Weapons.Carry.PRIMARY) == "Rifle  30 / 150", "G2: a counted gun: '%s'" % StatusBlock.weapon_line(line_status, Weapons.Carry.PRIMARY))
	line_status.kinds[Weapons.Carry.SECONDARY] = Weapons.Kind.MACHETE
	line_status.magazines[Weapons.Carry.SECONDARY] = PlayerStatus.NO_ROUNDS
	line_status.spares[Weapons.Carry.SECONDARY] = PlayerStatus.NO_ROUNDS
	var blade_line: String = StatusBlock.weapon_line(line_status, Weapons.Carry.SECONDARY)
	check(blade_line == "Machete" and not _has_digit(blade_line), "G2: a machete prints its name only: '%s'" % blade_line)
	line_status.magazines[Weapons.Carry.PRIMARY] = PlayerStatus.UNKNOWN
	var unknown_line: String = StatusBlock.weapon_line(line_status, Weapons.Carry.PRIMARY)
	check(not _has_digit(unknown_line), "G2: rounds not told yet print no number: '%s'" % unknown_line)
	# Icons, and the skull of a real downed player in a real block.
	var main: Node3D = await _new_level()
	var bot: Player = main._create_player(Net.bot_id(1), SPOTS[1], 1, 0.0, main.BOT_WEAPON, main.BOT_OTHER)
	await physics_frames(SETTLE_FRAMES)
	var block: StatusBlock = main.hud.status_blocks[0] if main.hud.status_blocks.size() > 0 else null
	check(block != null and block.status != null and block.status.peer_id == bot.peer_id, "G2: (setup) the bot has a block")
	if block == null:
		await _free_level(main)
		return
	for kits: int in [0, 1]:
		bot.host_set_med_kits(kits)
		await physics_frames(SETTLE_FRAMES)
		check(block.shown_icon_rects().size() == kits and block.status.med_kits == kits, "G2: %d kits carried, %d icons" % [kits, block.shown_icon_rects().size()])
	var hand := PlayerStatus.new()
	hand.med_kits = 2
	block.show_status(hand)
	check(block.shown_icon_rects().size() == 2, "G2: two kits (set by hand), two icons: %d" % block.shown_icon_rects().size())
	await physics_frames(SETTLE_FRAMES)
	check(block.status != null and block.status.peer_id == bot.peer_id, "G2: (setup) the block shows the bot again")
	check(block.shown_skull_rect().get_area() == 0.0, "G2: the standing bot's block has no skull: %s" % block.shown_skull_rect())
	bot.health.apply_damage(bot.health.health)
	await physics_frames(1)
	var first: float = block.shown_skull_rect().get_area()
	await physics_frames(BLEED_FRAMES)
	var later: float = block.shown_skull_rect().get_area()
	bot.health.apply_damage(1.0)
	await physics_frames(1)
	var hit: float = block.shown_skull_rect().get_area()
	var rules: DownRules = bot.health.down_rules
	check(first > 0.0 and later > first, "G2: down, the bot's skull grows as he bleeds: %.1f then %.1f after %d steps" % [first, later, BLEED_FRAMES])
	var slice_growth: float = (StatusBlock.skull_rect(block.portrait_rect(block.size), true, false, float(rules.bleed_out_steps() - BLEED_FRAMES - rules.hit_slice_steps()) / float(rules.bleed_out_steps())).get_area()
		- StatusBlock.skull_rect(block.portrait_rect(block.size), true, false, float(rules.bleed_out_steps() - BLEED_FRAMES) / float(rules.bleed_out_steps())).get_area())
	check(hit - later > slice_growth * 0.5, "G2: a hit while down makes it jump: %.1f to %.1f (a slice is worth about %.1f)" % [later, hit, slice_growth])
	bot.health.kill()
	await physics_frames(1)
	check(block.shown_skull_rect() == block.portrait_rect(block.size) and block.modulate == StatusBlock.DEAD_DIM,
		"G2: dead: the skull covers the portrait and the block is dimmed: %s, %s" % [block.shown_skull_rect(), block.modulate])
	await _free_level(main)


func _has_digit(text: String) -> bool:
	for c: String in text:
		if c >= "0" and c <= "9":
			return true
	return false


# --- G3: the layout ------------------------------------------------------------------

func _check_g3() -> void:
	for screen: Vector2 in SCREENS:
		var view := SubViewport.new()
		view.size = Vector2i(screen)
		view.disable_3d = true
		root.add_child(view)
		var hud := Hud.new()
		view.add_child(hud)
		await physics_frames(1)
		hud.set_weapon(LONG_WEAPON)
		hud.set_ammo(30, 150)
		hud.set_reloading(true)
		hud.set_kills(999)
		hud.set_wave(LONG_WAVE)
		hud.set_section(Sections.status_text(Sections.DEFAULT_COUNT - 1, Sections.DEFAULT_COUNT))
		hud.set_difficulty(Difficulties.display_name(Difficulties.Level.NORMAL))
		hud.set_med_kits(Player.MAX_MED_KITS + 1)
		hud.set_health(100.0, 100.0)
		hud.set_prompt(LONG_PROMPT)
		hud.set_down(LONG_DOWN)
		hud.show_message(LONG_MESSAGE)
		hud.set_help(LONG_HELP, 0.5)
		hud.prompt_label.visible = true
		var others: Array[PlayerStatus] = []
		for i in StatusBoard.MAX_OTHERS:
			others.append(PlayerStatus.new())
		hud.set_others(others)
		await physics_frames(2)
		var labels: Array[Control] = [hud.crosshair, hud.health_label, hud.med_kit_label, hud.ammo_label, hud.kills_label, hud.wave_label,
			hud.section_label, hud.difficulty_label, hud.message_label, hud.prompt_label, hud.down_label, hud.help_label, hud.help_bar]
		var empty: int = 0
		var overlaps: Array[String] = []
		for label: Control in labels:
			var rect: Rect2 = label.get_global_rect()
			if rect.get_area() <= 0.0:
				empty += 1
			for block: StatusBlock in hud.status_blocks:
				if block.get_global_rect().intersects(rect):
					overlaps.append("%s %s meets %s %s" % [label.name, rect, block.name, block.get_global_rect()])
		check(empty == 0, "G3 %s: every HUD label has a size to test against: %d have none" % [screen, empty])
		check(overlaps.is_empty() and hud.status_blocks.size() == StatusBoard.MAX_OTHERS, "G3 %s: no block meets a HUD label: %s" % [screen, overlaps])
		var outside: Array[String] = []
		var radius: float = Hud.scope_lens_radius(screen)
		var centre: Vector2 = Hud.scope_reticle_centre(screen)
		for block: StatusBlock in hud.status_blocks:
			var rect: Rect2 = block.get_global_rect()
			var nearest := Vector2(clampf(centre.x, rect.position.x, rect.end.x), clampf(centre.y, rect.position.y, rect.end.y))
			if not Rect2(Vector2.ZERO, screen).encloses(rect) or rect.position.x < screen.x * 0.75 or nearest.distance_to(centre) <= radius:
				outside.append("%s %s" % [block.name, rect])
		check(outside.is_empty(), "G3 %s: every block wholly on screen, in the right-hand quarter (x >= %.0f), clear of the lens (radius %.0f): %s" % [screen, screen.x * 0.75, radius, outside])
		view.queue_free()
		await physics_frames(1)


# --- X1: a bot over a leaver keeps the protection ---------------------------------------

func _check_x1() -> void:
	var main: Node3D = await _new_level(Difficulties.Level.NORMAL)
	# After the level is made, so that it fills no place with a bot itself.
	Net.bots = true
	Net.slots_in_play.assign([0, 1])
	_place(main.player, SPOTS[0])
	var leaver: Player = main._create_player(LEAVER_ID, SPOTS[1], 1, 0.0, Weapons.Kind.RIFLE, Weapons.Kind.PISTOL)
	await physics_frames(SETTLE_FRAMES)
	leaver.health.apply_damage(leaver.health.health)
	leaver.health.host_get_up(leaver.health.down_rules.revive_health)
	await physics_frames(SETTLE_FRAMES)
	var end_step: int = leaver.health._protected_until
	var left: int = leaver.health.protect_steps_left()
	main._on_peer_left(LEAVER_ID)
	var bot: Player = main.players_root.get_node_or_null(str(Net.bot_id(1))) as Player
	check(bot != null, "X1: (setup) a bot took the leaver's place")
	if bot != null:
		check(bot.is_protected() and bot.health._protected_until == end_step,
			"X1: the bot keeps the protection the leaver had left (%d steps): protected %s, ends at step %d (leaver's %d)" % [left, bot.is_protected(), bot.health._protected_until, end_step])
	await _free_level(main)
	Net.bots = _saved[2]
	Net.slots_in_play.assign(_saved[3])


# --- X2: no prompt under the bar --------------------------------------------------------

func _check_x2() -> void:
	var main: Node3D = await _new_level()
	var me: Player = main.player
	var kit: int = main.pickups.host_place_at(Pickups.Kind.MED_KIT, SPOT)
	_place(me, SPOT + Vector3(0.0, LIFT, Pickups.REACH * 0.5))
	var to: Vector3 = SPOT - me.global_position
	me.rotation.y = atan2(-to.x, -to.z)
	await physics_frames(SETTLE_FRAMES)
	var offer: String = main.hud.prompt_label.text
	check(kit >= 0 and offer != "" and main.hud.prompt_label.visible and not main.hud.help_bar.visible,
		"X2: in reach of the kit the offer shows: '%s', shown %s" % [offer, main.hud.prompt_label.visible])
	me.wants_use = true
	var hidden: Array[int] = [0]
	var bar: Array[int] = [0]
	for i in Difficulties.current().pickup_steps() / 2:
		await physics_frames(1)
		if main.hud.help_bar.visible:
			bar[0] += 1
			if not main.hud.prompt_label.visible:
				hidden[0] += 1
	check(bar[0] > 0 and hidden[0] == bar[0], "X2: while the 'Taking the med kit' bar shows the prompt is hidden: on %d of %d steps ('%s' under '%s')" % [
		hidden[0], bar[0], main.hud.prompt_label.text, main.hud.help_label.text])
	me.wants_use = false
	await physics_frames(SETTLE_FRAMES)
	check(not main.hud.help_bar.visible and main.hud.prompt_label.visible and main.hud.prompt_label.text != "",
		"X2: let go, the bar goes and the prompt shows again: bar %s, prompt %s '%s'" % [main.hud.help_bar.visible, main.hud.prompt_label.visible, main.hud.prompt_label.text])
	await _free_level(main)
