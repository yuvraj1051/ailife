## Socket policy audit (item 47). Lists TCP LISTEN sockets and UDP endpoints
## owned by this app (Godot + llama-server).
##   Windows: parses `netstat -ano`
##   Linux:   parses /proc/net/{tcp,tcp6,udp,udp6} (only own-uid visible)
##   Android: /proc/net is blocked for apps -> reports "unavailable"; rely on the
##            manifest audit (tools/audit_android.ps1) instead.
## AF_UNIX sockets (used for llama-server) are not network sockets and are not listed.
## NOTE: blocking (runs netstat). Call it from a thread or on demand only.
class_name SocketAudit
extends RefCounted


## Returns {"available": bool, "pass": bool, "findings": Array[String], "note": String}
static func run(pids: Array) -> Dictionary:
	var result: Dictionary = {"available": true, "pass": true, "findings": [], "note": ""}
	var os_name: String = OS.get_name()
	if os_name == "Windows":
		_audit_netstat(pids, result)
	elif os_name == "Android":
		result["available"] = false
		result["note"] = "Android blocks /proc/net for apps. Verify with tools/audit_android.ps1 (manifest must not contain INTERNET) and airplane-mode testing."
	else:
		_audit_proc_net(pids, result)
	result["pass"] = (result["findings"] as Array).is_empty()
	return result


static func _audit_netstat(pids: Array, result: Dictionary) -> void:
	var out: Array = []
	var code: int = OS.execute("netstat", ["-ano"], out, false)
	if code != 0 or out.is_empty():
		result["available"] = false
		result["note"] = "netstat failed (exit %d)" % code
		return
	var pid_strings: Array = []
	for p in pids:
		if int(p) > 0:
			pid_strings.append(str(int(p)))
	for line in str(out[0]).split("\n"):
		var cols: PackedStringArray = line.strip_edges().split(" ", false)
		if cols.size() < 4:
			continue
		var proto: String = cols[0]
		var pid_col: String = cols[cols.size() - 1]
		if not pid_strings.has(pid_col):
			continue
		if proto == "TCP" and cols.size() >= 5 and cols[3] == "LISTENING":
			(result["findings"] as Array).append("TCP LISTEN %s (pid %s)" % [cols[1], pid_col])
		elif proto == "TCP" and cols.size() >= 5 and cols[3] == "ESTABLISHED":
			(result["findings"] as Array).append("TCP ESTABLISHED %s -> %s (pid %s)" % [cols[1], cols[2], pid_col])
		elif proto == "UDP":
			(result["findings"] as Array).append("UDP endpoint %s (pid %s)" % [cols[1], pid_col])


static func _audit_proc_net(_pids: Array, result: Dictionary) -> void:
	var count: int = 0
	for f in ["tcp", "tcp6", "udp", "udp6"]:
		var path: String = "/proc/net/" + f
		if not FileAccess.file_exists(path):
			continue
		var fa: FileAccess = FileAccess.open(path, FileAccess.READ)
		if fa == null:
			continue
		fa.get_line() # header
		while not fa.eof_reached():
			var line: String = fa.get_line().strip_edges()
			if line == "":
				continue
			var cols: PackedStringArray = line.split(" ", false)
			# cols[3] is the state; "0A" = LISTEN for tcp. UDP has no state column semantics.
			if f.begins_with("tcp") and cols.size() > 3 and cols[3] == "0A":
				count += 1
				(result["findings"] as Array).append("TCP LISTEN entry in /proc/net/%s: %s (system-wide, cannot attribute to a pid)" % [f, cols[1]])
			elif f.begins_with("udp"):
				count += 1
				(result["findings"] as Array).append("UDP entry in /proc/net/%s: %s (system-wide)" % [f, cols[1]])
	result["note"] = "Linux: /proc/net is system-wide; entries may belong to other programs."
