## Hardware & backend probe: what machine is this and which llama-server
## backends can run on it. Engine facts are gathered on the main thread; running
## the llama-server binaries (--version / --list-devices) is thread-safe.
class_name HardwareProbe
extends RefCounted


static func engine_info() -> Dictionary:
	var mem: Dictionary = OS.get_memory_info()
	var info: Dictionary = {
		"os": OS.get_name(),
		"os_version": OS.get_version(),
		"cpu_name": OS.get_processor_name(),
		"cpu_logical_cores": OS.get_processor_count(),
		"ram_total_mb": _mb(mem.get("physical", -1)),
		"ram_available_mb": _mb(mem.get("available", -1)),
		"gpu_name": RenderingServer.get_video_adapter_name(),
		"gpu_vendor": RenderingServer.get_video_adapter_vendor(),
		"gpu_type": _gpu_type_name(RenderingServer.get_video_adapter_type()),
		"rendering_method": str(ProjectSettings.get_setting("rendering/renderer/rendering_method", "unknown")),
		"rendering_driver": str(RenderingServer.get_current_rendering_driver_name()),
		"native_uds_client": ClassDB.class_exists("AiUdsStream"),
		"native_sysinfo": ClassDB.class_exists("AiSysInfo"),
		"cpu_features": cpu_features(),
	}
	return info


static func _mb(bytes_value: Variant) -> int:
	var b: int = int(bytes_value)
	return -1 if b < 0 else int(b / 1048576)


static func _gpu_type_name(t: int) -> String:
	match t:
		RenderingDevice.DEVICE_TYPE_INTEGRATED_GPU:
			return "integrated"
		RenderingDevice.DEVICE_TYPE_DISCRETE_GPU:
			return "discrete"
		RenderingDevice.DEVICE_TYPE_VIRTUAL_GPU:
			return "virtual"
		RenderingDevice.DEVICE_TYPE_CPU:
			return "cpu"
	return "unknown"


## CPU feature flags (ARM: asimddp, i8mm, sve ...). Linux/Android only; [] elsewhere.
static func cpu_features() -> Array:
	var result: Array = []
	if not FileAccess.file_exists("/proc/cpuinfo"):
		return result
	var f: FileAccess = FileAccess.open("/proc/cpuinfo", FileAccess.READ)
	if f == null:
		return result
	while not f.eof_reached():
		var line: String = f.get_line()
		if line.begins_with("Features") or line.begins_with("flags"):
			var parts: PackedStringArray = line.substr(line.find(":") + 1).strip_edges().split(" ", false)
			for p in parts:
				if ["asimddp", "i8mm", "sve", "sve2", "fphp", "asimdhp", "bf16", "avx2", "avx512f", "fma", "avx_vnni"].has(p):
					result.append(p)
			break
	return result


## Runs `llama-server --version` and `--list-devices` for each installed build.
## SAFE TO CALL FROM A THREAD (uses only OS.execute and file checks).
static func probe_llama_builds(builds: Dictionary) -> Array:
	var result: Array = []
	for backend in builds.keys():
		var path: String = str(builds[backend])
		var entry: Dictionary = {"backend": backend, "path": path, "version": "", "devices": []}
		var out_v: Array = []
		OS.execute(path, ["--version"], out_v, true)
		entry["version"] = _first_nonempty_lines(out_v, 3)
		var out_d: Array = []
		OS.execute(path, ["--list-devices"], out_d, true)
		entry["devices_raw"] = _first_nonempty_lines(out_d, 12)
		for line in str(entry["devices_raw"]).split("\n"):
			var t: String = line.strip_edges()
			# Device lines look like:  "Vulkan0: Intel(R) UHD Graphics (...) (4096 MiB, 3000 MiB free)"
			var colon: int = t.find(":")
			if colon > 0 and colon < 14 and t.substr(0, colon).to_lower() != "available devices" and not t.contains("error"):
				(entry["devices"] as Array).append(t)
		result.append(entry)
	return result


static func _first_nonempty_lines(out: Array, max_lines: int) -> String:
	var lines: Array = []
	for chunk in out:
		for l in str(chunk).split("\n"):
			var t: String = l.strip_edges()
			if t != "" and lines.size() < max_lines:
				lines.append(t)
	return "\n".join(PackedStringArray(lines))
