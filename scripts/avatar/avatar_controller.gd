## AvatarController: loads a VRM avatar into the room, audits it (skeleton,
## fingers, spine, spring bones, triangles, blendshapes), drives breathing and
## reacts to Bus intents. Hot-swappable at runtime (load_avatar).
class_name AvatarController
extends Node3D

signal avatar_loaded(report: Dictionary)
signal avatar_failed(message: String)

const AROUSAL := {
	"neutral": 0.2, "warm": 0.3, "joy": 0.6, "excited": 0.9, "amused": 0.5, "curious": 0.5, "thoughtful": 0.2,
	"concerned": 0.5, "sad": 0.15, "embarrassed": 0.55, "surprised": 0.85, "sleepy": 0.0, "playful": 0.65, "annoyed": 0.7,
}

var avatar_root: Node3D = null
var skeleton: Skeleton3D = null
var bone_map: Dictionary = {}
var report: Dictionary = {}
var current_path: String = ""
var current_emotion: String = "neutral"
var current_intensity: float = 0.0
var last_gesture: String = ""
var last_gaze: String = ""

var breathing: BreathingIdle = null
var springs: SimpleSpringBones = null
var debug: SkeletonDebug = null


func _ready() -> void:
	breathing = BreathingIdle.new()
	add_child(breathing)
	springs = SimpleSpringBones.new()
	add_child(springs)
	debug = SkeletonDebug.new()
	add_child(debug)
	debug.visible = bool(Config.get_value("avatar.skeleton_debug", false))
	Bus.subscribe(Messages.BODY_EMOTION, _on_emotion)
	Bus.subscribe(Messages.BODY_GESTURE, _on_gesture)
	Bus.subscribe(Messages.BODY_GAZE, _on_gaze)


func set_skeleton_debug(on: bool) -> void:
	debug.visible = on
	Config.set_value("avatar.skeleton_debug", on, false)


# ------------------------------------------------------------------ listing --

## All avatars that can be loaded: [{path, label}]
static func list_avatars() -> Array:
	var found: Dictionary = {}
	var folders: Array = ["res://avatars", "user://avatars"]
	for folder in folders:
		var d: String = str(folder)
		for f in DirAccess.get_files_at(d):
			var name_clean: String = f
			if name_clean.ends_with(".remap"):
				name_clean = name_clean.trim_suffix(".remap")
			elif name_clean.ends_with(".import"):
				name_clean = name_clean.trim_suffix(".import")
			var lower: String = name_clean.to_lower()
			if lower.ends_with(".vrm") or lower.ends_with(".glb"):
				found["%s/%s" % [d, name_clean]] = name_clean
	var result: Array = []
	for p in found.keys():
		result.append({"path": p, "label": found[p]})
	result.sort_custom(func(a, b): return str(a["label"]) < str(b["label"]))
	return result


# ------------------------------------------------------------------ loading --

func unload() -> void:
	if avatar_root != null:
		remove_child(avatar_root)
		avatar_root.queue_free()
	avatar_root = null
	skeleton = null
	bone_map = {}
	report = {}
	current_path = ""
	breathing.skeleton = null
	breathing.enabled = false
	springs.skeleton = null
	springs.enabled = false
	debug.skeleton = null


## Loads an avatar from res://... (imported VRM/GLB) or user://... / absolute path (runtime glTF).
func load_avatar(path: String) -> bool:
	unload()
	var node: Node = null
	if path.begins_with("res://"):
		var res: Resource = load(path)
		if res is PackedScene:
			node = (res as PackedScene).instantiate()
	else:
		node = _load_runtime(path)
	if node == null and path.begins_with("res://") and FileAccess.file_exists(path):
		# No importer produced a scene (editor import not run yet): try the runtime loader.
		AppLog.warn("Avatar", "'%s' is not imported yet; trying the runtime glTF loader" % path)
		node = _load_runtime(path)
	if node == null:
		var msg: String = "Could not load avatar '%s'. For res:// avatars run the editor import once (README step 6)." % path
		AppLog.error("Avatar", msg)
		avatar_failed.emit(msg)
		return false
	if not (node is Node3D):
		var wrapper: Node3D = Node3D.new()
		wrapper.add_child(node)
		node = wrapper
	avatar_root = node as Node3D
	add_child(avatar_root)
	current_path = path
	skeleton = _find_skeleton(avatar_root)
	if skeleton == null:
		var msg2: String = "Avatar '%s' has no Skeleton3D (not a rigged humanoid)." % path
		AppLog.error("Avatar", msg2)
		report = {"path": path, "skeleton_ok": false, "error": msg2}
		avatar_failed.emit(msg2)
		return false

	bone_map = BoneResolver.resolve(skeleton)
	_orient_and_ground()
	var spring_info: Dictionary = SpringProbe.probe(avatar_root, skeleton)
	var spring_mode: String = str(Config.get_value("avatar.spring_fallback", "auto"))
	var use_fallback: bool = spring_mode == "on" or (spring_mode == "auto" and int(spring_info["addon_modifiers"]) == 0)
	var fallback_bones: int = 0
	if use_fallback:
		fallback_bones = springs.setup(skeleton)
	springs.enabled = use_fallback and fallback_bones > 0
	breathing.setup(skeleton, bone_map)
	breathing.enabled = bool(Config.get_value("avatar.breathing", true))
	debug.bind(skeleton, bone_map)

	report = build_report(path, spring_info, use_fallback, fallback_bones)
	AppLog.info("Avatar", "loaded %s | bones=%d fingers=%d/%d spine=%s springs(addon=%d fallback=%d) tris=%d blendshapes=%d arkit=%d/52" % [
		path.get_file(), report["bone_count"], report["fingers_left"], report["fingers_right"], str(report["spine_chain"]),
		int(spring_info["addon_modifiers"]), fallback_bones, report["triangles"], report["blendshape_count"], report["arkit_matches"]])
	avatar_loaded.emit(report)
	return true


func _find_skeleton(root: Node) -> Skeleton3D:
	var best: Skeleton3D = null
	for n in root.find_children("*", "Skeleton3D", true, false):
		var s: Skeleton3D = n
		if best == null or s.get_bone_count() > best.get_bone_count():
			best = s
	return best


func _vrm_extension() -> GLTFDocumentExtension:
	var script_path: String = "res://addons/vrm/vrm_extension.gd"
	if not ResourceLoader.exists(script_path):
		return null
	var s: Variant = load(script_path)
	if s == null or not (s is GDScript):
		return null
	var inst: Variant = (s as GDScript).new()
	if inst is GLTFDocumentExtension:
		return inst
	return null


## Best-effort runtime loader for avatars placed in user://avatars at runtime.
func _load_runtime(path: String) -> Node:
	var bytes: PackedByteArray = FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		return null
	var ext: GLTFDocumentExtension = _vrm_extension()
	if ext != null:
		GLTFDocument.register_gltf_document_extension(ext, true)
	else:
		AppLog.warn("Avatar", "VRM extension script not found; loading as plain glTF (no toon shading / expressions)")
	var doc: GLTFDocument = GLTFDocument.new()
	var state: GLTFState = GLTFState.new()
	var err: int = doc.append_from_buffer(bytes, path.get_base_dir(), state)
	var scene: Node = null
	if err == OK:
		scene = doc.generate_scene(state)
	if ext != null:
		GLTFDocument.unregister_gltf_document_extension(ext)
	return scene


func _bone_world(idx: int) -> Vector3:
	return skeleton.global_transform * skeleton.get_bone_global_pose(idx).origin


## Faces the avatar towards +Z (the camera), stands it on the floor (y = 0) and
## normalises its height if the model is far from human scale.
func _orient_and_ground() -> void:
	avatar_root.rotation = Vector3.ZERO
	avatar_root.scale = Vector3.ONE
	avatar_root.position = Vector3.ZERO
	var lf: int = int(bone_map["left_foot"])
	var lt: int = int(bone_map["left_toes"])
	if lf >= 0 and lt >= 0:
		var fwd: Vector3 = _bone_world(lt) - _bone_world(lf)
		fwd.y = 0.0
		if fwd.length() > 0.001:
			avatar_root.rotate_y(-atan2(fwd.x, fwd.z))
	avatar_root.rotate_y(deg_to_rad(float(Config.get_value("avatar.yaw_degrees", 0.0))))
	var sole_y: float = _lowest_foot_y()
	var head_idx: int = int(bone_map["head"])
	if head_idx >= 0:
		var height: float = _bone_world(head_idx).y - sole_y
		if height < 0.5 or height > 3.0:
			var factor: float = 1.6 / maxf(height, 0.01)
			avatar_root.scale = Vector3.ONE * factor
			sole_y = _lowest_foot_y()
	avatar_root.position.y -= sole_y


func _lowest_foot_y() -> float:
	var lowest: float = 1.0e9
	for key in ["left_toes", "right_toes"]:
		if int(bone_map[key]) >= 0:
			lowest = minf(lowest, _bone_world(int(bone_map[key])).y - 0.02)
	if lowest > 1.0e8:
		for key in ["left_foot", "right_foot"]:
			if int(bone_map[key]) >= 0:
				lowest = minf(lowest, _bone_world(int(bone_map[key])).y - 0.08)
	return 0.0 if lowest > 1.0e8 else lowest


# -------------------------------------------------------------------- audit --

func build_report(path: String, spring_info: Dictionary, used_fallback: bool, fallback_bones: int) -> Dictionary:
	var audit: Dictionary = BoneResolver.audit(skeleton)
	var tris: int = 0
	var meshes: int = 0
	var blend_names: Array = []
	for n in avatar_root.find_children("*", "MeshInstance3D", true, false):
		var mi: MeshInstance3D = n
		if mi.mesh == null:
			continue
		meshes += 1
		tris += int(mi.mesh.get_faces().size() / 3)
		if mi.mesh is ArrayMesh:
			var am: ArrayMesh = mi.mesh
			for i in range(am.get_blend_shape_count()):
				var bn: String = str(am.get_blend_shape_name(i))
				if not blend_names.has(bn):
					blend_names.append(bn)
	var lower_names: Array = []
	for bn2 in blend_names:
		lower_names.append(str(bn2).to_lower())
	var arkit: int = 0
	for a in ArkitNames.ALL:
		if lower_names.has(str(a).to_lower()):
			arkit += 1
	var out: Dictionary = audit.duplicate()
	out["path"] = path
	out["mesh_count"] = meshes
	out["triangles"] = tris
	out["blendshape_count"] = blend_names.size()
	out["blendshape_names"] = blend_names.slice(0, 80)
	out["arkit_matches"] = arkit
	out["spring_addon_modifiers"] = int(spring_info["addon_modifiers"])
	out["spring_addon_names"] = spring_info["names"]
	out["spring_fallback_active"] = used_fallback and fallback_bones > 0
	out["spring_fallback_bones"] = fallback_bones
	out["render_ok"] = meshes > 0 and bool(audit["skeleton_ok"])
	return out


# ---------------------------------------------------------------- bus intents --

func _on_emotion(p: Dictionary) -> void:
	current_emotion = str(p["name"])
	current_intensity = float(p["intensity"])
	var base: float = float(AROUSAL.get(current_emotion, 0.3))
	breathing.set_arousal(lerpf(0.2, base, clampf(current_intensity, 0.0, 1.0)))


func _on_gesture(p: Dictionary) -> void:
	last_gesture = str(p["name"])  # animated in Milestone 4


func _on_gaze(p: Dictionary) -> void:
	last_gaze = str(p["target"])   # animated in Milestone 4
