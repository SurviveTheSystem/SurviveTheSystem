class_name EvoGenesisGpu
## The world of EvoGenesis: a map seen from the side (its left and right ends meet), on its own
## graphics device. Each tile holds whole units (molecules) of each compound of its world (S slots), as a gas or
## not, and heat. Everything is a move between two tiles or a whole reaction: atoms are conserved.
##
##   maximum   `full` units per tile, gases included. Solids pack up to 80 % of it: the rest is pores
##   state     solid below its melting point; gas and liquid (or solid) exchange towards what the
##             air can hold at this temperature: exp(10.6 x (1 - boils / T)) atmospheres. More than
##             the pressure there: it boils. So pressure keeps things liquid
##   pressure  of the gas in the open; in and under the ground, more with all that lies above
##   moves     solids and liquids fall and push up what was there, liquids spread, seep and lie in
##             layers (heavy ones below), gases spread and follow the wind
##   heat      goes with matter, and from tile to tile; the sun heats the first ground it meets (more in
##             the middle of the map, less at its ends), ground and air lose heat to space, the bottom is kept hot
##   reactions both ways at once: how fast by their barrier, towards the balance that energy, heat and
##             pressure give (heat favours making gas, pressure the other way). Solids alone: 1000 x slower
##   sunlight  in the air and on the first ground or sea it meets: pushes loops up (it pays their energy),
##             and helps them down too, so both ways end up equally fast

const Genesis := preload("res://evo/core/evo_genesis.gd")
const TROUTON := 0.088                         # kJ/mol/K: heat to boil = this x boiling point (real liquids: about the same)
const HEAT := 0.025                            # kJ/K per mole of atoms (solids: Dulong and Petit's law)
const ONE_AIR := 0.2                           # part of a tile's units that a gas of 1 atmosphere is
const GROUP := 64                              # numbers the shader clears at a time
const LOOKS := ["Compounds", "Solid, liquid, gas", "Temperature", "Reactions now"]
const COLOURS := [Color("4c9bf5"), Color("e8703c"), Color("2bb585"), Color("dba21f"), Color("e0659a"), Color("a398f0"),
		Color("8a5a3c"), Color("c9d6df"), Color("7fd1e8"), Color("b8d468"), Color("c24a4a"), Color("6a78c9"),
		Color("f0b8a0"), Color("4f8f5b"), Color("d9d06a"), Color("9a6fa0")]
enum { VERT, SIDE, LOCAL, COLUMN, CLEAR, TALLY, PAINT }

var gen: RefCounted                            # EvoGenesis
var S := 16                                    # slots: compounds of the world
var Y := 0                                     # its loops
var w := 160
var h := 88
var full := 200
var sun := 250.0                               # K: mean temperature of the ground if nothing else heated it
var deep := 1400.0                             # K, the bottom row
var wind := 0.1
var light := 0.5                               # part of the sun's energy that can go into the loops (besides its warmth)
var rd: RenderingDevice
var error := ""
var steps := 0

var _shader: RID
var _pipe: RID
var _set: RID
var _buf := {}


## level: how much of each tile is filled at the start (0-1). Rules: full, sun, deep, wind, light.
func _init(g: RefCounted, level: float, rules: Dictionary) -> void:
	gen = g
	S = g.picked.size()
	Y = g.used.size()
	for k in rules:
		set(k, rules[k])
	rd = RenderingServer.create_local_rendering_device()
	if rd == null:
		error = "This needs a graphics card, and the Forward+ renderer."
		return
	var src := RDShaderSource.new()
	src.source_compute = CODE.replace("@S", str(S)).replace("@Y", str(Y))
	var spirv := rd.shader_compile_spirv_from_source(src)
	if spirv.compile_error_compute != "":
		error = spirv.compile_error_compute
		return
	_shader = rd.shader_create_from_spirv(spirv)
	_pipe = rd.compute_pipeline_create(_shader)
	var tiles := w * h
	_fill(level)
	_buf.temp = _zero(tiles * 4)
	_buf.press = _zero(tiles * 4)
	_buf.act = _zero(tiles * 4)
	_buf.lit = _zero(tiles * 4)
	_buf.count = _zero((5 * S + 2 * Y) * 4)
	_buf.pixels = _zero(tiles * 4)
	var b := _book()
	_buf.book = rd.storage_buffer_create(b.size(), b)
	var list: Array[RDUniform] = []
	for k in ["units", "heat", "temp", "press", "act", "count", "pixels", "book", "lit"]:
		var u := RDUniform.new()
		u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		u.binding = list.size()
		u.add_id(_buf[k])
		list.append(u)
	_set = rd.uniform_set_create(list, _shader, 0)
	run(0)


func _zero(bytes: int) -> RID:
	var z := PackedByteArray()
	z.resize(bytes)
	return rd.storage_buffer_create(bytes, z)


func free_all() -> void:
	if rd == null:
		return
	for k in _buf:
		rd.free_rid(_buf[k])
	_buf.clear()
	if _shader.is_valid():
		rd.free_rid(_shader)
	rd.free()
	rd = null


## Where numbers are in counts(): each reaction on and back, units evaporated and condensed.
func at_on() -> int: return 3 * S
func at_back() -> int: return 3 * S + Y
func at_up() -> int: return 3 * S + 2 * Y
func at_down() -> int: return 4 * S + 2 * Y


## The colour of a slot: the first ones chosen by eye, then hues as far apart as can be.
static func colour(s: int) -> Color:
	if s < COLOURS.size():
		return COLOURS[s]
	return Color.from_hsv(fposmod(s * 0.618034, 1.0), [0.75, 0.45, 0.6][s % 3], [0.95, 0.8, 0.6][(s / 3) % 3])


func _of(s: int) -> Dictionary:
	return gen.chem.compounds[gen.picked[s]]


## Every tile the same mix, more or less of each here and there (or the ground would be flat).
func _fill(level: float) -> void:
	var part: PackedFloat64Array = gen.fill()
	var units := PackedInt32Array()
	units.resize(w * h * S * 2)
	var heat := PackedFloat32Array()
	heat.resize(w * h)
	var noise := FastNoiseLite.new()
	noise.seed = randi()
	noise.frequency = 0.02
	var ground := h * (1.0 - level * 0.8)         # (about where it will be)
	for x in w:
		var a := TAU * x / w                         # (on a circle: the ends meet)
		for y in h:
			var i := y * w + x
			var t := lerpf(sun, deep, clampf((y - ground) / (h - ground), 0.0, 1.0))
			var e := 0.0
			for s in part.size():
				if part[s] <= 0.0:
					continue
				var v: float = part[s] * full * level * (1.0 + 0.9 * noise.get_noise_3d(cos(a) * w / TAU, sin(a) * w / TAU + s * 500.0, y * 0.3))
				var n := mini(int(v + randf()), full)
				var c := _of(s)
				var gas: bool = t > c.boils
				units[i * S * 2 + s + (S if gas else 0)] = n
				e += n * (t * HEAT * c.atoms.size() + (TROUTON * c.boils if gas else 0.0))
			var sum := 0
			for s in S * 2:
				sum += units[i * S * 2 + s]
			for s in S * 2:                            # never over the maximum
				if sum > full:
					var cut := mini(units[i * S * 2 + s], sum - full)
					units[i * S * 2 + s] -= cut
					sum -= cut
			heat[i] = e + 0.0025 * full * t
	_buf.units = rd.storage_buffer_create(units.size() * 4, units.to_byte_array())
	_buf.heat = rd.storage_buffer_create(heat.size() * 4, heat.to_byte_array())


func _book() -> PackedByteArray:
	var out := StreamPeerBuffer.new()
	for s in S:                                    # per slot: melts, boils, weight, heat per K, then a colour
		var c := _of(s)
		var ink := colour(s)
		for v in [c.melts, c.boils, c.weight, HEAT * c.atoms.size(), ink.r, ink.g, ink.b, 0.0]:
			out.put_float(v)
	var slot := {}
	for s in S:
		slot[gen.picked[s]] = s
	for q in gen.used:                             # per reaction: 4 slots, their 4 amounts (0: none), energy, barrier
		var x: Dictionary = gen.chem.reactions[q]
		var who: Array = x.c.keys()
		for k in 4:
			out.put_float(slot[who[k]] if k < who.size() else 0)
		for k in 4:
			out.put_float(x.c[who[k]] if k < who.size() else 0)
		out.put_float(x.gives)
		out.put_float(x.barrier)
	return out.data_array


# --- Work -----------------------------------------------------------------------------------

func _go(cl: int, op: int, a := 0, b := 0) -> void:
	var pc := StreamPeerBuffer.new()
	for v in [op, w, h, steps, a, b, full, Y]:
		pc.put_32(v)
	for v in [sun, deep, wind, light * 20.0 * full / 200.0 / (0.5 * h * maxi(Y, 1))]:
		pc.put_float(v)
	rd.compute_list_set_push_constant(cl, pc.data_array, 48)
	match op:
		COLUMN: rd.compute_list_dispatch(cl, ceili(w / 8.0), 1, 1)
		CLEAR: rd.compute_list_dispatch(cl, ceili(3.0 * S / GROUP), 1, 1)
		_: rd.compute_list_dispatch(cl, ceili(w / 8.0), ceili(h / 8.0), 1)
	rd.compute_list_add_barrier(cl)


## `count` steps, then what is there is counted and painted (look: LOOKS, or 4 + a slot).
func run(count: int, look := 0) -> void:
	var cl := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(cl, _pipe)
	rd.compute_list_bind_uniform_set(cl, _set, 0)
	if steps == 0:
		_go(cl, LOCAL, 1)                            # (only: how warm each tile is)
	for k in count:
		steps += 1
		_go(cl, COLUMN)
		_go(cl, LOCAL)
		_go(cl, VERT, steps & 1)
		_go(cl, VERT, 1 - (steps & 1))
		_go(cl, SIDE, steps & 1)
		_go(cl, SIDE, 1 - (steps & 1))
	_go(cl, CLEAR)
	_go(cl, TALLY)
	_go(cl, PAINT, look)
	rd.compute_list_end()
	rd.submit()
	rd.sync()


func image() -> Image:
	return Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, rd.buffer_get_data(_buf.pixels))


## Units per slot: solid x S, liquid x S, gas x S; then, since the start, what at_on() and the others
## say (32 bits, they may go round).
func counts() -> PackedInt32Array:
	return rd.buffer_get_data(_buf.count).to_int32_array()


func units() -> PackedInt64Array:
	var c := counts()
	var out := PackedInt64Array()
	for s in S:
		out.append(c[s] + c[S + s] + c[S * 2 + s])
	return out


## What a tile holds: S not gas, S gas, then its temperature (K) and pressure (atmospheres).
func tile(x: int, y: int) -> Array:
	var i := y * w + x
	return [rd.buffer_get_data(_buf.units, i * S * 8, S * 8).to_int32_array(),
			rd.buffer_get_data(_buf.temp, i * 4, 4).to_float32_array()[0],
			rd.buffer_get_data(_buf.press, i * 4, 4).to_float32_array()[0]]


func all(k: String) -> PackedByteArray:         # (for the tests)
	return rd.buffer_get_data(_buf[k])


const CODE := """
#version 450
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
layout(push_constant, std430) uniform P { int op, w, h, step, a, b, full, reactions; float sun, deep, wind, light; } p;
layout(set = 0, binding = 0, std430) buffer B0 { int un[]; };       // per tile: S not gas, S gas
layout(set = 0, binding = 1, std430) buffer B1 { float heat[]; };   // kJ, with what its gases took to boil
layout(set = 0, binding = 2, std430) buffer B2 { float temp[]; };
layout(set = 0, binding = 3, std430) buffer B3 { float press[]; };
layout(set = 0, binding = 4, std430) buffer B4 { float act[]; };
layout(set = 0, binding = 5, std430) coherent buffer B5 { int count[]; };
layout(set = 0, binding = 6, std430) buffer B6 { uint pixels[]; };
layout(set = 0, binding = 7, std430) readonly buffer B7 { float book[]; };
layout(set = 0, binding = 8, std430) buffer B8 { float lit[]; };    // sunlight there, 0: none

const int S = @S;
const float R = 0.008314;
const float SEEP = 0.001;                        // part of a full tile that goes down through the ground, per step
const float LEAK = 0.01;                         // how freely gases cross the ground (the open: 0.5)
float melts(int s) { return book[s * 8]; }
float boils(int s) { return book[s * 8 + 1]; }
float weight(int s) { return book[s * 8 + 2]; }
float cap(int s) { return book[s * 8 + 3]; }
float latent(int s) { return 0.088 * boils(s); }
vec3 colour(int s) { return vec3(book[s * 8 + 4], book[s * 8 + 5], book[s * 8 + 6]); }
int who(int k, int j) { return int(book[S * 8 + k * 10 + j]); }       // reaction k: its compound j (0-3), and how many
float part(int k, int j) { return book[S * 8 + k * 10 + 4 + j]; }

uint seed;
float rnd() {
	seed = seed * 747796405u + 2891336453u;
	uint v = ((seed >> ((seed >> 28) + 4u)) ^ seed) * 277803737u;
	return float((v >> 22) ^ v) / 4294967296.0;
}
void start(int a, int b) { seed = uint(a) * 1973u ^ (uint(p.step) * 9277u + uint(b) * 26699u); rnd(); seed ^= uint(a); rnd(); }
int some(float v) { return int(floor(v + rnd())); }

// A tile: its units stay in un[]; here where they start, and sums kept up to date with every move.
// (t: when it was loaded; what is solid goes by it)
struct Tile { int i; float e, t; int co, ga, so; float C, L; };     // heat, temperature; units not gas, gas, solid; heat per K, heat its gases took to boil
int C_(Tile q, int s) { return un[q.i + s]; }
int G_(Tile q, int s) { return un[q.i + S + s]; }
float warm(Tile q) { return max((q.e - q.L) / q.C, 1.0); }
Tile load(int i) {
	Tile q = Tile(i * 2 * S, heat[i], 0.0, 0, 0, 0, 0.0025 * float(p.full), 0.0);
	for (int s = 0; s < S; s++) {
		int c = un[q.i + s], g = un[q.i + S + s];
		if (c + g == 0) continue;
		q.co += c; q.ga += g;
		q.C += float(c + g) * cap(s);
		q.L += float(g) * latent(s);
	}
	q.t = warm(q);
	if (q.co > 0) for (int s = 0; s < S; s++) if (q.t < melts(s)) q.so += un[q.i + s];
	return q;
}
void store(int i, Tile q) { heat[i] = q.e; temp[i] = warm(q); }
void add_c(inout Tile q, int s, int n) { un[q.i + s] += n; q.co += n; if (q.t < melts(s)) q.so += n; q.C += float(n) * cap(s); }
void add_g(inout Tile q, int s, int n) { un[q.i + S + s] += n; q.ga += n; q.C += float(n) * cap(s); q.L += float(n) * latent(s); }
void pass_c(inout Tile A, inout Tile B, int s, int n) { add_c(A, s, -n); add_c(B, s, n); float e = float(n) * cap(s) * A.t; A.e -= e; B.e += e; }
void pass_g(inout Tile A, inout Tile B, int s, int n) { add_g(A, s, -n); add_g(B, s, n); float e = float(n) * (cap(s) * A.t + latent(s)); A.e -= e; B.e += e; }

// n units of A's solids (or liquids) to B, the heaviest first; what B has too much of goes back:
// gases, then its lightest liquids. (A gave as much room.)
void push(inout Tile A, inout Tile B, int n, bool solid) {
	for (int s = 0; s < S && n > 0; s++) if (C_(A, s) > 0 && (A.t < melts(s)) == solid) {
		int k = min(C_(A, s), n);
		pass_c(A, B, s, k);
		n -= k;
	}
	int over = B.co + B.ga - p.full;
	for (int s = 0; s < S && over > 0; s++) if (G_(B, s) > 0) { int k = min(G_(B, s), over); pass_g(B, A, s, k); over -= k; }
	for (int s = S - 1; s >= 0 && over > 0; s--) if (C_(B, s) > 0 && B.t >= melts(s)) { int k = min(C_(B, s), over); pass_c(B, A, s, k); over -= k; }
}

// Gases even out between two tiles; blow: part of A's that the wind takes to B besides.
void mix_gas(inout Tile A, inout Tile B, float rate, float blow) {
	float fa = float(p.full - A.co), fb = float(p.full - B.co);
	if (fa <= 0.0 || fb <= 0.0) return;
	int ra = p.full - A.co - A.ga, rb = p.full - B.co - B.ga;
	for (int s = 0; s < S; s++) {
		if (G_(A, s) + G_(B, s) == 0) continue;
		int n = some((float(G_(A, s)) * fb - float(G_(B, s)) * fa) / (fa + fb) * rate + float(G_(A, s)) * blow);
		if (n > 0) n = min(min(n, G_(A, s)), rb); else n = -min(min(-n, G_(B, s)), ra);
		if (n > 0) pass_g(A, B, s, n); else if (n < 0) pass_g(B, A, s, -n);
		ra += n; rb -= n;
	}
}

void conduct(inout Tile A, inout Tile B, float k) {
	float q = k * (warm(A) - warm(B)) * min(A.C, B.C);
	A.e -= q; B.e += q;
}

// What s in the air can be, in units, over f free room at t.
float holds(int s, float t, float f) { return exp(min(10.6 * (1.0 - boils(s) / t), 20.0)) * 0.2 * f; }

void vertical() {
	ivec2 c = ivec2(gl_GlobalInvocationID.x, gl_GlobalInvocationID.y * 2 + p.a);
	if (c.x >= p.w || c.y + 1 >= p.h) return;
	int ia = c.x + p.w * c.y, ib = ia + p.w;
	Tile A = load(ia), B = load(ib);
	start(ia, 1);
	int sa = A.so, sb = B.so, half_ = p.full / 2;
	bool ga = sa >= half_, gb = sb >= half_;
	int n = min(sa, p.full * 4 / 5 - sb);
	if (n > 0) push(A, B, n, true);
	n = min(A.co - A.so, p.full - B.co);
	if (ga || gb) n = min(n, some(float(p.full) * SEEP));
	if (n > 0) push(A, B, n, false);
	if (!ga && !gb) {                                    // layers: a heavy liquid changes places with a light one below
		int hi = -1, lo = -1;
		for (int s = 0; s < S; s++) {
			if (hi < 0 && C_(A, s) > 0 && A.t >= melts(s)) hi = s;
			if (C_(B, s) > 0 && B.t >= melts(s)) lo = s;
		}
		if (hi >= 0 && lo >= 0 && weight(hi) > weight(lo) * 1.05) {
			int k = min(min(C_(A, hi), C_(B, lo)), max(p.full / 10, 1));
			pass_c(A, B, hi, k); pass_c(B, A, lo, k);
		}
	}
	mix_gas(A, B, ga || gb ? LEAK : 0.5, 0.0);
	// A full sea dries into the tile above
	int fa = p.full - A.co, room = fa - A.ga;
	if (!ga && p.full - B.co < p.full / 10 && fa > half_) for (int s = 0; s < S; s++) if (C_(B, s) > 0 && room > 0) {
		int k = min(min(some(max(holds(s, B.t, float(fa)) - float(G_(A, s)), 0.0) * 0.05), C_(B, s)), room);
		k = min(k, some(3.0 * B.C / latent(s)));
		if (k <= 0) continue;
		add_c(B, s, -k); add_g(A, s, k); room -= k;
		float e = float(k) * (cap(s) * B.t + latent(s));
		B.e -= e; A.e += e;
		atomicAdd(count[3 * S + 2 * @Y + s], k);
	}
	conduct(A, B, ga || gb ? 0.015 : 0.2);
	store(ia, A); store(ib, B);
}

void side() {
	ivec2 c = ivec2(gl_GlobalInvocationID.x * 2 + p.a, gl_GlobalInvocationID.y);
	if (c.x >= p.w + p.a || c.x - p.a >= p.w || c.y >= p.h) return;
	int x2 = (c.x + 1) % p.w;
	c.x %= p.w;
	int ia = c.x + p.w * c.y, ib = x2 + p.w * c.y;
	Tile A = load(ia), B = load(ib);
	start(ia, 2);
	int half_ = p.full / 2;
	int sa = A.so, sb = B.so;
	bool ga = sa >= half_, gb = sb >= half_;
	// Slopes: solids slide where the tile beside is open, and the one under it too
	if (c.y + 1 < p.h && (sa > 0 || sb > 0)) {
		bool left = sa > sb;
		int iu = (left ? ib : ia) + p.w, under = 0;
		for (int s = 0; s < S; s++) if (temp[iu] < melts(s)) under += un[iu * 2 * S + s];
		if (under < half_ && (left ? !gb : !ga)) {
			int n = min((left ? sa - sb : sb - sa), p.full - (left ? B.co : A.co)) / 2;
			if (n > 0) { if (left) push(A, B, n, true); else push(B, A, n, true); }
		}
	}
	int ca = A.co, cb = B.co, la = ca - A.so, lb = cb - B.so;
	if (!ga && !gb) {
		int n = (ca - cb) / 2;
		if (n > 0) push(A, B, min(n, la), false);
		else if (n < 0) push(B, A, min(-n, lb), false);
	} else if (ga && gb) {
		if (rnd() < 0.1) {
			int n = clamp((ca - cb) / 2, -1, 1);
			if (n > 0 && la > 0) push(A, B, 1, false);
			else if (n < 0 && lb > 0) push(B, A, 1, false);
		}
	} else if (rnd() < 0.05) {                            // the sea seeps into the ground, full ground drips
		int gr = ga ? ca : cb, op = ga ? cb : ca, lg = ga ? la : lb, lo = ga ? lb : la;
		if (lo > 0 && gr < p.full) { if (ga) push(B, A, 1, false); else push(A, B, 1, false); }
		else if (lg > 0 && gr > p.full * 19 / 20 && op < gr) { if (ga) push(A, B, 1, false); else push(B, A, 1, false); }
	}
	mix_gas(A, B, ga || gb ? LEAK : 0.5, ga || gb ? 0.0 : p.wind);
	conduct(A, B, ga || gb ? 0.015 : 0.2);
	store(ia, A); store(ib, B);
}

// Loop k, x times down (x < 0: up).
void turn(inout Tile A, int k, int x, float lnp) {
	for (int j = 0; j < 4; j++) {
		int d = int(part(k, j)) * x, s = who(k, j);
		if (d < 0) {
			int g = min(G_(A, s), -d);
			add_g(A, s, -g); add_c(A, s, d + g);
		} else if (d > 0) {
			if (A.t > boils(s) / (1.0 - 0.0945 * lnp)) add_g(A, s, d); else add_c(A, s, d);
		}
	}
}

// Evaporation, boiling, condensation; then the reactions.
void local_() {
	ivec2 c = ivec2(gl_GlobalInvocationID.xy);
	if (c.x >= p.w || c.y >= p.h) return;
	int i = c.x + p.w * c.y;
	Tile A = load(i);
	if (p.a == 1) { store(i, A); return; }
	start(i, 3);
	float P = max(press[i], 0.001), lnp = clamp(log(P), -5.0, 7.0);
	for (int s = 0; s < S; s++) {
		if (C_(A, s) + G_(A, s) == 0) continue;
		A.t = warm(A);
		float C = A.C, L = latent(s);
		float boil = boils(s) / (1.0 - 0.0945 * lnp);
		float n;
		if (A.t > boil) n = min(0.3 * float(C_(A, s)), 0.5 * (A.t - boil) * C / L);
		else n = clamp((holds(s, A.t, float(p.full - A.co)) - float(G_(A, s))) * 0.2, -5.0 * C / L, 3.0 * C / L);
		int k = clamp(some(n), -G_(A, s), C_(A, s));
		if (k == 0) continue;
		add_c(A, s, -k); add_g(A, s, k);
		if (k > 0) atomicAdd(count[3 * S + 2 * @Y + s], k); else atomicAdd(count[4 * S + 2 * @Y + s], -k);
	}
	float busy = 0.0;
	for (int k = 0; k < p.reactions; k++) {
		A.t = warm(A);
		float a = 1e9, b = 1e9, gases = 0.0, fluid = 0.0;
		for (int j = 0; j < 4; j++) {
			float v = part(k, j);
			if (v == 0.0) continue;
			int s = who(k, j);
			float have = float(C_(A, s) + G_(A, s)) / abs(v);
			if (v < 0.0) a = min(a, have); else b = min(b, have);
			bool g = A.t > boils(s) / (1.0 - 0.0945 * lnp);
			if (g) gases += v;
			if (have > 0.0 && (g || G_(A, s) > 0 || A.t >= melts(s))) fluid = 1.0;
		}
		if (a < 1.0 && b < 1.0) continue;
		float gives = book[S * 8 + k * 10 + 8], barrier = book[S * 8 + k * 10 + 9], RT = R * A.t;
		float e = clamp(gives / RT + gases * (0.12 / R - lnp), -60.0, 80.0);      // the balance: ln of (on / back)
		float on = exp(34.4 - barrier / RT) * (fluid > 0.0 ? 1.0 : 0.001);        // per step (a day); 34.4: ln of 1e10 per s x a day
		float speed = 1.0 - exp(-min(on * (1.0 + exp(-e)), 50.0));
		float n = ((a + b) / (1.0 + exp(-e)) - b) * speed;
		float most = 0.3 * min(A.t, 300.0) * A.C / max(gives, 1.0);        // (no jump of heat in one step)
		int x = clamp(some(clamp(n, -most, most)), -int(b), int(a));
		float grow = 0.0;
		for (int j = 0; j < 4; j++) grow += part(k, j);
		float room = float(p.full - A.co - A.ga);
		if (grow * float(x) > room) x = 0;
		if (x != 0) {
			turn(A, k, x, lnp);
			A.e += gives * float(x);
			busy += abs(float(x));
			atomicAdd(count[3 * S + (x > 0 ? 0 : @Y) + k], abs(x));
			a -= float(x); b += float(x); room -= grow * float(x);
		}
		if (lit[i] == 0.0) continue;
		float turns = p.light * lit[i] / max(gives, 1.0);                   // what the light here can pay
		int up = min(some(turns * min(b / 10.0, 1.0)), int(b)), down = min(some(turns * min(a / 10.0, 1.0)), int(a));
		if (up + down == 0 || grow * float(down - up) > room) continue;
		if (up != down) turn(A, k, down - up, lnp);
		A.e += gives * float(down);                                         // (up: the light has paid)
		busy += float(up + down);
		atomicAdd(count[3 * S + k], down);
		atomicAdd(count[3 * S + @Y + k], up);
	}
	act[i] = act[i] * 0.95 + busy;
	store(i, A);
}

// Pressure, sunlight, and heat lost to space: a whole column.
void column() {
	int x = int(gl_GlobalInvocationID.x);
	if (gl_LocalInvocationID.y != 0u || x >= p.w) return;
	float per = float(p.full) / 200.0;
	float air = 0.0, over = 0.0;
	bool sky = true;
	for (int y = 0; y < p.h; y++) {
		int i = x + p.w * y;
		Tile A = load(i);
		int c = A.co;
		if (c * 2 < p.full) {
			air = float(A.ga) / max(0.2 * float(p.full - c), 1.0) * (sky ? 1.0 : 0.0) + (sky ? 0.0 : air);
		}
		float m = 0.0;
		for (int s = 0; s < S; s++) m += float(C_(A, s)) * weight(s);
		if (c * 2 >= p.full || !sky) over += m / (float(p.full) * 18.0);
		press[i] = air + over;
		float C = A.C, day = 1.0 + 0.4 * cos(6.2831853 * (float(x) / float(p.w) - 0.5));
		float in_ = 0.0, out_ = 0.0;
		lit[i] = sky ? day : 0.0;
		if (sky && c * 10 >= p.full) { in_ = 20.0 * per * day; out_ = 20.0 * per; sky = false; }
		else if (sky) { out_ = 0.4 * per; in_ = out_ * day * (0.5 + 0.5 * float(y) / float(p.h)); }
		if (out_ > 0.0) A.e += (in_ - out_ * pow(A.t / p.sun, 4.0)) / (1.0 + 4.0 * out_ * pow(A.t / p.sun, 3.0) / (p.sun * C));
		if (y == p.h - 1) A.e += 0.02 * (p.deep - A.t) * C;
		heat[i] = A.e;
		temp[i] = warm(A);
	}
}

void tally() {
	ivec2 c = ivec2(gl_GlobalInvocationID.xy);
	if (c.x >= p.w || c.y >= p.h) return;
	int i = c.x + p.w * c.y;
	for (int s = 0; s < S; s++) {
		int v = un[i * 2 * S + s], g = un[i * 2 * S + S + s];
		if (v > 0) atomicAdd(count[(temp[i] < melts(s) ? 0 : S) + s], v);
		if (g > 0) atomicAdd(count[2 * S + s], g);
	}
}

vec3 ramp(float v) {                                   // dark blue, violet, orange, pale yellow
	v = clamp(v, 0.0, 1.0) * 3.0;
	return v < 1.0 ? mix(vec3(0.05, 0.10, 0.35), vec3(0.45, 0.15, 0.50), v)
		: v < 2.0 ? mix(vec3(0.45, 0.15, 0.50), vec3(0.95, 0.45, 0.20), v - 1.0) : mix(vec3(0.95, 0.45, 0.20), vec3(1.0, 0.95, 0.70), v - 2.0);
}

void paint() {
	ivec2 c = ivec2(gl_GlobalInvocationID.xy);
	if (c.x >= p.w || c.y >= p.h) return;
	int i = c.x + p.w * c.y;
	Tile A = load(i);
	int l = (c.x + p.w - 1) % p.w + p.w * c.y, n = (c.x + 1) % p.w + p.w * c.y;      // (gases go from pair to pair: seen evened out)
	float so = float(A.so), co = float(A.co), ga = 0.0, F = float(p.full);
	vec3 x = vec3(0.0), y = vec3(0.0);
	for (int s = 0; s < S; s++) {
		float v = 0.25 * float(un[l * 2 * S + S + s] + 2 * G_(A, s) + un[n * 2 * S + S + s]);
		ga += v;
		if (p.a == 0) { x += colour(s) * float(C_(A, s)); y += colour(s) * v; }
	}
	vec3 back = vec3(0.04, 0.05, 0.07), col = back;
	if (p.a == 0) {
		if (ga > 0.0) col = mix(back, y / ga, 0.45 * min(ga / (0.4 * F), 1.0));
		if (co > 0.0) col = mix(col, x / co * (so > 0.5 * co ? 0.72 : 1.0), clamp(co / F * 1.5, 0.0, 1.0));
	} else if (p.a == 1) {
		col = back + (so * vec3(0.69, 0.55, 0.42) + (co - so) * vec3(0.30, 0.61, 0.96) + ga * vec3(0.79, 0.84, 0.87)) / F;
	} else if (p.a == 2) col = ramp(log(A.t / 100.0) / log(20.0));      // 100 to 2000 K
	else if (p.a == 3) col = mix(back + 0.10 * co / F, vec3(1.0, 0.8, 0.4), clamp(log(1.0 + act[i]) / 4.0, 0.0, 1.0));
	else {
		int s = p.a - 4;
		col = mix(back + 0.10 * co / F, colour(s), clamp(sqrt(float(C_(A, s) + G_(A, s)) / F), 0.0, 1.0));
	}
	pixels[i] = packUnorm4x8(vec4(col, 1.0));
}

void main() {
	switch (p.op) {
		case 0: vertical(); break;
		case 1: side(); break;
		case 2: local_(); break;
		case 3: column(); break;
		case 4: { uint k = gl_WorkGroupID.x * 64u + gl_LocalInvocationIndex; if (k < 3 * S) count[k] = 0; } break;
		case 5: tally(); break;
		case 6: paint(); break;
	}
}
"""
