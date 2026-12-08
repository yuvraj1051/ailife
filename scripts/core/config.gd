## Config autoload: defaults (res://config/defaults.json) deep-merged with the
## user's overrides (user://config.json). Every change is announced on the Bus
## (system.config_changed) which is how hot-swap of avatar / LLM / voice works.
extends Node

const DEFAULTS_PATH := "res://config/defaults.json"
const USER_PATH := "user://config.json"

var store: ConfigStore = ConfigStore.new()
var _save_pending: bool = false


func _ready() -> void:
	store.data = _read_json(DEFAULTS_PATH)
	var user_over: Dictionary = _read_json(USER_PATH)
	store.merge(user_over)
	# Session-only switch for testing before the native UNIX-socket extension is built.
	# It is NOT saved to the config file and the app is NOT air-gapped while it is on.
	if OS.get_cmdline_user_args().has("--allow-loopback"):
		store.set_value("net.allow_loopback_fallback", true)


func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	return ConfigStore.parse_json_dict(f.get_as_text())


func get_value(path: String, default_value: Variant = null) -> Variant:
	return store.get_value(path, default_value)


func set_value(path: String, value: Variant, announce: bool = true) -> void:
	if store.set_value(path, value):
		_queue_save()
		if announce:
			var bus: Node = get_node_or_null("/root/Bus")
			if bus != null:
				bus.publish(Messages.SYS_CONFIG_CHANGED, {"key": path, "value": value})


func _queue_save() -> void:
	if _save_pending:
		return
	_save_pending = true
	await get_tree().create_timer(0.5).timeout
	_save_pending = false
	save_now()


func save_now() -> void:
	var f: FileAccess = FileAccess.open(USER_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(store.to_json())


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_PREDELETE:
		save_now()
