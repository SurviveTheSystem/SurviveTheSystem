class_name EvoBlocksGpu
## Water, elements and plants of the planet in blocks (EvoBlocks), on the graphics card (the main
## RenderingDevice: what it writes is drawn without coming back). Everything is a move of whole
## units from one place to another: the four elements are conserved exactly.
##
## Where matter is: blocks, the air (one store for the planet), dead matter (per column), plants
## (at most one per column), and the player's bag (what the edits hand over).
##   water    falls, spreads, soaks into the ground, drips out, dries up and rains; it carries
##            what is dissolved in it. It isn't pushed up: a U-shaped tunnel doesn't fill evenly
##   dead     rots, faster when wet: carbon and water to the air, nitrogen and mineral to the ground
##   plants   EvoMatter's formulas on their one mix; genes: the mix, adult size, slenderness,
##            root depth, seed size

const SLOT := 24                               # numbers per plant
const EDITS := 64
const AIR := [3000000, 500000, 200000, 0]      # carbon, water, nitrogen, mineral at the start
const OXY_START := 300000                      # (little: life makes the rest) one oxygen per carbon that leaves the air
const OXY_FULL := 2300000                      # 100 %: a healthy planet
const STATS := ["plants", "body_c", "body", "height", "active", "c", "w", "n", "m", "tallest"]
enum { UPRIGHT, SIDE, COLUMNS, LIFE, SETTLE, EDIT, CLEAR, SOW }

var rd: RenderingDevice
var world: RefCounted
var error := ""
var tick := 1                                  # goes up at every batch of work
var steps := 0
var life := false                              # plants live
var strong := true                             # rule: the taller, the stronger its matter must be
var air := PackedInt32Array()                  # as last read (0..3: units; 8..: STATS; 18: births, 19: deaths, 20: dead carbon, 21: dead matter)

var _shader: RID
var _pipe: RID
var _set: RID
var _buf := {}
var _asked := {}                               # reads on their way
var _edits: Array = []                         # [numbers, what to call with the answer]
var _kinds := 4                                # amounts per edit (EvoPlanetRulesGpu: 8)
var rounds := 1                                # of water per step
var _flag := 0.0                               # one more number for the shader


func _init(w: RefCounted, bytes: PackedByteArray, mm: RID) -> void:
	world = w
	rd = RenderingServer.get_rendering_device()
	if rd == null:
		error = "This needs the Forward+ renderer."
		return
	var src := RDShaderSource.new()
	src.source_compute = _code()
	var spirv := rd.shader_compile_spirv_from_source(src)
	if spirv.compile_error_compute != "":
		error = spirv.compile_error_compute
		return
	_shader = rd.shader_create_from_spirv(spirv)
	_pipe = rd.compute_pipeline_create(_shader)
	_buf.drawn = RenderingServer.multimesh_get_buffer_rd_rid(mm)
	var list: Array[RDUniform] = []
	for k in _buffers(w, bytes):
		var u := RDUniform.new()
		u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		u.binding = list.size()
		u.add_id(_buf[k])
		list.append(u)
	_set = rd.uniform_set_create(list, _shader, 0)


func _code() -> String:
	return CODE


## Makes them; their names, in the shader's order.
func _buffers(w: RefCounted, bytes: PackedByteArray) -> Array:
	var cols: int = w.n * w.n
	_buf.blocks = rd.storage_buffer_create(bytes.size(), bytes)
	_make("changed", w.cubes.size() * 4)
	var a := PackedInt32Array(AIR)
	a.resize(32)
	_buf.air = rd.storage_buffer_create(128, a.to_byte_array())
	_make("ground", cols * 24)
	_make("plants", cols * SLOT * 4)
	_make("shape", cols * 16)
	_make("edits", EDITS * 32)
	air = a
	return ["blocks", "changed", "air", "ground", "plants", "shape", "edits", "drawn"]


func _make(k: String, bytes: int) -> void:
	var zero := PackedByteArray()
	zero.resize(bytes)
	_buf[k] = rd.storage_buffer_create(bytes, zero)


func free_all() -> void:
	if rd == null:
		return
	if _buf.has("air"):                            # (waits for the answers on their way: after the end they would crash it)
		rd.buffer_get_data(_buf.air)
	if _set.is_valid() and rd.uniform_set_is_valid(_set):
		rd.free_rid(_set)
	for k in _buf:
		if k != "drawn":
			rd.free_rid(_buf[k])
	_buf.clear()
	if _shader.is_valid():
		rd.free_rid(_shader)                       # (its pipeline goes with it)


# --- Work -----------------------------------------------------------------------------------

func _go(cl: int, op: int, a := 0, b := 0, part := 0.0) -> void:
	var pc := StreamPeerBuffer.new()
	for v in [op, world.n, world.high, world.cubes_n, tick, a, b, int(strong)]:
		pc.put_32(v)
	for v in [world.size, part, _flag, heat_()]:
		pc.put_float(v)
	rd.compute_list_set_push_constant(cl, pc.data_array, 48)
	var g: int = world.n / 8
	match op:
		UPRIGHT: rd.compute_list_dispatch(cl, g, g, world.high / 2)
		SIDE: rd.compute_list_dispatch(cl, g / 2, g, world.high)
		16, 20, 24: rd.compute_list_dispatch(cl, ceili(g / 4.0), ceili(g / 4.0), 1)
		EDIT, CLEAR, 9, 23: rd.compute_list_dispatch(cl, 1, 1, 1)
		_: rd.compute_list_dispatch(cl, g, g, 1)
	rd.compute_list_add_barrier(cl)


## Another planet's own rules, once per step (EvoPlanetRulesGpu).
func _step_more(_cl: int) -> void:
	pass


func heat_() -> float:
	return 0.0


func _begin() -> int:
	tick += 1
	var cl := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(cl, _pipe)
	rd.compute_list_bind_uniform_set(cl, _set, 0)
	return cl


## `count` steps of the world, and the edits that wait. kill: every plant dies at the first one.
func run(count: int, kill := false) -> void:
	var now: Array = _edits.slice(0, EDITS)
	_edits = _edits.slice(EDITS)
	if not now.is_empty():
		var a := PackedInt32Array()
		for e in now:
			a.append_array(e[0])
		rd.buffer_update(_buf.edits, 0, a.size() * 4, a.to_byte_array())
	if count == 0 and now.is_empty() and not kill:
		return
	var cl := _begin()
	if not now.is_empty():
		_go(cl, EDIT, now.size())
	for k in count:
		if k > 0:
			tick += 1
		for again in rounds:
			_go(cl, UPRIGHT, 0, 0, again)
			_go(cl, UPRIGHT, 1, 0, again)
			for q in 4:
				_go(cl, SIDE, q / 2, q % 2, again)
		_go(cl, COLUMNS)
		_step_more(cl)
		if life:
			_go(cl, LIFE, int(kill and k == 0))
			_go(cl, SETTLE, 0)
	steps += count
	_go(cl, CLEAR)
	_go(cl, SETTLE, 1)                             # (counts them, and what is drawn)
	rd.compute_list_end()
	if not now.is_empty():
		rd.buffer_get_data_async(_buf.edits, func(d: PackedByteArray):
			var out := d.to_int32_array()
			var w := 4 + _kinds
			for k in now.size():
				now[k][1].call(out.slice(k * w, k * w + w)), 0, now.size() * (4 + _kinds) * 4)


## Seeds on this part of the columns; their matter comes from the air and the ground.
func sow(part: float) -> void:
	var cl := _begin()
	_go(cl, COLUMNS, 1)                            # (every column: where its ground is)
	_go(cl, SOW, 0, 0, part)
	_go(cl, SETTLE, 0)
	_go(cl, CLEAR)
	_go(cl, SETTLE, 1)
	rd.compute_list_end()
	life = true


## Asks for a block to be taken out (then: called with its four amounts, all 0 if there was none).
func dig(p: Vector3i, then: Callable) -> void:
	_edit([1, p.x, p.y, p.z], then)


## Asks for a block to be put (then: called with what couldn't be put: all 0 if it is done).
func add(p: Vector3i, u: PackedInt32Array, then: Callable) -> void:
	_edit([2, p.x, p.y, p.z] + Array(u), then)


## Asks for the water of an open block, with what is in it (then: called with its four amounts).
func scoop(p: Vector3i, then: Callable) -> void:
	_edit([4, p.x, p.y, p.z], then)


## Asks for water to be poured there, and above when it is full (then: called with what had no room).
func pour(p: Vector3i, u: PackedInt32Array, then: Callable) -> void:
	_edit([5, p.x, p.y, p.z] + Array(u), then)


## Asks for the plant of a column to be cut (then: called with its four amounts).
func cut(col: int, then: Callable) -> void:
	_edit([3, col, 0, 0], then)


func _edit(a: Array, then: Callable) -> void:
	a.resize(4 + _kinds)
	_edits.append([PackedInt32Array(a.map(func(v): return v if v != null else 0)), func(r: PackedInt32Array):
		if then.is_valid():
			then.call(r.slice(4))])


# --- Reading back ---------------------------------------------------------------------------

## Reads a buffer without waiting; nothing if the last such read isn't back.
func ask(k: String, then: Callable) -> void:
	if _asked.has(k):
		return
	_asked[k] = true
	rd.buffer_get_data_async(_buf[k], func(d: PackedByteArray):
		_asked.erase(k)
		if then.is_valid():                          # (the screen may be closed by now)
			then.call(d))


func ask_cube(i: int, then: Callable) -> void:
	rd.buffer_get_data_async(_buf.blocks, func(d: PackedByteArray):
		if then.is_valid():
			then.call(d.to_int32_array()), i * 16384, 16384)


## Waits for it (for the tests).
func read(k: String) -> PackedByteArray:
	return rd.buffer_get_data(_buf[k])


func oxygen() -> float:
	return float(OXY_START + AIR[0] - air[0]) / OXY_FULL


## Everything there is, per element, without the bag. (Slow: for the tests.)
func totals() -> PackedInt64Array:
	var out := PackedInt64Array([0, 0, 0, 0])
	var b := read("blocks").to_int32_array()
	for v in b:
		if v != 0:
			out[0] += v & 255
			out[1] += v >> 8 & 255
			out[2] += v >> 16 & 255
			out[3] += v >> 24 & 255
	var a := read("air").to_int32_array()
	var g := read("ground").to_int32_array()
	var p := read("plants").to_int32_array()
	for e in 4:
		out[e] += a[e]
		for c in g.size() / 6:
			out[e] += g[c * 6 + e] + (p[c * SLOT + 4 + e] if p[c * SLOT] != 0 else 0)
	return out


const CODE := """
#version 450
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
layout(push_constant, std430) uniform P { int op, n, high, cn, tick, a, b, strong; float size, part, f2, f3; } p;
layout(set = 0, binding = 0, std430) coherent buffer B0 { uint blk[]; };
layout(set = 0, binding = 1, std430) buffer B1 { int changed[]; };
layout(set = 0, binding = 2, std430) coherent buffer B2 { int air[]; };
layout(set = 0, binding = 3, std430) coherent buffer B3 { int ground[]; };   // per column: dead matter x 4, ground block, water on it
layout(set = 0, binding = 4, std430) coherent buffer B4 { int pl[]; };
layout(set = 0, binding = 5, std430) buffer B5 { vec4 shape[]; };            // top (m), crown radius (m), shade, foot (m)
layout(set = 0, binding = 6, std430) buffer B6 { int ed[]; };
layout(set = 0, binding = 7, std430) buffer B7 { float mm[]; };

const int FULL = 100;
const int S = 24;                             // a plant: 0 state (0 none, 1 lives, 2 new, 3 gone), 1 ground block, 2 age,
                                              // 4 elements x 4, 8 energy, 9 mix x 4, 13 adult (units), 14 slender, 15 roots (m), 16 seed (units), 17 kin colour
const ivec3 AROUND[6] = ivec3[](ivec3(1,0,0), ivec3(-1,0,0), ivec3(0,1,0), ivec3(0,-1,0), ivec3(0,0,1), ivec3(0,0,-1));

uint seed;
float rnd() {
	seed = seed * 747796405u + 2891336453u;
	uint w = ((seed >> ((seed >> 28) + 4u)) ^ seed) * 277803737u;
	return float((w >> 22) ^ w) / 4294967296.0;
}
void start(uint a, uint b) { seed = a * 1973u ^ (uint(p.tick) * 9277u + b * 26699u); rnd(); seed ^= a; rnd(); }
int some(float v) { return int(floor(v + rnd())); }          // a whole number, v on average

ivec4 un(uint b) { return ivec4(b & 255u, b >> 8 & 255u, b >> 16 & 255u, b >> 24); }
uint pk(ivec4 u) { return uint(u.x) | uint(u.y) << 8 | uint(u.z) << 16 | uint(u.w) << 24; }
int sum(ivec4 u) { return u.x + u.y + u.z + u.w; }
bool solid(ivec4 u) { return u.x + u.z + u.w >= 30; }
int cap(ivec4 u) { return FULL - u.x - u.z - u.w; }           // the most water it can hold
int hold(ivec4 u) { return int(float(cap(u)) * (u.x > 5 ? 0.6 : 0.25)); }   // and against its weight: more with old plants in it
int cube(ivec3 c) { return (c.x >> 4) + p.cn * ((c.z >> 4) + p.cn * (c.y >> 4)); }
int at(ivec3 c) { return cube(c) * 4096 + (c.x & 15) + 16 * ((c.z & 15) + 16 * (c.y & 15)); }
int look(ivec4 u) { return solid(u) ? 100 + u.y / 12 + 10 * (u.x / 16) : (u.y < 6 ? 0 : 1 + u.y / 10); }
void put(ivec3 c, int i, ivec4 was, ivec4 now) {
	blk[i] = pk(now);
	if (look(was) != look(now)) changed[cube(c)] = p.tick;
}

// Moves t water from A to B, with its part of what is in it.
void carry(inout ivec4 A, inout ivec4 B, int t) {
	float f = float(t) / float(max(A.y, 1));
	A.y -= t; B.y += t;
	for (int k = 0; k < 4; k++) {
		if (k == 1 || A[k] == 0) continue;
		int q = min(min(A[k], some(float(A[k]) * f)), FULL - sum(B));
		A[k] -= q; B[k] += q;
	}
}

void upright() {
	ivec3 lo = ivec3(gl_GlobalInvocationID.x, gl_GlobalInvocationID.z * 2 + p.a, gl_GlobalInvocationID.y);
	ivec3 hi = lo + ivec3(0, 1, 0);
	if (hi.y >= p.high) return;
	int ia = at(hi), ib = at(lo);
	uint va = blk[ia];
	if (va == 0u) return;
	uint vb = blk[ib];
	ivec4 A = un(va), B = un(vb);
	if (A.w >= 95 && B.w >= 95) return;
	start(uint(ia), 1u);
	ivec4 A0 = A, B0 = B;
	bool sa = solid(A), sb = solid(B);
	int room = FULL - sum(B);
	if (!sa) {
		if (A.y == 0) {                                 // dry dust falls
			for (int k = 0; k < 4; k++) { int q = min(A[k], FULL - sum(B)); A[k] -= q; B[k] += q; }
		} else {
			carry(A, B, min(A.y, sb ? min(room, 3) : room));
			if (sb && A.y > 10 && B.z > 0 && rnd() < 0.0002 * float(B.z) && sum(A) < FULL) { B.z--; A.z++; }
		}
	} else if (sb) {
		int t = A.y > hold(A) ? min(min(A.y - hold(A), room), 2) : 0;
		if (t > 0) {
			A.y -= t; B.y += t;
			if (A.z > 0 && sum(B) < FULL && rnd() < 0.0005 * float(A.z)) { A.z--; B.z++; }
		} else if (B.y > A.y + 3 && sum(A) < FULL && rnd() < 0.03) { B.y--; A.y++; }
		if (B.w >= 95 && A.y > 2 && sum(A) < FULL && rnd() < 2e-6) { B.w--; A.w++; }     // rock wears
	} else if (A.y > hold(A) && room > 0) { A.y--; B.y++; }
	if (A != A0) put(hi, ia, A0, A);
	if (B != B0) put(lo, ib, B0, B);
}

void side() {
	ivec3 c = ivec3(gl_GlobalInvocationID.x * 2 + p.b, gl_GlobalInvocationID.z, gl_GlobalInvocationID.y);
	ivec3 d = c + ivec3(1, 0, 0);
	if (p.a == 1) { c = c.zyx; d = d.zyx; }
	d.x &= p.n - 1; d.z &= p.n - 1;
	int ia = at(c), ib = at(d);
	uint va = blk[ia], vb = blk[ib];
	if (va == vb) return;
	ivec4 A = un(va), B = un(vb);
	if (A.w >= 95 && B.w >= 95) return;
	ivec4 A0 = A, B0 = B;
	bool sa = solid(A), sb = solid(B);
	start(uint(ia), 2u + uint(p.a));
	if (!sa && !sb) {
		int t = (A.y - B.y) / 2;
		if (t > 0) carry(A, B, min(t, FULL - sum(B)));
		else if (t < 0) carry(B, A, min(-t, FULL - sum(A)));
	} else if (sa && sb) {
		if (abs(A.y - B.y) > 10 && rnd() < 0.1) {
			if (A.y > B.y && sum(B) < FULL) { A.y--; B.y++; }
			else if (B.y > A.y && sum(A) < FULL) { B.y--; A.y++; }
		}
	} else if (rnd() < 0.2) {
		if (sb) { ivec4 t = A; A = B; B = t; }                // A: the ground, B: open
		if (B.y > 0 && sum(A) < FULL && A.y < cap(A) - 2) carry(B, A, 1);
		else if (A.y >= cap(A) - 2 && A.y > max(B.y, 2) && sum(B) < FULL) { A.y--; B.y++; }     // a spring
		if (sb) { ivec4 t = A; A = B; B = t; }
	}
	if (A != A0) put(c, ia, A0, A);
	if (B != B0) put(d, ib, B0, B);
}

int from_air(int e, int t) {
	if (t <= 0) return 0;
	int had = atomicAdd(air[e], -t);
	if (had >= t) return t;
	atomicAdd(air[e], t);
	return 0;
}

// Rain, drying up, rotting: a quarter of the columns at each step.
void columns() {
	ivec2 c = ivec2(gl_GlobalInvocationID.xy);
	int col = c.x + p.n * c.y;
	if (p.a == 0 && ((c.x + 2 * c.y + p.tick) & 3) != 0) return;
	start(uint(col), 5u);
	int y = p.high - 1;
	while (y > 0 && blk[at(ivec3(c.x, y, c.y))] == 0u) y--;
	int g = y;
	while (g > 0 && !solid(un(blk[at(ivec3(c.x, g, c.y))]))) g--;
	int o = col * 6;
	ground[o + 4] = g;
	ground[o + 5] = g < p.high - 1 ? un(blk[at(ivec3(c.x, g + 1, c.y))]).y : 0;
	if (p.a == 1) return;
	ivec3 q = ivec3(c.x, y, c.y);
	int i = at(q);
	ivec4 T = un(blk[i]), T0 = T;
	// Drying: open water fast, the ground by how wet it is
	float dry = solid(T) ? 0.25 * float(T.y) / float(max(cap(T), 10)) : (T.y > 0 ? 1.0 : 0.0);
	int e = min(some(dry), T.y);
	if (e > 0) {
		T.y -= e; atomicAdd(air[1], e);
		if (!solid(T) && T.z > 0 && rnd() < 0.05) { T.z--; atomicAdd(air[2], 1); }       // the sea gives some back
	}
	if (solid(T) && T.w > 20 && T.w < 95 && T.z > 0 && T.x > 12 && rnd() < 0.0005 * float(T.x - 12) * float(T.y) / 20.0) { T.x--; atomicAdd(air[0], 1); }
	if (T != T0) put(q, i, T0, T);
	// Rain: in showers that wander, more on high ground
	vec2 w = vec2(c) * 6.2831853 / float(p.n);
	float t = float(p.tick) * 0.004;
	float cloud = max(0.0, sin(w.x * 2.0 + t) + sin(w.y * 3.0 - t * 1.3) + sin(w.x + w.y * 2.0 + t * 0.7) - 0.6);
	float rain = float(max(air[1], 0)) * 0.012 / float(p.n * p.n) * 4.0 * cloud * (0.4 + 2.0 * float(g) / float(p.high));
	int r = from_air(1, min(some(rain), 20));
	if (r > 0) {
		ivec3 k = solid(T) ? q + ivec3(0, 1, 0) : q;
		int ik = at(k);
		ivec4 K = k.y < p.high ? un(blk[ik]) : ivec4(FULL), K0 = K;
		int in_ = min(r, FULL - sum(K));
		K.y += in_;
		if (in_ < r) atomicAdd(air[1], r - in_);
		if (in_ > 0) {
			if (sum(K) < FULL && rnd() < float(max(air[2], 0)) * 4e-7) K.z += from_air(2, 1);
			put(k, ik, K0, K);
		}
	}
	// Rotting
	ivec4 L = ivec4(ground[o], ground[o + 1], ground[o + 2], ground[o + 3]);
	if (sum(L) == 0) return;
	ivec3 gc = ivec3(c.x, g, c.y);
	int ig = at(gc);
	ivec4 G = un(blk[ig]), G0 = G;
	float wet = clamp(float(G.y) / float(max(cap(G), 10)), 0.0, 1.0);
	float rate = 0.025 * (0.15 + wet);
	int qc = min(some(float(L.x) * rate), L.x), qw = min(some(float(L.y) * rate * 2.0), L.y);
	int into = min(some(float(qc) * 0.15), max(FULL - sum(G), 0));
	L.x -= qc; L.y -= qw;
	G.x += into;
	atomicAdd(air[0], qc - into); atomicAdd(air[1], qw);
	for (int k = 2; k < 4; k++) {
		int v = min(some(float(L[k]) * rate), L[k]);
		int out_ = clamp(v - (FULL - sum(G)), 0, G.y);        // (soaked ground: it takes the place of water)
		G.y -= out_; atomicAdd(air[1], out_);
		v = min(v, max(FULL - sum(G), 0));
		L[k] -= v; G[k] += v;
	}
	for (int k = 0; k < 4; k++) ground[o + k] = L[k];
	if (G != G0) put(gc, ig, G0, G);
}

float pf(int s, int k) { return intBitsToFloat(pl[s * S + k]); }
void sf(int s, int k, float v) { pl[s * S + k] = floatBitsToInt(v); }
float M3() { return p.size * p.size * p.size / float(FULL); }                     // m3 per unit

// A plant's height, crown radius (m) from what is built.
vec2 body(float B, vec4 mix_, float slender) {
	float v = pow(B * M3(), 1.0 / 3.0);
	float h = 3.0 * v * slender;
	if (p.strong == 1) {                                    // strong = dry structure; the taller, the stronger it must be
		float st = 10.0 * (mix_.x + mix_.w) * (1.0 - mix_.z) * (1.0 - mix_.z);
		h = min(h, 0.3 * st * st);
	}
	return vec2(h, min(v / sqrt(slender), 4.0));
}
float active_(vec4 m) { return min(25.0 * m.x * m.y * m.z, 1.0); }

// Up to `want` units of element e from a block of the ground; 0 if there is none to spare.
int from_ground(int i, int e, int want) {
	for (int k = 0; k < 4; k++) {
		uint old = blk[i];
		ivec4 u = un(old);
		if (!solid(u)) return 0;
		int have = e == 1 ? u.y - cap(u) / 10 : min(u[e], u.x + u.z + u.w - 50);
		if (e == 3 && u.w >= 95) have = rnd() < 0.05 ? 1 : 0;
		int t = min(want, have);
		if (t <= 0) return 0;
		u[e] -= t;
		if (atomicCompSwap(blk[i], old, pk(u)) == old) return t;
	}
	return 0;
}

void to_dead(int col, ivec4 v) { for (int k = 0; k < 4; k++) if (v[k] != 0) atomicAdd(ground[col * 6 + k], v[k]); }

void life() {
	ivec2 c = ivec2(gl_GlobalInvocationID.xy);
	int s = c.x + p.n * c.y, o = s * S;
	if (pl[o] != 1) return;
	start(uint(s), 6u);
	ivec4 E = ivec4(pl[o + 4], pl[o + 5], pl[o + 6], pl[o + 7]);
	vec4 m = vec4(pf(s, 9), pf(s, 10), pf(s, 11), pf(s, 12));
	float energy = pf(s, 8), adult = pf(s, 13), slender = pf(s, 14), roots = pf(s, 15), seed_ = pf(s, 16);
	int g = ground[s * 6 + 4];
	int age = pl[o + 2] + 1;
	vec4 parts = vec4(E) / max(m, vec4(1e-4));
	float B = min(min(parts.x, parts.y), min(parts.z, parts.w));
	bool dies = g != pl[o + 1] || p.a == 1 || (age > 1000 && rnd() < 0.002);
	if (!dies) {
		vec2 hr = body(B, m, slender);
		float act = active_(m), foot = float(g + 1) * p.size, top = foot + hr.x;
		// Light: what stands higher and over it takes its part
		float over = 0.0;
		int R = int(ceil((hr.y + 4.0) / p.size));
		R = min(R, 6);
		for (int z = -R; z <= R; z++) for (int x = -R; x <= R; x++) {
			if (x == 0 && z == 0) continue;
			ivec2 q = (c + ivec2(x, z)) & (p.n - 1);
			vec4 t = shape[q.x + p.n * q.y];
			if (t.y <= 0.0 || t.x < foot) continue;
			float d = length(vec2(x, z)) * p.size;
			float r = min(t.y, hr.y);
			float lap = clamp((t.y + hr.y - d) / (2.0 * r), 0.0, 1.0) * min(1.0, t.y * t.y / (hr.y * hr.y));
			over += lap * t.z * smoothstep(-0.2, 0.2, (t.x - top) / max(hr.x, 0.1));
		}
		float area = 3.1416 * hr.y * hr.y;
		float light = ground[s * 6 + 5] > 75 ? 0.0 : exp(-2.5 * over);
		// Water: drunk and breathed out; without it, no light is used
		int far = max(int(ceil(hr.y / p.size)), 1), deep = max(int(roots / p.size), 1);
		int goal = int(min(B * 1.06 + 3.0, adult * 1.15 + seed_));
		ivec4 want = max(ivec4(ceil(m * float(goal))) - E, ivec4(0));
		float need = area * act * light * 0.04;
		int thirst = some(need), drunk = 0;
		float work = 0.0, purse = energy - 0.1 * B - 0.5;           // (never spends what keeps it alive)
		for (int k = 0; k < 6; k++) {
			ivec3 q = ivec3((c.x + int(floor((rnd() * 2.0 - 1.0) * float(far) + 0.5))) & (p.n - 1), max(g - int(rnd() * float(deep)), 1),
					(c.y + int(floor((rnd() * 2.0 - 1.0) * float(far) + 0.5))) & (p.n - 1));
			int i = at(q);
			float dist = float(g - q.y) * p.size;
			if (drunk < thirst) drunk += from_ground(i, 1, min(thirst - drunk, 6));
			for (int e = 1; e < 4; e++) if (want[e] > 0 && purse - work > 3.0 * (0.8 + 0.1 * dist)) {
				int t = from_ground(i, e, min(want[e], 3));
				E[e] += t; want[e] -= t;
				work += float(t) * (e == 1 ? 0.05 : 0.8 + 0.1 * dist);
			}
		}
		atomicAdd(air[1], drunk);
		float fed = thirst == 0 ? 1.0 : float(drunk) / float(thirst);
		float got = 0.7 / (M3() * float(FULL)) * area * act * light * fed;
		if (purse - work > 1.0 && want.x > 0) {
			int t = from_air(0, min(min(want.x, int((purse - work) / 0.8)), some(area * act * light * 3.0 / (M3() * float(FULL)) * min(float(max(air[0], 0)) / 2e6, 1.5))));
			E.x += t; work += float(t) * 0.8;
		}
		energy = min(energy + got - work - B * (0.001 + 0.003 * act) - 0.002 * roots * sqrt(B), B * 1.5 + 10.0);
		// It wears out a little
		ivec4 worn;
		for (int k = 0; k < 4; k++) worn[k] = min(some(float(E[k]) * 0.0006 * (0.5 + act)), E[k]);
		E -= worn;
		atomicAdd(air[0], worn.x); atomicAdd(air[1], worn.y);
		to_dead(s, ivec4(0, 0, worn.z, worn.w));
		dies = energy < 0.0;
		// A seed
		if (!dies && B >= adult && energy > seed_ * 1.2) {
			ivec4 child = min(ivec4(ceil(m * seed_)), E);
			E -= child;
			energy -= seed_ * 0.8;
			float a = rnd() * 6.2831853, r = rnd() < 0.05 ? 40.0 * rnd() : hr.y + (hr.x * 1.5 + 2.0) * rnd();
			ivec2 q = (c + ivec2(round(vec2(cos(a), sin(a)) * r / p.size))) & (p.n - 1);
			int to = q.x + p.n * q.y, ot = to * S;
			bool ok = ground[to * 6 + 5] < 20 && ground[to * 6 + 4] > 0 && atomicCompSwap(pl[ot], 0, 2) == 0;
			if (ok) {
				for (int k = 0; k < 4; k++) pl[ot + 4 + k] = child[k];
				vec4 n = m;
				if (rnd() < 0.3) { int k = int(rnd() * 4.0) & 3; n[k] += (rnd() - rnd()) * 0.08; n = max(n, vec4(0.005)); n /= n.x + n.y + n.z + n.w; }
				for (int k = 0; k < 4; k++) sf(to, 9 + k, n[k]);
				sf(to, 8, seed_ * 0.6);
				float ad = clamp(adult * (rnd() < 0.3 ? exp((rnd() - rnd()) * 0.3) : 1.0), 10.0, 3000.0);
				sf(to, 13, ad);
				sf(to, 14, clamp(slender * (rnd() < 0.3 ? exp((rnd() - rnd()) * 0.2) : 1.0), 0.4, 3.0));
				sf(to, 15, clamp(roots * (rnd() < 0.3 ? exp((rnd() - rnd()) * 0.2) : 1.0), 0.5, 8.0));
				sf(to, 16, clamp(seed_ * (rnd() < 0.3 ? exp((rnd() - rnd()) * 0.2) : 1.0), 5.0, min(ad * 0.6, 120.0)));
				sf(to, 17, fract(pf(s, 17) + (rnd() - rnd()) * 0.01));
				pl[ot + 1] = ground[to * 6 + 4];
				pl[ot + 2] = 0;
				atomicAdd(air[18], 1);
			} else to_dead(to, child);
		}
	}
	if (dies) {
		to_dead(s, E);
		pl[o] = 3;
		atomicAdd(air[19], 1);
		return;
	}
	for (int k = 0; k < 4; k++) pl[o + 4 + k] = E[k];
	pl[o + 2] = age;
	sf(s, 8, energy);
}

vec3 hue(float h) { return clamp(abs(fract(h + vec3(0.0, 0.667, 0.333)) * 6.0 - 3.0) - 1.0, 0.0, 1.0); }

// New ones start, gone ones leave their place; with a = 1: counted, and written for drawing.
void settle() {
	ivec2 c = ivec2(gl_GlobalInvocationID.xy);
	int s = c.x + p.n * c.y, o = s * S;
	if (pl[o] == 2) pl[o] = 1;
	if (pl[o] == 3) pl[o] = 0;
	bool here = pl[o] == 1;
	vec2 hr = vec2(0.0);
	vec4 m = vec4(0.0);
	float foot = 0.0;
	if (here) {
		m = vec4(pf(s, 9), pf(s, 10), pf(s, 11), pf(s, 12));
		vec4 parts = vec4(pl[o + 4], pl[o + 5], pl[o + 6], pl[o + 7]) / max(m, vec4(1e-4));
		hr = body(min(min(parts.x, parts.y), min(parts.z, parts.w)), m, pf(s, 14));
		foot = float(pl[o + 1] + 1) * p.size;
	}
	shape[s] = here ? vec4(foot + hr.x, hr.y, 0.4 + 0.6 * active_(m), foot) : vec4(0.0);
	if (p.a == 0) return;
	if (here) {
		atomicAdd(air[8], 1);
		atomicAdd(air[9], pl[o + 4]);
		atomicAdd(air[10], pl[o + 4] + pl[o + 5] + pl[o + 6] + pl[o + 7]);
		atomicAdd(air[11], int(hr.x * 100.0));
		atomicAdd(air[12], int(active_(m) * 1000.0));
		for (int k = 0; k < 4; k++) atomicAdd(air[13 + k], int(m[k] * 1000.0));
		atomicMax(air[17], int(hr.x * 100.0));
	}
	atomicAdd(air[20], ground[s * 6]);
	atomicAdd(air[21], ground[s * 6] + ground[s * 6 + 1] + ground[s * 6 + 2] + ground[s * 6 + 3]);
	int d = s * 16;
	for (int k = 0; k < 16; k++) mm[d + k] = 0.0;
	mm[d + 3] = (float(c.x) + 0.5) * p.size;
	mm[d + 7] = foot;
	mm[d + 11] = (float(c.y) + 0.5) * p.size;
	if (here) {
		mm[d] = max(hr.y * 2.0, 0.08); mm[d + 5] = max(hr.x, 0.06); mm[d + 10] = max(hr.y * 2.0, 0.08);
		vec3 col = mix(vec3(0.42, 0.33, 0.16), vec3(0.22, 0.55, 0.13), clamp(active_(m) * 1.3, 0.0, 1.0));
		col = mix(col, hue(pf(s, 17)) * 0.6, 0.22);
		mm[d + 12] = col.x; mm[d + 13] = col.y; mm[d + 14] = col.z; mm[d + 15] = 1.0;
	}
}

void sow() {
	ivec2 c = ivec2(gl_GlobalInvocationID.xy);
	int s = c.x + p.n * c.y, o = s * S;
	start(uint(s), 7u);
	int g = ground[s * 6 + 4];
	if (pl[o] != 0 || ground[s * 6 + 5] > 10 || rnd() > p.part) return;
	int i = at(ivec3(c.x, g, c.y));
	if (un(blk[i]).w >= 95) return;
	vec4 m = vec4(0.45, 0.35, 0.15, 0.05) + vec4(rnd(), rnd(), rnd() * 0.5, rnd() * 0.3) * 0.15;
	m /= m.x + m.y + m.z + m.w;
	ivec4 E = ivec4(ceil(m * 14.0));
	E.x = from_air(0, E.x); E.y = from_air(1, E.y);
	E.z = from_ground(i, 2, E.z); E.w = from_ground(i, 3, E.w);
	for (int k = 0; k < 4; k++) { pl[o + 4 + k] = E[k]; sf(s, 9 + k, m[k]); }
	sf(s, 8, 8.0);
	sf(s, 13, 30.0 * exp(rnd() * 3.5));
	sf(s, 14, 0.7 + rnd());
	sf(s, 15, 1.0 + 3.0 * rnd());
	sf(s, 16, 8.0 + 10.0 * rnd());
	sf(s, 17, rnd());
	pl[o + 1] = g; pl[o + 2] = 0;
	pl[o] = 2;
}

void mark(ivec3 c) {
	changed[cube(c)] = p.tick;
	for (int k = 0; k < 6; k++) {
		ivec3 q = c + AROUND[k];
		q.x &= p.n - 1; q.z &= p.n - 1;
		if (q.y >= 0 && q.y < p.high) changed[cube(q)] = p.tick;
	}
}

void edit() {
	if (gl_LocalInvocationIndex != 0u) return;
	for (int k = 0; k < p.a; k++) {
		int o = k * 8;
		ivec4 u = ivec4(ed[o + 4], ed[o + 5], ed[o + 6], ed[o + 7]);
		ivec3 c = ivec3(ed[o + 1] & (p.n - 1), ed[o + 2], ed[o + 3] & (p.n - 1));
		if (ed[o] == 1) {
			int i = at(c);
			u = un(blk[i]);
			if (c.y < 1 || !solid(u)) u = ivec4(0);
			else { blk[i] = 0u; mark(c); }
		} else if (ed[o] == 2) {
			int i = at(c);
			ivec4 was = un(blk[i]);
			if (!solid(was)) {
				blk[i] = pk(u);
				mark(c);
				u = was;                                        // what was there goes up, or into the air
				for (int y = c.y + 1; y < p.high && sum(u) > 0; y++) {
					int j = at(ivec3(c.x, y, c.z));
					ivec4 J = un(blk[j]);
					if (solid(J)) continue;
					for (int e = 0; e < 4; e++) { int t = min(u[e], FULL - sum(J)); u[e] -= t; J[e] += t; }
					blk[j] = pk(J);
					mark(ivec3(c.x, y, c.z));
				}
				for (int e = 0; e < 4; e++) air[e] += u[e];
				u = ivec4(0);
			}
		} else if (ed[o] == 3) {
			int s = ed[o + 1], q = s * S;
			u = ivec4(0);
			if (pl[q] == 1) {
				u = ivec4(pl[q + 4], pl[q + 5], pl[q + 6], pl[q + 7]);
				pl[q] = 0;
				air[19]++;
			}
		}
		else if (ed[o] == 4) {
			int i = at(c);
			u = un(blk[i]);
			if (solid(u) || u.y == 0) u = ivec4(0);
			else { blk[i] = 0u; mark(c); }
		} else if (ed[o] == 5) {
			for (int y = c.y; y < p.high && sum(u) > 0; y++) {
				ivec3 q = ivec3(c.x, y, c.z);
				int j = at(q);
				ivec4 J = un(blk[j]);
				if (solid(J)) break;                            // (not through a ceiling)
				for (int e = 0; e < 4; e++) { int t = min(u[e], FULL - sum(J)); u[e] -= t; J[e] += t; }
				blk[j] = pk(J);
				mark(q);
			}
		}
		for (int e = 0; e < 4; e++) ed[o + 4 + e] = u[e];
	}
}

void main() {
	switch (p.op) {
		case 0: upright(); break;
		case 1: side(); break;
		case 2: columns(); break;
		case 3: life(); break;
		case 4: settle(); break;
		case 5: edit(); break;
		case 6: if (gl_LocalInvocationIndex == 0u) { for (int k = 8; k < 18; k++) air[k] = 0; air[20] = 0; air[21] = 0; } break;
		case 7: sow(); break;
	}
}
"""
