## Procedural breathing + subtle idle sway by driving the spine/chest/neck/head
## bones. Rotations are applied in skeleton space relative to each bone's REST
## orientation, so the result does not depend on how a particular rig orients its
## local bone axes. Amplitudes are tiny (< 1.5 degrees), by design.
class_name BreathingIdle
extends Node

var skeleton: Skeleton3D = null
var enabled: bool = true
var base_rate_hz: float = 0.22      # about 13 breaths per minute
var amount: float = 1.0             # global amplitude multiplier
var rate_multiplier: float = 1.0    # raised by arousal
var amplitude_multiplier: float = 1.0

var _entries: Array = []            # [{idx, parent, rest_basis, key}]
var _phase: float = 0.0
var _time: float = 0.0
var _noise: FastNoiseLite = FastNoiseLite.new()

const CHAIN := ["hips", "spine", "chest", "upper_chest", "left_shoulder", "right_shoulder", "neck", "head"]


func setup(skel: Skeleton3D, bone_map: Dictionary) -> void:
	skeleton = skel
	_entries.clear()
	_noise.noise_type = FastNoiseLite.TYPE_PERLIN
	_noise.frequency = 1.0
	_noise.seed = randi()
	for key in CHAIN:
		var idx: int = int(bone_map.get(key, -1))
		if idx < 0:
			continue
		_entries.append({
			"key": key, "idx": idx, "parent": skeleton.get_bone_parent(idx),
			"rest_basis": skeleton.get_bone_global_rest(idx).basis.orthonormalized(),
		})
	# Parents must be processed before children.
	_entries.sort_custom(func(a, b): return int(a["idx"]) < int(b["idx"]))


## 0 = calm, 1 = excited. Faster, slightly deeper breathing when aroused.
func set_arousal(a: float) -> void:
	var c: float = clampf(a, 0.0, 1.0)
	rate_multiplier = lerpf(0.85, 1.7, c)
	amplitude_multiplier = lerpf(0.9, 1.5, c)


func _process(delta: float) -> void:
	if not enabled or skeleton == null or _entries.is_empty():
		return
	_time += delta
	_phase += delta * base_rate_hz * rate_multiplier * TAU
	# Inhale a little faster than exhale: sin plus a small second harmonic.
	var breath: float = (sin(_phase) + 0.25 * sin(2.0 * _phase)) / 1.2
	var k: float = amount * amplitude_multiplier
	for e in _entries:
		var rot: Vector3 = _rotation_for(str(e["key"]), breath) * k
		var parent_basis: Basis = Basis.IDENTITY
		if int(e["parent"]) >= 0:
			parent_basis = skeleton.get_bone_global_pose(int(e["parent"])).basis.orthonormalized()
		var delta_basis: Basis = Basis.from_euler(rot)
		var target_global: Basis = delta_basis * (e["rest_basis"] as Basis)
		var local_basis: Basis = parent_basis.inverse() * target_global
		skeleton.set_bone_pose_rotation(int(e["idx"]), local_basis.get_rotation_quaternion())


# Euler (pitch about X, yaw about Y, roll about Z) in radians for one bone.
func _rotation_for(key: String, breath: float) -> Vector3:
	var n1: float = _noise.get_noise_1d(_time * 0.35)
	var n2: float = _noise.get_noise_1d(_time * 0.27 + 31.7)
	var n3: float = _noise.get_noise_1d(_time * 0.22 + 77.1)
	match key:
		"hips":
			return Vector3(0.0, 0.0, 0.004 * n1)
		"spine":
			return Vector3(0.008 * breath + 0.004 * n2, 0.0, 0.003 * n1)
		"chest":
			return Vector3(0.014 * breath, 0.004 * n2, 0.0)
		"upper_chest":
			return Vector3(0.012 * breath, 0.0, 0.0)
		"left_shoulder":
			return Vector3(0.0, 0.0, 0.012 * breath)
		"right_shoulder":
			return Vector3(0.0, 0.0, -0.012 * breath)
		"neck":
			return Vector3(-0.006 * breath + 0.006 * n2, 0.01 * n1, 0.0)
		"head":
			return Vector3(0.015 * n2 - 0.006 * breath, 0.025 * n1, 0.012 * n3)
	return Vector3.ZERO
