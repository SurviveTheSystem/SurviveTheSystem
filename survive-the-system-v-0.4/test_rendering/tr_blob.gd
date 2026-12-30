extends Node3D
## The little character: a round blob with a sprout on its head. It has one look per style, drawn the way
## that style draws its plants. The camera makes it walk; it goes around trunks and rocks and floats on
## the pond.

const LowPoly := preload("res://test_rendering/tr_low_poly.gd")
const Sprites := preload("res://test_rendering/tr_sprites.gd")
const Voxel := preload("res://test_rendering/tr_voxel.gd")
const Pixel3D := preload("res://test_rendering/tr_pixel_3d.gd")
const Drawn := preload("res://test_rendering/tr_drawn.gd")
const BODY := Color("8478e6")
const DARK := Color("5a4cb8")
const LIGHT := Color("b9b0ff")
const EYE := Color("231d3d")
const SPROUT := Color("a5d65a")
const TALL := 0.7                              # metres, without the sprout
const WIDE := 0.4                              # half width
const OUTLINE_OF := [Vector2(0.0, 0.34), Vector2(0.1, 0.4), Vector2(0.3, 0.38), Vector2(0.48, 0.29), Vector2(0.62, 0.16), Vector2(0.7, 0.0)]    # height, radius
const EYES := 0.42                             # angle of each eye from straight ahead
const VIEWS := 16                              # pictures around it, for the sprite styles
const CARD := 1.2                              # metres, side of a sprite picture
const WALK := 3.5
const RING := """
shader_type spatial;
render_mode unshaded, depth_test_disabled, shadows_disabled, fog_disabled;
void fragment() {
	float r = length(UV - 0.5) * 2.0;
	float w = fwidth(r);
	ALBEDO = vec3(1.0, 0.95, 0.75);
	ALPHA = smoothstep(0.78 - w, 0.78 + w, r) * (1.0 - smoothstep(0.96 - w, 0.96, r)) * 0.85;
}
"""

var map: RefCounted
var cubes := false                             # the ground is in steps (voxel style)
var ring: MeshInstance3D                       # seen through the trees, for the top view
var yaw := 0.0                                 # 0 looks to -z
var leaves: Array[Vector4] = []                # crowns of the trees: x, y, z, radius
var _trunks: Array[Vector3] = []               # trunks and rocks: x, z, radius
var _looks: Array[Node3D] = []                 # one per style
var _phase := 0.0
var _hop := 0.0                                # 0 still .. 1 walking


func setup(m: RefCounted) -> void:
	map = m
	for o: Dictionary in map.items:
		if o.kind > map.ROCK or o.kind == map.BUSH:
			continue
		var turn := Basis(Vector3.UP, o.turn)
		if o.kind == map.ROCK:
			for b: Vector4 in map.blobs(o.kind, o.v):
				var at: Vector3 = o.pos + turn * Vector3(b.x, 0, b.z)
				_trunks.append(Vector3(at.x, at.z, b.w * 0.85))
			continue
		_trunks.append(Vector3(o.pos.x, o.pos.z, map.trunk_r(o.kind, o.v)))
		if o.kind == map.PINE:
			for t: Vector3 in map.tiers(o.v):
				leaves.append(Vector4(o.pos.x, o.pos.y + lerpf(t.x, t.y, 0.3), o.pos.z, t.z * 0.8))
		else:
			for b: Vector4 in map.blobs(o.kind, o.v):
				var at: Vector3 = o.pos + turn * Vector3(b.x, b.y, b.z)
				leaves.append(Vector4(at.x, at.y, at.z, b.w))
	ring = MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(1.7, 1.7)
	ring.mesh = plane
	ring.material_override = LowPoly.shaded(RING)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring.position.y = 0.1
	ring.visible = false
	add_child(ring)


## Makes the look of one style, shown and hidden with the style's root
func build(root: Node3D, style: int) -> void:
	var look := Node3D.new()
	root.add_child(look)
	match style:
		0:
			_low_poly(look)
		1:
			var img: Image = await Sprites.paint(root, Vector2i(1024, 1024), _draw_views)
			img.generate_mipmaps()
			_cards(look, img, false, [[Vector2(CARD, CARD), Rect2(), Vector3.ZERO, 1.0]])
		2:
			var img: Image = await Sprites.paint(root, Vector2i(768, 256), _draw_sheets, true)
			img.generate_mipmaps()
			var eye := Vector3(sin(EYES), 0, -cos(EYES)) * 0.3
			_cards(look, img, false, [      # size, picture, place from the foot, way to turn (see CARD in tr_sprites)
				[Vector2(0.86, 0.78), _third(0), Vector3(0, -0.04, 0), 0.0],
				[Vector2(0.13, 0.2), _third(1), eye + Vector3(0, 0.3, 0), 0.0],
				[Vector2(0.13, 0.2), _third(1), eye * Vector3(-1, 1, 1) + Vector3(0, 0.3, 0), 0.0],
				[Vector2(0.42, 0.36), _third(2), Vector3(0, 0.62, 0.05), 0.0]])
		3:
			_cards(look, _pixel_views(), true, [[Vector2(1.5, 1.2), Rect2(), Vector3.ZERO, 1.0]])
		4:
			_voxel(look)
		5:
			_pixel_3d(look)
		6:
			_real(look)
		7:
			_cards(look, _fine_views(), true, [[Vector2(35, 28) / 24.0, Rect2(), Vector3.ZERO, 1.0]])
			look.set_meta("per_metre", 24.0)
		8:
			var img: Image = await Sprites.paint(root, Vector2i(2048, 2048), _draw_drawn, true)
			img.generate_mipmaps()
			_cards(look, img, false, [[Vector2(CARD, CARD), Rect2(), Vector3.ZERO, 1.0]])
	_looks.append(look)


func place(x: float, z: float, to: float) -> void:
	position = Vector3(x, _ground(x, z), z)
	yaw = to


## One step in the direction `way` (length 0..1), on the ground
func walk(way: Vector3, fast: bool, delta: float) -> void:
	var speed := WALK * (2.0 if fast else 1.0)
	var at := Vector2(position.x + way.x * speed * delta, position.z + way.z * speed * delta)
	for t in _trunks:                            # (pushed out sideways, so it slides around)
		var away := at - Vector2(t.x, t.y)
		var room := t.z + WIDE * 0.8
		if away.length_squared() < room * room and away.length() > 0.001:
			at = Vector2(t.x, t.y) + away.normalized() * room
	var edge: float = map.HALF - 0.5
	at = at.clamp(Vector2(-edge, -edge), Vector2(edge, edge))
	position = Vector3(at.x, lerpf(position.y, _ground(at.x, at.y), 1.0 - exp(-18.0 * delta)), at.y)
	var moves := way.length() > 0.05
	if moves:
		yaw = lerp_angle(yaw, atan2(-way.x, -way.z), 1.0 - exp(-12.0 * delta))
	_hop = move_toward(_hop, 1.0 if moves else 0.0, delta * 6.0)
	_phase = _phase + delta * (13.0 if fast else 9.0) if _hop > 0.0 else 0.0


func _ground(x: float, z: float) -> float:
	var h: float = map.height(x, z)
	if cubes:
		h = roundf(map.height((floorf(x * 4.0) + 0.5) / 4.0, (floorf(z * 4.0) + 0.5) / 4.0) * 4.0) / 4.0
	return maxf(h, map.WATER - 0.15)


func _process(_delta: float) -> void:
	var up := absf(sin(_phase)) * _hop * 0.14
	var tall := 1.0 + (absf(sin(_phase)) - 0.5) * 0.24 * _hop + 0.025 * sin(Time.get_ticks_msec() * 0.003)
	var cam := get_viewport().get_camera_3d()
	for look in _looks:
		if not look.is_visible_in_tree():
			continue
		if look.get_child(0) is MultiMeshInstance3D:
			_turn_cards(look, up, tall, cam)
		else:
			look.transform = Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3(1.5 - tall * 0.5, tall, 1.5 - tall * 0.5)), position + Vector3(0, up, 0))


func show_body(on: bool) -> void:
	for look in _looks:
		look.visible = on


# --- Solid shapes

func _low_poly(look: Node3D) -> void:
	var low := LowPoly.new()
	_body(low, 9, true)
	_eyes(low)
	_sprout(low)
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.roughness = 1.0
	mat.metallic_specular = 0.0
	_solid(look, low._done(), mat)


func _pixel_3d(look: Node3D) -> void:
	var low := LowPoly.new()
	var drawer := Pixel3D.new()
	var sun: Vector3 = Basis.from_euler(Vector3(deg_to_rad(-48.0), deg_to_rad(-75.0), 0.0)).z
	for part: Array in [[_body.bind(10, false), BODY], [_sprout, SPROUT], [_eyes, EYE]]:
		part[0].call(low)
		var mesh: ArrayMesh = low._done()
		var mat := LowPoly.shaded(Pixel3D.SOLID.replace("//NOISE", Sprites.NOISE))
		mat.set_shader_parameter("to_sun", sun)
		mat.set_shader_parameter("colour", drawer._rgb(part[1]))
		mat.set_shader_parameter("kind", 3)              # (no pattern)
		_solid(look, mesh, mat)
		if part[1] != EYE:
			var ink := LowPoly.shaded(Pixel3D.OUTLINE)
			ink.set_shader_parameter("colour", drawer._rgb((part[1] as Color).darkened(0.7).lerp(Pixel3D.INK, 0.5)))
			ink.set_shader_parameter("width", 0.03)
			_solid(look, drawer._smooth(mesh), ink).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


## Smooth and shiny, like jelly
func _real(look: Node3D) -> void:
	var low := LowPoly.new()
	var line := _dome(Vector2.ZERO, -1.0)         # (right side first, from the foot)
	for i in line.size() / 2:
		var a := Vector2(absf(line[i].x), absf(line[i].y))
		var b := Vector2(absf(line[i + 1].x), absf(line[i + 1].y))
		var mid := Vector3(0, 0.3, 0)
		for k in 40:
			var p := Vector3.FORWARD.rotated(Vector3.UP, k * TAU / 40.0)
			var q := Vector3.FORWARD.rotated(Vector3.UP, (k + 1) * TAU / 40.0)
			low._tri(p * a.x + Vector3(0, a.y, 0), q * a.x + Vector3(0, a.y, 0), p * b.x + Vector3(0, b.y, 0), mid, Color.WHITE)
			if b.x > 0.001:
				low._tri(q * a.x + Vector3(0, a.y, 0), q * b.x + Vector3(0, b.y, 0), p * b.x + Vector3(0, b.y, 0), mid, Color.WHITE)
	var drawer := Pixel3D.new()
	var skin := StandardMaterial3D.new()
	skin.albedo_color = Color("7a50c4")
	skin.roughness = 0.28
	skin.clearcoat_enabled = true
	skin.clearcoat_roughness = 0.1
	skin.rim_enabled = true
	skin.rim = 0.2
	skin.backlight_enabled = true
	skin.backlight = Color("503080")
	_solid(look, drawer._smooth(low._done()), skin)
	var eye := StandardMaterial3D.new()
	eye.albedo_color = Color("0b0912")
	eye.roughness = 0.06
	for s: float in [-1.0, 1.0]:
		var ball := SphereMesh.new()
		ball.radius = 0.055
		ball.height = 0.11
		var node := _solid(look, ball, eye)
		node.position = Vector3(sin(EYES) * s * 0.345, 0.37, -cos(EYES) * 0.345)
		node.scale = Vector3(0.9, 1.5, 0.6)
	_sprout(low)
	var green := StandardMaterial3D.new()
	green.albedo_color = Color("6f9a35")
	green.roughness = 0.5
	green.backlight_enabled = true
	green.backlight = Color("5a7a20")
	_solid(look, drawer._smooth(low._done()), green)


func _solid(look: Node3D, mesh: Mesh, mat: Material) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = mat
	look.add_child(node)
	return node


func _body(low: RefCounted, sides: int, shades: bool) -> void:
	for i in OUTLINE_OF.size() - 1:
		var a: Vector2 = OUTLINE_OF[i]
		var b: Vector2 = OUTLINE_OF[i + 1]
		for k in sides:
			var p := Vector3.FORWARD.rotated(Vector3.UP, (k - 0.5) * TAU / sides)
			var q := Vector3.FORWARD.rotated(Vector3.UP, (k + 0.5) * TAU / sides)
			var c: Color = low._shade(DARK.lerp(BODY, 0.5).lerp(LIGHT, a.x / TALL * 0.7), 0.025) if shades else Color.WHITE
			var mid := Vector3(0, (a.x + b.x) / 2.0, 0)
			low._tri(p * a.y + Vector3(0, a.x, 0), q * a.y + Vector3(0, a.x, 0), p * b.y + Vector3(0, b.x, 0), mid, c)
			if b.y > 0.0:
				low._tri(q * a.y + Vector3(0, a.x, 0), q * b.y + Vector3(0, b.x, 0), p * b.y + Vector3(0, b.x, 0), mid, c)


func _eyes(low: RefCounted) -> void:
	for s: float in [-1.0, 1.0]:
		var at := Vector3(sin(EYES) * s, 0, -cos(EYES)) * 0.34 + Vector3(0, 0.4, 0)
		for x: float in [-0.055, 0.055]:
			for y: float in [-0.095, 0.095]:
				for z: float in [-0.06, 0.06]:
					low._tri(at + Vector3(x, 0, 0), at + Vector3(0, y, 0), at + Vector3(0, 0, z), at, EYE)


func _sprout(low: RefCounted) -> void:
	var foot := Vector3(0, TALL - 0.03, 0)
	var top := foot + Vector3(0, 0.13, 0)
	for k in 3:
		var a := Vector3.RIGHT.rotated(Vector3.UP, k * TAU / 3.0) * 0.022
		var b := Vector3.RIGHT.rotated(Vector3.UP, (k + 1) * TAU / 3.0) * 0.022
		low._tri(foot + a, foot + b, top + a, foot.lerp(top, 0.5), SPROUT.darkened(0.2))
		low._tri(foot + b, top + b, top + a, foot.lerp(top, 0.5), SPROUT.darkened(0.2))
	for s: float in [-1.0, 1.0]:                 # (a leaf is a flat diamond with a ridge)
		var tip := top + Vector3(0.24 * s, 0.1, 0)
		var ridge := top + Vector3(0.12 * s, 0.1, 0)
		var under := top + Vector3(0.12 * s, 0.01, 0)
		for z: float in [-0.08, 0.08]:
			var side := top + Vector3(0.12 * s, 0.06, z)
			for t: Array in [[top, side, ridge], [side, tip, ridge], [top, side, under], [side, tip, under]]:
				low._tri(t[0], t[1], t[2], top + Vector3(0.12 * s, 0.055, 0), SPROUT if t[2] == ridge else SPROUT.darkened(0.25))


func _voxel(look: Node3D) -> void:
	var s := 0.1
	var n := Vector3i(11, 13, 11)
	var cells := PackedByteArray()
	cells.resize(n.x * n.y * n.z)
	var put := func(x: int, y: int, z: int, what: int) -> void: cells[x + 5 + n.x * (y + 1 + n.y * (z + 5))] = what
	for y in 7:
		var r: float = [3.7, 4.3, 4.3, 3.7, 3.7, 2.9, 1.8][y]
		for z in range(-4, 5):
			for x in range(-4, 5):
				if Vector2(x, z).length() < r:
					put.call(x, y, z, 1 if y < 1 else (2 if y < 5 else 3))
	for x: int in [-2, 2]:
		var z := -4
		while cells[x + 5 + n.x * (4 + n.y * (z + 5))] == 0:
			z += 1
		put.call(x, 3, z, 4)
		put.call(x, 4, z, 4)
	put.call(0, 7, 0, 5)
	put.call(0, 8, 0, 5)
	for q: Vector2i in [Vector2i(-1, 9), Vector2i(-2, 9), Vector2i(1, 9), Vector2i(2, 9), Vector2i(2, 10), Vector2i(-2, 10)]:
		put.call(q.x, q.y, 0, 6)
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.roughness = 1.0
	mat.metallic_specular = 0.0
	_solid(look, Voxel.new()._cubes(cells, n, PackedColorArray([DARK, BODY, LIGHT.lerp(BODY, 0.4), EYE, SPROUT.darkened(0.25), SPROUT]), s), mat)


# --- Pictures

## parts: Array of [size, picture (empty: the view that fits), place, alpha of the tint = way to turn]
func _cards(look: Node3D, img: Image, pixels: bool, parts: Array) -> void:
	var list := []
	for p: Array in parts:
		list.append([Vector3.ZERO, p[0], p[1], Color(1, 1, 1, p[3]), Vector3.ZERO])
	Sprites.cards(look, map, list, Sprites.card_material(ImageTexture.create_from_image(img), pixels), true)
	look.set_meta("parts", parts)
	look.set_meta("pixels", pixels)


func _turn_cards(look: Node3D, up: float, tall: float, cam: Camera3D) -> void:
	var mm: MultiMesh = look.get_child(0).multimesh
	var parts: Array = look.get_meta("parts")
	var turn := Basis(Vector3.UP, yaw)
	if look.get_meta("pixels"):                  # (whole pixels only)
		var per: float = look.get_meta("per_metre", 10.0)
		up = roundf(up * per) / per
		tall = 1.0
	for i in parts.size():
		var p: Array = parts[i]
		var off: Vector3 = turn * Vector3(p[2].x, 0, p[2].z)
		var size: Vector2 = p[0]
		if off.length() > 0.1 and off.dot(cam.global_position - position) < 0.0:
			size = Vector2.ZERO                    # (an eye on the far side)
		mm.set_instance_transform(i, Transform3D(Vector3(size.x * (1.5 - tall * 0.5), 0, 0), Vector3(0, size.y * tall, 0), off,
				position + off + Vector3(0, up + p[2].y * tall - 0.03, 0)))
		if (p[1] as Rect2).size == Vector2.ZERO:
			var to := cam.global_position - position
			to = Vector3(to.x, 0, to.z).normalized()
			var ahead := -turn.z
			var view := posmod(roundi(atan2(ahead.dot(Vector3.UP.cross(to)), ahead.dot(to)) / TAU * VIEWS), VIEWS)
			if look.get_meta("pixels"):
				mm.set_instance_custom_data(i, Color(float(view) / VIEWS, 0, 1.0 / VIEWS, 1))
			else:
				mm.set_instance_custom_data(i, Color(view % 4 / 4.0, view / 4 / 4.0, 0.25, 0.25))


func _third(i: int) -> Rect2:
	return Rect2(i / 3.0 + 0.004, 0.004, 1.0 / 3.0 - 0.008, 0.992)


## The side of the body, `by` smaller, as points around `foot`
func _dome(foot: Vector2, px: float, by := 0.0) -> PackedVector2Array:
	var line := Curve2D.new()
	line.add_point(Vector2(0.24, 0.0), Vector2.ZERO, Vector2(0.14, 0.0))
	line.add_point(Vector2(0.41, 0.17), Vector2(0, -0.1), Vector2(0, 0.17))
	line.add_point(Vector2(0.0, TALL), Vector2(0.24, 0.0), Vector2.ZERO)
	var right := line.tessellate(4)
	var out := PackedVector2Array()
	var mid := Vector2(0, 0.3)
	for p in right:
		out.append(mid + (p - mid) * (1.0 - by))
	for i in range(right.size() - 2, -1, -1):
		var p := Vector2(-right[i].x, right[i].y)
		out.append(mid + (p - mid) * (1.0 - by))
	for i in out.size():
		out[i] = foot + out[i] * Vector2(px, -px)
	return out


func _oval(c: Node2D, at: Vector2, size: Vector2, colour: Color, turn := 0.0) -> void:
	c.draw_set_transform(at, turn, size)
	c.draw_circle(Vector2.ZERO, 1.0, colour)
	c.draw_set_transform(Vector2.ZERO)


## Style 2: the blob seen from 16 sides, light from the upper left as on the plants
func _draw_views(c: Node2D) -> void:
	var px := 256.0 / CARD
	for v in VIEWS:
		var foot := Vector2(v % 4 * 256 + 128, v / 4 * 256 + 250)
		c.draw_colored_polygon(_dome(foot, px), DARK.darkened(0.1))
		for i in 8:
			c.draw_colored_polygon(_dome(foot + Vector2(-1.2, -1.0) * i, px, 0.03 + 0.085 * i), Color(BODY.lerp(LIGHT, i / 9.0), 0.4))
		_oval(c, foot + Vector2(-0.15, -0.5) * px, Vector2(18, 9), Color(1, 1, 1, 0.3), -0.7)
		for s: float in [-1.0, 1.0]:
			var a := v * TAU / VIEWS + EYES * s
			if cos(a) > 0.12:
				var at := foot + Vector2(sin(a) * 0.36, -0.37) * px
				_oval(c, at, Vector2(12.0 * cos(a) + 2.0, 20.0), EYE)
				_oval(c, at + Vector2(-3, -8), Vector2(4.0 * cos(a) + 1.0, 5.0), Color.WHITE)
		var top := foot + Vector2(0, -TALL + 0.02) * px
		c.draw_line(top, top + Vector2(0, -24), SPROUT.darkened(0.3), 5.0)
		for s: float in [-1.0, 1.0]:
			_oval(c, top + Vector2(22 * s, -32), Vector2(24, 11), SPROUT.darkened(0.25), -0.45 * s)
			_oval(c, top + Vector2(21 * s, -35), Vector2(19, 7), SPROUT.lightened(0.1), -0.45 * s)


## Style 3: body, eye and sprout, each its own sheet of paper
func _draw_sheets(c: Node2D) -> void:
	var foot := Vector2(128, 254)
	c.draw_colored_polygon(_dome(foot, 300.0), LIGHT)
	c.draw_colored_polygon(_dome(foot + Vector2(2, 3), 300.0, 0.04), DARK)
	c.draw_colored_polygon(_dome(foot, 300.0, 0.1), BODY)
	_oval(c, Vector2(384, 128), Vector2(118, 120), EYE)
	_oval(c, Vector2(350, 76), Vector2(38, 32), Color.WHITE)
	c.draw_line(Vector2(640, 254), Vector2(640, 130), SPROUT.darkened(0.3), 18.0)
	for s: float in [-1.0, 1.0]:
		_oval(c, Vector2(640 + 62 * s, 100), Vector2(66, 36), SPROUT.darkened(0.22), -0.5 * s)
		_oval(c, Vector2(640 + 62 * s, 95), Vector2(56, 27), SPROUT, -0.5 * s)


## Style 4: 15 x 12 pixels a view
func _pixel_views() -> Image:
	var img := Image.create_empty(15 * VIEWS, 12, false, Image.FORMAT_RGBA8)
	var ink := DARK.darkened(0.55)
	var half := [3, 4, 4, 4, 3, 2]               # from the foot
	for v in VIEWS:
		var mid := v * 15 + 7
		for y in half.size():
			for x in range(-half[y] - 1, half[y] + 2):
				var tone: float = y * 0.5 - x * 0.35
				var c := DARK if tone < 0.0 else (BODY if tone < 2.6 else LIGHT)
				img.set_pixel(mid + x, 10 - y, ink if absi(x) > half[y] else c)
		for x in range(-3, 4):
			img.set_pixel(mid + x, 11, ink)
		for x in range(-2, 3):
			img.set_pixel(mid + x, 4, ink)
		for s: float in [-1.0, 1.0]:
			var a := v * TAU / VIEWS + EYES * 1.15 * s
			if cos(a) > 0.1:
				var x := mid + roundi(sin(a) * 4.0)
				img.set_pixel(x, 7, EYE)
				img.set_pixel(x, 8, EYE)
		for p: Vector2i in [Vector2i(0, 3), Vector2i(0, 2), Vector2i(-1, 1), Vector2i(1, 1), Vector2i(-2, 1), Vector2i(2, 1), Vector2i(-2, 0), Vector2i(2, 0), Vector2i(-3, 0), Vector2i(3, 0)]:
			img.set_pixel(mid + p.x, p.y, SPROUT if p.y < 2 else SPROUT.darkened(0.35))
	return img


## Style 8: 35 x 28 pixels a view, more colours and a face with bright eyes
func _fine_views() -> Image:
	var img := Image.create_empty(35 * VIEWS, 28, false, Image.FORMAT_RGBA8)
	var ink := DARK.darkened(0.6)
	var tones: Array[Color] = [DARK.darkened(0.25), DARK, DARK.lerp(BODY, 0.5), BODY, BODY.lerp(LIGHT, 0.5), LIGHT, Color("dcd7ff")]
	var half := PackedInt32Array()
	for y in 17:                                 # (from the foot)
		var t := y / 16.0
		half.append(roundi(9.8 * sqrt(maxf(0.0, 1.0 - pow(t, 2.3)))) - (2 if y == 0 else (1 if y == 1 else 0)))
	half[16] = 3
	for v in VIEWS:
		var mid := v * 35 + 17
		for y in half.size():
			for x in range(-half[y] - 1, half[y] + 2):
				var n := Vector2(x / 10.0, y / 8.0 - 0.9)
				var tone := 3.1 - 2.0 * n.x + 1.5 * n.y - 1.6 * maxf(0.0, n.length() - 0.75) + (0.5 if (x + y) % 2 else 0.0)
				img.set_pixel(mid + x, 26 - y, ink if absi(x) > half[y] else tones[clampi(int(tone), 0, 6)])
		for x in range(-half[0], half[0] + 1):
			img.set_pixel(mid + x, 27, ink)
		for x in range(-3, 4):
			img.set_pixel(mid + x, 9, ink)
		for p: Vector2i in [Vector2i(-5, 13), Vector2i(-4, 13), Vector2i(-5, 14), Vector2i(-6, 15)]:      # (shine)
			img.set_pixel(mid + p.x, p.y, Color("f4f2ff"))
		for s: float in [-1.0, 1.0]:
			var a := v * TAU / VIEWS + EYES * s
			if cos(a) > 0.08:
				var x := mid + roundi(sin(a) * 9.0)
				var wide := 1 if cos(a) > 0.45 else 0
				for i in range(-wide, wide + 1):
					for y in range(16, 21):
						if wide == 0 or i == 0 or (y > 16 and y < 20):
							img.set_pixel(x + i, y, EYE)
				img.set_pixel(x - wide, 17, Color.WHITE)
		for y in range(5, 10):                     # the sprout
			img.set_pixel(mid, y, SPROUT.darkened(0.4 if y > 7 else 0.25))
		for s: int in [-1, 1]:
			var rows := ["....222.", "..22233.", ".122331.", "1112211.", ".000...."]
			for j in rows.size():
				for k in 8:
					var what: String = rows[j][k]
					if what != ".":
						img.set_pixel(mid + s * (k + 1), j + 1, [SPROUT.darkened(0.5), SPROUT.darkened(0.25), SPROUT, SPROUT.lightened(0.35)][int(what)])
	return img


## Style 9: pen, a thin wash of colour and hatching, from 16 sides
func _draw_drawn(c: Node2D) -> void:
	var pen := Drawn.new()
	var px := 512.0 / CARD
	pen._c = c
	pen._px = px
	for v in VIEWS:
		pen._rng.seed = v + 1
		var foot := Vector2(v % 4 * 512 + 256, v / 4 * 512 + 498)
		var body := _dome(foot, px)
		body.append(body[0])
		var top := foot + Vector2(0, -TALL + 0.01) * px
		var green := SPROUT.lerp(Drawn.PAPER, 0.15)
		pen._line(pen._curve(top + Vector2(0, 8), top + Vector2(3, -52), 0.08), 0.03, Drawn.INK, true)
		for s: float in [-1.0, 1.0]:
			pen._leaf(top + Vector2(2, -48), Vector2(s, -0.42).normalized(), 0.25, 0.24, green.darkened(0.12) if s > 0.0 else green, 0.018)
		pen._fan(body, foot + Vector2(0, -0.3) * px, BODY.lerp(Drawn.PAPER, 0.28))
		for i in 7:
			c.draw_circle(foot + Vector2(-0.13 + 0.03 * i, -0.46 + 0.02 * i) * px, (0.12 - 0.012 * i) * px, Color(LIGHT.lerp(Drawn.PAPER, 0.35), 0.28), true, -1.0, true)
		pen._hatch(foot + Vector2(0.015, -0.30) * px, 0.335 * px, 0.036 * px, 0.010)
		for s: float in [-1.0, 1.0]:
			var a := v * TAU / VIEWS + EYES * s
			if cos(a) > 0.12:
				var at := foot + Vector2(sin(a) * 0.35, -0.36) * px
				_oval(c, at, Vector2(20.0 * cos(a) + 4.0, 34.0), Drawn.INK, 0.05 * s)
				_oval(c, at + Vector2(-5.0 * cos(a), -13), Vector2(7.0 * cos(a) + 1.0, 9.0), Color.WHITE)
				_oval(c, at + Vector2(sin(a) * 6.0 + 30.0 * s * cos(a), 46), Vector2(20.0 * cos(a), 10), Color(0.93, 0.45, 0.52, 0.45))
		pen._line(body, 0.026)
