extends TestCase
## Checks the guns a player can start with (scripts/items/weapons.gd): the
## list and its names, each gun's numbers, a player created with a kind
## carrying that gun fully loaded, the shotgun firing its pellets in one shot,
## the assault rifle firing for as long as the trigger is held, the launch
## argument, and the level giving this machine's own player the gun asked for.
## A joining machine's gun reaching the host is checked in
## tests/net/slots_driver.gd.

const PHYSICS_FPS: int = 60
## Physics steps for a small change to take effect.
const SETTLE_FRAMES: int = 3
## Seconds the rifle's trigger is held, and the rounds either side of the
## exact count that still pass (the first shot's step, and rounding).
const HOLD_SECONDS: float = 1.0
const ROUNDS_SLACK: int = 2
## Made-up machine ids for players created with a kind.
const SHOTGUN_ID: int = 71
const RIFLE_ID: int = 72
const BAD_ID: int = 73
## A kind that does not exist.
const NO_SUCH_KIND: int = 9


func run() -> void:
	_check_list()
	_check_arguments()
	await _check_players()


func _check_list() -> void:
	check(Weapons.NAMES == ["pistol", "shotgun", "rifle"] and Weapons.DATA_PATHS.size() == Weapons.NAMES.size(),
		"three guns, named for the command line: %s, %d data files" % [Weapons.NAMES, Weapons.DATA_PATHS.size()])
	check(Weapons.named("Shotgun") == Weapons.Kind.SHOTGUN and Weapons.named(" rifle ") == Weapons.Kind.RIFLE and Weapons.named("bazooka") == -1,
		"a name's kind, in any letter case, and -1 for none: %d, %d, %d" % [Weapons.named("Shotgun"), Weapons.named(" rifle "), Weapons.named("bazooka")])
	check(Weapons.valid(NO_SUCH_KIND) == Weapons.Kind.PISTOL and Weapons.valid(-1) == Weapons.Kind.PISTOL and Weapons.valid(Weapons.Kind.RIFLE) == Weapons.Kind.RIFLE,
		"a kind that does not exist counts as the pistol: %d, %d; a real one stands: %d" % [Weapons.valid(NO_SUCH_KIND), Weapons.valid(-1), Weapons.valid(Weapons.Kind.RIFLE)])
	var pistol: WeaponData = Weapons.data(Weapons.Kind.PISTOL)
	var shotgun: WeaponData = Weapons.data(Weapons.Kind.SHOTGUN)
	var rifle: WeaponData = Weapons.data(Weapons.Kind.RIFLE)
	check(pistol != null and shotgun != null and rifle != null, "every gun's data file loads")
	if pistol == null or shotgun == null or rifle == null:
		return
	check(pistol.display_name == "Pistol" and shotgun.display_name == "Shotgun" and rifle.display_name == "Assault rifle",
		"they are the Pistol, the Shotgun and the Assault rifle: '%s', '%s', '%s'" % [pistol.display_name, shotgun.display_name, rifle.display_name])
	check(shotgun.pellets > 1 and not shotgun.automatic and shotgun.max_range < pistol.max_range and shotgun.spread_degrees > pistol.spread_degrees,
		"the shotgun fires several pellets, one shot a press, wider and shorter than the pistol: %d pellets, automatic=%s, %.0f m, %.1f degrees" % [
			shotgun.pellets, shotgun.automatic, shotgun.max_range, shotgun.spread_degrees])
	check(rifle.automatic and rifle.pellets == 1 and rifle.fire_interval < pistol.fire_interval and rifle.magazine_size > pistol.magazine_size,
		"the assault rifle is automatic, faster and holds more than the pistol: automatic=%s, %.2f s a round, %d rounds" % [rifle.automatic, rifle.fire_interval, rifle.magazine_size])
	check(shotgun.starting_reserve > 0 and rifle.starting_reserve > 0, "both carry counted spare rounds: %d and %d" % [shotgun.starting_reserve, rifle.starting_reserve])


func _check_arguments() -> void:
	var boot: GDScript = load("res://scripts/boot.gd") as GDScript
	var options: Dictionary = boot.parse_launch_arguments(PackedStringArray(["--solo", "--weapon=shotgun"]))
	check(options["weapon"] == "shotgun", "--weapon=shotgun is read: '%s'" % options["weapon"])
	options = boot.parse_launch_arguments(PackedStringArray(["--solo"]))
	check(options["weapon"] == "", "not given, it is empty: '%s'" % options["weapon"])


func _check_players() -> void:
	var saved_level: Net.Level = Net.level
	var saved_weapon: int = Net.wanted_weapon
	Net.level = Net.Level.ROOM
	Net.wanted_weapon = Weapons.Kind.RIFLE
	var main: Node3D = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	main.spawner.max_alive = 0
	await physics_frames(SETTLE_FRAMES)
	var me: Player = main.player
	var rifle: WeaponData = Weapons.data(Weapons.Kind.RIFLE)
	check(me.weapon_kind == Weapons.Kind.RIFLE and me.weapon.data == rifle and me.weapon.in_magazine == rifle.magazine_size and me.weapon.in_reserve == rifle.starting_reserve,
		"asked for the rifle, this machine's own player carries it fully loaded: kind %d, '%s', %d / %d" % [me.weapon_kind, me.weapon.data.display_name, me.weapon.in_magazine, me.weapon.in_reserve])
	check(main.hud.ammo_label.text == "%d / %d" % [rifle.magazine_size, rifle.starting_reserve], "and the HUD shows its rounds: '%s'" % main.hud.ammo_label.text)

	# Held trigger: the rifle keeps firing at its own rate.
	me.reads_input = false
	var before: int = me.weapon.in_magazine
	me.wants_fire = true
	await physics_frames(int(HOLD_SECONDS * PHYSICS_FPS))
	me.wants_fire = false
	var fired: int = before - me.weapon.in_magazine
	var expected: int = mini(int(HOLD_SECONDS / rifle.fire_interval), rifle.magazine_size)
	check(absi(fired - expected) <= ROUNDS_SLACK, "holding the trigger for %.1f s fires about %d rounds, fired %d" % [HOLD_SECONDS, expected, fired])

	# Another machine's player with the shotgun: the host has its numbers.
	var shotgun: WeaponData = Weapons.data(Weapons.Kind.SHOTGUN)
	var other: Player = main._create_player(SHOTGUN_ID, Vector3(4.0, 0.0, 4.0), 1, 0.0, Weapons.Kind.SHOTGUN)
	await physics_frames(SETTLE_FRAMES)
	check(other.weapon_kind == Weapons.Kind.SHOTGUN and other.weapon.data == shotgun and other.weapon.in_magazine == shotgun.magazine_size,
		"a player created with the shotgun carries it: '%s', %d in the magazine" % [other.weapon.data.display_name, other.weapon.in_magazine])
	var pellets: Array[int] = [0]
	other.weapon.shot_fired.connect(func(_from: Vector3, _to: Vector3, _hit: Object) -> void: pellets[0] += 1)
	check(other.weapon.try_fire() and pellets[0] == shotgun.pellets and other.weapon.in_magazine == shotgun.magazine_size - 1,
		"one shot sends %d pellets and uses one shell: %d pellets, %d shells left" % [shotgun.pellets, pellets[0], other.weapon.in_magazine])
	check(not other.weapon.try_fire() and pellets[0] == shotgun.pellets, "and it cannot fire again at once, pellets still %d" % pellets[0])
	other.weapon.in_reserve = 0
	other.respawn(Vector3(4.0, 0.0, 4.0))

	# A kind that does not exist: the pistol.
	var odd: Player = main._create_player(BAD_ID, Vector3(-4.0, 0.0, 4.0), 2, 0.0, NO_SUCH_KIND)
	await physics_frames(SETTLE_FRAMES)
	check(odd.weapon_kind == Weapons.Kind.PISTOL and odd.weapon.data.display_name == "Pistol", "a player created with a kind that does not exist carries the pistol: kind %d, '%s'" % [odd.weapon_kind, odd.weapon.data.display_name])

	main.queue_free()
	await physics_frames(SETTLE_FRAMES)
	Net.level = saved_level
	Net.wanted_weapon = saved_weapon
