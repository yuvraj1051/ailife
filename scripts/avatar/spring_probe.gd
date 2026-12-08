## Inspects an imported avatar for spring-bone support created by the VRM
## importer addon (godot-vrm), so we know whether the fallback solver is needed.
class_name SpringProbe
extends RefCounted


## Returns {"addon_modifiers": int, "names": Array[String], "secondary_bones": int}
static func probe(avatar_root: Node, skeleton: Skeleton3D) -> Dictionary:
	var names: Array = []
	var count: int = 0
	for n in avatar_root.find_children("*", "", true, false):
		var cls: String = n.get_class()
		var script_path: String = ""
		var sc: Variant = n.get_script()
		if sc is Script:
			script_path = (sc as Script).resource_path
		var haystack: String = (str(n.name) + " " + cls + " " + script_path).to_lower()
		if haystack.contains("spring") or haystack.contains("secondary") or haystack.contains("collider"):
			names.append("%s (%s)" % [n.name, cls])
			if haystack.contains("spring") or haystack.contains("secondary"):
				count += 1
	# Newer importers attach metadata on the root instead of child nodes.
	for meta_key in avatar_root.get_meta_list():
		var lower: String = str(meta_key).to_lower()
		if lower.contains("spring") or lower.contains("secondary"):
			count += 1
			names.append("meta:" + str(meta_key))
	var secondary: int = 0
	if skeleton != null:
		for i in range(skeleton.get_bone_count()):
			if BoneResolver.is_secondary_bone(skeleton.get_bone_name(i)):
				secondary += 1
	return {"addon_modifiers": count, "names": names, "secondary_bones": secondary}
