## Finds humanoid bones in a Skeleton3D whatever naming scheme the importer used
## (Godot humanoid names such as "UpperChest", VRM 0.x names such as "J_Bip_C_Chest").
class_name BoneResolver
extends RefCounted

# key -> candidate names (compared after normalize())
const ALIASES := {
	"hips": ["Hips", "J_Bip_C_Hips", "Pelvis"],
	"spine": ["Spine", "J_Bip_C_Spine"],
	"chest": ["Chest", "J_Bip_C_Chest"],
	"upper_chest": ["UpperChest", "J_Bip_C_UpperChest"],
	"neck": ["Neck", "J_Bip_C_Neck"],
	"head": ["Head", "J_Bip_C_Head"],
	"left_shoulder": ["LeftShoulder", "J_Bip_L_Shoulder"],
	"right_shoulder": ["RightShoulder", "J_Bip_R_Shoulder"],
	"left_upper_arm": ["LeftUpperArm", "J_Bip_L_UpperArm"],
	"right_upper_arm": ["RightUpperArm", "J_Bip_R_UpperArm"],
	"left_hand": ["LeftHand", "J_Bip_L_Hand"],
	"right_hand": ["RightHand", "J_Bip_R_Hand"],
	"left_foot": ["LeftFoot", "J_Bip_L_Foot"],
	"right_foot": ["RightFoot", "J_Bip_R_Foot"],
	"left_toes": ["LeftToes", "J_Bip_L_ToeBase", "LeftToeBase"],
	"right_toes": ["RightToes", "J_Bip_R_ToeBase", "RightToeBase"],
	"left_eye": ["LeftEye", "J_Adj_L_FaceEye"],
	"right_eye": ["RightEye", "J_Adj_R_FaceEye"],
	"jaw": ["Jaw"],
}

const REQUIRED := ["hips", "spine", "neck", "head", "left_upper_arm", "right_upper_arm", "left_hand", "right_hand", "left_foot", "right_foot"]
const FINGER_WORDS := ["thumb", "index", "middle", "ring", "little", "pinky"]
const SECONDARY_WORDS := ["hair", "skirt", "tail", "ribbon", "cloth", "j_sec", "sec_", "bust", "cape", "scarf"]


static func normalize(bone_name: String) -> String:
	var out: String = ""
	for c in bone_name.to_lower():
		if (c >= "a" and c <= "z") or (c >= "0" and c <= "9"):
			out += c
	return out


## Returns {key: bone_index} with -1 for bones that were not found.
static func resolve(skeleton: Skeleton3D) -> Dictionary:
	var by_norm: Dictionary = {}
	for i in range(skeleton.get_bone_count()):
		by_norm[normalize(skeleton.get_bone_name(i))] = i
	var result: Dictionary = {}
	for key in ALIASES.keys():
		var found: int = -1
		for alias in ALIASES[key]:
			var n: String = normalize(str(alias))
			if by_norm.has(n):
				found = int(by_norm[n])
				break
		result[key] = found
	return result


static func _side(lower_name: String) -> String:
	if lower_name.contains("left") or lower_name.contains("_l_") or lower_name.ends_with("_l") or lower_name.begins_with("l_"):
		return "left"
	if lower_name.contains("right") or lower_name.contains("_r_") or lower_name.ends_with("_r") or lower_name.begins_with("r_"):
		return "right"
	return ""


static func is_finger_bone(bone_name: String) -> bool:
	var l: String = bone_name.to_lower()
	for w in FINGER_WORDS:
		if l.contains(w):
			return true
	return false


static func is_secondary_bone(bone_name: String) -> bool:
	var l: String = bone_name.to_lower()
	if is_finger_bone(l):
		return false
	for w in SECONDARY_WORDS:
		if l.contains(w):
			return true
	return false


## {left, right} count of finger bones.
static func count_fingers(skeleton: Skeleton3D) -> Dictionary:
	var counts: Dictionary = {"left": 0, "right": 0}
	for i in range(skeleton.get_bone_count()):
		var n: String = skeleton.get_bone_name(i)
		if is_finger_bone(n):
			var side: String = _side(n.to_lower())
			if side != "":
				counts[side] = int(counts[side]) + 1
	return counts


## Full skeleton audit used by the M1 gate ("VRM renders with its full skeleton").
static func audit(skeleton: Skeleton3D) -> Dictionary:
	var map: Dictionary = resolve(skeleton)
	var missing: Array = []
	for key in REQUIRED:
		if int(map[key]) < 0:
			missing.append(key)
	var has_chest: bool = int(map["chest"]) >= 0 or int(map["upper_chest"]) >= 0
	if not has_chest:
		missing.append("chest or upper_chest")
	var fingers: Dictionary = count_fingers(skeleton)
	var spine_chain: Array = []
	for key in ["hips", "spine", "chest", "upper_chest", "neck", "head"]:
		if int(map[key]) >= 0:
			spine_chain.append(skeleton.get_bone_name(int(map[key])))
	var secondary: int = 0
	for i in range(skeleton.get_bone_count()):
		if is_secondary_bone(skeleton.get_bone_name(i)):
			secondary += 1
	var humanoid_names: Dictionary = {}
	for key in map.keys():
		humanoid_names[key] = skeleton.get_bone_name(int(map[key])) if int(map[key]) >= 0 else ""
	return {
		"bone_count": skeleton.get_bone_count(),
		"humanoid": humanoid_names,
		"missing_required": missing,
		"spine_chain": spine_chain,
		"fingers_left": int(fingers["left"]),
		"fingers_right": int(fingers["right"]),
		"fingers_full": int(fingers["left"]) >= 15 and int(fingers["right"]) >= 15,
		"secondary_bones": secondary,
		"skeleton_ok": missing.is_empty() and int(fingers["left"]) >= 12 and int(fingers["right"]) >= 12,
	}
