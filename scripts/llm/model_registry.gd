## Finds installed GGUF models and matches them to the catalog in
## res://config/models.json. Unknown .gguf files are offered as "custom" models.
class_name ModelRegistry
extends RefCounted

const CATALOG_PATH := "res://config/models.json"


static func load_catalog() -> Array:
	if not FileAccess.file_exists(CATALOG_PATH):
		return []
	var f: FileAccess = FileAccess.open(CATALOG_PATH, FileAccess.READ)
	var parsed: Dictionary = ConfigStore.parse_json_dict(f.get_as_text())
	var models: Variant = parsed.get("models", [])
	return models if models is Array else []


## Folders that may contain models.
static func model_dirs() -> Array:
	var dirs: Array = []
	for root in Paths.search_roots():
		var d: String = root + "/models/llm"
		if not dirs.has(d):
			dirs.append(d)
	var ext_dir: String = Paths.android_external_models_dir()
	if ext_dir != "":
		dirs.append(ext_dir)
	var extra: Variant = Config.get_value("llm.extra_model_dirs", [])
	if extra is Array:
		for e in extra:
			dirs.append(str(e).replace("\\", "/"))
	return dirs


static func list_gguf_files() -> Array:
	var files: Array = []
	for d in model_dirs():
		var names: PackedStringArray = DirAccess.get_files_at(d)
		for n in names:
			if n.to_lower().ends_with(".gguf") and not n.to_lower().contains("mmproj"):
				var full: String = "%s/%s" % [d, n]
				if not files.has(full):
					files.append(full)
	var linked: Variant = Config.get_value("llm.linked_models", [])
	if linked is Array:
		for l in linked:
			var lp: String = str(l).replace("\\", "/")
			if FileAccess.file_exists(lp) and not files.has(lp):
				files.append(lp)
	return files


static func file_size(path: String) -> int:
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return 0
	var n: int = f.get_length()
	f.close()
	return n


## Returns installed models as Dictionaries:
## {id, label, path, size_bytes, quality_rank, est_ram_mb, ctx, source}
## sorted by quality_rank (best first).
static func scan() -> Array:
	var catalog: Array = load_catalog()
	var platform: String = "android" if Paths.is_android() else "windows"
	var found: Array = []
	var used_ids: Dictionary = {}
	for path in list_gguf_files():
		var base: String = str(path).get_file()
		var matched: bool = false
		for entry in catalog:
			var e: Dictionary = entry
			var plats: Variant = e.get("platforms", ["windows", "android"])
			if plats is Array and not (plats as Array).has(platform):
				continue
			for pat in e.get("patterns", []):
				if base.matchn(str(pat)) and not used_ids.has(e["id"]):
					found.append({
						"id": e["id"], "label": e.get("label", e["id"]), "path": path,
						"size_bytes": file_size(path), "quality_rank": int(e.get("quality_rank", 10)),
						"est_ram_mb": int(e.get("est_ram_mb", 2500)), "ctx": int(e.get("ctx", 4096)),
						"source": "catalog",
					})
					used_ids[e["id"]] = true
					matched = true
					break
			if matched:
				break
		if not matched:
			var size: int = file_size(path)
			found.append({
				"id": "custom:" + base, "label": base + " (custom)", "path": path,
				"size_bytes": size, "quality_rank": 0,
				"est_ram_mb": int(float(size) / 1048576.0 * 1.15) + 300, "ctx": 4096,
				"source": "custom",
			})
	found.sort_custom(func(a, b): return int(a["quality_rank"]) > int(b["quality_rank"]))
	return found


static func find_by_id(models: Array, model_id: String) -> Dictionary:
	for m in models:
		if m["id"] == model_id:
			return m
	return {}
