## Brain autoload: owns the LLM stack (llama-server host, HTTP client, chat
## session, benchmark) and connects it to the Bus and to the Governor.
extends Node

signal llm_state_changed(state: String, info: String)
signal models_changed()

var client: LlmClient = null
var host: LlamaHost = null
var session: ChatSession = null
var bench: BenchmarkRunner = null
var router: IntentRouter = null
var models: Array = []
var active_model: Dictionary = {}
var active_backend: String = "cpu"

var _reloading: bool = false
var _override_model: Dictionary = {}   # set while auto-downgrading to a smaller model


func _ready() -> void:
	client = LlmClient.new()
	client.idle_timeout_sec = float(Config.get_value("llm.request_idle_timeout_sec", 90))
	add_child(client)
	host = LlamaHost.new()
	host.client = client
	add_child(host)
	session = ChatSession.new()
	session.client = client
	add_child(session)
	bench = BenchmarkRunner.new()
	bench.host = host
	bench.client = client
	add_child(bench)
	router = IntentRouter.new()
	add_child(router)

	host.state_changed.connect(_on_host_state)
	Bus.subscribe(Messages.USER_TEXT, _on_user_text)
	Bus.subscribe(Messages.BRAIN_CANCEL, _on_cancel)
	Bus.subscribe(Messages.SYS_CONFIG_CHANGED, _on_config_changed)

	Governor.register_capability("llm", {
		"label": "Language model (llama-server)", "est_mb": 2800.0, "resident": true,
		"load": Callable(self, "_cap_load_llm"), "unload": Callable(self, "_cap_unload_llm"),
		"idle_unload_sec": 0.0,
	})
	# Placeholder so the on-demand API is visible for later milestones (embeddings, vision).
	Governor.register_capability("demo_blob", {
		"label": "Demo on-demand capability (self-test)", "est_mb": 1.0, "resident": false,
		"load": Callable(self, "_cap_load_demo"), "unload": Callable(self, "_cap_unload_demo"),
		"idle_unload_sec": 0.0,
	})
	refresh_models()
	if bool(Config.get_value("llm.autostart", true)):
		call_deferred("start_llm")


# ------------------------------------------------------------------- models --

func refresh_models() -> void:
	models = ModelRegistry.scan()
	models_changed.emit()


func _benchmark_choice() -> Dictionary:
	if not FileAccess.file_exists("user://benchmark.json"):
		return {}
	var f: FileAccess = FileAccess.open("user://benchmark.json", FileAccess.READ)
	var parsed: Dictionary = ConfigStore.parse_json_dict(f.get_as_text())
	var decision: Variant = parsed.get("decision", {})
	return decision if decision is Dictionary else {}


## Picks the model to run: explicit id > benchmark winner > best that fits RAM.
func resolve_model() -> Dictionary:
	if not _override_model.is_empty():
		return _override_model
	var wanted: String = str(Config.get_value("llm.model_id", "auto"))
	var custom_path: String = str(Config.get_value("llm.model_path", ""))
	if custom_path != "" and FileAccess.file_exists(custom_path):
		return {"id": "custom:" + custom_path.get_file(), "label": custom_path.get_file(), "path": custom_path,
				"size_bytes": ModelRegistry.file_size(custom_path), "quality_rank": 0,
				"est_ram_mb": int(float(ModelRegistry.file_size(custom_path)) / 1048576.0 * 1.15) + 300, "ctx": 4096, "source": "custom"}
	if wanted != "auto":
		var m: Dictionary = ModelRegistry.find_by_id(models, wanted)
		if not m.is_empty():
			return m
		AppLog.warn("Brain", "configured model '%s' not installed; falling back to auto" % wanted)
	var choice: Dictionary = _benchmark_choice()
	if not choice.is_empty() and str(choice.get("chosen_id", "")) != "":
		var bm: Dictionary = ModelRegistry.find_by_id(models, str(choice["chosen_id"]))
		if not bm.is_empty():
			return bm
	var avail: float = float(HardwareProbe.engine_info().get("ram_available_mb", -1))
	for m2 in models:
		if avail <= 0.0 or float(m2["est_ram_mb"]) <= avail - float(Config.get_value("budget.headroom_gb", 0.7)) * 1024.0:
			return m2
	return models[models.size() - 1] if not models.is_empty() else {}


func resolve_backend() -> String:
	var wanted: String = str(Config.get_value("llm.backend", "auto"))
	var installed: Array = host.installed_backends()
	if wanted != "auto" and installed.has(wanted):
		return wanted
	var choice: Dictionary = _benchmark_choice()
	var cb: String = str(choice.get("chosen_backend", ""))
	if cb != "" and installed.has(cb):
		return cb
	return "cpu"


# --------------------------------------------------------------- lifecycle ---

## Starts the LLM through the Governor. If the Governor denies the load because
## free RAM is too low and the model choice is "auto", smaller models are tried.
func start_llm() -> bool:
	refresh_models()
	_override_model = {}
	var model: Dictionary = resolve_model()
	if not model.is_empty():
		Governor.update_estimate("llm", float(model["est_ram_mb"]))
	var force: bool = bool(Config.get_value("governor.force_llm_load", false))
	var ok: bool = await Governor.load_capability("llm", force)
	if not ok and Governor.capability_state("llm") == "denied" and str(Config.get_value("llm.model_id", "auto")) == "auto":
		for m in models:
			if not model.is_empty() and m["id"] == model["id"]:
				continue
			if int(m["quality_rank"]) >= int(model.get("quality_rank", 0)) and not model.is_empty():
				continue
			if not Governor.can_fit(float(m["est_ram_mb"])):
				continue
			AppLog.warn("Brain", "not enough free RAM for %s; trying smaller model %s" % [model.get("id", "?"), m["id"]])
			_override_model = m
			Governor.update_estimate("llm", float(m["est_ram_mb"]))
			ok = await Governor.load_capability("llm")
			if ok:
				break
		_override_model = {}
	return ok


func stop_llm() -> void:
	Governor.unload_capability("llm")


func reload_llm() -> void:
	if _reloading:
		return
	_reloading = true
	Governor.unload_capability("llm")
	refresh_models()
	await Governor.load_capability("llm", true)
	_reloading = false


func _cap_load_llm() -> bool:
	var model: Dictionary = resolve_model()
	if model.is_empty():
		host.state_info = "no .gguf model found in models/llm (see README step 5)"
		AppLog.error("Brain", host.state_info)
		llm_state_changed.emit(LlamaHost.STATE_ERROR, host.state_info)
		Bus.publish(Messages.SYS_LLM_STATE, {"state": LlamaHost.STATE_ERROR, "info": host.state_info})
		return false
	active_model = model
	active_backend = resolve_backend()
	Governor.update_estimate("llm", float(model["est_ram_mb"]))
	var ngl: int = int(Config.get_value("llm.ngl_vulkan", 99)) if active_backend == "vulkan" else int(Config.get_value("llm.ngl", 0))
	var opts: Dictionary = {"ctx": int(Config.get_value("llm.ctx", model.get("ctx", 4096))), "ngl": ngl}
	if not host.launch(str(model["path"]), active_backend, opts):
		return false
	var ok: bool = await host.wait_until_settled(float(Config.get_value("llm.startup_timeout_sec", 240)) + 10.0)
	if ok:
		Governor.set_llama_pid(host.pid)
		session.model_id = str(model["id"])
		session.backend = active_backend
	return ok


func _cap_unload_llm() -> void:
	if client != null:
		client.cancel_all()
	host.stop()
	Governor.set_llama_pid(-1)


var _demo_blob: PackedByteArray = PackedByteArray()


func _cap_load_demo() -> bool:
	_demo_blob.resize(1024 * 1024)
	return true


func _cap_unload_demo() -> void:
	_demo_blob = PackedByteArray()


## Runs the benchmark over all installed models/backends and applies the result.
func run_benchmark(try_vulkan: bool = true) -> Dictionary:
	refresh_models()
	var backends: Array = host.installed_backends()
	if not try_vulkan:
		backends.erase("vulkan")
	if backends.is_empty():
		return {"error": "no llama-server build installed"}
	if models.is_empty():
		return {"error": "no models found"}
	Governor.unload_capability("llm")
	var result: Dictionary = await bench.run(models, backends)
	var decision: Dictionary = result.get("decision", {})
	if str(decision.get("chosen_id", "")) != "":
		Config.set_value("llm.model_id", str(decision["chosen_id"]), false)
		Config.set_value("llm.backend", str(decision["chosen_backend"]), false)
	return result


# ------------------------------------------------------------------ signals ---

func _on_host_state(state: String, info: String) -> void:
	llm_state_changed.emit(state, info)
	var payload: Dictionary = {"state": state, "info": info}
	if not active_model.is_empty():
		payload["model_id"] = str(active_model["id"])
		payload["backend"] = active_backend
	Bus.publish(Messages.SYS_LLM_STATE, payload)


func _on_user_text(p: Dictionary) -> void:
	if not host.is_ready():
		Bus.publish(Messages.BRAIN_ERROR, {"turn_id": 0, "message": "The language model is not running (state: %s)." % host.state})
		return
	Governor.touch("llm")
	session.send_user_text(str(p["text"]))


func _on_cancel(_p: Dictionary) -> void:
	session.cancel()


func _on_config_changed(p: Dictionary) -> void:
	var key: String = str(p["key"])
	if key == "llm.model_id" or key == "llm.backend" or key == "llm.model_path":
		reload_llm()
	elif key == "companion.name" or key == "companion.user_name":
		session.rebuild_prompt()
