extends TestCase
## Checks the places of a game and the bots that fill them: which places a
## party has, the menu's count and name controls and the joiner's choice, the
## launch arguments, the level creating a bot for every place nobody plays,
## and a bot taking a leaving player's place as it stood.
## A machine joining and taking a bot over needs a second process: that is
## tests/net/slots_driver.gd.

const PHYSICS_FPS: int = 60
## Physics steps for a small change to take effect.
const SETTLE_FRAMES: int = 3
## A made-up machine id for a player that then leaves.
const LEAVER_ID: int = 77
## The health the leaver is left with before it goes.
const LEAVER_HEALTH: float = 35.0
## Metres a taken-over place may be from where its last holder stood.
const PLACE_TOLERANCE: float = 0.25
## Radians its facing may differ: the new bot's brain has had one step to turn it.
const YAW_TOLERANCE: float = 0.1


func run() -> void:
	_check_names()
	_check_party()
	_check_arguments()
	await _check_menu()
	await _check_level()


func _check_names() -> void:
	check(Net.SLOT_NAMES == ["Anthony", "Jeff", "Lynette", "Jessica"] and Net.SLOT_NAMES.size() == Net.MAX_PLAYERS,
		"the four places are named Anthony, Jeff, Lynette and Jessica: %s" % [Net.SLOT_NAMES])
	check(Net.slot_name(2) == "Lynette" and Net.slot_name(-1) == "" and Net.slot_name(4) == "", "a slot's name, and none for a slot that does not exist: '%s', '%s', '%s'" % [Net.slot_name(2), Net.slot_name(-1), Net.slot_name(4)])
	check(Net.slot_named("jessica") == 3 and Net.slot_named(" Jeff ") == 1 and Net.slot_named("Bob") == -1,
		"a name's slot, in any letter case: jessica %d, ' Jeff ' %d, Bob %d" % [Net.slot_named("jessica"), Net.slot_named(" Jeff "), Net.slot_named("Bob")])
	var ids: Array[int] = [Net.bot_id(0), Net.bot_id(1), Net.bot_id(2), Net.bot_id(3)]
	check(ids == [-1, -2, -3, -4], "bot ids are below zero and differ: %s" % [ids])


## What Net makes of a count and a wanted name when a game starts.
func _check_party() -> void:
	var saved: Array = [Net.next_party_size, Net.wanted_slot]
	_party(3, 3)
	check(Net.bots and Net.party_size == 3 and Net.my_slot == 3 and Net.slots_in_play == [0, 1, 3] and Array(Net.free_slots()) == [0, 1],
		"three survivors, playing Jessica: places %s, own %d, free for bots or joiners %s" % [Net.slots_in_play, Net.my_slot, Net.free_slots()])
	_party(1, 1)
	check(Net.bots and Net.party_size == 1 and Net.slots_in_play == [1] and Net.free_slots().is_empty(),
		"one survivor, playing Jeff: places %s, none free: %s" % [Net.slots_in_play, Net.free_slots()])
	_party(4, 0)
	check(Net.slots_in_play == [0, 1, 2, 3] and Array(Net.free_slots()) == [1, 2, 3], "four survivors: places %s, free %s" % [Net.slots_in_play, Net.free_slots()])
	_party(9, 7)
	check(Net.party_size == Net.MAX_PLAYERS and Net.my_slot == 0, "a count of 9 and a slot of 7 are brought into range: %d places, own %d" % [Net.party_size, Net.my_slot])
	_party(0, 2)
	check(not Net.bots and Net.party_size == Net.MAX_PLAYERS and Net.my_slot == 2 and Array(Net.free_slots()) == [0, 1, 3],
		"no count given: four places and no bots: bots=%s, free %s" % [Net.bots, Net.free_slots()])
	check(Net.slot_of(1) == 2 and Net.slot_of(5) == -1 and Net.slot_of(Net.NOBODY) == -1, "who plays which place: this machine %d, a stranger %d, nobody %d" % [Net.slot_of(1), Net.slot_of(5), Net.slot_of(Net.NOBODY)])
	Net.next_party_size = saved[0]
	Net.wanted_slot = saved[1]
	Net._start_party()


func _party(count: int, wanted: int) -> void:
	Net.next_party_size = count
	Net.wanted_slot = wanted
	Net._start_party()


func _check_arguments() -> void:
	var boot: GDScript = load("res://scripts/boot.gd") as GDScript
	var options: Dictionary = boot.parse_launch_arguments(PackedStringArray(["--host", "--players=3", "--name=Lynette"]))
	check(options["players"] == 3 and options["name"] == "Lynette", "--players=3 --name=Lynette are read: %s, '%s'" % [options["players"], options["name"]])
	options = boot.parse_launch_arguments(PackedStringArray(["--host"]))
	check(options["players"] == 0 and options["name"] == "", "neither given: %s, '%s'" % [options["players"], options["name"]])
	options = boot.parse_launch_arguments(PackedStringArray(["--solo", "--players=12"]))
	check(options["players"] == Net.MAX_PLAYERS, "--players=12 is clamped to %d: %s" % [Net.MAX_PLAYERS, options["players"]])
	options = boot.parse_launch_arguments(PackedStringArray(["--solo", "--players=two"]))
	check(options["players"] == 0, "--players=two is not a number and counts as not given: %s" % options["players"])


func _check_menu() -> void:
	var menu := Menu.new()
	root.add_child(menu)
	await physics_frames(1)
	check(menu.count_option.item_count == Menu.MAX_COUNT and menu.player_count() == Menu.DEFAULT_COUNT,
		"the player count offers 1 to %d and starts on %d: %d items, %d" % [Menu.MAX_COUNT, Menu.DEFAULT_COUNT, menu.count_option.item_count, menu.player_count()])
	menu.count_option.select(1)
	check(menu.player_count() == 2, "its second item is 2 survivors, got %d" % menu.player_count())
	check(menu.name_option.item_count == Net.SLOT_NAMES.size() and menu.chosen_slot() == 0 and menu.name_option.get_item_text(3) == "Play as Jessica",
		"the name choice lists the four names and starts on the first: %d items, slot %d, last '%s'" % [menu.name_option.item_count, menu.chosen_slot(), menu.name_option.get_item_text(3)])
	menu.name_option.select(2)
	check(menu.chosen_slot() == 2, "picking the third name gives slot 2, got %d" % menu.chosen_slot())
	check(menu.main_box.visible and not menu.choice_box.visible, "the joiner's choice is hidden to begin with: main %s, choice %s" % [menu.main_box.visible, menu.choice_box.visible])
	var chosen: Array[int] = []
	var cancelled: Array[int] = [0]
	menu.slot_chosen.connect(func(slot: int) -> void: chosen.append(slot))
	menu.choice_cancelled.connect(func() -> void: cancelled[0] += 1)
	menu.show_slot_choice(PackedInt32Array([1, 3]))
	check(menu.choice_box.visible and not menu.main_box.visible, "shown, it takes the place of the usual controls: main %s, choice %s" % [menu.main_box.visible, menu.choice_box.visible])
	var disabled: Array[bool] = []
	for button: Button in menu.slot_buttons:
		disabled.append(button.disabled)
	check(disabled == [true, false, true, false] and menu.slot_buttons[1].text == "Jeff" and menu.slot_buttons[0].text == "Anthony (not free)",
		"offered Jeff and Jessica: those two can be pressed, the others say so: disabled %s, '%s', '%s'" % [disabled, menu.slot_buttons[1].text, menu.slot_buttons[0].text])
	menu.slot_buttons[3].pressed.emit()
	menu.cancel_button.pressed.emit()
	check(chosen == [3] and cancelled[0] == 1, "pressing Jessica says slot 3, and Cancel says cancelled: %s, %d" % [chosen, cancelled[0]])
	menu.hide_slot_choice()
	check(menu.main_box.visible and not menu.choice_box.visible, "hidden again, the usual controls are back: main %s, choice %s" % [menu.main_box.visible, menu.choice_box.visible])
	menu.set_busy(true)
	check(menu.count_option.disabled and menu.name_option.disabled, "busy, the count and the name cannot be changed: %s, %s" % [menu.count_option.disabled, menu.name_option.disabled])
	menu.queue_free()
	await physics_frames(1)


## The level, in the test room, for a party of three with this player as Jeff.
func _check_level() -> void:
	var saved: Array = [Net.next_party_size, Net.wanted_slot, Net.level]
	Net.level = Net.Level.ROOM
	_party(3, 1)
	var main: Node3D = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	main.spawner.max_alive = 0
	await physics_frames(SETTLE_FRAMES)
	var players: Array[Player] = main.all_players()
	var names: Array[String] = []
	for one: Player in players:
		names.append(one.display_name())
	names.sort()
	check(players.size() == 3 and names == ["Anthony", "Jeff", "Lynette"], "a party of three has three players: %d, named %s" % [players.size(), names])
	var me: Player = main.player
	check(me != null and me.is_own() and not me.is_bot() and me.slot == 1 and me.display_name() == "Jeff" and me.peer_id == 1,
		"this machine's own player is Jeff, not a bot: slot %d, id %d" % [me.slot, me.peer_id])
	var bot: Player = main.players_root.get_node_or_null(str(Net.bot_id(0))) as Player
	var other: Player = main.players_root.get_node_or_null(str(Net.bot_id(2))) as Player
	check(bot != null and other != null and main.players_root.get_node_or_null(str(Net.bot_id(1))) == null and main.players_root.get_node_or_null(str(Net.bot_id(3))) == null,
		"the other two places hold bots (Anthony and Lynette), and no bot stands in for Jeff or for Jessica, who is not in this game")
	if bot == null or other == null:
		main.queue_free()
		return
	check(bot.is_bot() and bot.is_local() and not bot.is_own() and not bot.reads_input and bot.display_name() == "Anthony",
		"a bot is moved by the host, is nobody's own, and reads no keyboard: bot=%s, local=%s, own=%s, reads_input=%s" % [bot.is_bot(), bot.is_local(), bot.is_own(), bot.reads_input])
	check(bot.get_node_or_null("BotBrain") is BotBrain and other.get_node_or_null("BotBrain") is BotBrain and me.get_node_or_null("BotBrain") == null,
		"each bot has a brain and the person's player has none")
	var seats: Array[int] = [(bot.get_node("BotBrain") as BotBrain).seat, (other.get_node("BotBrain") as BotBrain).seat]
	check(seats == [0, 1], "the bots have different seats: %s" % [seats])
	check(not bot.camera.current and me.camera.current, "the screen shows the person's view, not a bot's: bot camera %s, own %s" % [bot.camera.current, me.camera.current])
	check(bot.weapon.in_reserve == Player.ENDLESS and me.weapon.in_reserve == me.weapon.data.starting_reserve,
		"a bot's spare rounds never run out, the person's are counted: %d and %d" % [bot.weapon.in_reserve, me.weapon.in_reserve])
	var label := bot.get_node_or_null("NameLabel") as Label3D
	check(label != null and label.text == "Anthony" and me.get_node_or_null("NameLabel") == null, "a bot carries its name over its head, the own player none: '%s'" % (label.text if label != null else "no label"))
	var apart: float = minf(bot.position.distance_to(me.position), minf(bot.position.distance_to(other.position), other.position.distance_to(me.position)))
	check(apart > 1.0, "the three start apart, nearest two %.2f m" % apart)

	# A round restarted: bots come back with the others, rounds endless again.
	bot.health.apply_damage(main.LETHAL_DAMAGE)
	bot.weapon.in_reserve = 3
	await physics_frames(SETTLE_FRAMES)
	check(not bot.is_alive() and main.anyone_alive(), "a dead bot is dead, and the round goes on for the others")
	me.health.apply_damage(main.LETHAL_DAMAGE)
	other.health.apply_damage(main.LETHAL_DAMAGE)
	await physics_frames(SETTLE_FRAMES)
	check(main.can_restart(), "with the person and every bot dead the round can be restarted, can_restart=%s" % main.can_restart())
	main.restart_round()
	await physics_frames(SETTLE_FRAMES)
	check(bot.is_alive() and me.is_alive() and bot.weapon.in_reserve == Player.ENDLESS, "the restart brings the bots back too, with endless rounds: alive=%s, reserve %d" % [bot.is_alive(), bot.weapon.in_reserve])

	# A player of another machine in Jessica's place... which this game does
	# not have: when it leaves, no bot comes.
	main._create_player(LEAVER_ID, Vector3(5.0, 0.0, 5.0), 3, 0.0)
	main._on_peer_left(LEAVER_ID)
	await physics_frames(SETTLE_FRAMES)
	check(main.players_root.get_node_or_null(str(Net.bot_id(3))) == null and main.all_players().size() == 3,
		"a player leaving a place this game does not have brings no bot: %d players" % main.all_players().size())

	# A machine takes Lynette's place by leaving it: the bot that was there is
	# gone (as on a take-over), a player stands in, is hurt, turns, and leaves.
	main._remove_player_everywhere(other.peer_id)
	await physics_frames(SETTLE_FRAMES)
	var leaver: Player = main._create_player(LEAVER_ID, Vector3(4.0, 0.0, -6.0), 2, 1.25)
	leaver.health.apply_damage(leaver.health.max_health - LEAVER_HEALTH)
	var stood: Vector3 = leaver.position
	main._on_peer_left(LEAVER_ID)
	await physics_frames(1)
	var back: Player = main.players_root.get_node_or_null(str(Net.bot_id(2))) as Player
	check(back != null and back.is_bot() and back.display_name() == "Lynette" and main.all_players().size() == 3,
		"when a player leaves, a bot takes its place and name: bot there=%s, %d players" % [back != null, main.all_players().size()])
	if back != null:
		check(back.position.distance_to(stood) < PLACE_TOLERANCE and absf(angle_difference(back.rotation.y, 1.25)) < YAW_TOLERANCE and is_equal_approx(back.health.health, LEAVER_HEALTH),
			"where the player stood, facing the same way, with its health: %.2f m off, yaw %.2f, health %.0f expected %.0f" % [back.position.distance_to(stood), back.rotation.y, back.health.health, LEAVER_HEALTH])
		check(back.get_node_or_null("BotBrain") is BotBrain, "and it has a brain")
	# And a dead one leaves a dead bot.
	main._remove_player_everywhere(Net.bot_id(2))
	await physics_frames(SETTLE_FRAMES)
	leaver = main._create_player(LEAVER_ID, Vector3(4.0, 0.0, -6.0), 2, 0.0)
	leaver.health.apply_damage(main.LETHAL_DAMAGE)
	main._on_peer_left(LEAVER_ID)
	await physics_frames(1)
	back = main.players_root.get_node_or_null(str(Net.bot_id(2))) as Player
	check(back != null and not back.is_alive(), "a dead player leaving leaves a dead bot, alive=%s" % (back.is_alive() if back != null else "no bot"))

	main.queue_free()
	await physics_frames(SETTLE_FRAMES)
	Net.level = saved[2]
	Net.next_party_size = saved[0]
	Net.wanted_slot = saved[1]
	Net._start_party()
