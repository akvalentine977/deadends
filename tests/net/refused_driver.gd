extends NetDriver
## The fifth player in the full-game test. Started by tests/net/full_driver.gd,
## never by hand; see that file for the command.
##
## What it does: joins a host that already has four players and checks it is
## sent back to the menu with "The game is full", never having loaded the
## level, and well before the join timeout would have said "No answer".
## Side effects: prints results; exits with status 0 if every check passed, 1
## otherwise. Writes no files.


func _ready() -> void:
	label = "fifth"
	var started: int = Time.get_ticks_msec()
	# A one-item array: a lambda cannot assign to a local of its caller.
	var saw_level: Array[bool] = [false]
	var told: bool = await wait_until(func() -> bool:
		if level() != null:
			saw_level[0] = true
		return Net.mode == Net.Mode.NONE and Net.last_end_reason != "", 15.0)
	var seconds: float = (Time.get_ticks_msec() - started) / 1000.0
	check(told, "the join attempt ends, after %.1f s" % seconds)
	check(Net.last_end_reason == Net.GAME_FULL_REASON, "the reason given is '%s'" % Net.last_end_reason)
	check(seconds < Net.JOIN_TIMEOUT, "it is told before the %.0f s join timeout" % Net.JOIN_TIMEOUT)
	check(not saw_level[0], "the level was never loaded")
	finish()
