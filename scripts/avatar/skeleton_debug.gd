## Draws the avatar's skeleton as coloured lines on top of the model (toggle in
## the UI or with F2) so the gate "VRM has its full skeleton, fingers and spine"
## can be checked by eye.   red = spine chain, yellow = fingers, cyan = other bones.
class_name SkeletonDebug
extends Node3D

var skeleton: Skeleton3D = null

var _mesh_instance: MeshInstance3D = null
var _mesh: ImmediateMesh = null
var _spine_bones: Dictionary = {}


func _ready() -> void:
	_mesh = ImmediateMesh.new()
	_mesh_instance = MeshInstance3D.new()
	_mesh_instance.mesh = _mesh
	_mesh_instance.top_level = true
	_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.no_depth_test = true
	_mesh_instance.material_override = mat
	add_child(_mesh_instance)


func bind(skel: Skeleton3D, bone_map: Dictionary) -> void:
	skeleton = skel
	_spine_bones.clear()
	for key in ["hips", "spine", "chest", "upper_chest", "neck", "head"]:
		var idx: int = int(bone_map.get(key, -1))
		if idx >= 0:
			_spine_bones[idx] = true


func _process(_delta: float) -> void:
	if _mesh == null:
		return
	_mesh.clear_surfaces()
	if not visible or skeleton == null or skeleton.get_bone_count() < 2:
		return
	var drew: bool = false
	_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for i in range(skeleton.get_bone_count()):
		var parent: int = skeleton.get_bone_parent(i)
		if parent < 0:
			continue
		var a: Vector3 = skeleton.global_transform * skeleton.get_bone_global_pose(parent).origin
		var b: Vector3 = skeleton.global_transform * skeleton.get_bone_global_pose(i).origin
		var color: Color = Color(0.2, 0.9, 1.0)
		var bone_name: String = skeleton.get_bone_name(i)
		if _spine_bones.has(i):
			color = Color(1.0, 0.25, 0.2)
		elif BoneResolver.is_finger_bone(bone_name):
			color = Color(1.0, 0.9, 0.1)
		_mesh.surface_set_color(color)
		_mesh.surface_add_vertex(a)
		_mesh.surface_set_color(color)
		_mesh.surface_add_vertex(b)
		drew = true
	_mesh.surface_end()
	if not drew:
		_mesh.clear_surfaces()
