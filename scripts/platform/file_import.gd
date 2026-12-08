## Imports a model file picked by the user.
##  - Android: the picker returns a content:// URI (or a path we cannot execute
##    from), so the file is COPIED into app storage (user://models/llm).
##  - Desktop: the file is only LINKED (path stored in config llm.linked_models);
##    nothing is copied, which matters on small disks.
## Copying runs in a thread and reports progress through `progress`.
class_name FileImport
extends Node

signal progress(percent: float, text: String)
signal finished(success: bool, message: String, imported_path: String)

const CHUNK := 4 * 1024 * 1024

var _thread: Thread = null
var _mutex: Mutex = Mutex.new()
var _state: Dictionary = {}
var _running: bool = false


func is_running() -> bool:
	return _running


## Starts the import. On desktop this completes immediately (link only).
func import_model(source_path: String) -> void:
	if _running:
		finished.emit(false, "an import is already running", "")
		return
	var lower: String = source_path.to_lower()
	if not (lower.ends_with(".gguf") or source_path.begins_with("content://")):
		finished.emit(false, "please choose a .gguf model file", "")
		return
	if not Paths.is_android() and not source_path.begins_with("content://"):
		var linked: Array = (Config.get_value("llm.linked_models", []) as Array).duplicate()
		var clean: String = source_path.replace("\\", "/")
		if not linked.has(clean):
			linked.append(clean)
			Config.set_value("llm.linked_models", linked, false)
		finished.emit(true, "linked (not copied): " + clean, clean)
		return
	var dest_dir: String = Paths.user_dir().replace("\\", "/").trim_suffix("/") + "/models/llm"
	Paths.ensure_dir(dest_dir)
	var dest_name: String = source_path.get_file()
	if dest_name == "" or not dest_name.to_lower().ends_with(".gguf"):
		dest_name = "imported_model_%d.gguf" % Time.get_unix_time_from_system()
	var dest: String = dest_dir + "/" + dest_name
	_running = true
	_state = {"done": false, "ok": false, "msg": "", "copied": 0, "total": 0}
	_thread = Thread.new()
	_thread.start(_copy_worker.bind(source_path, dest))


func _copy_worker(src: String, dst: String) -> void:
	var fin: FileAccess = FileAccess.open(src, FileAccess.READ)
	if fin == null:
		_finish_worker(false, "cannot open source (error %d)" % FileAccess.get_open_error())
		return
	var total: int = fin.get_length()
	var fout: FileAccess = FileAccess.open(dst, FileAccess.WRITE)
	if fout == null:
		_finish_worker(false, "cannot write to app storage (error %d)" % FileAccess.get_open_error())
		return
	var copied: int = 0
	while true:
		var buf: PackedByteArray = fin.get_buffer(CHUNK)
		if buf.size() == 0:
			break
		fout.store_buffer(buf)
		copied += buf.size()
		_mutex.lock()
		_state["copied"] = copied
		_state["total"] = total
		_mutex.unlock()
	fout.close()
	fin.close()
	if total > 0 and copied < total:
		_finish_worker(false, "copy incomplete (%d of %d bytes) - is the disk full?" % [copied, total])
		return
	_mutex.lock()
	_state["dest"] = dst
	_mutex.unlock()
	_finish_worker(true, "imported to " + dst)


func _finish_worker(ok: bool, msg: String) -> void:
	_mutex.lock()
	_state["ok"] = ok
	_state["msg"] = msg
	_state["done"] = true
	_mutex.unlock()


func _process(_delta: float) -> void:
	if not _running:
		return
	_mutex.lock()
	var st: Dictionary = _state.duplicate()
	_mutex.unlock()
	var total: int = int(st.get("total", 0))
	if total > 0:
		var pct: float = 100.0 * float(int(st.get("copied", 0))) / float(total)
		progress.emit(pct, "copying model: %d / %d MB" % [int(st.get("copied", 0)) / 1048576, total / 1048576])
	if bool(st.get("done", false)):
		_running = false
		if _thread != null:
			_thread.wait_to_finish()
			_thread = null
		finished.emit(bool(st["ok"]), str(st["msg"]), str(st.get("dest", "")))
