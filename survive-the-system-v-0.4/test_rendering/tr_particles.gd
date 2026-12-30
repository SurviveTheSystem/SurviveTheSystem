extends RefCounted
## Falling leaves, floating pollen and some mist, each made in the style's own way.

const LEAVES := [Color("f0a840"), Color("d8672e"), Color("c9cf5a"), Color("8fb84c")]

## Shapes: leaf, dot or puff drawn in the shader; or a small mesh that tumbles (low poly, voxel)
const CODE := """
shader_type spatial;
render_mode /*LIGHT*/, cull_disabled, shadows_disabled, skip_vertex_transform, depth_draw_/*DEPTH*/;
uniform int look = 0;                          // the style, 0..4
uniform int what = 0;                          // 0 leaf, 1 pollen, 2 mist
uniform float strength = 1.0;
/*SCENE*/
varying float fade;
varying float id;
varying vec4 tint;
float hash(vec2 p) {                           // (of whole numbers)
	uvec2 q = uvec2(ivec2(p)) * uvec2(1597334673u, 3812015801u);
	uint n = (q.x ^ q.y) * 1597334673u;
	return float((n ^ (n >> 15u)) * 2246822519u >> 8u) / 16777216.0;
}
float noise(vec2 p) {
	vec2 c = floor(p), f = smoothstep(0.0, 1.0, fract(p));
	return mix(mix(hash(c), hash(c + vec2(1.0, 0.0)), f.x), mix(hash(c + vec2(0.0, 1.0)), hash(c + 1.0), f.x), f.y);
}
void vertex() {
	id = float(INSTANCE_ID);
	float life = INSTANCE_CUSTOM.y;
	fade = smoothstep(0.0, 0.15, life) * (1.0 - smoothstep(0.85, 1.0, life));
	tint = COLOR;
	vec3 at = MODEL_MATRIX[3].xyz;
	float size = length(MODEL_MATRIX[0].xyz) * (what == 2 ? 1.0 : fade);
	bool solid = look == 0 || look == 4;
	float turn = hash(vec2(id, 3.0)) * 6.28 + (what == 0 ? TIME * (0.8 + hash(vec2(id, 1.0)) * 1.5) : 0.0);
	if (solid) {
		if (what == 2) turn = hash(vec2(id, 3.0)) * 6.28;
		vec3 v = VERTEX, n = NORMAL;
		float a = what == 0 ? turn * 0.8 : 0.0;
		if (look == 4 && what == 2) turn = 0.0;
		mat3 spin = mat3(vec3(cos(turn), 0.0, -sin(turn)), vec3(0.0, 1.0, 0.0), vec3(sin(turn), 0.0, cos(turn)))
				* mat3(vec3(1.0, 0.0, 0.0), vec3(0.0, cos(a), sin(a)), vec3(0.0, -sin(a), cos(a)));
		VERTEX = (VIEW_MATRIX * vec4(at + spin * v * size, 1.0)).xyz;
		NORMAL = normalize((VIEW_MATRIX * vec4(spin * n, 0.0)).xyz);
	} else {
		if (look == 3) { at = floor(at * 10.0 + 0.5) / 10.0; turn = 0.0; }
		if (what == 2) turn = 0.0;
		vec2 p = mat2(vec2(cos(turn), sin(turn)), vec2(-sin(turn), cos(turn))) * VERTEX.xy * size;
		if (what == 0 && look != 3) p.x *= 0.35 + 0.65 * abs(sin(TIME * 1.7 + id));      // (it flutters)
		if (what == 2) p *= vec2(1.6, 0.8);
		VERTEX = (VIEW_MATRIX * vec4(at, 1.0)).xyz + vec3(p, 0.0);
		NORMAL = vec3(0.0, 0.0, 1.0);
	}
}
void fragment() {
	vec3 c = tint.rgb;
	float a = 1.0;
	vec2 p = UV * 2.0 - 1.0;
	if (look == 1) {
		if (what == 0) a = smoothstep(0.0, 0.25, 1.0 - abs(p.x) * 2.0 / max(0.05, 1.0 - p.y * p.y) - abs(p.y) * 0.1);
		if (what == 0) c *= 0.85 + 0.3 * step(p.x, 0.0);
		if (what == 1) a = pow(max(0.0, 1.0 - length(p)), 1.6);
		if (what == 2) a = smoothstep(1.0, 0.0, length(p)) * (0.4 + 0.9 * noise(p * 2.5 + id));
	} else if (look == 2) {
		if (what == 0) { a = step(abs(p.x) * 1.7, 1.0 - p.y * p.y); c *= p.x > 0.0 ? 0.8 : 1.05; }
		if (what == 1) a = step(length(p), 0.8);
		if (what == 2) {                           // (a paper cloud)
			float d = min(min(length(p - vec2(-0.45, 0.25)) - 0.32, length(p - vec2(0.05, 0.0)) - 0.45), length(p - vec2(0.5, 0.28)) - 0.3);
			d = max(min(d, max(abs(p.x) - 0.6, abs(p.y - 0.4) - 0.17)), p.y - 0.55);
			a = step(d, 0.0);
			c *= d > -0.07 ? 1.0 : 0.94;
		}
	} else if (look == 3) {
		if (what == 0) {
			vec2 q = floor(UV * 3.0);
			q.x = mod(floor(TIME * 3.0 + id), 2.0) < 1.0 ? q.x : 2.0 - q.x;
			a = abs(q.x - q.y) < 0.5 || (q.x == 1.0 && q.y == 0.0) ? 1.0 : 0.0;
			c *= q.y > 1.5 ? 0.75 : 1.0;
		}
		if (what == 1) a = step(0.35, fract(TIME * 0.5 + id * 0.37));      // (it blinks)
		if (what == 2) {
			vec2 q = floor(UV * vec2(32.0, 16.0));
			vec2 r = (q + 0.5) / vec2(16.0, 8.0) - 1.0;
			float thick = 0.8 * smoothstep(2.0, 9.0, -VERTEX.z) * (1.0 - length(r)) * (0.5 + noise(q * 0.25 + id));
			a = thick * fade > 0.12 + 0.35 * mod(q.x + q.y, 2.0) + 0.25 * mod(q.y, 2.0) ? 1.0 : 0.0;
		}
	}
	if (what == 2 && look != 3) a *= fade;
	if (a < 0.02) discard;
	ALBEDO = pow(c, vec3(2.2));
	/*ALPHA*/
	/*SOFT*/
}
"""

## Mist fades out where it meets the ground, so no hard line shows
const SOFT := """
	vec4 far_ = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, texture(scene, SCREEN_UV).r, 1.0);
	ALPHA *= smoothstep(0.0, 1.2, VERTEX.z - far_.z / far_.w) * smoothstep(0.5, 3.0, -VERTEX.z);
"""


func build(root: Node3D, style: int, map: RefCounted) -> void:
	if style == 7:                                 # drawn: the flat ones, with a pen line
		build(root, 2, map)
		var drawn: Shader = root.get_node("Leaves").material_override.shader
		drawn.code = drawn.code.replace("c *= p.x > 0.0 ? 0.8 : 1.05; }", "c = abs(p.x) * 1.7 > 0.78 - p.y * p.y || abs(p.x) < 0.07 ? vec3(0.17, 0.16, 0.23) : mix(c, vec3(0.96, 0.93, 0.86), 0.2); }")
		root.get_node("Mist").material_override.set_shader_parameter("strength", 0.32)
		return
	if style == 6:                                 # detailed pixels: the pixel ones, smaller
		build(root, 3, map)
		(root.get_node("Leaves").draw_pass_1 as QuadMesh).size = Vector2(0.17, 0.17)
		(root.get_node("Pollen").draw_pass_1 as QuadMesh).size = Vector2(0.045, 0.045)
		return
	if style == 5:                                 # realistic: the soft ones, smaller, the leaves in the same light as all
		build(root, 1, map)
		(root.get_node("Leaves").draw_pass_1 as QuadMesh).size = Vector2(0.11, 0.11)
		(root.get_node("Pollen").draw_pass_1 as QuadMesh).size = Vector2(0.035, 0.035)
		var leaf: Shader = root.get_node("Leaves").material_override.shader
		leaf.code = leaf.code.replace("unshaded", "specular_disabled")
		root.get_node("Mist").material_override.set_shader_parameter("strength", 0.055)
		return
	var h: float = map.HALF
	# leaves
	var p := _process(Vector3(0, 6.0, 0), Vector3(h, 3.2, h))
	p.direction = Vector3(0.5, -1, 0.2)
	p.spread = 25.0
	p.initial_velocity_min = 0.5
	p.initial_velocity_max = 0.9
	p.gravity = Vector3.ZERO
	p.turbulence_enabled = true
	p.turbulence_noise_strength = 0.5
	p.turbulence_noise_scale = 3.0
	p.turbulence_influence_min = 0.02
	p.turbulence_influence_max = 0.06
	p.scale_min = 0.8
	p.scale_max = 1.25
	p.color_initial_ramp = _ramp(LEAVES)
	_add(root, style, 0, 260, 10.0, p, [_shard(0.2), _quad(0.24), _quad(0.26), _quad(0.3), _box(Vector3(0.125, 0.05, 0.125))][style], 1.0)
	# pollen
	p = _process(Vector3(0, 2.6, 0), Vector3(h, 2.0, h))
	p.direction = Vector3(1, 0.3, 0.4)
	p.spread = 60.0
	p.initial_velocity_min = 0.08
	p.initial_velocity_max = 0.3
	p.gravity = Vector3.ZERO
	p.color_initial_ramp = _ramp([Color("fff6c4"), Color("ffe68a")])
	_add(root, style, 1, 320, 7.0, p, [_shard(0.07), _quad(0.16), _quad(0.075), _quad(0.1), _box(Vector3.ONE * 0.055)][style], 0.9)
	# mist, over the pond
	p = _process(Vector3(map.POND.x, 0.95, map.POND.y), Vector3(8.5, 0.35, 8.5))
	p.direction = Vector3(1, 0, 0.3)
	p.spread = 30.0
	p.initial_velocity_min = 0.1
	p.initial_velocity_max = 0.3
	p.gravity = Vector3.ZERO
	p.scale_min = 0.7
	p.scale_max = 1.4
	p.color_initial_ramp = _ramp([Color("b9d6da"), Color("d9e9e6")] if style == 3 else [Color("f3f7f4"), Color("e2edf0")])
	_add(root, style, 2, [22, 34, 14, 18, 26][style], 12.0, p,
			[_ball(), _quad(3.4), _quad(1.5), _quad(2.0), _box(Vector3(1.4, 0.4, 0.9))][style], [0.17, 0.33, 0.8, 1.0, 0.2][style])


func _process(at: Vector3, half: Vector3) -> ParticleProcessMaterial:
	var p := ParticleProcessMaterial.new()
	p.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	p.emission_shape_offset = at
	p.emission_box_extents = half
	return p


func _ramp(colours: Array) -> GradientTexture1D:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array(range(colours.size()).map(func(i: int) -> float: return float(i) / (colours.size() - 1)))
	g.colors = PackedColorArray(colours)
	var t := GradientTexture1D.new()
	t.gradient = g
	return t


func _add(root: Node3D, style: int, what: int, count: int, life: float, process: Material, mesh: Mesh, strength: float) -> void:
	var see_through := what == 2 and style != 3 or style == 1
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = CODE.replace("/*LIGHT*/", "specular_disabled" if style in [0, 4] and what != 1 else "unshaded") \
			.replace("/*DEPTH*/", "never" if what == 2 and see_through else "opaque") \
			.replace("/*ALPHA*/", "ALPHA = a * strength;" if see_through else "if (a < 0.5) discard;") \
			.replace("/*SCENE*/", "uniform sampler2D scene : hint_depth_texture, filter_nearest;" if style == 1 and what == 2 else "") \
			.replace("/*SOFT*/", SOFT if style == 1 and what == 2 else "")
	mat.set_shader_parameter("look", style)
	mat.set_shader_parameter("what", what)
	mat.set_shader_parameter("strength", strength)
	var node := GPUParticles3D.new()
	node.name = ["Leaves", "Pollen", "Mist"][what]
	node.amount = count
	node.lifetime = life
	node.preprocess = life
	node.process_material = process
	node.draw_pass_1 = mesh
	node.material_override = mat
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.visibility_aabb = AABB(Vector3(-32, -6, -32), Vector3(64, 24, 64))
	root.add_child(node)


func _quad(size: float) -> QuadMesh:
	var m := QuadMesh.new()
	m.size = Vector2(size, size)
	return m


func _box(size: Vector3) -> BoxMesh:
	var m := BoxMesh.new()
	m.size = size
	return m


## Two triangles folded along the middle
func _shard(s: float) -> ArrayMesh:
	var v := PackedVector3Array([Vector3(0, 0, -s), Vector3(s * 0.5, s * 0.25, 0), Vector3(0, 0, s), Vector3(0, 0, -s), Vector3(0, 0, s), Vector3(-s * 0.5, s * 0.25, 0)])
	var a := Vector3(-0.45, 0.9, 0)
	var b := Vector3(0.45, 0.9, 0)
	return _mesh(v, PackedVector3Array([a, a, a, b, b, b]))


## A flat faceted cloud
func _ball() -> ArrayMesh:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var rings := [Vector2(0.0, -0.2), Vector2(0.75, -0.05), Vector2(0.6, 0.35), Vector2(0.0, 0.6)]      # radius, height
	for k in 7:
		var a := Vector3(cos(k * TAU / 7.0) * 1.3, 0, sin(k * TAU / 7.0) * 0.9)
		var b := Vector3(cos((k + 1) * TAU / 7.0) * 1.3, 0, sin((k + 1) * TAU / 7.0) * 0.9)
		for r in 3:
			var low := Vector3(0, rings[r].y, 0)
			var top := Vector3(0, rings[r + 1].y, 0)
			for t: Array in [[a * rings[r].x + low, b * rings[r].x + low, a * rings[r + 1].x + top], [b * rings[r].x + low, b * rings[r + 1].x + top, a * rings[r + 1].x + top]]:
				var face: Vector3 = (t[2] - t[0]).cross(t[1] - t[0])
				if face.length() > 0.001:
					v.append_array(t)
					n.append_array([face.normalized(), face.normalized(), face.normalized()])
	return _mesh(v, n)


func _mesh(v: PackedVector3Array, n: PackedVector3Array) -> ArrayMesh:
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = v
	a[Mesh.ARRAY_NORMAL] = n
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	return m
