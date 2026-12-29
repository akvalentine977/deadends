extends NetDriver
## Network test of med kits and ammunition piles (scripts/pickups.gd,
## scripts/help_acts.gd's HEAL and PICKUP kinds, the host's kit and ammunition
## counts in scripts/player.gd). Taking by holding is covered in more depth by
## tests/net/pickup_hold_driver.gd.
##
## Run from the project directory (real time, about 45 s; exit status 0 = pass):
##     godot --headless --path . -- --host --port=24771 --driver=res://tests/net/pickups_driver.gd
## What it does: this one file plays both halves. Started with --host it hosts
## a game of three on normal (a kit to start with; the pistol's spare rounds
## endless, the rifle's counted) in the test room with its two pickups
## (--room-pickups, set here: a med kit and an ammunition pile) on UDP port
## 24771 as Anthony, so Jeff and Lynette are bots. It stops both brains, takes
## Jeff's kit away, lays a third pickup (a kit) and has its own player take
## it by holding the use action, then starts one headless copy of the game
## that joins over 127.0.0.1 as Jeff. Then, step by step (`go` host to
## client, `report` client to host):
##   h. join: from the moment its own player exists the client has exactly
##      the pickups still lying (the two, not the one taken before); it
##      carries Jeff's bot's kits (none); it is not told Lynette's (the host
##      says she carries one; the client's copy says 0).
##   e. it walks to the kit and holds the use action: the host gives it to
##      the client, the client is told (its HUD shows it) and sees the kit
##      gone, taken by itself. (Moved from walking over it.)
##   f. its rifle's spare rounds are cut on the host's count (sent the game's
##      own way); it walks to the pile and holds the use action: the host's
##      count rises by the level's share and the client's display follows;
##      the endless pistol is untouched on both; the pile stays on both.
##   b. it faces the host's hurt player within reach: it is offered "Hold E
##      to heal Anthony", holds the use action, its HUD says "Healing
##      Anthony" from the first frame, the host's HUD says "Jeff is healing
##      you", and after the level's hold time, counted on the host, the host's
##      player has the kit's health more and the client's kit is spent (on
##      both machines).
##   c. hurt, alone, with a kit: it is offered "Hold E to heal yourself" and
##      heals itself; a hold let go after a second heals nothing and spends
##      nothing.
##   k. the cheats, each gaining nothing: heal requests with no kit on the
##      host (for a teammate, for itself); with a kit, for a teammate across
##      the room; fifty requests in one frame heal once, with the kit's
##      amount, after the full time, and the hold kept after that does not
##      heal again (one kit, one heal). Not tested, and stated: reaching a
##      pickup is judged from the position the client reports for its own
##      player, so a client that lies about its position can take a pickup it
##      is not at, exactly as it can stand anywhere: the same trust the game
##      already places in movement. No message names a pickup.
##   i. a restart puts both room pickups back on both machines and gives the
##      client the starting kit again.
## Side effects: starts the client process and kills it if the test overruns;
## opens the port for the length of the test; prints results. Writes no files.

const PORT: int = 24771
const OVERALL_LIMIT: float = 140.0
const PARTY: int = 3
const HOST_SLOT: int = 0
const JEFF: int = 1
const LYNETTE: int = 2
## Where the bots are put out of the way, where the host's own player stands
## first and when out of the way, and where the extra kit lies.
const JEFF_PLACE := Vector3(6.0, 0.05, 2.0)
const LYNETTE_PLACE := Vector3(-10.0, 0.05, 10.0)
const HOST_START := Vector3(0.0, 0.05, 3.0)
const HOST_AWAY := Vector3(10.0, 0.05, 10.0)
const EXTRA_KIT := Vector3(-6.0, 0.0, 10.0)
## Metres beside the client the host's player is put (inside the help reach).
const NEAR: float = 1.2
## Where the "across the room" cheat puts the host's player, from the client.
const ACROSS := Vector3(-12.0, 0.0, 12.0)
## Hit points taken off to make a player "hurt" (leaves 30 of 100).
const HURT: float = 70.0
## The host's count of the client's rifle spare rounds before the box.
const LOW_SPARE: int = 10
## Seconds held before letting go in the cancel check.
const FIRST_HOLD: float = 1.0
const FLOOD: int = 50
## Seconds given to: the host's level to load, the client to join and
## report, a step, the client's go, a walk, a few steps to settle.
const LOAD_WAIT: float = 10.0
const JOIN_WAIT: float = 25.0
const STEP_WAIT: float = 30.0
const GO_WAIT: float = 60.0
const WALK_WAIT: float = 8.0
const SETTLE: float = 0.5
## Metres from a point at which the client's walk stops.
const ARRIVED: float = 0.3
## Physics steps a hold's time measured on the host may differ by.
const STEP_SLACK: int = 2
## Seconds beyond the level's pickup time a hold to take one is given.
const HOLD_SLACK: float = 2.0

var _is_host: bool = false
var _pids: Dictionary = {}
var _reports: Dictionary = {}
var _go: Array[String] = []
var data: DifficultyData = null


func _ready() -> void:
	var arguments: PackedStringArray = OS.get_cmdline_user_args()
	_is_host = arguments.has("--host")
	label = "pickups-host" if _is_host else "pickups-client"
	if _is_host:
		# This runs before boot.gd acts on --host, so the game is hosted with these.
		Net.next_level = Net.Level.ROOM
		Net.next_party_size = PARTY
		Net.wanted_slot = HOST_SLOT
		Net.next_difficulty = Difficulties.Level.NORMAL
		Net.room_pickups = true
	_watchdog()
	if _is_host:
		await _run_host()
		_stop_clients()
	else:
		await _run_client()
	finish()


func _watchdog() -> void:
	await wait_seconds(OVERALL_LIMIT)
	check(false, "test finished inside %.0f s" % OVERALL_LIMIT)
	_stop_clients()
	finish()


func _stop_clients() -> void:
	for pid: int in _pids.values():
		if pid > 0 and OS.is_process_running(pid):
			OS.kill(pid)


## Runs on the host: the client's driver says what it sees.
@rpc("any_peer", "call_remote", "reliable")
func report(step: String, view: Dictionary) -> void:
	if not from_the_client():
		return
	_reports[step] = view


## Runs on a client: the host's driver says the next step may begin.
@rpc("authority", "call_remote", "reliable")
func go(step: String) -> void:
	_go.append(step)


## A pickup list as plain arrays [id, kind, x, y, z], for messages.
static func _plain(items: Array) -> Array:
	var result: Array = []
	for item: Array in items:
		var at: Vector3 = item[2]
		result.append([int(item[0]), int(item[1]), at.x, at.y, at.z])
	return result


# --- Host -------------------------------------------------------------------

func _bot(main: Node, slot: int) -> Player:
	return main.players_root.get_node_or_null(str(Net.bot_id(slot))) as Player


func _client_player(main: Node) -> Player:
	return main.players_root.get_node_or_null(str(Net.slot_owner[JEFF])) as Player


func _place(one: Player, at: Vector3) -> void:
	one.position = at
	one.velocity = Vector3.ZERO


func _hurt(one: Player) -> void:
	one.health.reset()
	one.health.apply_damage(HURT)


func _step(main: Node, step: String, wait: float = STEP_WAIT) -> Dictionary:
	var remote: Player = _client_player(main)
	if remote == null:
		check(false, "the client's player exists on the host for '%s'" % step)
		return {}
	go.rpc_id(remote.peer_id, step)
	var came: bool = await wait_until(func() -> bool: return _reports.has(step), wait)
	check(came, "the client reports '%s' within %.0f s" % [step, wait])
	return _reports.get(step, {})


func _run_host() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, LOAD_WAIT)
	check(loaded, "host loads the level and gets its own player")
	if not loaded:
		return
	var main: Node = level()
	data = Difficulties.current()
	main.spawner.max_alive = 0
	var me: Player = main.player
	me.reads_input = false
	var found: bool = await wait_until(func() -> bool: return _bot(main, JEFF) != null and _bot(main, LYNETTE) != null, STEP_WAIT)
	check(found and Net.difficulty == Difficulties.Level.NORMAL, "Jeff and Lynette are bots, on normal")
	if not found:
		return
	var jeff: Player = _bot(main, JEFF)
	var lynette: Player = _bot(main, LYNETTE)
	for bot: Player in [jeff, lynette]:
		bot.get_node("BotBrain").release()
		bot.get_node("BotBrain").set_physics_process(false)
	_place(jeff, JEFF_PLACE)
	_place(lynette, LYNETTE_PLACE)
	jeff.host_set_med_kits(0)
	var pickups: Pickups = main.pickups
	check(pickups.count() == Pickups.ROOM_PLACES.size() and lynette.med_kits == data.starting_kits,
		"(setup) the room has its %d pickups, and Lynette's bot its starting kit: %d, %d" % [Pickups.ROOM_PLACES.size(), pickups.count(), lynette.med_kits])
	# A third pickup, taken before anyone joins.
	me.host_set_med_kits(0)
	var extra: int = pickups.host_place_at(Pickups.Kind.MED_KIT, EXTRA_KIT)
	_place(me, EXTRA_KIT + Vector3(0.0, 0.05, 0.0))
	me.wants_use = true
	await wait_until(func() -> bool: return me.med_kits == 1, data.pickup_seconds + HOLD_SLACK)
	me.wants_use = false
	await wait_seconds(SETTLE)
	check(me.med_kits == 1 and pickups.count() == Pickups.ROOM_PLACES.size(), "(setup) the host's player took the extra kit (%d) by holding the use action: kits %d, %d lying" % [extra, me.med_kits, pickups.count()])
	_place(me, HOST_START)
	var host_takes: Array[Array] = []
	pickups.picked_up.connect(func(kind: int, by: Player, _at: Vector3) -> void: host_takes.append([kind, by]))
	var completed: Array[int] = [0]
	main.help.heal_completed.connect(func(_helper: Player, _target: Player) -> void: completed[0] += 1)

	# h. The late joiner takes Jeff's place.
	var pid: int = OS.create_process(OS.get_executable_path(), PackedStringArray([
		"--headless", "--path", ProjectSettings.globalize_path("res://"), "--",
		"--join=127.0.0.1", "--port=%d" % PORT, "--name=Jeff",
		"--driver=res://tests/net/pickups_driver.gd"]))
	_pids["client"] = pid
	check(pid > 0, "the client process started, pid %d" % pid)
	var joined: bool = await wait_until(func() -> bool: return _reports.has("joined"), JOIN_WAIT)
	check(joined, "the client joins and reports")
	if not joined:
		return
	var remote: Player = _client_player(main)
	var seen: Dictionary = _reports["joined"]
	check(seen["pickups"] == _plain(pickups.items()) and (seen["pickups"] as Array).size() == Pickups.ROOM_PLACES.size(),
		"h: from the moment its player exists the client has exactly the pickups still lying: %s, host %s" % [seen["pickups"], _plain(pickups.items())])
	check(int(seen["kits"]) == 0 and remote.med_kits == 0 and data.starting_kits == 1,
		"h: taking Jeff's bot's place it carries the bot's kits (none; the level starts with %d): client %d, host %d" % [data.starting_kits, int(seen["kits"]), remote.med_kits])
	check(int(seen["lynette_kits"]) == 0 and lynette.med_kits == 1,
		"h: who carries a kit is the host's and the owner's only: the client's copy of Lynette says %d, the host %d" % [int(seen["lynette_kits"]), lynette.med_kits])

	# e. Taking the kit by holding the use action.
	host_takes.clear()
	seen = await _step(main, "walk_kit")
	check(remote.med_kits == 1 and pickups.count() == 1 and host_takes.size() == 1 and host_takes[0][1] == remote and int(host_takes[0][0]) == Pickups.Kind.MED_KIT,
		"e: holding the use action at the kit the client takes it, on the host: kits %d, %d lying, takes %s" % [remote.med_kits, pickups.count(), host_takes])
	check(int(seen.get("kits", -1)) == 1 and bool(seen.get("hud", false)) and int(seen.get("left", -1)) == 1 and bool(seen.get("taken_by_me", false)),
		"e: and on its own machine: kits %d, HUD shows it %s, %d lying, seen taken by itself %s" % [int(seen.get("kits", -1)), seen.get("hud", false), int(seen.get("left", -1)), seen.get("taken_by_me", false)])

	# f. The pile.
	var rifle: WeaponData = Weapons.data(Weapons.Kind.RIFLE)
	var rifle_full: int = data.starting_spare(rifle)
	var rifle_gun: Weapon = remote.guns[Weapons.Carry.PRIMARY]
	rifle_gun.set_rounds(rifle_gun.in_magazine, LOW_SPARE)
	remote._ammo_dirty[Weapons.Carry.PRIMARY] = true
	var wanted: int = mini(LOW_SPARE + roundi(data.box_share * rifle_full), rifle_full)
	seen = await _step(main, "box")
	check(rifle_gun.in_reserve == wanted and remote.guns[Weapons.Carry.SECONDARY].in_reserve == Player.ENDLESS and pickups.count() == 1,
		"f: a use of the pile tops up the host's count of the rifle by %.2f of %d, the endless pistol untouched, and the pile stays: rifle %d (expected %d), pistol %d, %d lying" % [
			data.box_share, rifle_full, rifle_gun.in_reserve, wanted, remote.guns[Weapons.Carry.SECONDARY].in_reserve, pickups.count()])
	check(int(seen.get("low_seen", -1)) == LOW_SPARE and int(seen.get("rifle", -1)) == wanted and int(seen.get("pistol", 0)) == Player.ENDLESS and int(seen.get("left", -1)) == 1,
		"f: and the client's display follows the host's count: saw %d, then rifle %d, pistol %d, %d lying" % [int(seen.get("low_seen", -1)), int(seen.get("rifle", -1)), int(seen.get("pistol", 0)), int(seen.get("left", -1))])

	# b. The client heals the host's player.
	_hurt(me)
	_place(me, remote.position + Vector3(NEAR, 0.0, 0.0))
	var started: Array[int] = [-1]
	var ended: Array[int] = [-1]
	var host_line: Array[String] = [""]
	var watch: Callable = func(helper: Player, target: Player, fraction: float) -> void:
		if helper == remote and target == me and main.help.kind_of(remote) == HelpActs.Kind.HEAL:
			if fraction == 0.0 and started[0] < 0:
				started[0] = Engine.get_physics_frames()
			elif fraction > 0.5 and host_line[0] == "":
				host_line[0] = main.hud.help_label.text if main.hud.help_label.visible else ""
	main.help.help_progress.connect(watch)
	var on_heal: Callable = func(helper: Player, _target: Player) -> void:
		if helper == remote:
			ended[0] = Engine.get_physics_frames()
	main.help.heal_completed.connect(on_heal)
	seen = await _step(main, "heal_mate")
	main.help.help_progress.disconnect(watch)
	main.help.heal_completed.disconnect(on_heal)
	check(String(seen.get("prompt", "")) == main.PROMPT_HEAL % [GameInput.action_binding_name("use"), me.display_name()],
		"b: facing the hurt host player in reach the client is offered: '%s'" % seen.get("prompt", ""))
	check(String(seen.get("first_line", "")) == main.HEALING_TEXT % me.display_name(), "b: from the hold's first frame its HUD says: '%s'" % seen.get("first_line", ""))
	check(host_line[0] == main.BEING_HEALED_TEXT % remote.display_name(), "b: the healed player's HUD says: '%s'" % host_line[0])
	check(started[0] > 0 and absi(ended[0] - started[0] - data.kit_heal_steps()) <= STEP_SLACK,
		"b: the heal completes after the level's %.1f s counted on the host: %d steps (expected %d)" % [data.kit_heal_seconds, ended[0] - started[0], data.kit_heal_steps()])
	check(is_equal_approx(me.health.health, 100.0 - HURT + data.kit_heal_amount) and remote.med_kits == 0 and int(seen.get("kits", -1)) == 0,
		"b: the host's player has %.0f more and the kit is spent on both: health %.0f, host %d, client %d" % [data.kit_heal_amount, me.health.health, remote.med_kits, int(seen.get("kits", -1))])
	_place(me, HOST_AWAY)

	# c. Healing itself; and a hold let go.
	remote.host_set_med_kits(1)
	_hurt(remote)
	seen = await _step(main, "heal_self")
	check(String(seen.get("prompt", "")) == main.PROMPT_HEAL_SELF % GameInput.action_binding_name("use") and String(seen.get("first_line", "")) == main.HEALING_SELF_TEXT,
		"c: hurt and alone with a kit it is offered '%s' and its HUD says '%s'" % [seen.get("prompt", ""), seen.get("first_line", "")])
	check(is_equal_approx(remote.health.health, 100.0 - HURT + data.kit_heal_amount) and remote.med_kits == 0,
		"c: it heals itself by the kit's amount, spending it: health %.0f, kits %d" % [remote.health.health, remote.med_kits])
	remote.host_set_med_kits(1)
	_hurt(remote)
	var before: int = completed[0]
	seen = await _step(main, "let_go")
	check(is_equal_approx(remote.health.health, 100.0 - HURT) and remote.med_kits == 1 and completed[0] == before and main.help.target_of(remote) == null,
		"c: a hold let go after %.0f s heals nothing and spends nothing: health %.0f, kits %d, heals %d" % [FIRST_HOLD, remote.health.health, remote.med_kits, completed[0] - before])

	# k. The cheats.
	remote.host_set_med_kits(0)
	_hurt(me)
	_place(me, remote.position + Vector3(NEAR, 0.0, 0.0))
	before = completed[0]
	seen = await _step(main, "cheat_no_kit")
	check(is_equal_approx(me.health.health, 100.0 - HURT) and is_equal_approx(remote.health.health, 100.0 - HURT) and completed[0] == before,
		"k: %d heal requests for a faced teammate and %d for itself with no kit on the host heal nobody: %.0f and %.0f, heals %d" % [FLOOD, FLOOD, me.health.health, remote.health.health, completed[0] - before])
	remote.host_set_med_kits(1)
	_place(me, remote.position + ACROSS)
	seen = await _step(main, "cheat_far")
	check(is_equal_approx(me.health.health, 100.0 - HURT) and remote.med_kits == 1 and completed[0] == before,
		"k: heal requests for a teammate %.0f m away heal nothing and spend nothing: health %.0f, kits %d" % [ACROSS.length(), me.health.health, remote.med_kits])
	_place(me, remote.position + Vector3(NEAR, 0.0, 0.0))
	await wait_seconds(SETTLE)
	started[0] = -1
	ended[0] = -1
	var flood_watch: Callable = func(helper: Player, target: Player, fraction: float) -> void:
		if helper == remote and target == me and fraction == 0.0 and started[0] < 0 and main.help.kind_of(remote) == HelpActs.Kind.HEAL:
			started[0] = Engine.get_physics_frames()
	main.help.help_progress.connect(flood_watch)
	main.help.heal_completed.connect(on_heal)
	seen = await _step(main, "cheat_flood")
	var healed: bool = await wait_until(func() -> bool: return completed[0] > before, data.kit_heal_seconds + 2.0)
	main.help.help_progress.disconnect(flood_watch)
	main.help.heal_completed.disconnect(on_heal)
	check(healed and absi(ended[0] - started[0] - data.kit_heal_steps()) <= STEP_SLACK and is_equal_approx(me.health.health, 100.0 - HURT + data.kit_heal_amount) and remote.med_kits == 0,
		"k: %d heal requests in one frame heal once, by %.0f, after the full %d steps: %d steps, health %.0f, kits %d" % [FLOOD, data.kit_heal_amount, data.kit_heal_steps(), ended[0] - started[0], me.health.health, remote.med_kits])
	# The hold is still on: the spent kit cannot heal him again.
	_hurt(me)
	await wait_seconds(data.kit_heal_seconds + 1.0)
	check(is_equal_approx(me.health.health, 100.0 - HURT) and completed[0] == before + 1,
		"k: with the hold kept after the heal, the spent kit does not heal again: health %.0f, heals %d" % [me.health.health, completed[0] - before])
	seen = await _step(main, "release")

	# i. A restart.
	main.restart_round()
	await wait_seconds(SETTLE)
	seen = await _step(main, "restarted")
	check(pickups.count() == Pickups.ROOM_PLACES.size() + 1 and seen.get("pickups", []) == _plain(pickups.items()),
		"i: a restart puts the pickups back on both machines (the room's two and the extra kit): host %d, client %s" % [pickups.count(), seen.get("pickups", [])])
	check(remote.med_kits == data.starting_kits and int(seen.get("kits", -1)) == data.starting_kits,
		"i: and the client carries the starting kit again: host %d, client %d" % [remote.med_kits, int(seen.get("kits", -1))])
	go.rpc_id(remote.peer_id, "leave")
	var exited: bool = await wait_until(func() -> bool: return not OS.is_process_running(pid), JOIN_WAIT)
	check(exited and OS.get_process_exit_code(pid) == 0, "the client's half passed, exit status %d" % (OS.get_process_exit_code(pid) if exited else -1))


# --- Client -----------------------------------------------------------------

func _wait_go(step: String) -> bool:
	var arrived: bool = await wait_until(func() -> bool: return _go.has(step), GO_WAIT)
	check(arrived, "the host said go to '%s'" % step)
	return arrived


func _host_player(main: Node) -> Player:
	return main.players_root.get_node_or_null("1") as Player


## Walks this machine's own player to `at` (flat) until `done` is true or it
## arrives, at most WALK_WAIT seconds.
func _walk(me: Player, at: Vector3, done: Callable) -> void:
	var deadline: int = Time.get_ticks_msec() + int(WALK_WAIT * 1000.0)
	while Time.get_ticks_msec() < deadline and not done.call():
		var to: Vector3 = at - me.global_position
		if Vector2(to.x, to.z).length() < ARRIVED:
			break
		me.rotation.y = atan2(-to.x, -to.z)
		me.move_intent = Vector2(0.0, 1.0)
		await get_tree().physics_frame
	me.move_intent = Vector2.ZERO


## Holds the use action until `done` is true (at most a hold's time and a
## margin); returns the HUD's help line one frame into the hold.
func _hold(main: Node, me: Player, done: Callable) -> String:
	me.wants_use = true
	await get_tree().physics_frame
	var line: String = main.hud.help_label.text if main.hud.help_label.visible else ""
	await wait_until(done, data.kit_heal_seconds + 2.0)
	me.wants_use = false
	return line


## Turns to the pickup at `at` (once the walk has settled) and holds the use
## action to take it until `done` is true (at most the level's pickup time
## and HOLD_SLACK).
func _hold_take(me: Player, at: Vector3, done: Callable) -> void:
	await wait_seconds(SETTLE)
	var to: Vector3 = at - me.global_position
	me.rotation.y = atan2(-to.x, -to.z)
	me.wants_use = true
	await wait_until(done, data.pickup_seconds + HOLD_SLACK)
	me.wants_use = false


func _run_client() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, JOIN_WAIT)
	check(loaded, "client joins, loads the level and is given its own player")
	if not loaded:
		return
	var main: Node = level()
	data = Difficulties.current()
	var me: Player = main.player
	me.reads_input = false
	var pickups: Pickups = main.pickups
	# Read at once: the pickups must be here from the moment the player is.
	var first: Array = _plain(pickups.items())
	var lynette: Player = main.players_root.get_node_or_null(str(Net.bot_id(LYNETTE))) as Player
	await wait_seconds(SETTLE)
	report.rpc_id(1, "joined", {"pickups": first, "kits": me.med_kits, "lynette_kits": lynette.med_kits if lynette != null else -1})
	var taken_by_me: Array[bool] = [false]
	pickups.picked_up.connect(func(_kind: int, by: Player, _at: Vector3) -> void:
		if by == me:
			taken_by_me[0] = true)

	# e. Walk over the kit.
	if not await _wait_go("walk_kit"):
		return
	var kit_at: Vector3 = Vector3.INF
	for item: Array in pickups.items():
		if int(item[1]) == Pickups.Kind.MED_KIT:
			kit_at = item[2]
	await _walk(me, kit_at, func() -> bool: return me.med_kits == 1)
	await _hold_take(me, kit_at, func() -> bool: return me.med_kits == 1)
	await wait_seconds(SETTLE)
	report.rpc_id(1, "walk_kit", {"kits": me.med_kits, "hud": main.hud.med_kit_label.visible, "left": pickups.count(), "taken_by_me": taken_by_me[0]})

	# f. The pile.
	if not await _wait_go("box"):
		return
	var rifle_gun: Weapon = me.guns[Weapons.Carry.PRIMARY]
	await wait_until(func() -> bool: return rifle_gun.in_reserve == LOW_SPARE, STEP_WAIT)
	var low_seen: int = rifle_gun.in_reserve
	var box_at: Vector3 = Vector3.INF
	for item: Array in pickups.items():
		if int(item[1]) == Pickups.Kind.AMMO_PILE:
			box_at = item[2]
	await _walk(me, box_at, func() -> bool: return rifle_gun.in_reserve != LOW_SPARE)
	await _hold_take(me, box_at, func() -> bool: return rifle_gun.in_reserve != LOW_SPARE)
	await wait_until(func() -> bool: return rifle_gun.in_reserve != LOW_SPARE, STEP_WAIT)
	await wait_seconds(SETTLE)
	report.rpc_id(1, "box", {"low_seen": low_seen, "rifle": rifle_gun.in_reserve, "pistol": me.guns[Weapons.Carry.SECONDARY].in_reserve, "left": pickups.count()})

	# b. Heal the host's player.
	if not await _wait_go("heal_mate"):
		return
	var host: Player = _host_player(main)
	await wait_until(func() -> bool: return host.health.health < host.health.max_health and HelpActs.flat_distance(me, host) < DownRules.current().help_reach, STEP_WAIT)
	me.aim_at(host.global_position + Vector3(0.0, 1.0, 0.0))
	await wait_until(func() -> bool: return main.use_choice(me)[0] == main.UseAct.HEAL, STEP_WAIT)
	await get_tree().physics_frame
	var prompt: String = main.hud.prompt_label.text
	var first_line: String = await _hold(main, me, func() -> bool: return host.health.health > 100.0 - HURT)
	await wait_seconds(SETTLE)
	report.rpc_id(1, "heal_mate", {"prompt": prompt, "first_line": first_line, "kits": me.med_kits})

	# c. Heal itself; then let go.
	if not await _wait_go("heal_self"):
		return
	await wait_until(func() -> bool: return me.med_kits == 1 and me.health.health < me.health.max_health and main.use_choice(me)[0] == main.UseAct.HEAL_SELF, STEP_WAIT)
	await get_tree().physics_frame
	prompt = main.hud.prompt_label.text
	first_line = await _hold(main, me, func() -> bool: return me.health.health > 100.0 - HURT)
	await wait_seconds(SETTLE)
	report.rpc_id(1, "heal_self", {"prompt": prompt, "first_line": first_line})
	if not await _wait_go("let_go"):
		return
	await wait_until(func() -> bool: return me.med_kits == 1 and me.health.health < me.health.max_health, STEP_WAIT)
	me.wants_use = true
	await wait_seconds(FIRST_HOLD)
	me.wants_use = false
	await wait_seconds(SETTLE)
	report.rpc_id(1, "let_go", {})

	# k. Cheats, straight to the host's request.
	var acts: HelpActs = main.help
	if not await _wait_go("cheat_no_kit"):
		return
	await wait_until(func() -> bool: return me.med_kits == 0 and HelpActs.flat_distance(me, host) < DownRules.current().help_reach, STEP_WAIT)
	me.aim_at(host.global_position + Vector3(0.0, 1.0, 0.0))
	await wait_seconds(SETTLE)
	for i in FLOOD:
		acts._submit_help.rpc_id(1, host.peer_id)
	await wait_seconds(data.kit_heal_seconds + 1.0)
	for i in FLOOD:
		acts._submit_help.rpc_id(1, me.peer_id)
	await wait_seconds(data.kit_heal_seconds + 1.0)
	acts._submit_help.rpc_id(1, 0)
	await wait_seconds(SETTLE)
	report.rpc_id(1, "cheat_no_kit", {})
	if not await _wait_go("cheat_far"):
		return
	await wait_until(func() -> bool: return me.med_kits == 1 and HelpActs.flat_distance(me, host) > ACROSS.length() / 2.0, STEP_WAIT)
	for i in FLOOD:
		acts._submit_help.rpc_id(1, host.peer_id)
	await wait_seconds(data.kit_heal_seconds + 1.0)
	acts._submit_help.rpc_id(1, 0)
	await wait_seconds(SETTLE)
	report.rpc_id(1, "cheat_far", {})
	if not await _wait_go("cheat_flood"):
		return
	await wait_until(func() -> bool: return HelpActs.flat_distance(me, host) < DownRules.current().help_reach, STEP_WAIT)
	me.aim_at(host.global_position + Vector3(0.0, 1.0, 0.0))
	await wait_seconds(SETTLE)
	for i in FLOOD:
		acts._submit_help.rpc_id(1, host.peer_id)
	report.rpc_id(1, "cheat_flood", {})
	if not await _wait_go("release"):
		return
	acts._submit_help.rpc_id(1, 0)
	await wait_seconds(SETTLE)
	report.rpc_id(1, "release", {})

	# i. The restart.
	if not await _wait_go("restarted"):
		return
	await wait_until(func() -> bool: return pickups.count() == Pickups.ROOM_PLACES.size() + 1 and me.med_kits == data.starting_kits, STEP_WAIT)
	report.rpc_id(1, "restarted", {"pickups": _plain(pickups.items()), "kits": me.med_kits})
	if await _wait_go("leave"):
		await wait_seconds(0.3)
		Net.leave()
		await wait_seconds(0.2)
