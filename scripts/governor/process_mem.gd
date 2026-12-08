## Reads resident memory (RSS) of a process, thread-safe, trying in order:
##   1. native AiSysInfo (GDExtension)       - Windows / Android / Linux
##   2. /proc/<pid>/status                    - Android / Linux (no extension needed)
##   3. `tasklist` command                    - Windows without the extension
## Returns {"ok": bool, "rss": bytes, "peak": bytes, "source": String}.
## pid == 0 means "this process".
class_name ProcessMem
extends RefCounted

var _sysinfo = null
var _tried_sysinfo: bool = false


func query(pid: int) -> Dictionary:
	if not _tried_sysinfo:
		_tried_sysinfo = true
		if ClassDB.class_exists("AiSysInfo"):
			_sysinfo = ClassDB.instantiate("AiSysInfo")
	if _sysinfo != null:
		var d: Dictionary = _sysinfo.get_process_memory(pid)
		if bool(d.get("ok", false)):
			return {"ok": true, "rss": int(d["rss"]), "peak": int(d["peak"]), "source": "native"}
	var proc: Dictionary = _from_proc(pid)
	if bool(proc["ok"]):
		return proc
	if OS.get_name() == "Windows" and pid > 0:
		return _from_tasklist(pid)
	return {"ok": false, "rss": 0, "peak": 0, "source": "none"}


func _from_proc(pid: int) -> Dictionary:
	var path: String = "/proc/self/status" if pid == 0 else "/proc/%d/status" % pid
	if not FileAccess.file_exists(path):
		return {"ok": false, "rss": 0, "peak": 0, "source": "proc"}
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"ok": false, "rss": 0, "peak": 0, "source": "proc"}
	var rss_kb: int = -1
	var hwm_kb: int = 0
	while not f.eof_reached():
		var line: String = f.get_line()
		if line.begins_with("VmRSS:"):
			rss_kb = _kb(line)
		elif line.begins_with("VmHWM:"):
			hwm_kb = _kb(line)
	if rss_kb < 0:
		return {"ok": false, "rss": 0, "peak": 0, "source": "proc"}
	return {"ok": true, "rss": rss_kb * 1024, "peak": maxi(hwm_kb, rss_kb) * 1024, "source": "proc"}


func _kb(line: String) -> int:
	var digits: String = ""
	for c in line.substr(line.find(":") + 1):
		if c >= "0" and c <= "9":
			digits += c
	return digits.to_int() if digits != "" else -1


func _from_tasklist(pid: int) -> Dictionary:
	var out: Array = []
	var code: int = OS.execute("tasklist", ["/FI", "PID eq %d" % pid, "/FO", "CSV", "/NH"], out, false)
	if code != 0 or out.is_empty():
		return {"ok": false, "rss": 0, "peak": 0, "source": "tasklist"}
	var text: String = str(out[0]).strip_edges()
	var cols: PackedStringArray = text.split("\",\"")
	if cols.size() < 5:
		return {"ok": false, "rss": 0, "peak": 0, "source": "tasklist"}
	var digits: String = ""
	for c in cols[4]:
		if c >= "0" and c <= "9":
			digits += c
	if digits == "":
		return {"ok": false, "rss": 0, "peak": 0, "source": "tasklist"}
	var bytes: int = digits.to_int() * 1024
	return {"ok": true, "rss": bytes, "peak": bytes, "source": "tasklist"}
