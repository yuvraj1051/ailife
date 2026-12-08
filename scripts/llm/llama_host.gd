## LlamaHost: starts, watches and stops the llama.cpp `llama-server` process.
##
## - Windows: bin/llama/<backend>/llama-server.exe (see tools/setup_windows.ps1)
## - Android: <nativeLibraryDir>/libllama_server.so (shipped via the GDExtension
##   [dependencies] section; the only place Android allows executing from)
##
## The server listens on a UNIX socket (no TCP/UDP socket is opened). Loopback
## TCP is used only if net.allow_loopback_fallback is true.
class_name LlamaHost
extends Node

signal state_changed(state: String, info: String)

const STATE_STOPPED := "stopped"
const STATE_STARTING := "starting"
const STATE_READY := "ready"
const STATE_ERROR := "error"
const STATE_STOPPING := "stopping"

var state: String = STATE_STOPPED
var state_info: String = ""
var client: LlmClient = null          # set by Brain
var endpoint: LlmEndpoint = null
var pid: int = -1
var model_path: String = ""
var backend: String = "cpu"
var binary_path: String = ""
var start_time_ms: int = 0
var ready_time_ms: int = 0
var system_info_line: String = ""
var server_log: Array = []            # recent stdout/stderr lines of llama-server

var _threads: Array = []
var _pipes: Array = []
var _mutex: Mutex = Mutex.new()
var _incoming: Array = []
var _log_file: FileAccess = null
var _health_ex: HttpExchange = null
var _next_health_at_ms: int = 0
var _startup_timeout_ms: int = 240000
var _api_key: String = ""


# ---------------------------------------------------------------- discovery --

## Returns the llama-server executable for a backend ("cpu", "vulkan"), or "".
func find_binary(p_backend: String) -> String:
	var override_path: String = str(Config.get_value("llm.server_path", ""))
	if p_backend == "cpu" and override_path != "" and FileAccess.file_exists(override_path):
		return override_path
	if Paths.is_android():
		var dir: String = native_library_dir()
		if dir != "":
			var p: String = dir + "/libllama_server.so"
			if FileAccess.file_exists(p):
				return p
		return ""
	var exe: String = "llama-server.exe" if Paths.is_windows() else "llama-server"
	var rels: Array = ["bin/llama/%s/%s" % [p_backend, exe]]
	if p_backend == "cpu":
		rels.append("bin/llama/%s" % exe) # flat layout is treated as the CPU build
	for root in Paths.search_roots():
		for rel in rels:
			var candidate: String = "%s/%s" % [root, rel]
			if FileAccess.file_exists(candidate):
				return candidate
	return ""


## Directory Android extracted our native libraries to.
static func native_library_dir() -> String:
	if not ClassDB.class_exists("AiUdsStream"):
		return ""
	var s = ClassDB.instantiate("AiUdsStream")
	return str(s.get_library_dir())


## Backends with an installed llama-server binary.
func installed_backends() -> Array:
	var result: Array = []
	if Paths.is_android():
		if find_binary("cpu") != "":
			result.append("cpu")
		return result
	for b in ["cpu", "vulkan"]:
		if find_binary(b) != "":
			result.append(b)
	return result


# -------------------------------------------------------------------- start --

func _set_state(new_state: String, info: String = "") -> void:
	state = new_state
	state_info = info
	AppLog.info("LlamaHost", "state=%s %s" % [new_state, info])
	state_changed.emit(new_state, info)


func auto_threads() -> int:
	var configured: int = int(Config.get_value("llm.threads", 0))
	if configured > 0:
		return configured
	var logical: int = OS.get_processor_count()
	if Paths.is_android():
		return clampi(logical / 2, 2, 4)
	return clampi(logical / 2, 2, 6)


func build_args(p_model_path: String, p_endpoint: LlmEndpoint, opts: Dictionary) -> PackedStringArray:
	var a: Array = ["-m", p_model_path]
	if p_endpoint.kind == "uds":
		a.append_array(["--host", p_endpoint.path])
	else:
		a.append_array(["--host", p_endpoint.host, "--port", str(p_endpoint.port), "--api-key", p_endpoint.api_key])
	a.append_array(["-c", str(int(opts.get("ctx", 4096)))])
	a.append_array(["-t", str(int(opts.get("threads", auto_threads())))])
	a.append_array(["-ngl", str(int(opts.get("ngl", 0)))])
	a.append_array(["--parallel", "1", "--jinja", "--no-webui", "--alias", "local"])
	var extra: Variant = Config.get_value("llm.extra_args", [])
	if extra is Array:
		for x in extra:
			a.append(str(x))
	return PackedStringArray(a)


## Starts llama-server. Returns false if it could not be spawned (see state_info).
func launch(p_model_path: String, p_backend: String, opts: Dictionary = {}) -> bool:
	if state == STATE_STARTING or state == STATE_READY:
		stop()
	model_path = p_model_path
	backend = p_backend
	system_info_line = ""
	server_log.clear()
	if not FileAccess.file_exists(p_model_path):
		_set_state(STATE_ERROR, "model file not found: " + p_model_path)
		return false
	binary_path = find_binary(p_backend)
	if binary_path == "":
		var hint: String = "run tools/setup_windows.ps1" if Paths.is_windows() else "build the Android bundle (see README)"
		_set_state(STATE_ERROR, "llama-server (%s) not found - %s" % [p_backend, hint])
		return false
	endpoint = _make_endpoint()
	if endpoint == null:
		return false
	if client != null:
		client.endpoint = endpoint
	_startup_timeout_ms = int(float(Config.get_value("llm.startup_timeout_sec", 240)) * 1000.0)
	_kill_stale_windows_process()
	if endpoint.kind == "uds":
		DirAccess.remove_absolute(endpoint.path)
	var args: PackedStringArray = build_args(p_model_path, endpoint, opts)
	AppLog.info("LlamaHost", "launch: %s %s" % [binary_path, " ".join(args)])
	_open_log_file()
	var spawned: Dictionary = OS.execute_with_pipe(binary_path, args)
	if spawned.is_empty():
		AppLog.warn("LlamaHost", "execute_with_pipe unavailable, using create_process (no server log)")
		pid = OS.create_process(binary_path, args)
	else:
		pid = int(spawned["pid"])
		_start_reader(spawned["stdio"])
		_start_reader(spawned["stderr"])
	if pid <= 0:
		_set_state(STATE_ERROR, "could not start " + binary_path)
		return false
	_write_pid_file()
	start_time_ms = Time.get_ticks_msec()
	_next_health_at_ms = start_time_ms + 700
	_set_state(STATE_STARTING, "%s (%s)" % [p_model_path.get_file(), p_backend])
	return true


func _make_endpoint() -> LlmEndpoint:
	if UdsTransport.is_available():
		var sock: String = Paths.socket_path()
		if sock == "":
			_set_state(STATE_ERROR, "no usable directory for the llama-server socket")
			return null
		return LlmEndpoint.uds(sock)
	if bool(Config.get_value("net.allow_loopback_fallback", false)):
		var port: int = _find_free_port()
		if port <= 0:
			_set_state(STATE_ERROR, "no free loopback port")
			return null
		_api_key = str(randi()) + str(Time.get_ticks_usec())
		AppLog.warn("LlamaHost", "LOOPBACK TCP fallback enabled - the app is NOT air-gapped in this mode")
		return LlmEndpoint.tcp(port, _api_key)
	_set_state(STATE_ERROR, "native extension (UNIX socket client) missing. Build it via GitHub Actions (README step 4) or set net.allow_loopback_fallback=true to test without it (not air-gapped)")
	return null


func _find_free_port() -> int:
	for attempt in range(40):
		var port: int = randi_range(49200, 64000)
		var server: TCPServer = TCPServer.new()
		if server.listen(port, "127.0.0.1") == OK:
			server.stop()
			return port
	return -1


# --------------------------------------------------------------------- stop --

func stop() -> void:
	if state == STATE_STOPPED:
		return
	_set_state(STATE_STOPPING)
	if client != null:
		client.cancel_all()
	if _health_ex != null:
		_health_ex.cancel()
		_health_ex = null
	if pid > 0:
		OS.kill(pid)
	for t in _threads:
		(t as Thread).wait_to_finish()
	_threads.clear()
	_pipes.clear()
	_drain_incoming()
	if endpoint != null and endpoint.kind == "uds":
		DirAccess.remove_absolute(endpoint.path)
	_remove_pid_file()
	if _log_file != null:
		_log_file.close()
		_log_file = null
	pid = -1
	_set_state(STATE_STOPPED)


func is_ready() -> bool:
	return state == STATE_READY


## Awaitable: waits until the server is ready or has failed. Returns true if ready.
func wait_until_settled(timeout_sec: float = 300.0) -> bool:
	var deadline: int = Time.get_ticks_msec() + int(timeout_sec * 1000.0)
	while state == STATE_STARTING and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	return state == STATE_READY


func _exit_tree() -> void:
	if state != STATE_STOPPED:
		stop()


# ------------------------------------------------------------------ process --

func _process(_delta: float) -> void:
	_drain_incoming()
	if state != STATE_STARTING:
		if state == STATE_READY and pid > 0 and not OS.is_process_running(pid):
			_set_state(STATE_ERROR, "llama-server exited unexpectedly. Last log: " + _tail_log(8))
		return
	var now: int = Time.get_ticks_msec()
	if pid > 0 and not OS.is_process_running(pid):
		_set_state(STATE_ERROR, "llama-server exited during startup. Last log: " + _tail_log(12))
		return
	if now - start_time_ms > _startup_timeout_ms:
		var info: String = "llama-server did not become ready within %d s. Last log: %s" % [_startup_timeout_ms / 1000, _tail_log(8)]
		if pid > 0:
			OS.kill(pid)
		_set_state(STATE_ERROR, info)
		return
	if _health_ex == null and now >= _next_health_at_ms and client != null:
		_health_ex = client.start_request("GET", "/health")
		_health_ex.collect_body = true
		_health_ex.finished.connect(_on_health_finished)
		_next_health_at_ms = now + 700


func _on_health_finished(success: bool, _err: String) -> void:
	var ex: HttpExchange = _health_ex
	_health_ex = null
	if state != STATE_STARTING or ex == null:
		return
	if success and ex.http_status == 200:
		ready_time_ms = Time.get_ticks_msec()
		_set_state(STATE_READY, "loaded in %.1f s" % (float(ready_time_ms - start_time_ms) / 1000.0))


# ---------------------------------------------------------------- log pipes --

func _start_reader(pipe: FileAccess) -> void:
	if pipe == null:
		return
	_pipes.append(pipe)
	var t: Thread = Thread.new()
	t.start(_reader_loop.bind(pipe))
	_threads.append(t)


func _reader_loop(pipe: FileAccess) -> void:
	while true:
		var line: String = pipe.get_line()
		if line == "" and pipe.eof_reached():
			break
		_mutex.lock()
		_incoming.append(line)
		_mutex.unlock()


func _drain_incoming() -> void:
	_mutex.lock()
	var lines: Array = _incoming.duplicate()
	_incoming.clear()
	_mutex.unlock()
	for l in lines:
		var line: String = str(l)
		server_log.append(line)
		if server_log.size() > 300:
			server_log.pop_front()
		if _log_file != null:
			_log_file.store_line(line)
		if system_info_line == "" and line.contains("system_info"):
			system_info_line = line


func _tail_log(n: int) -> String:
	var start: int = maxi(0, server_log.size() - n)
	return " | ".join(PackedStringArray(server_log.slice(start)))


func _open_log_file() -> void:
	if _log_file != null:
		_log_file.close()
	_log_file = FileAccess.open(Paths.logs_dir() + "/llama-server.log", FileAccess.WRITE)


# ---------------------------------------------------------- stale processes --

func _pid_file() -> String:
	var d: String = Paths.run_dir()
	return "" if d == "" else d + "/llama.pid"


func _write_pid_file() -> void:
	var p: String = _pid_file()
	if p == "":
		return
	var f: FileAccess = FileAccess.open(p, FileAccess.WRITE)
	if f != null:
		f.store_string(str(pid))


func _remove_pid_file() -> void:
	var p: String = _pid_file()
	if p != "":
		DirAccess.remove_absolute(p)


## If a previous run crashed, kill ITS llama-server (matched by pid AND image name).
func _kill_stale_windows_process() -> void:
	if not Paths.is_windows():
		return
	var p: String = _pid_file()
	if p == "" or not FileAccess.file_exists(p):
		return
	var f: FileAccess = FileAccess.open(p, FileAccess.READ)
	if f == null:
		return
	var old_pid: int = f.get_as_text().strip_edges().to_int()
	f.close()
	if old_pid > 0:
		var out: Array = []
		OS.execute("taskkill", ["/PID", str(old_pid), "/FI", "IMAGENAME eq llama-server.exe", "/F"], out, true)
		AppLog.info("LlamaHost", "cleaned stale llama-server pid %d" % old_pid)
	DirAccess.remove_absolute(p)
