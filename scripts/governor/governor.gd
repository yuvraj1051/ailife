## Governor autoload (v1):
##  - RAM / FPS telemetry (1 Hz) with peak tracking, written to user://logs/telemetry.csv
##  - budget evaluation against Config budget.* (see Budget)
##  - on-demand capability API: register_capability / load_capability / unload_capability
##    with RAM-fit checks, LRU eviction of idle non-resident capabilities, idle unload
##  - hardware & backend probe (probe_hardware)
extends Node

signal capability_changed(id: String, state: String)

const WARMUP_SEC := 10.0
const SAMPLE_PERIOD := 1.0

var hardware: Dictionary = {}
var telemetry: Dictionary = {}
var peaks: Dictionary = {}

var _caps: Dictionary = {}
var _mutex: Mutex = Mutex.new()
var _thread: Thread = null
var _stop: bool = false
var _llama_pid: int = -1
var _proc_stats: Dictionary = {}
var _csv: FileAccess = null
var _elapsed: float = 0.0
var _since_sample: float = 0.0
var _since_idle_check: float = 0.0


func _ready() -> void:
	reset_peaks()
	var path: String = Paths.logs_dir() + "/telemetry.csv"
	_csv = FileAccess.open(path, FileAccess.WRITE)
	if _csv != null:
		_csv.store_line("t_sec,fps,frame_ms,ram_total_mb,ram_avail_mb,app_mb,llm_mb,total_app_mb,budget_mb")
	_thread = Thread.new()
	_thread.start(_worker.bind(OS.get_process_id()))


func _exit_tree() -> void:
	_mutex.lock()
	_stop = true
	_mutex.unlock()
	if _thread != null:
		_thread.wait_to_finish()
		_thread = null
	if _csv != null:
		_csv.close()
		_csv = null


func set_llama_pid(pid: int) -> void:
	_mutex.lock()
	_llama_pid = pid
	_mutex.unlock()


func reset_peaks() -> void:
	peaks = {
		"peak_total_mb": 0.0, "peak_app_mb": 0.0, "peak_llm_mb": 0.0,
		"min_avail_mb": Budget.UNKNOWN_SENTINEL, "fps_min": 1.0e9, "fps_sum": 0.0, "fps_samples": 0, "fps_avg": 0.0,
	}


# ------------------------------------------------------------ budget limits --

func budget_mb() -> float:
	var gb: float = float(Config.get_value("budget.total_gb", 0.0))
	if gb > 0.0:
		return gb * 1024.0
	return 3584.0 if Paths.is_android() else 4608.0


func limits() -> Dictionary:
	return {
		"budget_mb": budget_mb(),
		"headroom_mb": float(Config.get_value("budget.headroom_gb", 0.7)) * 1024.0,
		"min_fps": float(Config.get_value("budget.min_fps", 30)),
	}


func budget_report() -> Dictionary:
	return Budget.evaluate(peaks, limits())


# ---------------------------------------------------------------- telemetry --

func _worker(my_pid: int) -> void:
	var pm: ProcessMem = ProcessMem.new()
	while true:
		_mutex.lock()
		var stop: bool = _stop
		var llm_pid: int = _llama_pid
		_mutex.unlock()
		if stop:
			break
		var self_r: Dictionary = pm.query(my_pid)
		var llm_r: Dictionary = {}
		if llm_pid > 0:
			llm_r = pm.query(llm_pid)
		_mutex.lock()
		_proc_stats = {"self": self_r, "llm": llm_r}
		_mutex.unlock()
		OS.delay_msec(1500)


func _process(delta: float) -> void:
	_elapsed += delta
	_since_sample += delta
	_since_idle_check += delta
	if _since_sample >= SAMPLE_PERIOD:
		_since_sample = 0.0
		_sample()
	if _since_idle_check >= 5.0:
		_since_idle_check = 0.0
		_check_idle_unloads()


func _sample() -> void:
	var mem: Dictionary = OS.get_memory_info()
	var total_mb: float = _to_mb(mem.get("physical", -1))
	var avail_mb: float = _to_mb(mem.get("available", -1))
	_mutex.lock()
	var stats: Dictionary = _proc_stats.duplicate(true)
	_mutex.unlock()

	var app_mb: float = float(OS.get_static_memory_usage()) / 1048576.0
	if stats.has("self") and bool((stats["self"] as Dictionary).get("ok", false)):
		app_mb = float((stats["self"] as Dictionary)["rss"]) / 1048576.0
	var llm_mb: float = 0.0
	if stats.has("llm") and bool((stats["llm"] as Dictionary).get("ok", false)):
		llm_mb = float((stats["llm"] as Dictionary)["rss"]) / 1048576.0
	var total_app: float = app_mb + llm_mb
	var fps: float = float(Engine.get_frames_per_second())
	var frame_ms: float = float(Performance.get_monitor(Performance.TIME_PROCESS)) * 1000.0

	telemetry = {
		"fps": fps, "frame_ms": frame_ms, "ram_total_mb": total_mb, "ram_avail_mb": avail_mb,
		"app_mb": app_mb, "llm_mb": llm_mb, "total_app_mb": total_app, "budget_mb": budget_mb(),
	}
	peaks["peak_total_mb"] = maxf(float(peaks["peak_total_mb"]), total_app)
	peaks["peak_app_mb"] = maxf(float(peaks["peak_app_mb"]), app_mb)
	peaks["peak_llm_mb"] = maxf(float(peaks["peak_llm_mb"]), llm_mb)
	if avail_mb >= 0.0:
		peaks["min_avail_mb"] = minf(float(peaks["min_avail_mb"]), avail_mb)
	if _elapsed > WARMUP_SEC:
		peaks["fps_min"] = minf(float(peaks["fps_min"]), fps)
		peaks["fps_sum"] = float(peaks["fps_sum"]) + fps
		peaks["fps_samples"] = int(peaks["fps_samples"]) + 1
		peaks["fps_avg"] = float(peaks["fps_sum"]) / float(peaks["fps_samples"])

	if _csv != null:
		_csv.store_line("%.0f,%.1f,%.2f,%.0f,%.0f,%.0f,%.0f,%.0f,%.0f" % [_elapsed, fps, frame_ms, total_mb, avail_mb, app_mb, llm_mb, total_app, budget_mb()])
		_csv.flush()
	var t: Dictionary = telemetry.duplicate()
	t["peak_total_mb"] = float(peaks["peak_total_mb"])
	Bus.publish(Messages.SYS_TELEMETRY, t)


func _to_mb(bytes_value: Variant) -> float:
	var b: int = int(bytes_value)
	return -1.0 if b < 0 else float(b) / 1048576.0


# ------------------------------------------------------- hardware & backends --

## Gathers hardware facts and probes every installed llama-server build.
## `builds` maps backend name -> binary path. Awaitable.
func probe_hardware(builds: Dictionary) -> Dictionary:
	hardware = HardwareProbe.engine_info()
	var holder: Dictionary = {"result": []}
	var t: Thread = Thread.new()
	t.start(func() -> void: holder["result"] = HardwareProbe.probe_llama_builds(builds))
	while t.is_alive():
		await get_tree().process_frame
	t.wait_to_finish()
	hardware["llama_builds"] = holder["result"]
	_write_json("hardware.json", hardware)
	AppLog.info("Governor", "hardware: %s | %d MB RAM | GPU %s (%s)" % [
		hardware.get("cpu_name", "?"), int(hardware.get("ram_total_mb", -1)), hardware.get("gpu_name", "?"), hardware.get("gpu_type", "?")])
	return hardware


func _write_json(file_name: String, data: Variant) -> void:
	var f: FileAccess = FileAccess.open(Paths.logs_dir() + "/" + file_name, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(data, "\t"))


## Writes user://logs/m1_report.json with everything needed for the milestone gate.
func write_report(extra: Dictionary = {}) -> String:
	var report: Dictionary = {
		"generated": Time.get_datetime_string_from_system(),
		"hardware": hardware,
		"peaks": peaks,
		"limits": limits(),
		"budget": budget_report(),
		"last_telemetry": telemetry,
		"capabilities": capability_summary(),
	}
	for k in extra.keys():
		report[k] = extra[k]
	_write_json("m1_report.json", report)
	return Paths.logs_dir() + "/m1_report.json"


# --------------------------------------------------- on-demand capabilities --

## spec: {label: String, est_mb: float, resident: bool,
##        load: Callable -> bool (may be a coroutine), unload: Callable,
##        idle_unload_sec: float (0 = never)}
func register_capability(id: String, spec: Dictionary) -> void:
	_caps[id] = {"spec": spec, "state": "unloaded", "last_used": Time.get_ticks_msec(), "reason": ""}


func has_capability(id: String) -> bool:
	return _caps.has(id)


func capability_state(id: String) -> String:
	return str(_caps[id]["state"]) if _caps.has(id) else "unknown"


func capability_summary() -> Dictionary:
	var out: Dictionary = {}
	for id in _caps.keys():
		var spec: Dictionary = _caps[id]["spec"]
		out[id] = {"state": _caps[id]["state"], "est_mb": spec.get("est_mb", 0), "resident": spec.get("resident", false), "reason": _caps[id]["reason"]}
	return out


func touch(id: String) -> void:
	if _caps.has(id):
		_caps[id]["last_used"] = Time.get_ticks_msec()


func can_fit(est_mb: float) -> bool:
	var avail: float = _to_mb(OS.get_memory_info().get("available", -1))
	if avail < 0.0:
		return true # unknown: do not block
	var headroom: float = float(Config.get_value("budget.headroom_gb", 0.7)) * 1024.0
	return avail - est_mb >= headroom


func update_estimate(id: String, est_mb: float) -> void:
	if _caps.has(id):
		(_caps[id]["spec"] as Dictionary)["est_mb"] = est_mb


## Loads a capability if there is room (evicting idle non-resident ones first).
## Awaitable; returns true when loaded.
func load_capability(id: String, force: bool = false) -> bool:
	if not _caps.has(id):
		return false
	var cap: Dictionary = _caps[id]
	if cap["state"] == "loaded":
		touch(id)
		return true
	if cap["state"] == "loading":
		while capability_state(id) == "loading":
			await get_tree().process_frame
		return capability_state(id) == "loaded"
	var spec: Dictionary = cap["spec"]
	var est: float = float(spec.get("est_mb", 0.0))
	if not force and not can_fit(est):
		_evict_for(est, id)
		if not can_fit(est):
			cap["reason"] = "not enough free RAM for %s (needs ~%d MB incl. headroom)" % [id, int(est)]
			_set_cap(id, "denied")
			return false
	_set_cap(id, "loading")
	var loader: Callable = spec["load"]
	var loaded: Variant = await loader.call()
	var success: bool = bool(loaded)
	cap["reason"] = "" if success else "loader reported failure"
	_set_cap(id, "loaded" if success else "failed")
	if success:
		touch(id)
	return success


func unload_capability(id: String) -> void:
	if not _caps.has(id):
		return
	var cap: Dictionary = _caps[id]
	if cap["state"] != "loaded" and cap["state"] != "failed":
		return
	var unloader: Callable = (cap["spec"] as Dictionary)["unload"]
	unloader.call()
	_set_cap(id, "unloaded")


func _evict_for(needed_mb: float, except_id: String) -> void:
	var candidates: Array = []
	for id in _caps.keys():
		var c: Dictionary = _caps[id]
		if id != except_id and c["state"] == "loaded" and not bool((c["spec"] as Dictionary).get("resident", false)):
			candidates.append(id)
	candidates.sort_custom(func(a, b): return int(_caps[a]["last_used"]) < int(_caps[b]["last_used"]))
	for id in candidates:
		if can_fit(needed_mb):
			return
		AppLog.info("Governor", "evicting idle capability '%s' to make room" % id)
		unload_capability(id)


func _check_idle_unloads() -> void:
	var now: int = Time.get_ticks_msec()
	for id in _caps.keys():
		var c: Dictionary = _caps[id]
		var spec: Dictionary = c["spec"]
		var idle_sec: float = float(spec.get("idle_unload_sec", 0.0))
		if c["state"] == "loaded" and idle_sec > 0.0 and not bool(spec.get("resident", false)):
			if float(now - int(c["last_used"])) / 1000.0 > idle_sec:
				AppLog.info("Governor", "unloading idle capability '%s'" % id)
				unload_capability(id)


func _set_cap(id: String, state: String) -> void:
	_caps[id]["state"] = state
	AppLog.info("Governor", "capability '%s' -> %s" % [id, state])
	capability_changed.emit(id, state)
	var payload: Dictionary = {"id": id, "state": state}
	if str(_caps[id]["reason"]) != "":
		payload["info"] = str(_caps[id]["reason"])
	Bus.publish(Messages.SYS_CAPABILITY, payload)
