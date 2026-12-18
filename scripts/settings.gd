class_name Settings
extends RefCounted
## Settings -- the player's own settings, kept in one small file in Godot's
## per-user folder (user://), never in the project folder.
##
## Purpose: remembers the host address and port the player last joined FROM
## THE MENU, so the menu offers them again next time. A failed join saves
## nothing, and a join started by a launch argument (--join=) saves nothing:
## the menu simply reads these values back.
## Side effects: save_join() writes the settings file; load_join() reads it.
## A missing file, a missing key or an unusable value falls back to the
## defaults instead of failing; no other section of the file is touched.
## Scope: only the "join" section (address, port) for now. All static.

## Where the settings live. A variable so a test can point it elsewhere.
static var path: String = "user://settings.cfg"

## The section and keys of the join settings in the file.
const SECTION: String = "join"
const KEY_ADDRESS: String = "address"
const KEY_PORT: String = "port"

## Shown in the menu when nothing was saved, or what was saved is unusable.
const DEFAULT_ADDRESS: String = "127.0.0.1"
const DEFAULT_PORT: int = 24565
## The longest host address accepted: DNS names cap at 253 characters.
const MAX_ADDRESS_LENGTH: int = 253
## Ports below 1024 need root on most systems; 65535 is the largest port.
const MIN_PORT: int = 1024
const MAX_PORT: int = 65535


## The last address and port joined, as {"address": String, "port": int}.
## When the file or a key is missing, or a value is unusable (empty or
## longer-than-253 address after strip_edges(); port outside 1024..65535),
## that value comes back as the default. Never fails.
static func load_join() -> Dictionary:
	var saved: Dictionary = {"address": DEFAULT_ADDRESS, "port": DEFAULT_PORT}
	var config := ConfigFile.new()
	# A missing file is not a crash: the defaults stand.
	if config.load(path) != OK:
		return saved
	var address_value: Variant = config.get_value(SECTION, KEY_ADDRESS, DEFAULT_ADDRESS)
	if typeof(address_value) == TYPE_STRING:
		var address: String = (address_value as String).strip_edges()
		if not address.is_empty() and address.length() <= MAX_ADDRESS_LENGTH:
			saved["address"] = address
	var port_value: Variant = config.get_value(SECTION, KEY_PORT, DEFAULT_PORT)
	if typeof(port_value) == TYPE_INT:
		var port: int = int(port_value)
		if port >= MIN_PORT and port <= MAX_PORT:
			saved["port"] = port
	return saved


## Writes address and port into the settings file. The file is loaded first
## so any other section already in it survives; then the two join values are
## set and saved. Returns the error from saving (OK on success).
static func save_join(address: String, port: int) -> Error:
	var config := ConfigFile.new()
	# A missing or broken file simply starts empty.
	config.load(path)
	config.set_value(SECTION, KEY_ADDRESS, address)
	config.set_value(SECTION, KEY_PORT, port)
	return config.save(path)