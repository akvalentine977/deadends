extends TestCase
## Checks the HUD: the labels exist, the initial texts, and that each
## set_*/show_*/hide_* function writes exactly the right text.


func run() -> void:
	var hud := Hud.new()
	root.add_child(hud)
	await physics_frames(1)

	check(hud.crosshair != null, "crosshair label exists")
	check(hud.health_label != null, "health label exists")
	check(hud.ammo_label != null, "ammo label exists")
	check(hud.kills_label != null, "kills label exists")
	check(hud.message_label != null, "message label exists")

	check(hud.health_label.text == "Health 0 / 0",
		"initial health text, got \"%s\"" % hud.health_label.text)
	check(hud.ammo_label.text == "0 / 0",
		"initial ammo text, got \"%s\"" % hud.ammo_label.text)
	check(hud.kills_label.text == "Kills 0",
		"initial kills text, got \"%s\"" % hud.kills_label.text)

	hud.set_health(74.2, 100.0)
	check(hud.health_label.text == "Health 75 / 100",
		"health rounds up to \"Health 75 / 100\", got \"%s\"" % hud.health_label.text)

	hud.set_ammo(12, 60)
	check(hud.ammo_label.text == "12 / 60",
		"ammo text is \"12 / 60\", got \"%s\"" % hud.ammo_label.text)

	hud.set_reloading(true)
	check(hud.ammo_label.text == "Reloading...  12 / 60",
		"reloading text is \"Reloading...  12 / 60\", got \"%s\"" % hud.ammo_label.text)

	hud.set_reloading(false)
	check(hud.ammo_label.text == "12 / 60",
		"after reloading ends text is \"12 / 60\" again, got \"%s\"" % hud.ammo_label.text)

	hud.set_kills(3)
	check(hud.kills_label.text == "Kills 3",
		"kills text is \"Kills 3\", got \"%s\"" % hud.kills_label.text)

	check(not hud.message_label.visible, "message label starts hidden")

	hud.show_message("You died")
	check(hud.message_label.visible, "show_message makes the message label visible")
	check(hud.message_label.text == "You died",
		"message text is \"You died\", got \"%s\"" % hud.message_label.text)

	hud.hide_message()
	check(not hud.message_label.visible, "hide_message hides the message label")
