## Benchmarks every installed model (x every installed backend) with real
## llama-server runs and lets BenchmarkPolicy pick the LLM tier.
## Measured per candidate: load time, time-to-first-token (warm prompt cache,
## i.e. what the user feels from the 2nd message on), tokens/s, llama-server RSS.
class_name BenchmarkRunner
extends Node

signal progress(text: String)

const PROMPTS := [
	"Hi! How was your day?",
	"Tell me one fun fact about octopuses.",
	"I feel a bit tired today, any small tip to feel better?",
]

var host: LlamaHost = null
var client: LlmClient = null
var running: bool = false
var last_result: Dictionary = {}


## models: output of ModelRegistry.scan(); backends: e.g. ["cpu", "vulkan"].
## Awaitable. Returns the full result (also saved to user://benchmark.json).
func run(models: Array, backends: Array) -> Dictionary:
	running = true
	var rows: Array = []
	var mem_pm: ProcessMem = ProcessMem.new()
	var avail_mb: float = float(HardwareProbe.engine_info().get("ram_available_mb", -1))
	var policy_cfg: Dictionary = {
		"target_tok_s": float(Config.get_value("benchmark.target_tok_s", 8.0)),
		"floor_tok_s": float(Config.get_value("benchmark.floor_tok_s", 4.0)),
		"max_ttft_ms": float(Config.get_value("benchmark.max_ttft_ms", 2500.0)),
		"llm_max_mb": float(Config.get_value("budget.llm_max_gb", 2.8)) * 1024.0,
	}
	for backend in backends:
		for m in models:
			var model: Dictionary = m
			if avail_mb > 0.0 and float(model["est_ram_mb"]) > avail_mb * 0.95:
				progress.emit("Skipping %s: needs ~%d MB, only %d MB free" % [model["id"], int(model["est_ram_mb"]), int(avail_mb)])
				continue
			var row: Dictionary = await _bench_one(model, str(backend), mem_pm)
			rows.append(row)
			progress.emit(_row_text(row))
			var passes_target: bool = bool(row["ok"]) and float(row["tok_s"]) >= float(policy_cfg["target_tok_s"]) \
					and float(row["ttft_ms"]) <= float(policy_cfg["max_ttft_ms"]) \
					and (float(row["rss_mb"]) <= 0.0 or float(row["rss_mb"]) <= float(policy_cfg["llm_max_mb"]))
			if passes_target:
				break # lower-quality models cannot win on this backend
	var decision: Dictionary = BenchmarkPolicy.choose(rows, policy_cfg)
	last_result = {
		"generated": Time.get_datetime_string_from_system(),
		"policy": policy_cfg, "rows": rows, "decision": decision,
	}
	var f: FileAccess = FileAccess.open("user://benchmark.json", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(last_result, "\t"))
	var f2: FileAccess = FileAccess.open(Paths.logs_dir() + "/benchmark.json", FileAccess.WRITE)
	if f2 != null:
		f2.store_string(JSON.stringify(last_result, "\t"))
	running = false
	progress.emit("Benchmark done: %s on %s (%s) - %s" % [decision["chosen_id"], decision["chosen_backend"], decision["tier"], decision["reason"]])
	return last_result


func _row_text(row: Dictionary) -> String:
	if not bool(row["ok"]):
		return "%s on %s: FAILED (%s)" % [row["id"], row["backend"], row["error"]]
	return "%s on %s: %.1f tok/s, TTFT %.0f ms (cold %.0f ms), load %.1f s, RAM %.0f MB" % [
		row["id"], row["backend"], row["tok_s"], row["ttft_ms"], row["cold_ttft_ms"], row["load_s"], row["rss_mb"]]


func _bench_one(model: Dictionary, backend: String, mem_pm: ProcessMem) -> Dictionary:
	var row: Dictionary = {
		"id": model["id"], "backend": backend, "quality_rank": model["quality_rank"], "path": model["path"],
		"ok": false, "error": "", "tok_s": 0.0, "ttft_ms": 1.0e9, "cold_ttft_ms": -1.0, "load_s": 0.0, "rss_mb": 0.0,
		"threads": host.auto_threads(),
	}
	progress.emit("Testing %s on %s ..." % [model["id"], backend])
	host.stop()
	Governor.set_llama_pid(-1)
	var ngl: int = int(Config.get_value("llm.ngl_vulkan", 99)) if backend == "vulkan" else 0
	var launched: bool = host.launch(str(model["path"]), backend, {"ctx": 2048, "ngl": ngl})
	var ready: bool = false
	if launched:
		ready = await host.wait_until_settled(float(Config.get_value("llm.startup_timeout_sec", 240)))
	if not ready:
		row["error"] = host.state_info
		host.stop()
		return row
	Governor.set_llama_pid(host.pid)
	row["load_s"] = float(host.ready_time_ms - host.start_time_ms) / 1000.0
	row["system_info"] = host.system_info_line

	var warm: Dictionary = await _generate(PROMPTS[0], 8)
	if not bool(warm["ok"]):
		row["error"] = str(warm["error"])
		host.stop()
		return row
	row["cold_ttft_ms"] = warm["ttft_ms"]

	var ttfts: Array = []
	var speeds: Array = []
	for p in PROMPTS:
		var r: Dictionary = await _generate(str(p), 48)
		if not bool(r["ok"]):
			row["error"] = str(r["error"])
			host.stop()
			return row
		if float(r["tok_s"]) > 0.0:
			speeds.append(float(r["tok_s"]))
		ttfts.append(float(r["ttft_ms"]))
	var mem: Dictionary = mem_pm.query(host.pid)
	if bool(mem["ok"]):
		row["rss_mb"] = float(mem["rss"]) / 1048576.0
	row["tok_s"] = BenchmarkPolicy.median(speeds)
	row["ttft_ms"] = BenchmarkPolicy.median(ttfts)
	row["ok"] = speeds.size() > 0
	if not bool(row["ok"]):
		row["error"] = "no tokens measured"
	host.stop()
	Governor.set_llama_pid(-1)
	return row


func _generate(user_text: String, max_tokens: int) -> Dictionary:
	var payload: Dictionary = {
		"model": "local",
		"messages": [
			{"role": "system", "content": PersonaPrompt.build(str(Config.get_value("companion.name", "Mira")), "")},
			{"role": "user", "content": user_text},
		],
		"stream": true, "temperature": 0.7, "max_tokens": max_tokens, "cache_prompt": true,
		"chat_template_kwargs": {"enable_thinking": false},
	}
	var meter: StreamMeter = client.stream_chat(payload)
	var result: Dictionary = await meter.completed
	return result
