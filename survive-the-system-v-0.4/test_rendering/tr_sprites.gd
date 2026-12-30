extends RefCounted
## What the three sprite styles share: cards that turn to the camera, a canvas to paint their pictures,
## the smooth ground and the pond.

const NOISE := """
float hash(vec2 p) {                           // (of whole numbers)
	uvec2 q = uvec2(ivec2(p)) * uvec2(1597334673u, 3812015801u);
	uint n = (q.x ^ q.y) * 1597334673u;
	return float((n ^ (n >> 15u)) * 2246822519u >> 8u) / 16777216.0;
}
float noise(vec2 p) {
	vec2 c = floor(p), f = smoothstep(0.0, 1.0, fract(p));
	return mix(mix(hash(c), hash(c + vec2(1.0, 0.0)), f.x), mix(hash(c + vec2(0.0, 1.0)), hash(c + 1.0), f.x), f.y);
}
vec3 lin(vec3 c) { return pow(max(c, vec3(0.0)), vec3(2.2)); }
"""

## One card per instance. Its transform isn't a real one: x scale = width, y scale = height, third
## column = how far the card stands from the middle of its plant (for the layers). The alpha of its colour
## says how it turns: 1 around its foot, leaning when seen from above; 0.5 stays upright (trunks); 0 faces
## the camera in all directions, around its own middle (leaves).
const CARD := """
shader_type spatial;
render_mode unshaded, cull_disabled, skip_vertex_transform/*MODE*/;
uniform sampler2D atlas : repeat_disable, /*FILTER*/;
uniform float premultiplied = 0.0;
uniform float lean = 0.45;                     // seen from above: 0 stands upright, 1 faces the camera
uniform float depth_shade = 0.0;               // darker at the back of the plant
varying float back;
varying vec3 tint;
vec3 lin(vec3 c) { return pow(max(c, vec3(0.0)), vec3(2.2)); }
void vertex() {
	vec3 foot = MODEL_MATRIX[3].xyz, off = MODEL_MATRIX[2].xyz;
	vec3 to = PROJECTION_MATRIX[3][3] > 0.5 ? INV_VIEW_MATRIX[2].xyz : normalize(INV_VIEW_MATRIX[3].xyz - (foot - off));
	vec3 flat_to = normalize(vec3(to.x, 0.0, to.z) + vec3(0.0001, 0.0, 0.0));
	vec3 right = normalize(cross(vec3(0.0, 1.0, 0.0), flat_to));
	float tilt = COLOR.a < 0.75 ? 0.0 : mix(lean, 1.0, smoothstep(0.8, 0.95, to.y));
	vec3 up = normalize(vec3(0.0, 1.0, 0.0) - flat_to * tilt * clamp(to.y, 0.0, 1.0));
	float low = 0.0;                             // (of the point the card turns around)
	if (COLOR.a < 0.25) {
		vec3 side = INV_VIEW_MATRIX[0].xyz;
		right = normalize(side - to * dot(side, to));
		up = cross(to, right);
		low = 0.5;
		foot.y += 0.5 * MODEL_MATRIX[1].y;
	}
	vec3 at = foot + right * VERTEX.x * MODEL_MATRIX[0].x + up * (VERTEX.y - low) * MODEL_MATRIX[1].y;
	VERTEX = (VIEW_MATRIX * vec4(at, 1.0)).xyz;
	NORMAL = vec3(0.0, 0.0, 1.0);
	back = dot(off, flat_to);
	tint = COLOR.rgb;
	UV = INSTANCE_CUSTOM.xy + UV * INSTANCE_CUSTOM.zw;
}
void fragment() {
	vec4 c = texture(atlas, UV);
	if (premultiplied > 0.5) c.rgb /= max(c.a, 0.001);
	ALBEDO = lin(c.rgb * tint * (1.0 + clamp(back, -1.6, 0.8) * depth_shade));
	ALPHA = c.a;
	ALPHA_SCISSOR_THRESHOLD = 0.5;
}
"""

const GROUND := """
shader_type spatial;
render_mode specular_disabled;
uniform sampler2D field : filter_linear, repeat_disable;
uniform sampler2D paint : filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D colours : filter_nearest, repeat_disable;
varying vec3 w;
varying float side;
//NOISE
void vertex() { w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; side = COLOR.r; }
void fragment() {
	vec3 c = vec3(0.5);
	//BODY
	ALBEDO = lin(c);
}
"""

var _brush: ImageTexture


## Runs `draw` on a canvas of that size and gives the picture (colours multiplied by alpha)
static func paint(host: Node, size: Vector2i, draw: Callable, smooth := false) -> Image:
	var view := SubViewport.new()
	view.size = size
	view.transparent_bg = true
	view.disable_3d = true
	if smooth:
		view.msaa_2d = Viewport.MSAA_4X
	view.render_target_update_mode = SubViewport.UPDATE_ONCE
	var canvas := Node2D.new()
	canvas.draw.connect(func() -> void: draw.call(canvas))
	view.add_child(canvas)
	host.add_child(view)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := view.get_texture().get_image()
	view.queue_free()
	return img


static func card_material(atlas: Texture2D, pixels: bool) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = CARD.replace("/*FILTER*/", "filter_nearest" if pixels else "filter_linear_mipmap") \
			.replace("/*MODE*/", "" if pixels else ", alpha_to_coverage")
	mat.set_shader_parameter("atlas", atlas)
	mat.set_shader_parameter("premultiplied", 0.0 if pixels else 1.0)
	return mat


## cards: Array of [foot: Vector3, size: Vector2, uv: Rect2 (0..1), tint: Color, off: Vector3]
static func cards(root: Node3D, map: RefCounted, list: Array, mat: Material, shadow: bool) -> void:
	var quad := QuadMesh.new()
	quad.center_offset = Vector3(0, 0.5, 0)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = quad
	mm.instance_count = list.size()
	mm.custom_aabb = AABB(Vector3(-map.HALF - 4.0, map.FLOOR, -map.HALF - 4.0), Vector3(map.SIZE + 8.0, 18.0, map.SIZE + 8.0))
	for i in list.size():
		var c: Array = list[i]
		mm.set_instance_transform(i, Transform3D(Vector3(c[1].x, 0, 0), Vector3(0, c[1].y, 0), c[4], c[0]))
		mm.set_instance_color(i, c[3])
		mm.set_instance_custom_data(i, Color(c[2].position.x, c[2].position.y, c[2].size.x, c[2].size.y))
	var node := MultiMeshInstance3D.new()
	node.multimesh = mm
	node.material_override = mat
	if not shadow:
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(node)


## The smooth ground and its sides; `body` sets the colour c from w (place), side (1 on the sides), field
static func ground(root: Node3D, map: RefCounted, body: String) -> ShaderMaterial:
	var n := int(map.SIZE) * 2
	var v := PackedVector3Array()
	var normal := PackedVector3Array()
	var colour := PackedColorArray()
	var index := PackedInt32Array()
	for j in n + 1:
		for i in n + 1:
			var x: float = i * 0.5 - map.HALF
			var z: float = j * 0.5 - map.HALF
			v.append(Vector3(x, map.height(x, z), z))
			normal.append(Vector3(map.height(x - 0.3, z) - map.height(x + 0.3, z), 0.6, map.height(x, z - 0.3) - map.height(x, z + 0.3)).normalized())
			colour.append(Color.BLACK)
	for j in n:
		for i in n:
			var a := j * (n + 1) + i
			index.append_array([a, a + 1, a + n + 1, a + 1, a + n + 2, a + n + 1])
	for s in 4:
		var out: Vector3 = [Vector3.FORWARD, Vector3.BACK, Vector3.LEFT, Vector3.RIGHT][s]
		for i in n + 1:
			var at: Vector3 = v[[i, n * (n + 1) + i, i * (n + 1), i * (n + 1) + n][s]]
			v.append_array([at, Vector3(at.x, map.FLOOR, at.z)])
			normal.append_array([out, out])
			colour.append_array([Color.RED, Color.RED])
			if i > 0:
				var a := v.size() - 4
				if s == 0 or s == 3:
					index.append_array([a, a + 1, a + 2, a + 2, a + 1, a + 3])
				else:
					index.append_array([a, a + 2, a + 1, a + 2, a + 3, a + 1])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = v
	arrays[Mesh.ARRAY_NORMAL] = normal
	arrays[Mesh.ARRAY_COLOR] = colour
	arrays[Mesh.ARRAY_INDEX] = index
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return _surface(root, map, mesh, Vector3.ZERO, body)


static func pond(root: Node3D, map: RefCounted, body: String) -> ShaderMaterial:
	var plane := PlaneMesh.new()
	plane.size = Vector2(20, 20)
	return _surface(root, map, plane, Vector3(map.POND.x, map.WATER, map.POND.y), body)


static func _surface(root: Node3D, map: RefCounted, mesh: Mesh, at: Vector3, body: String) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = GROUND.replace("//NOISE", NOISE).replace("//BODY", body)
	mat.set_shader_parameter("field", map.field)
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.position = at
	node.material_override = mat
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(node)
	return mat
