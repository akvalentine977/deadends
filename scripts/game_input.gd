extends Node
## GameInput -- autoload that registers the game's input actions in code and
## lets the player rebind them.
##
## Purpose: one place that says which key or mouse button does what (the
## defaults), what it is bound to now, how to change it and how to name it,
## so the actions exist identically in the editor, in an exported build and in
## the headless tests, without hand-editing the serialised events in
## project.godot. Every action has exactly one binding, a physical key or a
## mouse button (the wheel included); either kind can be given to any action.
## Conflict rule: binding an action to what another action already uses SWAPS
## them (the other action gets this action's old binding), so nothing is ever
## left unbound and no two actions share a binding.
## Side effects: adds actions and events to Godot's in-memory InputMap at
## start-up, and changes them on bind()/reset. Outside a headless run it then
## reads the saved bindings from the settings file (Settings); save_bindings()
## writes that file. Headless runs (the tests, the network drivers) never read
## it, so they always get the defaults.
## Scope: keyboard and mouse only. There is no gamepad support in the game and
## none here. Rebinding is offered only from the start menu (OptionsPage).

## Every action, in the order the options page lists them.
const ACTIONS: Array[String] = [
	"move_forward", "move_back", "move_left", "move_right", "jump", "sprint",
	"fire", "aim", "reload", "use", "shove",
	"weapon_secondary", "weapon_primary", "weapon_next", "weapon_previous",
	"restart", "release_mouse",
]

## Action name -> the physical key code that triggers it by default.
const KEY_ACTIONS: Dictionary = {
	"move_forward": KEY_W,
	"move_back": KEY_S,
	"move_left": KEY_A,
	"move_right": KEY_D,
	"jump": KEY_SPACE,
	"sprint": KEY_SHIFT,
	"reload": KEY_R,
	"use": KEY_E,
	"shove": KEY_F,
	"weapon_secondary": KEY_1,
	"weapon_primary": KEY_2,
	"restart": KEY_ENTER,
	"release_mouse": KEY_ESCAPE,
}

## Action name -> the mouse button that triggers it by default.
const MOUSE_ACTIONS: Dictionary = {
	"fire": MOUSE_BUTTON_LEFT,
	"aim": MOUSE_BUTTON_RIGHT,
	"weapon_next": MOUSE_BUTTON_WHEEL_UP,
	"weapon_previous": MOUSE_BUTTON_WHEEL_DOWN,
}

## Action name -> the words the options page shows for it.
const LABELS: Dictionary = {
	"move_forward": "Move forward",
	"move_back": "Move back",
	"move_left": "Move left",
	"move_right": "Move right",
	"jump": "Jump",
	"sprint": "Sprint",
	"fire": "Fire",
	"aim": "Aim (scope)",
	"reload": "Reload",
	"use": "Open or close a door; hold to help a downed teammate up or to use a med kit",
	"shove": "Shove",
	"weapon_secondary": "Secondary weapon (pistol or machete)",
	"weapon_primary": "Primary weapon (rifle, shotgun or sniper)",
	"weapon_next": "Next weapon",
	"weapon_previous": "Previous weapon",
	"restart": "Restart the round (host)",
	"release_mouse": "Free the mouse pointer",
}

## What the display server is called when there is no display (tests, drivers).
const HEADLESS_DISPLAY: String = "headless"

## How the mouse buttons are named; a button not listed is "Mouse button N".
const MOUSE_NAMES: Dictionary = {
	MOUSE_BUTTON_LEFT: "Left mouse button",
	MOUSE_BUTTON_RIGHT: "Right mouse button",
	MOUSE_BUTTON_MIDDLE: "Middle mouse button",
	MOUSE_BUTTON_WHEEL_UP: "Wheel up",
	MOUSE_BUTTON_WHEEL_DOWN: "Wheel down",
}

## True once the saved bindings were read at start-up (never in a headless run).
var loaded_saved: bool = false


func _ready() -> void:
	register_actions()
	start_up(DisplayServer.get_name())


## Applies the saved bindings unless `display_name` is "headless". Returns
## true when it did. _ready() passes the real display server's name; a test
## passes its own.
func start_up(display_name: String) -> bool:
	if display_name == HEADLESS_DISPLAY:
		return false
	loaded_saved = true
	apply_saved_bindings()
	return true


## Adds every action above to the InputMap with its default event. Safe to
## call twice: an action that already exists is left alone.
func register_actions() -> void:
	for action: String in ACTIONS:
		if InputMap.has_action(action):
			continue
		InputMap.add_action(action)
		InputMap.action_add_event(action, default_event(action))


## A new InputEvent for the default binding of `action`, or null for a name
## that is not an action.
func default_event(action: String) -> InputEvent:
	if KEY_ACTIONS.has(action):
		return make_event(Settings.KIND_KEY, KEY_ACTIONS[action] as int)
	if MOUSE_ACTIONS.has(action):
		return make_event(Settings.KIND_MOUSE, MOUSE_ACTIONS[action] as int)
	return null


## A new InputEvent for a binding: kind Settings.KIND_KEY with a physical key
## code, or Settings.KIND_MOUSE with a mouse button. Null for any other kind.
func make_event(kind: String, code: int) -> InputEvent:
	if kind == Settings.KIND_KEY:
		var key_event := InputEventKey.new()
		key_event.physical_keycode = code as Key
		return key_event
	if kind == Settings.KIND_MOUSE:
		var mouse_event := InputEventMouseButton.new()
		mouse_event.button_index = code as MouseButton
		return mouse_event
	return null


## The binding of `event` as saved text ("key:87", "mouse:2"), or "" when the
## event is neither a key with a physical key nor a mouse button.
func binding_of(event: InputEvent) -> String:
	if event is InputEventKey and (event as InputEventKey).physical_keycode != KEY_NONE:
		return Settings.binding_text(Settings.KIND_KEY, (event as InputEventKey).physical_keycode)
	if event is InputEventMouseButton:
		return Settings.binding_text(Settings.KIND_MOUSE, (event as InputEventMouseButton).button_index)
	return ""


## What `action` is bound to now, as saved text; "" for an unknown action.
func binding_text_of(action: String) -> String:
	if not InputMap.has_action(action):
		return ""
	var events: Array[InputEvent] = InputMap.action_get_events(action)
	return binding_of(events[0]) if not events.is_empty() else ""


## The event `action` is bound to now (a copy), or null for an unknown action.
func current_event(action: String) -> InputEvent:
	if not InputMap.has_action(action):
		return null
	var events: Array[InputEvent] = InputMap.action_get_events(action)
	return events[0] if not events.is_empty() else null


## The default binding of `action` as saved text; "" for an unknown action.
func default_text_of(action: String) -> String:
	return binding_of(default_event(action))


## Binds `action` to `event` alone (a key by physical key code, or a mouse
## button, wheel included). When another action already has that binding the
## two swap: it takes this action's old binding. Returns the name of the action
## that was swapped, or "" when none was. An unknown action or an event that
## is neither key nor mouse button changes nothing and returns "".
func bind(action: String, event: InputEvent) -> String:
	var wanted: String = binding_of(event)
	if not ACTIONS.has(action) or wanted == "":
		return ""
	var old: String = binding_text_of(action)
	if old == wanted:
		return ""
	var swapped: String = ""
	for other: String in ACTIONS:
		if other != action and binding_text_of(other) == wanted:
			swapped = other
			_set_text(other, old)
			break
	_set_text(action, wanted)
	return swapped


## Puts `action` back to its default binding. If another action holds that
## binding now, the two swap, so no binding is ever shared.
func reset_action(action: String) -> void:
	if ACTIONS.has(action):
		bind(action, default_event(action))


## Puts every action back to its default binding.
func reset_all() -> void:
	for action: String in ACTIONS:
		_set_text(action, default_text_of(action))


## The bindings that differ from the default, as {action: saved text}.
func changed_bindings() -> Dictionary:
	var changed: Dictionary = {}
	for action: String in ACTIONS:
		var now: String = binding_text_of(action)
		if now != default_text_of(action):
			changed[action] = now
	return changed


## Writes the bindings that differ from the default to the settings file.
## Returns the error from saving (OK on success).
func save_bindings() -> Error:
	return Settings.save_controls(changed_bindings())


## Reads the saved bindings (Settings.load_controls) and applies them over
## whatever is bound now, which is normally the defaults. A saved set that
## would give two actions one binding (a hand-edited file) is cut back: the
## offending actions stay at their default until nothing is shared. Returns how
## many actions ended up with a binding other than the default.
func apply_saved_bindings() -> int:
	var wanted: Dictionary = {}
	var saved: Dictionary = Settings.load_controls()
	for action: String in ACTIONS:
		wanted[action] = saved[action] if saved.has(action) else default_text_of(action)
	var clash: String = _clashing_saved_action(wanted, saved)
	while clash != "":
		wanted[clash] = default_text_of(clash)
		saved.erase(clash)
		clash = _clashing_saved_action(wanted, saved)
	for action: String in ACTIONS:
		_set_text(action, wanted[action] as String)
	return changed_bindings().size()


## An action from `saved` whose wanted binding (in `wanted`) another action
## also wants, or "" when no binding is shared.
func _clashing_saved_action(wanted: Dictionary, saved: Dictionary) -> String:
	for action: String in ACTIONS:
		for other: String in ACTIONS:
			if other != action and wanted[other] == wanted[action]:
				if saved.has(action):
					return action
				if saved.has(other):
					return other
	return ""


## Replaces the event of `action` with the one `text` names ("key:87"). Does
## nothing for unusable text.
func _set_text(action: String, text: String) -> void:
	var parsed: Dictionary = Settings.parse_binding(text)
	if parsed.is_empty() or not InputMap.has_action(action):
		return
	InputMap.action_erase_events(action)
	InputMap.action_add_event(action, make_event(parsed["kind"] as String, parsed["code"] as int))


## A readable name for a binding event: "W", "Space", "Left mouse button",
## "Wheel up". Empty for an event that is not a key or mouse button.
func binding_name(event: InputEvent) -> String:
	if event is InputEventKey:
		var key_event: InputEventKey = event as InputEventKey
		if key_event.physical_keycode == KEY_NONE:
			return ""
		return OS.get_keycode_string(key_event.physical_keycode)
	if event is InputEventMouseButton:
		var button: int = (event as InputEventMouseButton).button_index
		return MOUSE_NAMES[button] as String if MOUSE_NAMES.has(button) else "Mouse button %d" % button
	return ""


## What `action` is bound to now, readable ("W"); "" for an unknown action.
func action_binding_name(action: String) -> String:
	return binding_name(current_event(action))


## The words the options page shows for `action`; the action's own name for
## one without a label.
func action_label(action: String) -> String:
	return LABELS[action] as String if LABELS.has(action) else action
