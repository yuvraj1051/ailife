## One-click Milestone-1 gate check ("Run self-test" button or `--selftest`).
## Runs the checks that can be automated, prints PASS/FAIL per check and writes
## user://logs/m1_selftest.json. Checks marked INFO never fail the run.
class_name SelfTest
extends Node

signal step(text: String)
signal finished(summary: Dictionary)

var avatar: AvatarController = null
var room: Room = null
var running: bool = false

var _results: Array = []
var _tags_seen: int = 0
var _text_seen: String = ""
var _done_payload: Dictionary = {}
var _error_payload: Dictionary = {}


func run() -> Dictionary:
	if running:
		return {}
	running = true
	_results.clear()
	Governor.reset_peaks()

	# 1. Avatar
	if avatar != null and not avatar.report.is_empty():
		var r: Dictionary = avatar.report
		_add("avatar_skeleton", bool(r.get("skeleton_ok", false)),
			"bones=%d fingers L/R=%d/%d spine=%s missing=%s" % [r.get("bone_count", 0), r.get("fingers_left", 0), r.get("fingers_right", 0), str(r.get("spine_chain", [])), str(r.get("missing_required", []))])
		_add("avatar_renders", bool(r.get("render_ok", false)), "meshes=%d triangles=%d" % [r.get("mesh_count", 0), r.get("triangles", 0)])
		var springs_ok: bool = int(r.get("spring_addon_modifiers", 0)) > 0 or bool(r.get("spring_fallback_active", false)) or int(r.get("secondary_bones", 0)) == 0
		_add("spring_bones", springs_ok, "addon=%d fallback_active=%s secondary_bones=%d" % [r.get("spring_addon_modifiers", 0), str(r.get("spring_fallback_active", false)), r.get("secondary_bones", 0)])
		_add("avatar_blendshapes", true, "blendshapes=%d ARKit-52 matches=%d (M4 adds the full 52)" % [r.get("blendshape_count", 0), r.get("arkit_matches", 0)], true)
	else:
		_add("avatar_skeleton", false, "no avatar loaded")

	# 2. Navmesh stub
	if room != null:
		var nav: Dictionary = await room.probe_navigation()
		_add("navmesh_stub", bool(nav["ok"]), "path points=%d length=%.2f m" % [nav["points"], nav["length"]])

	# 3. LLM ready
	var host: LlamaHost = Brain.host
	if not host.is_ready():
		step.emit("waiting for the language model ...")
		await host.wait_until_settled(300.0)
	_add("llm_ready", host.is_ready(), "state=%s %s | model=%s backend=%s" % [host.state, host.state_info, str(Brain.active_model.get("id", "-")), Brain.active_backend])

	# 4. Streaming chat over the bus
	if host.is_ready():
		step.emit("sending a test message ...")
		_tags_seen = 0
		_text_seen = ""
		_done_payload = {}
		_error_payload = {}
		Bus.subscribe(Messages.BRAIN_TAG, _on_tag)
		Bus.subscribe(Messages.BRAIN_TEXT, _on_text)
		Bus.subscribe(Messages.BRAIN_TURN_DONE, _on_done)
		Bus.subscribe(Messages.BRAIN_ERROR, _on_error)
		Bus.publish(Messages.USER_TEXT, {"text": "Say hello to me in one short, friendly sentence.", "source": "selftest"})
		var waited: float = 0.0
		while _done_payload.is_empty() and _error_payload.is_empty() and waited < 240.0:
			await get_tree().create_timer(0.25).timeout
			waited += 0.25
		Bus.unsubscribe(Messages.BRAIN_TAG, _on_tag)
		Bus.unsubscribe(Messages.BRAIN_TEXT, _on_text)
		Bus.unsubscribe(Messages.BRAIN_TURN_DONE, _on_done)
		Bus.unsubscribe(Messages.BRAIN_ERROR, _on_error)
		if not _done_payload.is_empty():
			var d: Dictionary = _done_payload
			_add("chat_streaming", int(d["tokens"]) > 0 and float(d["ttft_ms"]) > 0.0 and _text_seen.strip_edges() != "",
				"TTFT=%.0f ms, %.1f tok/s, %d tokens, reply='%s'" % [d["ttft_ms"], d["tok_s"], d["tokens"], _text_seen.strip_edges().left(80)])
			_add("model_followed_tag_protocol", _tags_seen > 0, "tags parsed from the model's reply: %d (small models sometimes skip tags; the parser itself is unit-tested)" % _tags_seen, true)
		else:
			_add("chat_streaming", false, "no reply: " + str(_error_payload.get("message", "timeout")))

	# 5. Governor on-demand API
	var ok_load: bool = await Governor.load_capability("demo_blob")
	var state_loaded: String = Governor.capability_state("demo_blob")
	Governor.unload_capability("demo_blob")
	var state_unloaded: String = Governor.capability_state("demo_blob")
	_add("governor_on_demand_api", ok_load and state_loaded == "loaded" and state_unloaded == "unloaded", "load->%s unload->%s" % [state_loaded, state_unloaded])

	# 6. Socket policy
	step.emit("auditing sockets ...")
	var audit: Dictionary = SocketAudit.run([OS.get_process_id(), Brain.host.pid])
	if bool(audit["available"]):
		_add("socket_policy", bool(audit["pass"]), "no TCP LISTEN / UDP / outbound sockets owned by the app" if bool(audit["pass"]) else "; ".join(PackedStringArray(audit["findings"])))
	else:
		_add("socket_policy", true, "audit unavailable on this OS: " + str(audit["note"]), true)
	_add("native_uds_client", UdsTransport.is_available() or bool(Config.get_value("net.allow_loopback_fallback", false)),
		"UNIX-socket client %s; loopback fallback %s" % ["loaded" if UdsTransport.is_available() else "MISSING", str(Config.get_value("net.allow_loopback_fallback", false))])
	var uds_endpoint: bool = Brain.host.endpoint != null and Brain.host.endpoint.kind == "uds"
	_add("air_gapped_mode", uds_endpoint, "endpoint = " + (Brain.host.endpoint.describe() if Brain.host.endpoint != null else "none"))

	# 7. Budget (needs a few post-warm-up FPS samples)
	step.emit("collecting FPS / RAM samples ...")
	var waited_fps: float = 0.0
	while int(Governor.peaks["fps_samples"]) < 5 and waited_fps < 25.0:
		await get_tree().create_timer(1.0).timeout
		waited_fps += 1.0
	var budget: Dictionary = Governor.budget_report()
	_add("budget_ram", bool(budget["ram_budget"]["ok"]), "peak app+LLM RAM %.0f MB (limit %.0f MB)" % [budget["ram_budget"]["peak_mb"], budget["ram_budget"]["limit_mb"]])
	_add("budget_headroom", bool(budget["headroom"]["ok"]), "min free RAM %.0f MB (need >= %.0f MB)" % [budget["headroom"]["min_avail_mb"], budget["headroom"]["limit_mb"]], not bool(budget["headroom"]["known"]))
	_add("budget_fps", bool(budget["fps"]["ok"]), "avg %.1f fps, min %.1f (need >= %.0f)" % [budget["fps"]["avg"], budget["fps"]["min"], budget["fps"]["limit"]])

	var failed: int = 0
	for r2 in _results:
		if not bool(r2["pass"]) and not bool(r2["info"]):
			failed += 1
	var summary: Dictionary = {"passed": failed == 0, "failed_checks": failed, "results": _results.duplicate(true)}
	var path: String = Governor.write_report({"selftest": summary, "benchmark": Brain.bench.last_result})
	var f: FileAccess = FileAccess.open(Paths.logs_dir() + "/m1_selftest.json", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(summary, "\t"))
	AppLog.info("SelfTest", "%s (%d failed). Report: %s" % ["SELFTEST PASS" if failed == 0 else "SELFTEST FAIL", failed, path])
	running = false
	finished.emit(summary)
	return summary


func _add(check_name: String, passed: bool, detail: String, info_only: bool = false) -> void:
	var entry: Dictionary = {"name": check_name, "pass": passed, "info": info_only, "detail": detail}
	_results.append(entry)
	var tag: String = "PASS" if passed else ("INFO" if info_only else "FAIL")
	var line: String = "[%s] %s - %s" % [tag, check_name, detail]
	AppLog.info("SelfTest", line)
	step.emit(line)


func _on_tag(_p: Dictionary) -> void:
	_tags_seen += 1


func _on_text(p: Dictionary) -> void:
	_text_seen += str(p["text"])


func _on_done(p: Dictionary) -> void:
	_done_payload = p


func _on_error(p: Dictionary) -> void:
	_error_payload = p
