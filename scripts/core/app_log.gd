## AppLog autoload: leveled logging to the console, to user://logs/app.log and to
## an in-memory ring buffer shown in the on-screen log panel.
extends Node

signal line_logged(level: String, text: String)

const MAX_LINES := 300

var lines: Array = []
var _file: FileAccess = null


func _ready() -> void:
	var path: String = Paths.logs_dir() + "/app.log"
	_file = FileAccess.open(path, FileAccess.WRITE)
	info("AppLog", "log file: %s" % path)


func info(tag: String, text: String) -> void:
	_emit("INFO", tag, text)


func warn(tag: String, text: String) -> void:
	_emit("WARN", tag, text)


func error(tag: String, text: String) -> void:
	_emit("ERROR", tag, text)


func _emit(level: String, tag: String, text: String) -> void:
	var stamp: String = Time.get_time_string_from_system()
	var line: String = "%s [%s] %s: %s" % [stamp, level, tag, text]
	print(line)
	if _file != null:
		_file.store_line(line)
		_file.flush()
	lines.append(line)
	if lines.size() > MAX_LINES:
		lines.pop_front()
	line_logged.emit(level, line)
