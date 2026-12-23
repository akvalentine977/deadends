extends Node
## GameInput -- autoload that registers the game's input actions in code.
##
## Purpose: one place that says which key or mouse button does what, so the
## actions exist identically in the editor, in an exported build and in the
## headless tests, without hand-editing the serialised events in project.godot.
## Side effects: adds actions and events to Godot's in-memory InputMap at
## start-up. It writes no file and changes no project setting.
## Scope: keyboard and mouse only. No rebinding menu and no gamepad yet.

## Action name -> list of physical key codes that trigger it.
const KEY_ACTIONS: Dictionary = {
	"move_forward": [KEY_W],
	"move_back": [KEY_S],
	"move_left": [KEY_A],
	"move_right": [KEY_D],
	"jump": [KEY_SPACE],
	"sprint": [KEY_SHIFT],
	"reload": [KEY_R],
	"use": [KEY_E],
	"shove": [KEY_F],
	"weapon_secondary": [KEY_1],
	"weapon_primary": [KEY_2],
	"restart": [KEY_ENTER],
	"release_mouse": [KEY_ESCAPE],
}

## Action name -> list of mouse buttons that trigger it.
const MOUSE_ACTIONS: Dictionary = {
	"fire": [MOUSE_BUTTON_LEFT],
	"aim": [MOUSE_BUTTON_RIGHT],
	"weapon_next": [MOUSE_BUTTON_WHEEL_UP],
	"weapon_previous": [MOUSE_BUTTON_WHEEL_DOWN],
}


func _ready() -> void:
	register_actions()


## Adds every action above to the InputMap. Safe to call twice: an action that
## already exists is left alone.
func register_actions() -> void:
	for action: String in KEY_ACTIONS:
		if InputMap.has_action(action):
			continue
		InputMap.add_action(action)
		for keycode: int in KEY_ACTIONS[action]:
			var key_event := InputEventKey.new()
			key_event.physical_keycode = keycode as Key
			InputMap.action_add_event(action, key_event)
	for action: String in MOUSE_ACTIONS:
		if InputMap.has_action(action):
			continue
		InputMap.add_action(action)
		for button: int in MOUSE_ACTIONS[action]:
			var mouse_event := InputEventMouseButton.new()
			mouse_event.button_index = button as MouseButton
			InputMap.action_add_event(action, mouse_event)
