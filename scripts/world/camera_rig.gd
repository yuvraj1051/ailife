## Orbit camera for inspecting the avatar. Mouse: right/middle drag = orbit,
## wheel = zoom. Touch: one-finger drag = orbit, pinch = zoom.
## set_view_shift() moves the avatar into the free part of the screen when the
## chat panel covers one side.
class_name CameraRig
extends Node3D

var camera: Camera3D = null
var target: Vector3 = Vector3(0.0, 0.95, 0.0)
var yaw: float = 0.0
var pitch: float = 0.08
var distance: float = 3.4
var min_distance: float = 1.2
var max_distance: float = 6.0
var shift_fraction: Vector2 = Vector2.ZERO   # fraction of the view covered by UI (x: right panel, y: bottom panel)

var _dragging: bool = false


func _ready() -> void:
	camera = Camera3D.new()
	camera.fov = 35.0
	camera.keep_aspect = Camera3D.KEEP_HEIGHT
	camera.near = 0.05
	camera.far = 30.0
	add_child(camera)
	camera.make_current()
	_apply()


func set_view_shift(fraction: Vector2) -> void:
	shift_fraction = fraction
	_apply()


func _apply() -> void:
	if camera == null:
		return
	var dir: Vector3 = Vector3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
	camera.position = target + dir * distance
	camera.look_at(target, Vector3.UP)
	var vp: Viewport = get_viewport()
	var aspect: float = 1.78
	if vp != null and vp.get_visible_rect().size.y > 0.0:
		var sz: Vector2 = vp.get_visible_rect().size
		aspect = sz.x / sz.y
	var height_at_target: float = 2.0 * distance * tan(deg_to_rad(camera.fov) * 0.5)
	camera.h_offset = 0.5 * shift_fraction.x * height_at_target * aspect
	camera.v_offset = -0.5 * shift_fraction.y * height_at_target


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		if mb.button_index == MOUSE_BUTTON_RIGHT or mb.button_index == MOUSE_BUTTON_MIDDLE:
			_dragging = mb.pressed
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			distance = clampf(distance * 0.92, min_distance, max_distance)
			_apply()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			distance = clampf(distance * 1.08, min_distance, max_distance)
			_apply()
	elif event is InputEventMouseMotion and _dragging:
		var mm: InputEventMouseMotion = event
		yaw -= mm.relative.x * 0.006
		pitch = clampf(pitch + mm.relative.y * 0.004, -0.4, 0.8)
		_apply()
	elif event is InputEventScreenDrag:
		var sd: InputEventScreenDrag = event
		if sd.index == 0:
			yaw -= sd.relative.x * 0.006
			pitch = clampf(pitch + sd.relative.y * 0.004, -0.4, 0.8)
			_apply()
	elif event is InputEventMagnifyGesture:
		var mg: InputEventMagnifyGesture = event
		distance = clampf(distance / maxf(mg.factor, 0.01), min_distance, max_distance)
		_apply()
