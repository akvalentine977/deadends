extends NetDriver
## Client half of the two-machine network test. Started by
## tests/net/host_driver.gd, never by hand; see that file for the command.
##
## What it does: having joined the host over 127.0.0.1, it walks its player
## north for two seconds, waits for the host's zombie to arrive and hurt it,
## shoots the zombie dead, cheats at a second one, waits to be killed and revived by the host's round
## restart, then leaves. At each step it checks what this machine sees.
## Side effects: prints results; exits with status 0 if every check passed, 1
## otherwise. Writes no files.

## The seed tests/net/host_driver.gd hosts with.
const HOST_SEED: int = 424242
## Seconds this half may take before it gives up.
const OVERALL_LIMIT: float = 80.0


func _ready() -> void:
	label = "client"
	_watchdog()
	await _run()
	finish()


func _watchdog() -> void:
	await wait_seconds(OVERALL_LIMIT)
	check(false, "client finished inside %.0f s" % OVERALL_LIMIT)
	finish()


func _run() -> void:
	var loaded: bool = await wait_until(func() -> bool: return level() != null and level().player != null, 15.0)
	check(loaded, "client joins, loads the level and is given its own player")
	if not loaded:
		return
	var main: Node = level()
	var me: Player = main.player
	var spawner: ZombieSpawner = main.spawner
	check(Net.mode == Net.Mode.CLIENT and not Net.is_host(), "this machine is a client")
	check(Net.map_seed == HOST_SEED and main.map_seed == HOST_SEED,
		"the host's welcome carried the map seed before the level loaded, got %d" % main.map_seed)
	check(me.peer_id == Net.local_id() and me.peer_id != 1, "client's player carries its own id %d" % me.peer_id)
	check(main.all_players().size() == 2, "client sees two players, sees %d" % main.all_players().size())
	var host_player: Player = main.players_root.get_node_or_null("1") as Player
	check(host_player != null and not host_player.is_local(), "client has a remote copy of the host's player")
	check(me.position.distance_to(Vector3(1.5, 0.0, -2.0)) < 0.5, "client starts at the second start point, at %s" % str(me.position))

	# Walk north for two seconds.
	me.reads_input = false
	me.move_intent = Vector2(0.0, 1.0)
	await wait_seconds(2.0)
	me.move_intent = Vector2.ZERO
	check(me.position.z < -7.0, "client's player walked north on its own machine, z=%.1f" % me.position.z)

	# The host spawns one zombie near this player.
	var appeared: bool = await wait_until(func() -> bool: return spawner.has_node("Z1"), 15.0)
	check(appeared, "client is told about zombie Z1")
	if not appeared:
		return
	var zombie: Zombie = spawner.get_node("Z1")
	check(zombie.is_puppet, "client's zombie is a puppet copy")
	var first: Vector3 = zombie.position
	var hurt: bool = await wait_until(func() -> bool: return me.health.health < 100.0, 10.0)
	check(hurt, "client is told its player was hurt, health %.0f" % me.health.health)
	check(zombie.position.distance_to(first) > 0.5,
		"the puppet followed the host's zombie, moved %.1f m" % zombie.position.distance_to(first))
	check(zombie.position.distance_to(me.position) < 2.0,
		"the puppet stands next to this player, %.1f m away" % zombie.position.distance_to(me.position))
	check(main.hud.health_label.text != "Health 100 / 100", "client's HUD shows the damage: '%s'" % main.hud.health_label.text)

	# The host's first wave is on by now. It releases nothing in this test, so
	# what is left is that wave's ten plus the one zombie placed by hand.
	var waves: Waves = main.waves
	var wave_on: bool = await wait_until(func() -> bool: return waves.number == 1 and waves.phase == Waves.Phase.FIGHT, 10.0)
	check(wave_on, "client is told wave 1 started, wave=%d" % waves.number)
	check(main.hud.wave_label.text == "Wave 1  -  %d left" % (waves.wave_size(1, 2) + 1),
		"client's HUD shows the host's wave line: '%s'" % main.hud.wave_label.text)

	# Shoot it. Each hit is a request the host applies.
	var data: WeaponData = me.weapon.data
	data.spread_degrees = 0.0
	var shots: int = 0
	while spawner.kills == 0 and shots < 10:
		if is_instance_valid(zombie):
			me.aim_at(zombie.global_position + Vector3(0.0, 1.0, 0.0))
		me.wants_fire = true
		await get_tree().physics_frame
		await get_tree().physics_frame
		me.wants_fire = false
		shots += 1
		await wait_seconds(data.fire_interval + 0.15)
	check(spawner.kills == 1, "client is told the kill, kills=%d after %d shots" % [spawner.kills, shots])
	check(shots == 3, "three pistol hits were needed, took %d" % shots)
	check(main.hud.kills_label.text == "Kills 1", "client's HUD counts it: '%s'" % main.hud.kills_label.text)
	var freed: bool = await wait_until(func() -> bool: return not spawner.has_node("Z1"), 5.0)
	check(freed, "the dead puppet is removed")
	# A hit that reaches the host after its zombie has gone (two players
	# shooting the same one) must be dropped quietly: the host's output must
	# show no ERROR line for these two (the run's output is checked for that).
	spawner._request_hit.rpc_id(1, 1)
	spawner._request_hit.rpc_id(1, 999)

	# Cheating at a second zombie the host places and freezes: a generic
	# request naming 900 damage, then 50 hits in one frame. The host's
	# host_driver.gd checks it lost at most the burst (two hits).
	var second_here: bool = await wait_until(func() -> bool: return spawner.has_node("Z2"), 10.0)
	check(second_here, "client is told about zombie Z2")
	if second_here:
		await wait_seconds(1.0)
		Health.find_on(spawner.get_node("Z2"))._request_damage.rpc_id(1, 900.0)
		for i in 50:
			spawner._request_hit.rpc_id(1, 2)
		await wait_seconds(0.5)

	# The host kills everyone, then restarts the round.
	var died: bool = await wait_until(func() -> bool: return not me.is_alive(), 15.0)
	check(died, "client is told its player died")
	check(not main.anyone_alive(), "client sees that nobody is alive")
	check(main.hud.message_label.visible and main.hud.message_label.text.contains("Waiting for the host"),
		"client's HUD says to wait for the host: '%s'" % main.hud.message_label.text.replace("\n", " | "))
	var revived: bool = await wait_until(func() -> bool: return me.is_alive(), 15.0)
	check(revived, "client is told the round restarted")
	await wait_seconds(0.3)
	check(is_equal_approx(me.health.health, 100.0), "client is back to full health, %.0f" % me.health.health)
	check(spawner.kills == 0 and main.hud.kills_label.text == "Kills 0", "kills are back to zero: '%s'" % main.hud.kills_label.text)
	check(not main.hud.message_label.visible, "the death message is gone")
	check(waves.number == 0 and main.hud.wave_label.text.begins_with("Wave 1 in "),
		"the waves start again: '%s'" % main.hud.wave_label.text)
	check(me.weapon.in_magazine == data.magazine_size, "the magazine is full again, %d" % me.weapon.in_magazine)
	check(me.position.distance_to(Vector3(1.5, 0.0, -2.0)) < 0.5, "client is back at its start point, at %s" % str(me.position))
