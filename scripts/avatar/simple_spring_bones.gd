## Minimal verlet "spring bone" solver for secondary bones (hair, skirt, tails,
## ribbons ...). It is a FALLBACK: it only runs when the VRM importer addon did
## not create its own spring-bone modifiers (see SpringProbe). Each secondary
## bone swings around its parent with stiffness, drag and gravity, with a hard
## limit on how far it may rotate away from its rest pose.
class_name SimpleSpringBones
extends Node

var skeleton: Skeleton3D = null
var enabled: bool = true
var stiffness: float = 0.12      # 0..1 pull toward rest per frame @60fps
var drag: float = 0.35           # 0..1 velocity loss per frame @60fps
var gravity: float = 2.5         # m/s^2 (reduced on purpose, hair is light)
var max_angle_deg: float = 45.0

var _bones: Array = []           # per bone state Dictionaries (see setup)


## Registers every secondary bone found in the skeleton. Returns how many.
func setup(skel: Skeleton3D) -> int:
	skeleton = skel
	_bones.clear()
	for i in range(skeleton.get_bone_count()):
		if not BoneResolver.is_secondary_bone(skeleton.get_bone_name(i)):
			continue
		var parent: int = skeleton.get_bone_parent(i)
		if parent < 0:
			continue
		var rest: Transform3D = skeleton.get_bone_global_rest(i)
		var child: int = _first_child(i)
		var dir_global: Vector3
		var length: float
		if child >= 0:
			var d: Vector3 = skeleton.get_bone_global_rest(child).origin - rest.origin
			length = d.length()
			dir_global = d.normalized() if length > 0.0001 else Vector3.ZERO
		else:
			var d2: Vector3 = rest.origin - skeleton.get_bone_global_rest(parent).origin
			length = d2.length()
			dir_global = d2.normalized() if length > 0.0001 else Vector3.ZERO
		if length < 0.0001 or dir_global == Vector3.ZERO:
			continue
		var rest_basis: Basis = rest.basis.orthonormalized()
		var tail: Vector3 = rest.origin + dir_global * length
		_bones.append({
			"idx": i, "parent": parent, "length": length,
			"rest_local": skeleton.get_bone_rest(i),
			"rest_dir_local": (rest_basis.inverse() * dir_global).normalized(),
			"cur_tail": tail, "prev_tail": tail, "initialised": false,
		})
	return _bones.size()


func bone_count() -> int:
	return _bones.size()


func _first_child(bone: int) -> int:
	for j in range(bone + 1, skeleton.get_bone_count()):
		if skeleton.get_bone_parent(j) == bone:
			return j
	return -1


func _process(delta: float) -> void:
	if not enabled or skeleton == null or _bones.is_empty():
		return
	var dt: float = clampf(delta, 0.0, 0.05)
	if dt <= 0.0:
		return
	var frames: float = dt * 60.0
	var pull: float = 1.0 - pow(1.0 - stiffness, frames)
	var keep: float = pow(1.0 - drag, frames)
	var max_angle: float = deg_to_rad(max_angle_deg)
	for b in _bones:
		var parent_global: Transform3D = skeleton.get_bone_global_pose(int(b["parent"]))
		var rest_local: Transform3D = b["rest_local"]
		var applied: Transform3D = parent_global * rest_local
		var head: Vector3 = applied.origin
		var rest_basis: Basis = applied.basis.orthonormalized()
		var rest_dir: Vector3 = (rest_basis * (b["rest_dir_local"] as Vector3)).normalized()
		var length: float = float(b["length"])
		var rest_tail: Vector3 = head + rest_dir * length
		var cur: Vector3 = b["cur_tail"]
		var prev: Vector3 = b["prev_tail"]
		if not bool(b["initialised"]):
			cur = rest_tail
			prev = rest_tail
			b["initialised"] = true
		var velocity: Vector3 = (cur - prev) * keep
		var next: Vector3 = cur + velocity + Vector3(0.0, -gravity, 0.0) * dt * dt
		next = next.lerp(rest_tail, pull)
		var dir: Vector3 = next - head
		if dir.length() < 0.00001:
			dir = rest_dir
		dir = dir.normalized()
		var angle: float = rest_dir.angle_to(dir)
		if angle > max_angle:
			var axis: Vector3 = rest_dir.cross(dir)
			if axis.length() > 0.00001:
				dir = rest_dir.rotated(axis.normalized(), max_angle)
		next = head + dir * length
		if not (is_finite(next.x) and is_finite(next.y) and is_finite(next.z)):
			next = rest_tail
			dir = rest_dir
		b["prev_tail"] = cur
		b["cur_tail"] = next
		var swing: Quaternion = Quaternion(rest_dir, dir)
		var new_global: Basis = Basis(swing) * rest_basis
		var local_basis: Basis = parent_global.basis.orthonormalized().inverse() * new_global
		skeleton.set_bone_pose_rotation(int(b["idx"]), local_basis.get_rotation_quaternion())
