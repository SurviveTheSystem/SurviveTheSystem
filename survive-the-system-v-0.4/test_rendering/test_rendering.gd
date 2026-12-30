extends Node3D
## One tiny forest drawn in nine styles, to compare them. Open the scene and press F6. Independent: it
## uses nothing from the simulation, and all the art is made in code when it starts.

const Map := preload("res://test_rendering/tr_map.gd")
const Cam := preload("res://test_rendering/tr_camera.gd")
const LowPoly := preload("res://test_rendering/tr_low_poly.gd")
const Painted := preload("res://test_rendering/tr_painted.gd")
const Layered := preload("res://test_rendering/tr_layered.gd")
const PixelArt := preload("res://test_rendering/tr_pixel.gd")
const Voxel := preload("res://test_rendering/tr_voxel.gd")
const Pixel3D := preload("res://test_rendering/tr_pixel_3d.gd")
const Real := preload("res://test_rendering/tr_real.gd")
const PixelFine := preload("res://test_rendering/tr_pixel_fine.gd")
const Drawn := preload("res://test_rendering/tr_drawn.gd")
const Blob := preload("res://test_rendering/tr_blob.gd")
const Particles := preload("res://test_rendering/tr_particles.gd")
const NAMES := ["Low poly", "2D sprite", "2D layered sprite", "Pixel art, simple", "Voxel", "Pixel 3D", "Realistic", "Pixel art", "Drawn"]
const MAIN := [0, 5, 7, 6, 8]                     # the styles with their own button, in order
const OTHERS := [4, 1, 2, 3]                   # the ones in the "Others" menu
const REAL := 6
const LIKE := [0, 1, 2, 3, 4, 3, 5, 3, 6]               # whose sky and particles a style uses
const CAMERAS := ["Free", "First person", "Third person", "Top view"]
const HELP := [
	"W A S D: move   Q / E: down / up   right mouse drag: turn   wheel: zoom",
	"W A S D: walk   mouse: look around   Esc: free the mouse (click to go back)",
	"W A S D: walk   mouse: turn   wheel: distance   Esc: free the mouse (click to go back)",
	"W A S D: walk   mouse: turn   wheel: height   Esc: free the mouse (click to go back)"]
const HELP_ALL := "   Shift: faster   C: next camera   1-9 or Tab: style"

const SKY := """
shader_type sky;
uniform int style = 0;
uniform float pixels = 90.0;                   // (style 3: how fine)
float hash(vec2 p) {                           // (of whole numbers)
	uvec2 q = uvec2(ivec2(p)) * uvec2(1597334673u, 3812015801u);
	uint n = (q.x ^ q.y) * 1597334673u;
	return float((n ^ (n >> 15u)) * 2246822519u >> 8u) / 16777216.0;
}
float noise(vec2 p) {
	vec2 c = floor(p), f = smoothstep(0.0, 1.0, fract(p));
	return mix(mix(hash(c), hash(c + vec2(1.0, 0.0)), f.x), mix(hash(c + vec2(0.0, 1.0)), hash(c + 1.0), f.x), f.y);
}
float puffs(vec2 p) { return noise(p) * 0.55 + noise(p * 2.1 + 7.0) * 0.3 + noise(p * 4.3 + 3.0) * 0.15; }
vec3 drawn(vec3 d) {                           // (style 6: paper, a blue wash, clouds left white with a pen line)
	float up = max(d.y, 0.0);
	vec2 p = d.xz / (up + 0.28) * 1.9;
	p += (vec2(noise(p * 6.0), noise(p * 6.0 + 30.0)) - 0.5) * 0.07;
	float wash = noise(p * 1.7 + 50.0) * 0.6 + noise(p * 5.0) * 0.4;
	vec3 paper = vec3(0.97, 0.945, 0.88);
	vec3 c = mix(paper, vec3(0.56, 0.75, 0.87), smoothstep(0.0, 0.45, up) * (0.72 + 0.45 * wash));
	float a = puffs(p * 0.9), on = smoothstep(0.05, 0.16, up);
	float cloud = smoothstep(0.555, 0.565, a) * on;
	c = mix(c, paper * 1.01, cloud);
	c = mix(c, vec3(0.80, 0.84, 0.90), cloud * smoothstep(0.69, 0.60, a) * smoothstep(0.45, 0.6, noise(p * 2.3 + 8.0)) * 0.7);
	vec2 slope = vec2(puffs((p + vec2(0.02, 0.0)) * 0.9), puffs((p + vec2(0.0, 0.02)) * 0.9)) - a;      // (keeps the line equally wide)
	float pen = (1.0 - smoothstep(0.004, 0.011, abs(a - 0.56) / max(length(slope) / 0.02, 0.12))) * smoothstep(0.28, 0.45, noise(p * 3.1 + 70.0));
	c = mix(c, vec3(0.24, 0.27, 0.40), pen * on * 0.8);
	return c * (0.97 + 0.05 * noise(d.xy * 260.0 + d.z * 170.0));
}
vec3 real(vec3 d) {                            // (style 5: haze, clouds lit by the sun, far wooded hills)
	float up = max(d.y, 0.0), sun = max(dot(d, LIGHT0_DIRECTION), 0.0);
	vec3 c = mix(vec3(0.58, 0.69, 0.78), vec3(0.11, 0.25, 0.52), pow(up, 0.55));
	c += vec3(1.0, 0.78, 0.5) * (pow(sun, 8.0) * 0.16 + pow(sun, 90.0) * 0.5 + smoothstep(0.9993, 0.9997, sun) * 25.0);
	if (d.y > 0.0) {
		vec2 p = d.xz / (up + 0.16) * 1.5, s = normalize(LIGHT0_DIRECTION.xz) * 0.16;
		float a = 0.0, b = 0.0, k = 0.5, f = 1.0;
		for (int i = 0; i < 6; i++) {
			a += k * noise(p * f + float(i) * 7.3);
			b += k * noise((p + s) * f + float(i) * 7.3);
			k *= 0.5;
			f *= 2.07;
		}
		float thick = smoothstep(0.50, 0.78, a);
		vec3 cloud = mix(vec3(0.60, 0.65, 0.72), vec3(1.25, 1.18, 1.06), clamp(0.55 + (a - b) * 5.0 - thick * 0.25, 0.0, 1.0));
		c = mix(c, cloud, thick * smoothstep(0.02, 0.22, up) * 0.9);
	}
	float turn = atan(d.z, d.x) * 9.55;                                    // (60 steps around: closes without a seam)
	for (int i = 0; i < 3; i++) {
		float h = 0.085 - 0.028 * float(i), q = float(i) * 40.0 + 100.0;
		float ridge = h * (0.35 + 0.35 * sin(turn / 9.55 * (3.0 + float(i)) + q) + 0.3 * sin(turn / 9.55 * (7.0 + 2.0 * float(i)) + q * 2.0))
				+ 0.010 * noise(vec2(turn * 5.0 + q, q)) + 0.006 * noise(vec2(turn * 16.0 + q, q));
		vec3 hill = mix(vec3(0.46, 0.57, 0.65), vec3(0.17, 0.25, 0.22), float(i) * 0.4 + 0.1);
		c = mix(c, hill, smoothstep(0.002, -0.002, d.y - ridge));
	}
	return mix(c, vec3(0.42, 0.50, 0.50), smoothstep(0.0, -0.25, d.y));
}
void sky() {
	if (style == 5) COLOR = real(EYEDIR);
	else if (style == 6) COLOR = pow(drawn(EYEDIR), vec3(2.2));
	else {
	vec3 d = EYEDIR;
	if (style == 3) d = normalize(floor(d * pixels + 0.5) / pixels);      // (pixels)
	float up = d.y;
	vec3 low = vec3(0.86, 0.90, 0.84), high = vec3(0.36, 0.60, 0.80);
	float t = smoothstep(-0.05, 0.75, up);
	if (style == 2) t = floor(t * 7.0) / 7.0;                         // (sheets of paper)
	if (style == 3) t = floor(t * 7.0 + hash(floor(EYEDIR.xz * pixels)) * 0.35) / 7.0;
	vec3 c = mix(low, high, t);
	if (up > 0.03) {
		vec2 p = d.xz / (up + 0.25) * 2.2;
		float cloud = 0.0;
		if (style == 1) cloud = smoothstep(0.48, 0.78, puffs(p)) * 0.8;
		if (style == 2) cloud = smoothstep(0.56, 0.565, puffs(p * 0.8)) * 0.45 + smoothstep(0.64, 0.645, puffs(p * 0.8)) * 0.4;
		if (style == 3) cloud = step(0.58, puffs(floor(p * pixels * 0.155) / (pixels * 0.155))) * 0.8;
		if (style == 4) cloud = step(0.60, noise(floor(p * 5.0) * 0.37)) * 0.75;
		c = mix(c, vec3(1.0, 0.99, 0.95), cloud * smoothstep(0.03, 0.2, up));
	}
	COLOR = pow(c, vec3(2.2));
	}
}
"""

signal ready_to_show                           # all styles are made

var map: RefCounted
var cam: Camera3D
var blob: Node3D
var style := -1
var styles: Array[Node3D] = []
var done := false
var _sky := ShaderMaterial.new()
var _env: Environment
var _sun: DirectionalLight3D
var _name: Label
var _help: Label
var _bars: Array[HBoxContainer] = []             # cameras, styles
var _buttons: Array[Button] = []
var _others: Button
var _menu: PopupMenu
var _cam_buttons: Array[Button] = []


func _ready() -> void:
	map = Map.new()
	_light()
	cam = Cam.new()
	cam.map = map
	blob = Blob.new()
	blob.setup(map)
	blob.place(-9.0, 1.7, -2.2)                  # (on the path)
	add_child(blob)
	cam.blob = blob
	cam.fov = 60.0
	cam.far = 200.0
	add_child(cam)
	cam.look(Vector3(-25.0, 13.0, 23.0), Vector3(2.0, 0.0, -2.0))
	_ui()
	var makers := [LowPoly, Painted, Layered, PixelArt, Voxel, Pixel3D, Real, PixelFine, Drawn]
	for i in makers.size():
		_name.text = "Making style %d of %d: %s" % [i + 1, NAMES.size(), NAMES[i]]
		await get_tree().process_frame
		await get_tree().process_frame
		var root := Node3D.new()
		root.name = NAMES[i]
		root.visible = false
		add_child(root)
		await makers[i].new().build(root, map)
		Particles.new().build(root, {7: 6, 8: 7}.get(i, LIKE[i]), map)
		await blob.build(root, i)
		if i == 5 or i == 7:
			root.get_node("Mist").visible = false          # (its big dots hide the finer pixels)
		styles.append(root)
	done = true
	for bar in _bars:
		bar.visible = true
	show_style(MAIN[0])
	use_camera(cam.FREE)
	ready_to_show.emit()


func show_style(i: int) -> void:
	if not done:
		return
	style = i
	for k in styles.size():
		styles[k].visible = k == i
	blob.cubes = i == 4
	_real_light(i == REAL)
	for k in MAIN.size():
		_buttons[k].set_pressed_no_signal(MAIN[k] == i)
	_others.text = "Others  ^" if i in MAIN else "%d  %s  ^" % [_place(i) + 1, NAMES[i]]
	_others.set_pressed_no_signal(not i in MAIN)
	_sky.set_shader_parameter("pixels", 220.0 if i == 7 else 90.0)
	_sky.set_shader_parameter("style", LIKE[i])
	get_viewport().msaa_3d = Viewport.MSAA_DISABLED if LIKE[i] == 3 else Viewport.MSAA_2X      # (pixels stay hard)


## Where a style stands in the order of the buttons and the menu
func _place(i: int) -> int:
	return (MAIN + OTHERS).find(i)


func show_place(k: int) -> void:
	show_style((MAIN + OTHERS)[posmod(k, NAMES.size())])


func use_camera(i: int) -> void:
	if not done:
		return
	cam.use(i)
	_cam_buttons[i].button_pressed = true
	_help.text = HELP[i] + HELP_ALL


func _process(_delta: float) -> void:
	if done:
		_name.text = "%d. %s   %d fps" % [_place(style) + 1, NAMES[style], Engine.get_frames_per_second()]


func _unhandled_key_input(event: InputEvent) -> void:
	if not event.pressed or event.echo:
		return
	var key: int = event.physical_keycode
	if key == KEY_TAB:
		show_place(_place(style) + 1)
	elif key == KEY_C:
		use_camera((cam.mode + 1) % CAMERAS.size())
	elif key >= KEY_1 and key <= KEY_9:
		show_place(key - KEY_1)
	elif key >= KEY_KP_1 and key <= KEY_KP_9:
		show_place(key - KEY_KP_1)


## The realistic style has its own light: from the sky, with haze, glow and a film-like range
func _real_light(on: bool) -> void:
	_env.tonemap_mode = Environment.TONE_MAPPER_AGX if on else Environment.TONE_MAPPER_LINEAR
	_env.tonemap_exposure = 1.3 if on else 1.0
	_env.sky.radiance_size = Sky.RADIANCE_SIZE_128 if on else Sky.RADIANCE_SIZE_32
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY if on else Environment.AMBIENT_SOURCE_COLOR
	_env.ambient_light_energy = 1.3 if on else 0.5
	_env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY if on else Environment.REFLECTION_SOURCE_DISABLED
	_env.fog_light_color = Color("a9bcc6") if on else Color("dbe5d8")
	_env.fog_density = 0.5 if on else 0.55
	_env.fog_sun_scatter = 0.25 if on else 0.0
	_env.ssao_enabled = on
	_env.ssao_radius = 0.9
	_env.ssao_intensity = 2.2
	_env.glow_enabled = on
	_env.glow_intensity = 0.35
	_env.adjustment_enabled = on
	_env.adjustment_saturation = 1.15
	_env.adjustment_contrast = 1.06
	_sun.light_color = Color("ffe9c8") if on else Color("fff0d2")
	_sun.light_energy = 3.4 if on else 1.05
	_sun.shadow_opacity = 1.0 if on else 0.8


func _light() -> void:
	_sky.shader = Shader.new()
	_sky.shader.code = SKY
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = Sky.new()
	env.sky.sky_material = _sky
	env.sky.radiance_size = Sky.RADIANCE_SIZE_32
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("b9cbe0")
	env.ambient_light_energy = 0.5
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_DEPTH
	env.fog_light_color = Color("dbe5d8")
	env.fog_depth_begin = 18.0
	env.fog_depth_end = 110.0
	env.fog_density = 0.55
	env.fog_sky_affect = 0.0
	_env = env
	var world := WorldEnvironment.new()
	world.environment = env
	add_child(world)
	var sun := DirectionalLight3D.new()
	sun.light_color = Color("fff0d2")
	sun.light_energy = 1.05
	sun.rotation_degrees = Vector3(-48.0, -75.0, 0.0)
	sun.shadow_enabled = true
	sun.shadow_opacity = 0.8
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	sun.directional_shadow_max_distance = 75.0
	add_child(sun)
	_sun = sun


func _ui() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var top := PanelContainer.new()
	top.position = Vector2(10, 10)
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(top)
	_name = Label.new()
	top.add_child(_name)
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE, Control.PRESET_MODE_MINSIZE, 8)
	box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(box)
	var help := Label.new()
	_help = help
	help.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	help.add_theme_font_size_override("font_size", 12)
	help.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.7))
	help.add_theme_constant_override("outline_size", 4)
	box.add_child(help)
	for k in 2:
		var bar := HBoxContainer.new()
		bar.alignment = BoxContainer.ALIGNMENT_CENTER
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bar.visible = false
		box.add_child(bar)
		_bars.append(bar)
	var cams := ButtonGroup.new()
	for i in CAMERAS.size():
		var b := _button(_bars[0], CAMERAS[i], use_camera.bind(i))
		b.toggle_mode = true
		b.button_group = cams
		_cam_buttons.append(b)
	for k in MAIN.size():
		var b := _button(_bars[1], "%d  %s" % [k + 1, NAMES[MAIN[k]]], show_style.bind(MAIN[k]))
		b.toggle_mode = true
		_buttons.append(b)
	_others = _button(_bars[1], "Others  ^", _open_others)
	_others.toggle_mode = true
	_menu = PopupMenu.new()
	_others.add_child(_menu)
	for k in OTHERS.size():
		_menu.add_item("%d  %s" % [MAIN.size() + k + 1, NAMES[OTHERS[k]]], OTHERS[k])
	_menu.id_pressed.connect(show_style)
	_menu.popup_hide.connect(func() -> void: _others.set_pressed_no_signal(not style in MAIN))
	_button(_bars[1], "Next style  >", func() -> void: show_place(_place(style) + 1))


## Above its button, so the click that opens it can't choose something
func _open_others() -> void:
	var size := Vector2i(_menu.get_contents_minimum_size())
	_menu.popup(Rect2i(Vector2i(_others.get_screen_position()) - Vector2i(0, size.y + 4), size))


func _button(bar: HBoxContainer, text: String, act: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE            # (the keys stay with the camera)
	b.pressed.connect(act)
	bar.add_child(b)
	return b
