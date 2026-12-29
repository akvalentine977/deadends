extends Node3D
## Main -- the level: a city generated from the map seed (or the one grey
## room the game began with), up to four players, and waves of zombies that
## keep growing until everyone is dead.
##
## Purpose: builds the level in code, creates one Player per person in the
## game, starts the zombie spawner and wires the local player to the HUD.
## Which level is Net.level: CITY makes a CityPlan from the seed and has
## CityBuilder turn it into boxes; ROOM builds the fixed test room (floor,
## four walls, a few crates), which the tests use. It also runs the round: when every
## player is dead the host can press Enter to start again.
## Networking: the host decides who exists. Every machine knows the map seed
## before this scene loads (Net.map_seed, sent in the host's welcome), builds
## the level from it, and only then asks the host for the world
## (request_world); the host answers
## with every player and zombie already there, then tells everyone to create
## the newcomer's player. When a machine leaves, the host removes its player.
## Barricades: a newcomer is sent every barricade's health with the rest of the
## world, and a round restart mends them all on every machine.
## Runs and sections (city only; rules in scripts/sections.gd): the host
## checks every physics step whether every living player is inside the safe
## room (scripts/safe_room.gd) with its door closed. When they are the section is complete: zombies are cleared from
## every machine and spawning stops (nothing can hurt anyone during the
## change), and the host loads the next section everywhere at once: no
## message and no wait (`section_pause` is 0 in play). The last section
## ends the run instead, with a message
## (_receive_section). Loading a section, on every machine, TEARS DOWN the
## City node (buildings, rubble, barricades, the safe room and its door, the finish pillar) and the
## Navigation node, and builds both again from the new section's seed; the
## host also clears the zombies and kills, resets the waves, brings every
## player back alive with full health and a full gun at the new start. What
## SURVIVES is this node and everything else under it: the network session,
## the Player nodes (same names, so messages still find them), the HUD, the
## spawner and waves nodes, and the hit-rate buckets (scripts/hit_rules.gd).
## After the last section the run is over (RUN_OVER): the run-complete
## message stays until the host presses Enter, which starts a new run. Everyone
## dying restarts the same section, as before. A late joiner is sent the
## section first thing in request_world, and rebuilds if the host moved on
## while it was loading. The test room has no finish and no sections.
## Side effects: adds all of those as child nodes, sends the messages above,
## and returns to the menu scene when the session ends. Writes no files.
## Going down (scripts/health.gd, numbers in the difficulty level's file, read
## through scripts/down_rules.gd): a player
## at zero health is DOWN, not dead, and a standing teammate can help him up
## by holding the use action beside him (the help act: scripts/help_acts.gd,
## the HelpActs child). The run FAILS when nobody is standing: the host then
## kills every downed player at once (_check_run_failed), so a failed run is
## exactly today's everyone-dead state, with the same message and the same
## Enter. Alone with no bots, going down therefore ends the run at once. A
## restart, a new section and a beaten wave treat the downed as they treat the
## dead: everyone stands at full health (a wave's end also brings them to a
## start point, as it does the dead). Safe room: a downed player counts as
## living (he can still be saved), so one outside holds the section's end
## back; a dead one does not. A newcomer taking over a downed bot is down with
## the bot's bleed-out left, and a bot taking over a downed leaver the same;
## either way a place taken over while protected after getting up
## (Health.host_protect) keeps the protection left.
## The use action (use_choice, for the own player and for bots alike): a
## downed teammate in reach is helped up; else a pickup he may take in reach
## and faced is taken (held for the level's pickup_seconds: a help act of
## kind PICKUP); else a door in reach is worked; else a med kit is used on
## the nearest faced hurt teammate in reach; else on oneself, when hurt.
## (The door stays above the kit: a hurt player carrying a kit could
## otherwise never work a door, his self-heal claiming every press.) Nothing
## is offered or done that the hold would not do: with no kit and no pickup
## (the baseline) it is exactly the revive and the door, as before. A pickup
## in reach he may not take is offered nothing, and the HUD says why
## (PROMPT_TAKE_REFUSED) when nothing else claims the use action.
## Med kits and ammunition piles (scripts/pickups.gd, the Pickups child): the
## host lays the section's when the level or a section starts (none on the
## baseline, none in the test room unless --room-pickups), puts them back on
## a restart (and forgets who used which pile), and sends a late joiner
## those still lying (and which piles its place has used up) before its
## player.
## Status blocks (scripts/status_board.gd, the StatusBoard child): every
## physics step the HUD is given the other players' PlayerStatus, in slot
## order. The host sends each player's rounds and med kits to every machine
## (at most one message per player per StatusBoard.SEND_STEPS, the last one
## always), a late joiner every player's before its own player, and a place
## taken over at once.
## Kits carried (Player.med_kits, the host's): the level's starting_kits for
## every player and bot when made, on a restart and on a new run; the
## safe room gives one to whoever has none when the next section begins
## (DifficultyData.safe_room_kit); a newcomer taking a bot's place carries
## the bot's, and a bot taking a leaver's place the leaver's.
## Scope: one level scene per session; the city inside it is rebuilt for each
## section. The safe room holds nothing (its kit is given as the next section
## begins), and there is no score between sections (load_section is the
## place for one).
## Difficulty (scripts/difficulties.gd; Net.difficulty, the same on every
## machine for the whole session): the waves take the level's zombie numbers
## here, the spawner scales each zombie it makes, the guns start with the
## level's rounds, and the HUD names the level. A section reached through the
## safe room gives the level's restock (DifficultyData.restock_fraction of
## what each gun is missing); a restart after everyone died, a beaten wave's
## return of the dead and a new run give everything, as before.
## Places and bots (Net has the places): on the host, every place of the
## game that no machine plays holds a bot when Net.bots is on: a Player with
## the id Net.bot_id(slot) and a BotBrain child, created on every machine
## like any player. A machine that joins has picked a place before it loads;
## when it asks for the world, that place's bot is removed everywhere and
## the newcomer's player is created where the bot stood, facing the same
## way, with the bot's health (dead if it was dead) and, for each carried
## weapon of the same kind as the bot's, the bot's magazine (spare rounds are
## the newcomer's own: a bot's never run out); the host's count of the
## newcomer's rounds is then sent to it alone. When a machine leaves,
## a bot takes its player's place the same way (with full, endless rounds). A bot's use intent works a
## door in its reach, on the host (_handle_bot_use).
## What a bot has in hand and what it carries besides.
const BOT_WEAPON: int = Weapons.Kind.RIFLE
const BOT_OTHER: int = Weapons.Kind.PISTOL

## The use key: every machine watches its own player's `wants_use` intent
## (_handle_use), shows what it would do when a safe room's door is in
## reach, and passes a fresh press to the door, which asks the host.
## Every section after the first begins inside a safe room (City/StartRoom)
## with its door closed: the players open it and walk out into the new map.

const PLAYER_SCENE: PackedScene = preload("res://scenes/player.tscn")
const ZOMBIE_SCENE: PackedScene = preload("res://scenes/zombie.tscn")
const MENU_SCENE_PATH: String = "res://scenes/menu.tscn"

## Inside width and depth of the room, in metres.
const ROOM_SIZE: float = 30.0
const WALL_HEIGHT: float = 4.0
const WALL_THICKNESS: float = 0.5

## Where players start in the test room, one per person, near its middle. Everyone
## starts facing north (-Z); the later ones stand ahead of the first so the
## players can see each other at the start.
const PLAYER_SPAWNS: Array[Vector3] = [
	Vector3(0.0, 0.0, 0.0), Vector3(1.5, 0.0, -2.0),
	Vector3(-1.5, 0.0, -2.0), Vector3(3.0, 0.0, -0.5),
]

## Where zombies appear in the test room: sixteen points round the walls, 2 m
## in from them.
const SPAWN_POINTS: Array[Vector3] = [
	Vector3(-13.0, 0.0, -13.0), Vector3(13.0, 0.0, -13.0),
	Vector3(-13.0, 0.0, 13.0), Vector3(13.0, 0.0, 13.0),
	Vector3(0.0, 0.0, -13.0), Vector3(0.0, 0.0, 13.0),
	Vector3(-13.0, 0.0, 0.0), Vector3(13.0, 0.0, 0.0),
	Vector3(-6.5, 0.0, -13.0), Vector3(6.5, 0.0, -13.0),
	Vector3(-6.5, 0.0, 13.0), Vector3(6.5, 0.0, 13.0),
	Vector3(-13.0, 0.0, -6.5), Vector3(-13.0, 0.0, 6.5),
	Vector3(13.0, 0.0, -6.5), Vector3(13.0, 0.0, 6.5),
]
## Most zombies alive at once. 150 took a third of the time available per
## physics step on `gaming` (measured 2026-12-16); slower PCs need the margin.
const MAX_ZOMBIES: int = 100

## Crates for cover: [centre x, centre z, width, height, depth].
const CRATES: Array[Array] = [
	[4.0, -5.0, 1.4, 1.2, 1.4],
	[-6.0, -3.0, 2.4, 1.0, 1.2],
	[-3.0, 7.0, 1.2, 2.2, 1.2],
	[8.0, 6.0, 3.0, 1.2, 1.2],
	[0.0, -10.0, 1.2, 1.2, 3.0],
]

## What the section is doing. PLAYING: the finish is watched. COMPLETE: the
## door is shut on everyone and the next section is about to load. RUN_OVER: the last section
## is done and the host's Enter starts a new run. The host decides it; the
## other machines are told. The test room is always PLAYING.
enum SectionState { PLAYING, COMPLETE, RUN_OVER }
## Seconds between a section's completion and the loading of the next. 0 in
## play: the next map loads at once, behind the closed doors, and the only
## wait is the loading itself. Tests lengthen it to act inside that gap,
## which in play is as long as a map takes to load.
var section_pause: float = 0.0
## Seconds after a section starts before the finish is watched: a client's
## position sent before it was moved to the new start may still arrive, and
## must not count as standing at the new finish.
const SECTION_SETTLE: float = 1.0
## What the use action is offered for at the safe room's door, after the use
## action's current binding (GameInput), as the other offers are.
const PROMPT_CLOSE_DOOR: String = "%s  close the door"
const PROMPT_OPEN_DOOR: String = "%s  open the door"
## Shown in place of the offer to close while somebody stands in the doorway.
const PROMPT_DOORWAY_BLOCKED: String = "Someone is standing in the doorway"
## A downed teammate in reach: the offer (the use action's binding, his
## name), and what is shown when someone else is helping him already.
const PROMPT_HELP: String = "Hold %s  help %s up"
const PROMPT_BEING_HELPED: String = "%s is helping %s up"
## The owner's DOWN state (seconds of bleed-out left), and what he can still do.
const DOWN_TEXT: String = "DOWN\nBleeding out: %d s\nWait for a teammate to help you up"
const DOWN_PISTOL_TEXT: String = "You can fire your pistol from the ground"
const DOWN_NO_PISTOL_TEXT: String = "You carry no pistol: you cannot fight while down"
## The help act's progress line, on the helper's screen and on the helped one's.
const HELPING_TEXT: String = "Helping %s up"
const BEING_HELPED_TEXT: String = "%s is helping you up"
## A med kit: the offers (the use action's binding, the teammate's name), the
## line while someone else heals him, and the hold's lines on the helper's
## screen and on the healed teammate's.
const PROMPT_HEAL: String = "Hold %s to heal %s"
const PROMPT_HEAL_SELF: String = "Hold %s to heal yourself"
const PROMPT_BEING_HEALED: String = "%s is healing %s"
const HEALING_TEXT: String = "Healing %s"
const HEALING_SELF_TEXT: String = "Healing yourself"
const BEING_HEALED_TEXT: String = "%s is healing you"
## A pickup in reach: the offer ("Hold F: med kit", the use action's binding
## and Pickups.KIND_NAMES), why it may not be taken ("Med kit: Carrying one",
## Pickups.REFUSAL_TEXTS), and the hold's line.
const PROMPT_TAKE: String = "Hold %s: %s"
const PROMPT_TAKE_REFUSED: String = "%s: %s"
const TAKING_TEXT: String = "Taking the %s"

## What the use action does for a player now, highest first (use_choice):
## help a downed teammate up, take a pickup, work a safe room's door, use a
## med kit on a faced hurt teammate, use one on oneself; or nothing. (PICKUP
## is last in the list only so the other values keep their numbers.)
enum UseAct { NONE, REVIVE, DOOR, HEAL, HEAL_SELF, PICKUP }

## The number this level is built from, the same on every machine: the
## current section's map seed. The test room ignores it.
var map_seed: int = 0
var section_state: SectionState = SectionState.PLAYING
## Host only: seconds left of the completion message (COMPLETE), or of the
## settling time after a section starts (PLAYING).
var _section_timer: float = 0.0
## Whether this machine's player held the use key last physics step.
var _use_was_down: bool = false
## Host: the same for each bot, by its id.
var _bot_use_was_down: Dictionary = {}
## The city level, or null in the test room.
var city: CityBuilder
## Where players start in this level, one per person.
var player_spawns: Array[Vector3] = []
## A zombie does not appear within this many metres of a player in the city,
## where streets are long and one appearing close by is in plain view.
const CITY_SPAWN_DISTANCE: float = 20.0
## Nor further than this from the nearest player, when some street square
## is in between: at a zombie's 3.2 m/s, 60 m is under 20 s away in a
## straight line.
const CITY_SPAWN_REACH: float = 60.0
## This machine's own player, once the host has created it. Null until then.
var player: Player
## Parent of every Player node; each is named after its owner's network id.
var players_root: Node3D
var spawner: ZombieSpawner
## Decides when the spawner releases zombies, and how many.
var waves: Waves
var hud: Hud
## The timed help acts (helping a downed teammate up), the same node path on
## every machine.
var help: HelpActs
## The med kits and ammunition piles lying in the street (Main/Pickups, the
## same path on every machine; scripts/pickups.gd).
var pickups: Pickups
## Every player's status (health, rounds, kits...: scripts/status_board.gd,
## Main/StatusBoard on every machine); the HUD's column shows the others'.
var status: StatusBoard


func _ready() -> void:
	map_seed = Net.map_seed
	add_sky_and_sun()
	var zombie_points: Array[Vector3] = []
	# After the level, the map of where zombies can walk, worked out from it.
	if Net.level == Net.Level.CITY:
		_build_city(map_seed)
		zombie_points = city.zombie_spawn_points()
	else:
		build_room()
		player_spawns = PLAYER_SPAWNS.duplicate()
		zombie_points = SPAWN_POINTS.duplicate()
		LevelNav.bake(self)

	players_root = Node3D.new()
	players_root.name = "Players"
	add_child(players_root)

	spawner = ZombieSpawner.new()
	spawner.name = "ZombieSpawner"
	spawner.zombie_scene = ZOMBIE_SCENE
	spawner.spawn_points = zombie_points
	if city != null:
		spawner.min_player_distance = CITY_SPAWN_DISTANCE
		spawner.max_player_distance = CITY_SPAWN_REACH
	spawner.max_alive = MAX_ZOMBIES
	spawner.spawn_jitter = 1.0
	add_child(spawner)

	waves = Waves.new()
	waves.name = "Waves"
	waves.spawner = spawner
	# The difficulty level's zombie numbers (the baseline's are Waves' own).
	Difficulties.current().apply_to_waves(waves)
	add_child(waves)

	hud = Hud.new()
	hud.name = "Hud"
	add_child(hud)
	hud.set_difficulty(Difficulties.display_name(Net.difficulty))
	help = HelpActs.new()
	help.name = "HelpActs"
	help.door_in_reach = func(who: Player) -> bool: return _door_in_reach(who) != null
	# No help act runs once the section is complete or the run is over.
	help.acts_allowed = func() -> bool: return section_state == SectionState.PLAYING
	add_child(help)
	pickups = Pickups.new()
	pickups.name = "Pickups"
	pickups.level = self
	add_child(pickups)
	help.pickups = pickups
	status = StatusBoard.new()
	status.name = "StatusBoard"
	status.players = all_players
	add_child(status)
	hud.set_kills(0)
	spawner.kills_changed.connect(hud.set_kills)
	hud.set_wave(waves.status_text())
	waves.wave_changed.connect(func() -> void: hud.set_wave(waves.status_text()))
	waves.wave_finished.connect(_on_wave_finished)
	_show_section_line()
	_section_timer = SECTION_SETTLE

	Net.peer_left.connect(_on_peer_left)
	Net.session_ended.connect(_on_session_ended)

	if multiplayer.is_server():
		# The level's pickups (none on the baseline, none in the test room
		# unless asked for).
		pickups.host_place_section()
		# The host (or a solo player) creates its own player straight away.
		Net.ready_peers = [multiplayer.get_unique_id()]
		_create_player_everywhere(multiplayer.get_unique_id(), Net.my_slot, Vector3.INF, INF, Weapons.valid(Net.wanted_weapon), Net.wanted_other())
		if Net.bots:
			for slot: int in Net.free_slots():
				_create_player_everywhere(Net.bot_id(slot), slot, Vector3.INF, INF, BOT_WEAPON, BOT_OTHER)
	else:
		# Last, so the level is fully built before any world message arrives.
		request_world.rpc_id(1, Net.wanted_weapon, Net.wanted_other())


## Every Player node in the game, in the order they joined.
func all_players() -> Array[Player]:
	var result: Array[Player] = []
	for child: Node in players_root.get_children():
		var one := child as Player
		if one != null and not one.is_queued_for_deletion():
			result.append(one)
	return result


func anyone_alive() -> bool:
	for one: Player in all_players():
		if one.is_alive():
			return true
	return false


## True while at least one player is standing (alive and not down): the run
## goes on exactly while this is true.
func anyone_standing() -> bool:
	for one: Player in all_players():
		if one.is_standing():
			return true
	return false


## Every barricade of the city (City/Barricade<n>), in number order; none in
## the test room.
func all_barricades() -> Array[Barricade]:
	var result: Array[Barricade] = []
	var number: int = 0
	while true:
		var one := get_node_or_null("City/Barricade%d" % number) as Barricade
		if one == null:
			break
		result.append(one)
		number += 1
	return result


## True when the host may start again now (Enter, or a bot asking): nobody
## is standing (everyone dead, or down: the run has failed) in a section
## being played, or the run is over. Never during the pause between two sections.
func can_restart() -> bool:
	if all_players().is_empty() or section_state == SectionState.COMPLETE:
		return false
	return section_state == SectionState.RUN_OVER or not anyone_standing()


## Host only: starts a new round. Removes the zombies, zeroes the kills, and
## puts every player back at a start point with full health and ammunition.
## The same section is played again, on the same map. Once the run is over it
## starts a new run instead (start_new_run); between sections it does nothing.
func restart_round() -> void:
	if not multiplayer.is_server():
		return
	if section_state == SectionState.RUN_OVER:
		start_new_run()
		return
	if section_state == SectionState.COMPLETE:
		return
	spawner.reset()
	waves.reset()
	help.reset()
	var slot: int = 0
	for one: Player in all_players():
		one.health.reset()
		one.respawn(player_spawns[slot % player_spawns.size()])
		# The round as it began: the starting kits, and every pickup back.
		one.host_set_med_kits(Difficulties.current().starting_kits)
		slot += 1
	pickups.host_restore()
	spawner.enabled = true
	if city != null:
		# Every door shut: the room the players are back in, and the one
		# they have yet to reach.
		city.safe_room.host_set_closed(true)
		if city.start_room != null:
			city.start_room.host_set_closed(true)
	_round_restarted()
	Net.send_ready(self, &"_receive_round_restarted")


## Host only: a wave has been beaten. Anyone who died during it, or is down,
## comes back at a start point with full health and a full gun, for the next one.
func _on_wave_finished(_finished: int) -> void:
	for one: Player in all_players():
		if not one.is_standing():
			one.health.reset()
			one.respawn(_free_spawn_point())


# --- Sections ------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	_handle_use()
	_update_down_hud()
	hud.set_others(status.others_for(player if player != null and is_instance_valid(player) else null))
	if not multiplayer.is_server():
		return
	_handle_bot_use()
	_check_run_failed()
	if city == null:
		return
	_section_timer -= delta
	if section_state == SectionState.COMPLETE:
		if _section_timer <= 0.0:
			load_section(Net.section + 1)
	elif section_state == SectionState.PLAYING and _section_timer <= 0.0 and finish_reached():
		_complete_section()


## What the use action does for `who` now, by this machine's copies, as
## [UseAct, the player it acts on (null for a pickup, the door and nothing)],
## in this order: a downed teammate in reach (help him up); a pickup in
## reach, faced, that he may take (HelpActs.pickup_for); a safe room's door
## in reach; a med kit on the nearest faced, hurt, standing teammate in
## reach; a med kit on oneself when hurt. A kit is offered only to a
## standing player who carries one. Nothing between sections.
func use_choice(who: Player) -> Array:
	if who == null or section_state != SectionState.PLAYING:
		return [UseAct.NONE, null]
	var downed: Player = help.candidate_for(who)
	if downed != null:
		return [UseAct.REVIVE, downed]
	if help.pickup_for(who) >= 0:
		return [UseAct.PICKUP, null]
	if _door_in_reach(who) != null:
		return [UseAct.DOOR, null]
	var hurt: Player = help.heal_candidate_for(who)
	if hurt != null:
		return [UseAct.HEAL, hurt]
	if help.can_heal_self(who):
		return [UseAct.HEAL_SELF, who]
	return [UseAct.NONE, null]


## This machine's own player and the use action (use_choice's order): held
## on a downed teammate it helps him up, on a faced hurt teammate or on
## oneself it uses a med kit (the help act, timed on the host; nothing is
## spent until the hold completes, and letting go costs nothing); a fresh
## press works a door in reach. The HUD offers what a hold would do, only
## when it would. Reads the player's intent, never the keyboard.
func _handle_use() -> void:
	var down: bool = player != null and player.wants_use
	var fresh: bool = down and not _use_was_down
	_use_was_down = down
	if player == null:
		return
	var choice: Array = use_choice(player)
	var target: Player = choice[1]
	if int(choice[0]) == UseAct.PICKUP and down:
		help.want_take(player)
	else:
		help.want(player, target if down else null)
	match int(choice[0]):
		UseAct.REVIVE:
			hud.set_prompt(help_prompt(target))
		UseAct.PICKUP:
			hud.set_prompt(take_prompt(help.pickup_for(player)))
		UseAct.HEAL:
			hud.set_prompt(heal_prompt(target))
		UseAct.HEAL_SELF:
			hud.set_prompt(PROMPT_HEAL_SELF % GameInput.action_binding_name("use"))
		UseAct.DOOR:
			var room: SafeRoom = _door_in_reach(player)
			var use_name: String = GameInput.action_binding_name("use")
			if room.is_closed():
				hud.set_prompt(PROMPT_OPEN_DOOR % use_name)
			else:
				hud.set_prompt(PROMPT_DOORWAY_BLOCKED if room.doorway_blocked() else PROMPT_CLOSE_DOOR % use_name)
			if fresh:
				room.use(player)
		_:
			# A pickup in reach he may not take: why not.
			var refused: int = pickups.in_reach_of(player)
			hud.set_prompt(take_prompt(refused) if refused >= 0 and player.is_standing() else "")


## What the HUD says for pickup `id` in reach of this machine's player: the
## offer, "Hold F: med kit" with the use action's binding, or (when he may
## not take it) why not, "Ammunition: Already used". "" for none.
func take_prompt(id: int) -> String:
	var kind: int = pickups.kind_of(id)
	if kind < 0:
		return ""
	var refusal: int = pickups.refusal_for(player, id)
	if refusal == Pickups.Refusal.NONE:
		return PROMPT_TAKE % [GameInput.action_binding_name("use"), Pickups.KIND_NAMES[kind]]
	var named: String = Pickups.KIND_NAMES[kind]
	return PROMPT_TAKE_REFUSED % [named.left(1).to_upper() + named.substr(1), Pickups.REFUSAL_TEXTS[refusal]]


## What the HUD offers when this machine's player could heal `target` with a
## med kit: "Hold E to heal Jeff", with the use action's binding; or who is
## helping or healing him already.
func heal_prompt(target: Player) -> String:
	var helper: Player = help.helper_of(target)
	if helper != null and helper != player:
		return PROMPT_BEING_HEALED % [helper.display_name(), target.display_name()]
	return PROMPT_HEAL % [GameInput.action_binding_name("use"), target.display_name()]


## What the HUD offers when `target`, a downed teammate, is in reach of this
## machine's player: "Hold E  help Jeff up", with the use action's current
## binding; or who is helping him already.
func help_prompt(target: Player) -> String:
	var helper: Player = help.helper_of(target)
	if helper != null and helper != player:
		return PROMPT_BEING_HELPED % [helper.display_name(), target.display_name()]
	return PROMPT_HELP % [GameInput.action_binding_name("use"), target.display_name()]


## Host: a bot's use intent, under the same rules as anyone's (use_choice):
## held on a downed teammate it helps him up, on a faced hurt teammate or on
## itself it uses a med kit; a fresh press works the door in its reach
## (SafeRoom.host_use).
func _handle_bot_use() -> void:
	for one: Player in all_players():
		if not one.is_bot():
			continue
		var fresh: bool = one.wants_use and not bool(_bot_use_was_down.get(one.peer_id, false))
		_bot_use_was_down[one.peer_id] = one.wants_use
		var choice: Array = use_choice(one)
		var target: Player = choice[1]
		if int(choice[0]) == UseAct.PICKUP and one.wants_use:
			help.want_take(one)
		else:
			help.want(one, target if one.wants_use else null)
		if fresh and int(choice[0]) == UseAct.DOOR:
			_door_in_reach(one).host_use(one)


## Host, each physics step: when nobody is standing in a section being
## played, the run has failed: every downed player dies at once, so the run
## ends as it always did when everyone was dead.
func _check_run_failed() -> void:
	if section_state != SectionState.PLAYING or all_players().is_empty() or anyone_standing():
		return
	for one: Player in all_players():
		if one.is_down():
			one.health.kill()


## This machine's own player: the DOWN state with its bleed-out left while
## down, and the help act's progress while it helps someone up or is helped.
## The owner's display; the world marker over a downed player
## (Player.DownMarker) is what everyone else sees.
func _update_down_hud() -> void:
	if player == null or not is_instance_valid(player):
		return
	if player.is_down():
		var lines: String = DOWN_TEXT % ceili(player.health.bleed_seconds_left())
		lines += "\n" + (DOWN_PISTOL_TEXT if player.pistol_place() >= 0 else DOWN_NO_PISTOL_TEXT)
		hud.set_down(lines)
	else:
		hud.set_down("")
	var helping: Player = help.target_of(player)
	var helper: Player = help.helper_of(player)
	var taking: int = help.pickup_of(player)
	if taking >= 0:
		hud.set_help(TAKING_TEXT % Pickups.KIND_NAMES[maxi(pickups.kind_of(taking), 0)], help.progress_of(player))
	elif player.wants_use and int(use_choice(player)[0]) == UseAct.PICKUP:
		# A pickup held on, and the act not started here yet (the host's
		# word on its way, or this very step): say so from its first frame.
		hud.set_help(TAKING_TEXT % Pickups.KIND_NAMES[maxi(pickups.kind_of(help.pickup_for(player)), 0)], 0.0)
	elif helping != null:
		hud.set_help(_act_line(help.kind_of(player), helping), help.progress_of(player))
	elif helper != null:
		var healing: bool = help.kind_of(helper) == HelpActs.Kind.HEAL
		hud.set_help((BEING_HEALED_TEXT if healing else BEING_HELPED_TEXT) % helper.display_name(), help.progress_of(helper))
	elif _heal_held_on() != null:
		# A med kit held on, and the act not started here yet (the host's
		# word on its way, or this very step): say what the hold is doing
		# from its first frame.
		hud.set_help(_act_line(HelpActs.Kind.HEAL, _heal_held_on()), 0.0)
	else:
		hud.set_help("", -1.0)


## The standing player this machine's own player holds the use action on to
## use a med kit (himself included), or null.
func _heal_held_on() -> Player:
	if not player.wants_use or player.help_wanted_id == 0:
		return null
	var choice: Array = use_choice(player)
	if int(choice[0]) != UseAct.HEAL and int(choice[0]) != UseAct.HEAL_SELF:
		return null
	return choice[1]


## The helper's line for an act of `kind` on `target`.
func _act_line(kind: int, target: Player) -> String:
	if kind == HelpActs.Kind.HEAL:
		return HEALING_SELF_TEXT if target == player else HEALING_TEXT % target.display_name()
	return HELPING_TEXT % target.display_name()


## The safe room whose door standing player `who` can reach while the
## section is being played, or null.
func _door_in_reach(who: Player) -> SafeRoom:
	if city == null or who == null or not who.is_standing() or section_state != SectionState.PLAYING:
		return null
	for room: SafeRoom in [city.safe_room, city.start_room]:
		if room != null and room.in_use_range(who.global_position):
			return room
	return null


## True when the section's completion rule holds now (Sections.is_complete)
## for the players in the game; false in the test room. Host's view: a
## client's player is where its last position message put it.
func finish_reached() -> bool:
	if city == null:
		return false
	var inside: Array[bool] = []
	var alive: Array[bool] = []
	for one: Player in all_players():
		inside.append(city.safe_room.contains(one.global_position))
		alive.append(one.is_alive())
	return Sections.is_complete(inside, alive, city.safe_room.is_closed())


## Host only: loads section `section_number` of the current run on every
## machine (see the header for what is rebuilt and what survives).
func load_section(section_number: int) -> void:
	if not multiplayer.is_server() or Net.level != Net.Level.CITY:
		return
	Net.begin_section(Net.run_seed, section_number, Net.section_count)
	# The players arrive from the safe room: the level's restock.
	_start_section_everywhere(true)


## Host only: a new run from its first section, on a new seed (the same one
## again under --seed), on every machine.
func start_new_run() -> void:
	if not multiplayer.is_server() or Net.level != Net.Level.CITY:
		return
	Net.new_run()
	_start_section_everywhere()


## Host: the section in Net is the one to play. Clears the zombies and the
## waves everywhere, rebuilds the map here and on every ready machine, then
## brings every player back alive at the new start, with every gun full, or
## with the level's restock when `restock` (a section reached through the
## safe room). The messages share one
## ordered channel, so a client has the new map before its player is moved.
func _start_section_everywhere(restock: bool = false) -> void:
	spawner.reset()
	waves.reset()
	help.reset()
	_load_section_here()
	Net.send_ready(self, &"_receive_section", [Net.run_seed, Net.section, Net.section_count, true])
	# The new section's pickups, after the map they lie on.
	pickups.host_place_section()
	var data: DifficultyData = Difficulties.current()
	var slot: int = 0
	for one: Player in all_players():
		one.health.reset()
		one.respawn(player_spawns[slot % player_spawns.size()], restock)
		# Through the safe room: a kit to whoever has none (the level's
		# safe_room_kit). A new run: the starting kits.
		if not restock:
			one.host_set_med_kits(data.starting_kits)
		elif data.safe_room_kit > 0 and one.med_kits == 0:
			one.host_set_med_kits(1)
		slot += 1
	_section_timer = SECTION_SETTLE
	_refresh_round()


## Host only: everyone living is at the finish. Clears the zombies and stops
## spawning (so nobody can be hurt while the message shows), tells every
## machine, and starts the pause before the next section, or ends the run.
func _complete_section() -> void:
	section_state = SectionState.RUN_OVER if Sections.is_last(Net.section, Net.section_count) else SectionState.COMPLETE
	_section_timer = section_pause
	# The door stays shut from here on.
	city.safe_room.locked = true
	spawner.reset()
	waves.reset()
	_refresh_round()
	_show_completion()
	Net.send_ready(self, &"_receive_section_complete", [Net.section, Net.section_count])


## Every machine: removes this section's map (the City node and the
## navigation map) and builds the one for Net.map_seed in its place. The old
## nodes leave the tree at once, so the new ones take their names and paths.
func _load_section_here() -> void:
	# The magazines dropped in reloads lie on this map; they go with it, and
	# so do its pickups (the host lays the next section's).
	DroppedMagazine.clear_all(get_tree())
	pickups.clear_here()
	for old_name: String in ["City", "Navigation"]:
		var old: Node = get_node_or_null(old_name)
		if old != null:
			remove_child(old)
			old.queue_free()
	city = null
	_build_city(Net.map_seed)
	spawner.spawn_points = city.zombie_spawn_points()
	section_state = SectionState.PLAYING
	hud.hide_message()
	hud.set_reloading(false)
	_show_section_line()
	if player != null:
		player.rotation.y = city.start_yaw()


## Builds the city for `seed_value` under this node, with its navigation map.
func _build_city(seed_value: int) -> void:
	map_seed = seed_value
	# Every section after the first begins in a safe room.
	city = CityBuilder.build(self, CityPlan.generate(seed_value), Net.section > 0)
	player_spawns = city.player_spawns()
	# The walkable-area map runs through every doorway, closed or not: a
	# closed door stops a zombie by being solid, not by being off its map.
	var rooms: Array[SafeRoom] = [city.safe_room]
	if city.start_room != null:
		rooms.append(city.start_room)
	for room: SafeRoom in rooms:
		room.passable_for_bake(true)
	LevelNav.bake(self, city.walkable_bounds())
	for room: SafeRoom in rooms:
		room.passable_for_bake(false)


func _show_section_line() -> void:
	hud.set_section(Sections.status_text(Net.section, Net.section_count) if city != null else "")


## The message for the end of the run, on this machine. The end of a
## section that is not the last shows nothing.
func _show_completion() -> void:
	var text: String = Sections.complete_text(Net.section, Net.section_count)
	if section_state == SectionState.RUN_OVER:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		text += "\nPress Enter to start a new run" if multiplayer.is_server() else "\nWaiting for the host to start a new run"
	else:
		# Between sections nothing is said: the next map is loading. A dead
		# player's own message goes too, since it is about to come back.
		hud.hide_message()
		return
	hud.show_message(text)


## Runs on a client: the host says which section is being played. `rebuild`
## true: a new section (or a new run) has started, so the map is built again
## even if its seed is unchanged. False (sent to a newcomer): rebuild only if
## the host moved on since the welcome this machine loaded from.
@rpc("authority", "call_remote", "reliable")
func _receive_section(first_seed: int, section_number: int, count: int, rebuild: bool) -> void:
	if Net.level != Net.Level.CITY:
		return
	var moved_on: bool = first_seed != Net.run_seed or section_number != Net.section
	Net.begin_section(first_seed, section_number, count)
	if rebuild or moved_on or city == null:
		_load_section_here()
	else:
		_show_section_line()


## Runs on a client: the host says section `section_number` of `count` is complete.
@rpc("authority", "call_remote", "reliable")
func _receive_section_complete(section_number: int, count: int) -> void:
	if section_number != Net.section:
		return
	section_state = SectionState.RUN_OVER if Sections.is_last(section_number, count) else SectionState.COMPLETE
	_show_completion()


# --- Players joining and leaving -------------------------------------------

## Runs on the host: a machine has loaded this scene and wants the world.
## `weapon_kind` is the weapon its player is to have in hand (a Weapons.Kind;
## anything else counts as the pistol) and `other_kind` what it carries in
## its other place (anything that does not belong there: that place's default).
@rpc("any_peer", "call_remote", "reliable")
func request_world(weapon_kind: int = Weapons.Kind.PISTOL, other_kind: int = -1) -> void:
	if not multiplayer.is_server():
		return
	var id: int = multiplayer.get_remote_sender_id()
	var slot: int = Net.slot_of(id)
	if Net.ready_peers.has(id) or slot < 0:
		return
	# The bot in the newcomer's place goes first, everywhere, and leaves
	# what the newcomer takes over: where it stood, how it faced, its health.
	var bot: Player = players_root.get_node_or_null(str(Net.bot_id(slot))) as Player
	var taken_over: bool = bot != null and not bot.is_queued_for_deletion()
	var at: Vector3 = bot.position if taken_over else _free_spawn_point()
	var facing: float = bot.rotation.y if taken_over else _start_facing()
	var bot_health: float = bot.health.health if taken_over else 0.0
	var bot_dead: bool = taken_over and not bot.is_alive()
	var bot_down: bool = taken_over and bot.is_down()
	var bot_bleed: int = bot.health.bleed_steps_left if taken_over else 0
	var bot_protect: int = bot.health.protect_steps_left() if taken_over else 0
	var bot_magazines: Array = bot.magazines() if taken_over else []
	# The newcomer carries the bot's med kits, or the level's starting ones.
	var kits: int = bot.med_kits if taken_over else Difficulties.current().starting_kits
	if taken_over:
		_remove_player_everywhere(bot.peer_id)
	# First which section is being played: the host may have moved on since
	# the welcome the newcomer loaded from, and then it rebuilds here.
	if city != null:
		_receive_section.rpc_id(id, Net.run_seed, Net.section, Net.section_count, false)
		if section_state != SectionState.PLAYING:
			_receive_section_complete.rpc_id(id, Net.section, Net.section_count)
	# Then what already exists, sent to the newcomer only...
	for one: Player in all_players():
		_receive_player.rpc_id(id, one.peer_id, one.position, one.slot, one.rotation.y, one.weapon_kind, one.other_kind)
		one.health.send_state_to(id)
	spawner.send_world_to(id)
	waves.send_state_to(id)
	# Barricades too, before the newcomer's own player exists anywhere: the
	# messages share one ordered channel, so on the newcomer a barricade shot
	# down earlier is already gone when its player is created.
	for barricade: Barricade in all_barricades():
		barricade.health.send_state_to(id)
	# And the safe rooms' doors, the same way.
	if city != null:
		city.safe_room.send_state_to(id)
		if city.start_room != null:
			city.start_room.send_state_to(id)
	# And every help act under way (who is down, and how much bleed-out each
	# has left, came with the players' health above).
	help.send_state_to(id)
	# And the pickups still lying.
	pickups.send_state_to(id)
	# And every player's rounds and med kits, for its status blocks.
	status.send_state_to(id)
	# ...then the newcomer's own player, created on every machine.
	Net.ready_peers.append(id)
	var newcomer: Player = _create_player_everywhere(id, slot, at, facing, Weapons.valid(weapon_kind), other_kind)
	if taken_over and newcomer != null:
		if bot_dead:
			newcomer.health.kill()
		elif bot_down:
			# Down as the bot was, with the bot's bleed-out left.
			newcomer.health.host_go_down(bot_bleed)
		elif bot_health < newcomer.health.max_health:
			newcomer.health.apply_damage(newcomer.health.max_health - bot_health)
		# Just helped up: the protection left goes with the place.
		newcomer.health.host_protect(bot_protect)
		newcomer.take_magazines(bot_magazines)
	# The host's count of the newcomer's own rounds, after the message that
	# creates its player, to it alone (nobody else is told anyone's count).
	if newcomer != null:
		newcomer.send_all_ammo_to_owner()
		# Its med kits, to it alone, the same way.
		newcomer.host_set_med_kits(kits)
		# And to the others its status in the place, at once (its rounds
		# and kits are the bot's: the block for the place keeps them).
		status.host_send_now(newcomer)
	_refresh_round()


## Host only: zombies spawn exactly while somebody is standing and the section
## is being played (not during the completion message or after the run).
## Called whenever that can have changed: a death, going down or getting up,
## a join, a player leaving, a section completed or started.
func _refresh_round() -> void:
	if multiplayer.is_server():
		spawner.enabled = anyone_standing() and section_state == SectionState.PLAYING


## Host only: creates the player for `id`, holding place `slot`, here and on
## every ready machine, and returns it. `at` and `facing` default to a free
## start point and the start's facing.
func _create_player_everywhere(id: int, slot: int, at: Vector3 = Vector3.INF, facing: float = INF, weapon_kind: int = Weapons.Kind.PISTOL, other_kind: int = -1) -> Player:
	if at == Vector3.INF:
		at = _free_spawn_point()
	if facing == INF:
		facing = _start_facing()
	var one: Player = _create_player(id, at, slot, facing, weapon_kind, other_kind)
	if one == null:
		return null
	Net.send_ready(self, &"_receive_player", [id, at, slot, facing, one.weapon_kind, one.other_kind])
	return one


## The way a player faces when it starts: up the route in a city.
func _start_facing() -> float:
	return city.start_yaw() if city != null else 0.0


## Host only: removes player `id` here and on every ready machine.
func _remove_player_everywhere(id: int) -> void:
	_remove_player(id)
	Net.send_ready(self, &"_receive_player_left", [id])


## The first start point with no player standing near it.
func _free_spawn_point() -> Vector3:
	for point: Vector3 in player_spawns:
		var taken: bool = false
		for one: Player in all_players():
			if one.position.distance_to(point) < 1.0:
				taken = true
		if not taken:
			return point
	return player_spawns[all_players().size() % player_spawns.size()]


@rpc("authority", "call_remote", "reliable")
func _receive_player(id: int, at: Vector3, slot: int, facing: float, weapon_kind: int, other_kind: int) -> void:
	_create_player(id, at, slot, facing, weapon_kind, other_kind)


## Creates the Player node for `id` on this machine and returns it (null if
## it exists already). A bot (an id below zero) gets its brain on the host.
## `facing` INF: the start's facing for this machine's own player.
## `weapon_kind`: the weapon in its hand; `other_kind`: what it carries in
## its other place (-1: that place's default).
func _create_player(id: int, at: Vector3, slot: int = -1, facing: float = INF, weapon_kind: int = Weapons.Kind.PISTOL, other_kind: int = -1) -> Player:
	var old: Node = players_root.get_node_or_null(str(id))
	if old != null:
		if not old.is_queued_for_deletion():
			return null
		# Removed this very frame (a place changing hands twice): make room.
		players_root.remove_child(old)
	var one: Player = PLAYER_SCENE.instantiate()
	one.name = str(id)
	one.peer_id = id
	one.slot = slot
	one.weapon_kind = Weapons.valid(weapon_kind)
	one.other_kind = Weapons.other_kind_for(one.weapon_kind, other_kind)
	one.position = at
	if facing != INF:
		one.rotation.y = facing
	if multiplayer.is_server():
		# The host's count of med kits: the level's starting ones (a place
		# taken over is given the old one's after: request_world, _on_peer_left).
		one.med_kits = Difficulties.current().starting_kits
	players_root.add_child(one)
	one.died.connect(_on_any_player_died)
	one.went_down.connect(_on_any_player_died)
	one.got_up.connect(_on_any_player_died)
	if one.is_bot() and multiplayer.is_server():
		var brain := BotBrain.new()
		brain.name = "BotBrain"
		brain.level = self
		brain.seat = _bot_count() - 1
		one.add_child(brain)
	if one.is_own():
		player = one
		_wire_hud(one)
		if section_state == SectionState.RUN_OVER:
			# Joined after the run ended: the new player captured the pointer,
			# and the message on screen is all there is, so give it back.
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		if city != null and facing == INF:
			# Look up the street the route takes, not at whatever is north.
			one.rotation.y = city.start_yaw()
	# A dead local player's message depends on whether anyone else is alive.
	_update_death_message()
	return one


## How many bots are in the game.
func _bot_count() -> int:
	var count: int = 0
	for one: Player in all_players():
		if one.is_bot():
			count += 1
	return count


@rpc("authority", "call_remote", "reliable")
func _receive_player_left(id: int) -> void:
	_remove_player(id)


func _remove_player(id: int) -> void:
	var one: Node = players_root.get_node_or_null(str(id))
	if one != null:
		one.queue_free()
	_bot_use_was_down.erase(id)
	# The round may now be over, or no longer waiting on that player.
	_refresh_round()
	_update_death_message()


func _on_peer_left(id: int) -> void:
	if not multiplayer.is_server():
		return
	var gone: Player = players_root.get_node_or_null(str(id)) as Player
	_remove_player_everywhere(id)
	if gone == null or not Net.bots or not Net.slots_in_play.has(gone.slot):
		return
	# A bot takes the place over, where the player stood and as it was.
	var bot: Player = _create_player_everywhere(Net.bot_id(gone.slot), gone.slot, gone.position, gone.rotation.y, BOT_WEAPON, BOT_OTHER)
	if bot == null:
		return
	if not gone.is_alive():
		bot.health.kill()
	elif gone.is_down():
		bot.health.host_go_down(gone.health.bleed_steps_left)
	elif gone.health.health < bot.health.max_health:
		bot.health.apply_damage(bot.health.max_health - gone.health.health)
	# Just helped up: the protection left goes with the place.
	bot.health.host_protect(gone.health.protect_steps_left())
	# The leaver's med kits stay with the place.
	bot.host_set_med_kits(gone.med_kits)
	status.host_send_now(bot)
	_refresh_round()


func _on_session_ended(_reason: String) -> void:
	# The host went away, or this player left: back to the menu, which shows why.
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if get_tree().current_scene == self:
		get_tree().change_scene_to_file(MENU_SCENE_PATH)


# --- HUD and the round -------------------------------------------------------

func _wire_hud(local: Player) -> void:
	local.health.health_changed.connect(hud.set_health)
	# Both carried weapons report; the HUD shows the one in hand.
	for gun: Weapon in local.guns:
		gun.ammo_changed.connect(func(in_magazine: int, in_reserve: int) -> void:
			if local.weapon == gun:
				hud.set_ammo(in_magazine, in_reserve))
		gun.reload_started.connect(func(_duration: float) -> void:
			if local.weapon == gun:
				hud.set_reloading(true))
		gun.reload_finished.connect(func() -> void:
			if local.weapon == gun:
				hud.set_reloading(false))
	local.weapon_changed.connect(func(gun: Weapon) -> void:
		hud.set_weapon(gun.data.display_name if gun.data != null else "", gun.data == null or not gun.data.melee)
		hud.set_reloading(gun.is_reloading)
		hud.set_ammo(gun.in_magazine, gun.in_reserve))
	local.scope_changed.connect(hud.set_scope)
	local.med_kits_changed.connect(hud.set_med_kits)
	hud.set_med_kits(local.med_kits)
	# Brought back after a wave, or by a new round: the death message goes.
	local.health.revived.connect(hud.hide_message)
	# The signals above only fire on a change, so show the starting values now.
	hud.set_health(local.health.health, local.health.max_health)
	hud.set_weapon(local.weapon.data.display_name if local.weapon.data != null else "", local.weapon.data == null or not local.weapon.data.melee)
	hud.set_ammo(local.weapon.in_magazine, local.weapon.in_reserve)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("restart") and multiplayer.is_server() and can_restart():
		restart_round()


func _on_any_player_died() -> void:
	_refresh_round()
	_update_death_message()


## Shows the right words for a dead local player, or nothing for a live one
## (a downed one's state is the HUD's down line: _update_down_hud).
func _update_death_message() -> void:
	if player == null or player.is_alive() or section_state != SectionState.PLAYING:
		return
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if anyone_standing():
		hud.show_message("You died\nWaiting for the others to finish the wave")
	elif multiplayer.is_server():
		hud.show_message("You died\nWave %d   Kills: %d\nPress Enter to restart" % [waves.number, spawner.kills])
	else:
		hud.show_message("You died\nWave %d   Kills: %d\nWaiting for the host to restart" % [waves.number, spawner.kills])


@rpc("authority", "call_remote", "reliable")
func _receive_round_restarted() -> void:
	_round_restarted()


func _round_restarted() -> void:
	# Magazines dropped in the round that ended stay behind with it.
	DroppedMagazine.clear_all(get_tree())
	hud.hide_message()
	hud.set_reloading(false)
	# On the host this resets each barricade's Health, which also tells the
	# other machines; a client mends its own copy as well, so the two messages
	# may arrive in either order.
	for barricade: Barricade in all_barricades():
		barricade.restore()


# --- The level's surroundings, and the test room ----------------------------

## Adds the sky colour and the sun, the same for every level.
func add_sky_and_sun() -> void:
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.45, 0.47, 0.5)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.75, 0.77, 0.8)
	environment.ambient_light_energy = 0.55
	var world_environment := WorldEnvironment.new()
	world_environment.environment = environment
	add_child(world_environment)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55.0, 35.0, 0.0)
	sun.shadow_enabled = true
	add_child(sun)


## Adds the test room's floor, walls and crates.
func build_room() -> void:
	# Floor: a solid slab whose top is at y = 0, with a checked surface so
	# movement is visible against it.
	var floor_body: StaticBody3D = _add_box(
		Vector3(ROOM_SIZE + 2.0, 1.0, ROOM_SIZE + 2.0), Vector3(0.0, -0.5, 0.0), Color(0.4, 0.4, 0.4), false)
	floor_body.name = "Floor"
	var plane := PlaneMesh.new()
	plane.size = Vector2(ROOM_SIZE, ROOM_SIZE)
	plane.material = _checker_material(ROOM_SIZE / 2.0)
	var floor_mesh := MeshInstance3D.new()
	floor_mesh.mesh = plane
	floor_mesh.position = Vector3(0.0, 0.5, 0.0)
	floor_body.add_child(floor_mesh)

	# Walls, each a slightly different grey so the player can tell them apart.
	var half: float = ROOM_SIZE / 2.0 + WALL_THICKNESS / 2.0
	var along := Vector3(ROOM_SIZE + WALL_THICKNESS * 2.0, WALL_HEIGHT, WALL_THICKNESS)
	var across := Vector3(WALL_THICKNESS, WALL_HEIGHT, ROOM_SIZE + WALL_THICKNESS * 2.0)
	_add_box(along, Vector3(0.0, WALL_HEIGHT / 2.0, -half), Color(0.5, 0.5, 0.52)).name = "WallNorth"
	_add_box(along, Vector3(0.0, WALL_HEIGHT / 2.0, half), Color(0.42, 0.42, 0.44)).name = "WallSouth"
	_add_box(across, Vector3(-half, WALL_HEIGHT / 2.0, 0.0), Color(0.46, 0.46, 0.48)).name = "WallWest"
	_add_box(across, Vector3(half, WALL_HEIGHT / 2.0, 0.0), Color(0.54, 0.54, 0.56)).name = "WallEast"

	for crate: Array in CRATES:
		var size := Vector3(crate[2], crate[3], crate[4])
		_add_box(size, Vector3(crate[0], size.y / 2.0, crate[1]), Color(0.55, 0.47, 0.36)).name = "Crate"


## Adds a solid, immovable box on the world layer and returns it.
func _add_box(size: Vector3, at: Vector3, color: Color, with_mesh: bool = true) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := BoxShape3D.new()
	shape.size = size
	var collision := CollisionShape3D.new()
	collision.shape = shape
	body.add_child(collision)
	if with_mesh:
		var material := StandardMaterial3D.new()
		material.albedo_color = color
		var box := BoxMesh.new()
		box.size = size
		box.material = material
		var mesh := MeshInstance3D.new()
		mesh.mesh = box
		body.add_child(mesh)
	body.position = at
	add_child(body, true)
	return body


## A two-tone grey checked material; `repeats` is how many 2x2 blocks span the mesh.
func _checker_material(repeats: float) -> StandardMaterial3D:
	var image := Image.create(2, 2, false, Image.FORMAT_RGB8)
	var light := Color(0.5, 0.5, 0.5)
	var dark := Color(0.4, 0.4, 0.4)
	image.set_pixel(0, 0, light)
	image.set_pixel(1, 1, light)
	image.set_pixel(1, 0, dark)
	image.set_pixel(0, 1, dark)
	var material := StandardMaterial3D.new()
	material.albedo_texture = ImageTexture.create_from_image(image)
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	material.uv1_scale = Vector3(repeats, repeats, 1.0)
	return material
