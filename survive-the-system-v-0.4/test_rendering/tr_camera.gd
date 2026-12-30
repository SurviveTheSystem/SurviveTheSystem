extends Camera3D
## Four cameras. Free: flies, W A S D to move, Q / E down and up, wheel to zoom (moves along the view),
## right mouse drag to turn.
## First person, third person and top view: W A S D makes the blob walk and the camera stays with it; the
## wheel sets the distance. The mouse is captured and turns the view as it moves; Esc frees it, a click in
## the view captures it again. Shift goes faster, in all of them.

enum { FREE, FIRST, THIRD, TOP }
const SPEED := 8.0
const TURN := 0.0035
const ABOVE := 0.9                             # metres kept above the ground
const EYE := 0.8                               # first person, metres above the ground
const FOV := [60.0, 70.0, 60.0, 40.0]
const TOP_TILT := -1.22                        # 70 degrees: from straight above the flat plants would vanish (where it starts)

var map: RefCounted
var blob: Node3D
var mode := FREE
var _zoom := 0.0
var _turn := Vector2.ZERO                      # where it looks: up/down, around
var _far := 5.0                                # third person, metres behind the blob
var _now := 5.0                                # the same, when leaves are in the way
var _high := 24.0                              # top view, metres above the blob


func look(from: Vector3, to: Vector3) -> void:
	look_at_from_position(from, to)
	_zoom = 0.0


func use(m: int) -> void:
	mode = m
	fov = FOV[m]
	_zoom = 0.0
	blob.show_body(m != FIRST)
	blob.ring.visible = m == TOP
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if m == FREE else Input.MOUSE_MODE_CAPTURED
	if m == FREE:
		return
	_turn = Vector2([0.0, 0.0, -0.3, TOP_TILT][m], blob.yaw)
	_now = _far
	_follow(1.0)


func _unhandled_input(event: InputEvent) -> void:
	var held := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	if event.is_action_pressed("ui_cancel"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseMotion and (held or event.button_mask & MOUSE_BUTTON_MASK_RIGHT):
		var by: Vector2 = -event.relative * TURN
		if mode == FREE:
			rotation.y += by.x
			rotation.x = clampf(rotation.x + by.y, -1.5, 1.4)
		else:
			_turn.y += by.x
			_turn.x = clampf(_turn.x + by.y, [0.0, -1.4, -1.3, -1.5][mode], [0.0, 1.4, 0.3, -0.8][mode])
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT and mode != FREE:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		var way := 0.0
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			way = 1.0
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			way = -1.0
		match mode:
			FREE:
				_zoom += 2.0 * way
			THIRD:
				_far = clampf(_far * (1.0 - 0.12 * way), 2.0, 14.0)
			TOP:
				_high = clampf(_high * (1.0 - 0.12 * way), 8.0, 60.0)


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _process(delta: float) -> void:
	var way := Vector3(_key(KEY_D) - _key(KEY_A), 0.0, _key(KEY_S) - _key(KEY_W))
	var fast := Input.is_key_pressed(KEY_SHIFT)
	if mode != FREE:
		blob.walk((Basis(Vector3.UP, _turn.y) * way).limit_length(), fast, delta)
		_follow(delta)
		return
	var move := Basis(Vector3.UP, rotation.y) * way + Vector3.UP * (_key(KEY_E) - _key(KEY_Q))
	position += move.limit_length() * SPEED * (3.0 if fast else 1.0) * delta
	var step := _zoom * minf(1.0, delta * 10.0)
	position -= basis.z * step
	_zoom -= step
	var far: float = map.HALF + 25.0
	position = position.clamp(Vector3(-far, 0.0, -far), Vector3(far, 45.0, far))
	_above(ABOVE)


func _follow(delta: float) -> void:
	var at: Vector3 = blob.position
	match mode:
		FIRST:
			rotation = Vector3(_turn.x, _turn.y, 0.0)
			position = at + Vector3(0, EYE, 0)
			blob.yaw = _turn.y
		THIRD:
			rotation = Vector3(_turn.x, _turn.y, 0.0)
			at.y += 0.8
			var free := _free_way(at, basis.z, _far)
			_now = lerpf(_now, free, 1.0 - exp(-delta * (14.0 if free < _now else 3.0)))
			position = at + basis.z * _now
			_above(0.3)
		TOP:
			rotation = Vector3(_turn.x, _turn.y, 0.0)
			position = at + basis.z * _high


## Metres from `from` along `way` until the first crown of leaves, at most `far`
func _free_way(from: Vector3, way: Vector3, far: float) -> float:
	for b: Vector4 in blob.leaves:
		var to := Vector3(b.x, b.y, b.z) - from
		var along := to.dot(way)
		var inside := b.w * b.w - (to.length_squared() - along * along)
		if along > 0.0 and inside > 0.0:
			var hit := along - sqrt(inside)
			if hit > 0.0:                          # (below 0: the blob itself stands in these leaves)
				far = minf(far, maxf(hit - 0.2, 1.4))
	return far


func _above(room: float) -> void:
	if maxf(absf(position.x), absf(position.z)) < map.HALF + 0.5:
		position.y = maxf(position.y, maxf(map.height(position.x, position.z), map.WATER) + room)


func _key(key: Key) -> float:
	return 1.0 if Input.is_physical_key_pressed(key) else 0.0
