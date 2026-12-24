extends NetDriver
## Network test: a player joins after everyone else has died, then drops out.
##
## Run from the project directory (real time, about 20 s; exit status 0 = pass):
##     godot --headless --path . -- --host --port=24611 --driver=res://tests/net/late_join_driver.gd
## What it does: hosts a game on UDP port 24611, kills the host's own player so
## the round is over, then starts a second headless copy of the game that
## joins with no script of its own. The round must come back to life for the
## newcomer (zombies spawn again). The client process is then killed outright,
## as a crash or a pulled cable would; once the host notices, the round must
## be over again and restartable.
## Side effects: starts that one child process and kills it; opens the port for
## the length of the test; prints results. Writes no files.

const PORT: int = 24611
## Most seconds the host may take to notice a client that vanished. Net cuts the
## link's timeout to 3 s at most (the engine's own is about 30 s); the rest is room
## for a busy machine, where 3.7 s has been measured.
const VANISH_LIMIT: float = 5.0

var _client_pid: int = -1


func _ready() -> void:
	label = "late-join"
	# This runs before boot.gd acts on --host: the test is written for the room.
	Net.next_level = Net.Level.ROOM
	await _run()
	finish()


## The same condition scripts/main.gd uses before it accepts the restart key.
func _restart_allowed(main: Node) -> bool:
	return not main.all_players().is_empty() and not main.anyone_alive()


func _run() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, 10.0)
	check(loaded, "host loads the level")
	if not loaded:
		return
	var main: Node = level()
	var spawner: ZombieSpawner = main.spawner
	main.player.health.kill()
	check(not main.anyone_alive() and not spawner.enabled, "host's player is dead: round over, spawning stopped")
	check(_restart_allowed(main), "restart is allowed while everyone is dead")

	_client_pid = OS.create_process(OS.get_executable_path(), PackedStringArray([
		"--headless", "--path", ProjectSettings.globalize_path("res://"), "--",
		"--join=127.0.0.1", "--port=%d" % PORT]))
	var joined: bool = await wait_until(func() -> bool: return main.all_players().size() == 2, 20.0)
	check(joined, "a client joins the finished round, players=%d" % main.all_players().size())
	if not joined:
		OS.kill(_client_pid)
		return
	check(main.anyone_alive(), "the newcomer is alive")
	check(spawner.enabled, "spawning resumes for the newcomer")
	var spawned: bool = await wait_until(func() -> bool: return spawner.alive_count() >= 1, main.waves.first_break + 4.0)
	check(spawned, "the first wave starts for the newcomer, wave=%d alive=%d" % [main.waves.number, spawner.alive_count()])
	check(main.hud.message_label.text.contains("Waiting for the others"),
		"dead host is told to wait for the others: '%s'" % main.hud.message_label.text.replace("\n", " | "))

	# Beating the wave brings the dead back. The host kills every zombie as it
	# appears (the client has no script and would not shoot).
	var waves: Waves = main.waves
	var beaten: bool = await wait_until(func() -> bool:
		for child: Node in spawner.get_children():
			var zombie := child as Zombie
			if zombie != null and zombie.is_alive():
				Health.find_on(zombie).apply_damage(1000.0)
		return waves.number == 1 and waves.phase == Waves.Phase.BREAK, 20.0)
	check(beaten, "wave 1 is beaten, kills=%d of %d" % [spawner.kills, waves.wave_size(1, 2)])
	check(main.player.is_alive() and is_equal_approx(main.player.health.health, 100.0),
		"the dead host comes back when the wave is beaten, health=%.0f" % main.player.health.health)
	check(not main.hud.message_label.visible, "and its death message is gone")
	check(main.hud.wave_label.text.begins_with("Wave 2 in "), "the HUD counts down to wave 2: '%s'" % main.hud.wave_label.text)
	main.player.health.kill()

	# The client vanishes without saying goodbye.
	OS.kill(_client_pid)
	var killed_at: int = Time.get_ticks_msec()
	var removed: bool = await wait_until(func() -> bool: return main.all_players().size() == 1, 40.0)
	var noticed: float = (Time.get_ticks_msec() - killed_at) / 1000.0
	check(removed, "host removes the vanished client's player, players=%d" % main.all_players().size())
	# Net shortens the disconnect timeout; a frozen body is a free target.
	check(noticed <= VANISH_LIMIT, "host notices inside %.1f s, took %.1f s" % [VANISH_LIMIT, noticed])
	await wait_seconds(0.2)
	check(not spawner.enabled, "spawning stops again when the last living player is gone")
	check(_restart_allowed(main), "restart is allowed again")
	main.restart_round()
	check(main.anyone_alive() and spawner.enabled and spawner.alive_count() == 0,
		"restart revives the host and clears the zombies, alive zombies=%d" % spawner.alive_count())
