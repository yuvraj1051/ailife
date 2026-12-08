## The cozy room: procedurally built (no external assets), cheap enough for an
## Intel UHD iGPU / phone GPU, plus the navigation-mesh STUB used by the
## locomotion system in Milestone 4.
class_name Room
extends Node3D

const ROOM_W := 5.2    # x extent
const ROOM_D := 4.0    # z extent
const ROOM_H := 2.7

var nav_region: NavigationRegion3D = null
var _mat_cache: Dictionary = {}


func _ready() -> void:
	_build_environment()
	_build_shell()
	_build_furniture()
	_build_lights()
	_build_nav_stub()


func _mat(color: Color, rough: float = 0.9) -> StandardMaterial3D:
	var key: String = "%s_%s" % [color.to_html(), rough]
	if _mat_cache.has(key):
		return _mat_cache[key]
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = rough
	_mat_cache[key] = m
	return m


func _box(size: Vector3, pos: Vector3, color: Color, rough: float = 0.9) -> MeshInstance3D:
	var mi: MeshInstance3D = MeshInstance3D.new()
	var bm: BoxMesh = BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = pos
	mi.material_override = _mat(color, rough)
	add_child(mi)
	return mi


func _build_environment() -> void:
	var env: Environment = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.10, 0.10, 0.13)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.62, 0.60, 0.68)
	env.ambient_light_energy = 0.7
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we: WorldEnvironment = WorldEnvironment.new()
	we.environment = env
	add_child(we)


func _build_shell() -> void:
	# Floor (top surface at y = 0), back wall, side walls. Front (camera side) is open.
	_box(Vector3(ROOM_W, 0.1, ROOM_D), Vector3(0, -0.05, 0), Color(0.55, 0.40, 0.28), 0.7)
	_box(Vector3(ROOM_W, ROOM_H, 0.1), Vector3(0, ROOM_H / 2.0, -ROOM_D / 2.0), Color(0.80, 0.74, 0.70))
	_box(Vector3(0.1, ROOM_H, ROOM_D), Vector3(-ROOM_W / 2.0, ROOM_H / 2.0, 0), Color(0.76, 0.70, 0.68))
	_box(Vector3(0.1, ROOM_H, ROOM_D), Vector3(ROOM_W / 2.0, ROOM_H / 2.0, 0), Color(0.76, 0.70, 0.68))
	# Rug
	_box(Vector3(2.4, 0.02, 1.8), Vector3(0, 0.01, 0.2), Color(0.35, 0.28, 0.42), 1.0)
	# Window on the back wall (emissive pane + frame)
	var pane: MeshInstance3D = _box(Vector3(1.3, 1.0, 0.04), Vector3(-1.2, 1.55, -ROOM_D / 2.0 + 0.06), Color(0.75, 0.88, 1.0))
	var glow: StandardMaterial3D = StandardMaterial3D.new()
	glow.albedo_color = Color(0.75, 0.88, 1.0)
	glow.emission_enabled = true
	glow.emission = Color(0.6, 0.8, 1.0)
	glow.emission_energy_multiplier = 1.2
	pane.material_override = glow
	_box(Vector3(1.4, 0.06, 0.06), Vector3(-1.2, 2.07, -ROOM_D / 2.0 + 0.07), Color(0.95, 0.95, 0.95))
	_box(Vector3(1.4, 0.06, 0.06), Vector3(-1.2, 1.03, -ROOM_D / 2.0 + 0.07), Color(0.95, 0.95, 0.95))


func _build_furniture() -> void:
	# Sofa (right side)
	_box(Vector3(1.9, 0.45, 0.85), Vector3(1.55, 0.225, -1.4), Color(0.30, 0.38, 0.52))
	_box(Vector3(1.9, 0.55, 0.22), Vector3(1.55, 0.72, -1.78), Color(0.27, 0.34, 0.48))
	_box(Vector3(0.22, 0.30, 0.85), Vector3(0.68, 0.60, -1.4), Color(0.27, 0.34, 0.48))
	_box(Vector3(0.22, 0.30, 0.85), Vector3(2.42, 0.60, -1.4), Color(0.27, 0.34, 0.48))
	# Bookshelf (left side) with a few "books"
	_box(Vector3(0.35, 1.9, 1.2), Vector3(-2.3, 0.95, -0.9), Color(0.42, 0.30, 0.20))
	for i in range(4):
		_box(Vector3(0.30, 0.06, 1.1), Vector3(-2.28, 0.35 + 0.42 * i, -0.9), Color(0.30, 0.22, 0.15))
	for i in range(6):
		var c: Color = Color.from_hsv(float(i) / 6.0, 0.45, 0.75)
		_box(Vector3(0.22, 0.28, 0.07), Vector3(-2.25, 0.52, -1.3 + 0.17 * i), c)
	# Small table + plant
	_box(Vector3(0.7, 0.04, 0.7), Vector3(-1.4, 0.45, 0.9), Color(0.50, 0.36, 0.24))
	for lx in [-1.67, -1.13]:
		for lz in [0.63, 1.17]:
			_box(Vector3(0.05, 0.43, 0.05), Vector3(lx, 0.22, lz), Color(0.40, 0.28, 0.18))
	_box(Vector3(0.16, 0.16, 0.16), Vector3(-1.4, 0.55, 0.9), Color(0.72, 0.42, 0.30))
	var leaves: MeshInstance3D = MeshInstance3D.new()
	var sm: SphereMesh = SphereMesh.new()
	sm.radius = 0.15
	sm.height = 0.3
	sm.radial_segments = 12
	sm.rings = 6
	leaves.mesh = sm
	leaves.position = Vector3(-1.4, 0.76, 0.9)
	leaves.material_override = _mat(Color(0.25, 0.55, 0.30))
	add_child(leaves)


func _build_lights() -> void:
	var sun: DirectionalLight3D = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 25, 0)
	sun.light_energy = 0.9
	sun.light_color = Color(1.0, 0.96, 0.9)
	sun.shadow_enabled = bool(Config.get_value("render.shadows", true))
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	sun.directional_shadow_max_distance = 8.0
	add_child(sun)
	var lamp: OmniLight3D = OmniLight3D.new()
	lamp.position = Vector3(1.7, 1.4, -1.1)
	lamp.light_color = Color(1.0, 0.78, 0.55)
	lamp.light_energy = 0.9
	lamp.omni_range = 4.0
	add_child(lamp)


# --------------------------------------------------------------- navigation --

## Navigation STUB for Milestone 4: one walkable rectangle covering the open
## floor area (clockwise polygon, seen from above). Furniture obstacles and a
## baked mesh follow in M4; the API (a map with a region) is already live.
func _build_nav_stub() -> void:
	var nm: NavigationMesh = NavigationMesh.new()
	var hx: float = ROOM_W / 2.0 - 0.45
	var z_back: float = -ROOM_D / 2.0 + 1.2   # keep clear of the sofa / back wall
	var z_front: float = ROOM_D / 2.0 - 0.3
	nm.vertices = PackedVector3Array([
		Vector3(-hx, 0.0, z_back), Vector3(hx, 0.0, z_back),
		Vector3(hx, 0.0, z_front), Vector3(-hx, 0.0, z_front),
	])
	nm.add_polygon(PackedInt32Array([0, 1, 2, 3]))
	nav_region = NavigationRegion3D.new()
	nav_region.navigation_mesh = nm
	add_child(nav_region)


## Awaitable self-test: asks the NavigationServer for a path across the room.
## Returns {ok, points, length}.
func probe_navigation() -> Dictionary:
	await get_tree().physics_frame
	await get_tree().physics_frame
	await get_tree().physics_frame
	var map: RID = get_world_3d().navigation_map
	var from: Vector3 = Vector3(-1.5, 0.0, 1.5)
	var to: Vector3 = Vector3(1.5, 0.0, -0.4)
	var path: PackedVector3Array = NavigationServer3D.map_get_path(map, from, to, true)
	var length: float = 0.0
	for i in range(1, path.size()):
		length += path[i].distance_to(path[i - 1])
	return {"ok": path.size() >= 2 and length > 1.0, "points": path.size(), "length": snappedf(length, 0.01)}
