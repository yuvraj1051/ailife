## Pure (engine-singleton-free) nested configuration store with dotted-key access.
## Used by the Config autoload and unit-tested on its own.
class_name ConfigStore
extends RefCounted

var data: Dictionary = {}


## Deep-merges `over` into `base` and returns a new Dictionary. Dictionaries merge
## key by key; every other value type in `over` replaces the one in `base`.
static func deep_merge(base: Dictionary, over: Dictionary) -> Dictionary:
	var result: Dictionary = base.duplicate(true)
	for key in over.keys():
		if result.has(key) and result[key] is Dictionary and over[key] is Dictionary:
			result[key] = deep_merge(result[key], over[key])
		else:
			result[key] = over[key]
	return result


func merge(over: Dictionary) -> void:
	data = deep_merge(data, over)


## get_value("llm.ctx", 4096)
func get_value(path: String, default_value: Variant = null) -> Variant:
	var parts: PackedStringArray = path.split(".")
	var node: Variant = data
	for p in parts:
		if node is Dictionary and (node as Dictionary).has(p):
			node = (node as Dictionary)[p]
		else:
			return default_value
	return node


## Sets a value, creating intermediate dictionaries. Returns true if the value changed.
func set_value(path: String, value: Variant) -> bool:
	var parts: PackedStringArray = path.split(".")
	var node: Dictionary = data
	for i in range(parts.size() - 1):
		var p: String = parts[i]
		if not (node.has(p) and node[p] is Dictionary):
			node[p] = {}
		node = node[p]
	var last: String = parts[parts.size() - 1]
	if node.has(last) and typeof(node[last]) == typeof(value) and node[last] == value:
		return false
	node[last] = value
	return true


func to_json() -> String:
	return JSON.stringify(data, "\t")


## Parses JSON text into a Dictionary. Returns {} if the text is not a JSON object.
static func parse_json_dict(text: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary:
		return parsed
	return {}
