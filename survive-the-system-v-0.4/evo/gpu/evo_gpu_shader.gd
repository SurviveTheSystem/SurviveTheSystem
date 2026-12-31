class_name EvoGpuShader
## The GPU engine's compute shader (GLSL): every system of a world step, as kernels of one
## shader (one pipeline, one set of buffers). EvoGpu picks the kernel with a push constant
## and prepends the #defines made from the registries (genes, inputs, actions), so the
## shader follows EvoRegistry / EvoBrainDefs like the GDScript systems do.
##
## The same rules as the GDScript systems (sys_*.gd, EvoLight, EvoScent, EvoSpatial).
## Where many agents share one thing in the same step, the GPU shares it fairly instead of
## first come, first served:
##   bites    eaters ask (demand), then each food gives min(demand, what it has) in shares
##   soil     plants ask, then each soil cell gives min(1, what it has / demand) to each
## The soil is kept in whole units (fixed point, P_SS units per 1.0): taking and giving are
## exact, so matter is conserved but for the last fraction of a unit of a body that is gone.

const CODE := """
#version 450
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

// ---- agents: floats (AFS per agent) and ints (AIS per agent)
#define AFS 52
#define F_POS 0
#define F_VEL 4
#define F_ELEM 8
#define F_KIN 12
#define F_SDIR 16
#define F_BITTEN 20
#define F_ENERGY 24
#define F_BIOMASS 25
#define F_SIZE 26
#define F_AGE 27
#define F_LIGHT 28
#define F_WANDER 29
#define F_BITE_AMT 30
#define F_BITE_DEM 31
#define F_GREQ 32
#define F_SHARE 33
#define F_RESERVE 34       // its seed reserve (EvoPopulation.reserve)
#define F_STOCK 35         // its element stock: matter beyond its body, for its next life stage and its seeds, its elements in F_ELEM (EvoPopulation.stock)
#define F_INPUTS 36
#define F_SREQ 48          // stock it asks the soil for this step (K_METAB_APPLY gathers it)
#define F_STAGET 50        // time in its life stage (EvoPopulation.stage_t)
#define AIS 16
#define I_STATE 0
#define I_TIER 1
#define I_STAGE 2
#define I_LINEAGE 3
#define I_PARENT 4
#define I_BORN 5
#define I_MODE 6
#define I_FOOD 7
#define I_THREAT 8
#define I_WASC 9
#define I_DEMAND 10
#define I_CLADE 12         // its clade (EvoWorld clades: descent)
#define I_KIDS 11          // offspring it had that established
#define I_BROOD 14         // children made so far: picks her next child's mutations (EvoPopulation.brood)
#define I_NEED 15          // what the child she saves for weighs (float bits; 0: not known): no place in the queue before
#define I_NST 13           // how many life stages its genome has (EvoPopulation.nstages)
#define LIN_MAX 4096
#define LINS 4
#define DLOG_MAX 32768
#define DLS 28
#define DLOG_NG 20
#define GATH_MAX 4096

#define FREE 0
#define ALIVE 1
#define CORPSE 2

// header (counters)
#define H_COUNT 0
#define H_FREE_N 1
#define H_FREE_TAKEN 2
#define H_QUEUE_N 3
#define H_BIRTHS 4
#define H_DRAW_M 5
#define H_DRAW_S 6
#define H_SAMPLE_N 7
#define H_DEATH 8
#define H_SPAWN_FAIL 14
#define H_ERASED 15
#define H_SEED_FAIL 16
#define H_SEED_DUD 17                            // seeds (dormant stage) that died: no room or light off their best when their time was over
#define H_SEED_WET 30     // seeds that fell in water
#define H_PLACE_ROOM 18
#define H_PERTURB 19
#define H_MOVERS 20       // movers alive this step (act + born): the step after, CPU skips their grid at 0
#define H_MOVERS_NOW 21
#define H_DLOG 22         // plants that died, written in DLOG (ring: % DLOG_MAX)
#define H_GATHER 23       // living plants written in GATH
#define H_SEED_SPACE 24   // seeds that would have sprouted inside another plant (rule exclusion)
#define H_CLADES 26       // clades in CL (EvoWorld clades; may pass CLADE_MAX: full)
#define H_ADULT_OUTER 27  // the widest adult's radius so far (float bits; rule adult_room: how far to look)
#define H_OUTER 25        // the widest plant radius so far (float bits; exclusion: how far to look)
#define H_SEED_HEAVY 28   // children too heavy for their mother: more than her stores can ever pay (EvoWorld.SEED_HEAVY)
#define H_PICK 29         // K_PICK: the best key so far (float bits), then its agent (H_PICK + 1)
#define DRAW_CHUNKS 4

// death causes (H_DEATH + cause)
#define D_STARVED 0
#define D_EATEN 1
#define D_OLD 2
#define D_ERASED 3
#define D_CUT 4
#define D_SHADED 5

// queue (births and placements): QFS floats + QIS ints per item
#define QFS 8
#define QIS 4

#define BS 1000000.0
#define LS 100000.0
#define SCS 10000.0
#define LAYERS PI[PI_NL]                         // height layers in use (EvoLight.layers_for)
#define MAX_CROWN 40.0
#define MOVERS_MAX 32
#define FOOD_ENOUGH 12
#define FOOD_MAX 40
#define SCAN_MAX 512                     // items looked at per sense loop, at most (crowds stay cheap)
#define SCH (NE + 1)

layout(set = 0, binding = 0, std430) restrict buffer BAF { float AF[]; };
layout(set = 0, binding = 1, std430) restrict buffer BAI { int AI[]; };
layout(set = 0, binding = 2, std430) restrict buffer BGEN { float GEN[]; };
layout(set = 0, binding = 3, std430) restrict buffer BHDR { int HDR[]; };
layout(set = 0, binding = 4, std430) restrict buffer BFREE { int FREEL[]; };
layout(set = 0, binding = 5, std430) restrict buffer BQF { float QF[]; };
layout(set = 0, binding = 6, std430) restrict buffer BQI { int QI[]; };
layout(set = 0, binding = 7, std430) restrict buffer BQGEN { float QGEN[]; };
layout(set = 0, binding = 8, std430) restrict buffer BSOIL { int SOIL[]; };
layout(set = 0, binding = 9, std430) restrict buffer BSDEM { int SDEM[]; };
layout(set = 0, binding = 10, std430) restrict buffer BSSC { float SSCALE[]; };
layout(set = 0, binding = 11, std430) restrict buffer BLAI { int LAI[]; };
layout(set = 0, binding = 12, std430) restrict buffer BLDARK { int LDARK[]; };   // per cell and layer: darkness (x LS; EvoLight.dark)
layout(set = 0, binding = 13, std430) restrict buffer BLAB { float LABOVE[]; };
layout(set = 0, binding = 14, std430) restrict buffer BLTOT { float LTOTAL[]; };
layout(set = 0, binding = 15, std430) restrict buffer BSCF { float SCF[]; };
layout(set = 0, binding = 16, std430) restrict buffer BSCT { float SCT[]; };
layout(set = 0, binding = 17, std430) restrict buffer BSCD { int SCD[]; };
layout(set = 0, binding = 18, std430) restrict buffer BMGS { int MG_START[]; };
layout(set = 0, binding = 19, std430) restrict buffer BMGF { int MG_FILL[]; };
layout(set = 0, binding = 20, std430) restrict buffer BMGI { int MG_ITEMS[]; };
layout(set = 0, binding = 21, std430) restrict buffer BSGS { int SG_START[]; };
layout(set = 0, binding = 22, std430) restrict buffer BSGF { int SG_FILL[]; };
layout(set = 0, binding = 23, std430) restrict buffer BSGI { int SG_ITEMS[]; };
layout(set = 0, binding = 24, std430) restrict buffer BDRM { float DRAW_M[]; };
layout(set = 0, binding = 25, std430) restrict buffer BDRS { float DRAW_S[]; };
layout(set = 0, binding = 26, std430) restrict buffer BPART { float PART[]; };
layout(set = 0, binding = 27, std430) restrict buffer BSAMP { float SAMP[]; };
layout(set = 0, binding = 28, std430) restrict buffer BP { float P[]; };
layout(set = 0, binding = 29, std430) restrict buffer BPI { int PI[]; };
layout(set = 0, binding = 30, std430) restrict buffer BGINFO { float GINFO[]; };
layout(set = 0, binding = 31, std430) restrict buffer BLIN { int LIN[]; };   // per strategy: births, deaths, kids of the dead, light x100
layout(set = 0, binding = 32, std430) restrict buffer BDLOG { float DLOG[]; };  // the plants that died (ring, EvoWorld.death_log)
layout(set = 0, binding = 33, std430) restrict buffer BGATH { float GATH[]; };  // a sample of living plants (EvoWorld.sample_living)
layout(set = 0, binding = 34, std430) restrict buffer BCL { float CL[]; };      // clades: CLH scale floats, then CLS per clade
layout(set = 0, binding = 35, std430) restrict buffer BCLN { int CLN[]; };      // agents alive per clade (K_CLADE_COUNT)
layout(set = 0, binding = 36, std430) restrict buffer BLIFE { float LIFE[]; };  // every life stage's genes, LG per agent (EvoPopulation.life); GEN: its current stage's
// Clades (EvoWorld): the table's header, per sown gene: log (1/0), 1 / span; per clade:
// parent (-1: root), founded (s), lineage, its founder's scaled genes (CLADE_NG per life stage)
#define CLADE_MAX 8192
#define CLADE_NG 20
#define CLH 40
#define CLS 103                                  // 3 + CLADE_NG x MS
#define CLADE_R 0.2
#define CLD (CLH + CLADE_MAX * CLS)              // then per clade: its colour code (EvoView: -1 grey)

layout(push_constant, std430) uniform PC {
	int kernel; int n; int a0; int a1;
	float f0; float f1; float f2; int gx;    // gx: groups per row (2D dispatch)
} pc;

// ---- params (P floats, PI ints), written by EvoGpu every step
#define P_DT 0
#define P_TIME 1
#define P_SKY 2
#define P_WX 3
#define P_WZ 4
#define P_PHOTO_RATE 5
#define P_UPKEEP 6
#define P_MOVE_C 7
#define P_FLY_C 8
#define P_DEF_C 9
#define P_PHOTO_C 10
#define P_GROW_RATE 11
#define P_UPTAKE_RATE 12
#define P_GROW_COST 13
#define P_CHILD_E 14
#define P_DECAY 15
#define P_MAX_SPEED 16
#define P_FLY_H 17
#define P_ECAP 18
#define P_BITE_RATE 19
#define P_SUGAR 20                               // rule sugar_energy: energy in a unit of sugar (EvoBody)
#define P_DTIME 70                               // rule decay_time (s): without carbon, a dead body is gone after this
#define P_BREATH 69                              // what bodies spend, x this (little oxygen in the air)
#define P_SCENT_SCALE 21
#define P_MUT_SCALE 22
#define P_DARK 23                                // rule crown_darkness: light under n crowns = exp(-this n)
#define P_SOIL_CELL 24
#define P_SS 25
#define P_L_CELL 26
#define P_SC_CELL 27
#define P_FADE 28
#define P_SPREAD 29
#define P_MG_CELL 30
#define P_SG_CELL 31
#define P_GWIN 33                                // rule germ_window: sprouts where light is within best light / this .. x this, at specialisation 0.5 (light_ok)
#define P_SIDE 32                                // rule side_light: working area = top + this x side area
#define P_LSPREAD 34                             // rule light_spread: the light curve's width = this / specialisation
#define P_LCEXP 35                               // rule leaf_cost_exp: leaf costs x best light^this
#define P_SSTEP 36                               // rule size_step: width and height in steps of this (and at least this)
#define P_LAYERH 38                              // rule light_layer: height layers this thick (m)
#define P_CORE 64                                // rule core_share: a plant's solid core, x its crown's width (EvoLight.solid_hit)
#define P_CORE_MIN 65                            // rule size_step (m): a core is at least this wide
#define P_TOPT 66                                // rule top_thickness (m): its crown's solid top
#define P_LINKM 68                               // rule linked_mutation: chance that a mutation is the same in every life stage
#define P_AROOM 67                               // rule adult_room: a plant sprouts only where its adult body would fit (room_to_grow)
#define P_EXCL 39                                // rule exclusion: plants take room (stems hard, crowns overlap: the lower gets no light)
#define P_SHSLOPE 49                              // rule shape_slope: the best height = P_SHH x width^this
#define P_GMASS 54                               // (unused: was rule germ_mass)
#define P_GUP 55                                 // rule growth_upkeep: x growth gene x leaf area, per s
#define P_AGESAVE 56                             // rule aging_max_saving: a plant's upkeep x (1 - this x its aging speed)
#define P_MINAGE 58                              // rule min_age: the lifespan at aging speed 1
#define P_REACH 53                               // rule seed_reach: seeds land at most this / seed size beyond its crown
#define P_SHH 60                                 // rule shape_height: the best height of a plant 1 m wide
#define P_SHK 61                                 // rule shape_strictness: what a plant off its best height costs
#define P_KEEP 62                                // rule seed_keep: an adult plant keeps this share of its energy store; the rest goes into seeds
#define P_ELCAP 63                               // rule element_cap: elements a body can hold beyond its own (its stock), per unit of mass
#define P_SMUT 52                                // rule stage_mutation: chance per child that it gains or loses a life stage
#define P_MAXAGE 57                              // rule max_age: the lifespan at aging speed 0.1 (0: immortal)
#define P_LME 37                                 // rule leaf_mass_exp: crown mass x min(best light, 1)^this (EvoLight.leaf_density)
#define P_CTRL 50                                // 50, 51: the controlled agent's wanted direction (x, z)
#define P_GATHER 48                              // K_GATHER: chance that a living plant is taken
#define P_PICK 80                                // K_PICK: the mouse ray and how agents are drawn (EvoView.pick_params)
#define P_PT 40                                  // perturbation: strength, target, lo, hi, log, high, sharp, salt

#define PI_TICK 0
#define PI_CAP 1
#define PI_LIMIT 2
#define PI_SEED 3
#define PI_SOIL_W 4
#define PI_SOIL_H 5
#define PI_L_W 6
#define PI_L_H 7
#define PI_SC_W 8
#define PI_SC_H 9
#define PI_MG_W 10
#define PI_MG_H 11
#define PI_SG_W 12
#define PI_SG_H 13
#define PI_BRAIN_EVERY 14
#define PI_METAB_EVERY 15
#define PI_LIFE_EVERY 16
#define PI_REPRO_EVERY 17
#define PI_DECAY_EVERY 18
#define PI_SCENT_EVERY 19
#define PI_QCAP 20
#define PI_SAMPLE_STRIDE 21
#define PI_SAMPLE_MAX 22
#define PI_LBASE 23       // first lineage of the strategies sown (-1: none): LIN
#define PI_NL 24          // height layers in use: EvoLight.nb
#define PI_CTRL 40        // the agent the player drives (-1: none)
#define PI_IMMORTAL 41    // the one that can't starve or die of old age (-1: none)
#define PI_DLG 42         // 42..61: the traits written per plant in DLOG / GATH (G: its number of life stages)
#define PI_ANA 62         // the life stage the analysis reads (-1: each one's last): EvoWorld.ana_stage

// ---- kernels
#define K_GRID_CLEAR 0
#define K_GRID_COUNT 1
#define K_GRID_SCAN 2
#define K_GRID_SCATTER 3
#define K_LIGHT_CLEAR 4
#define K_LIGHT_ADD 5
#define K_LIGHT_CELLS 6
#define K_LIGHT_PLANTS 7
#define K_SCENT_DEPOSIT 8
#define K_SCENT_SPREAD 9
#define K_SCENT_COPY 10
#define K_BRAIN 11
#define K_ACT 12
#define K_BITE_RESOLVE 13
#define K_EAT 14
#define K_METAB_REQUEST 15
#define K_SOIL_SCALE 16
#define K_METAB_APPLY 17
#define K_LIFE 18
#define K_REPRO 19
#define K_DECAY 20
#define K_SPAWN 21
#define K_FIXUP 22
#define K_DRAW 23
#define K_STATS 24
#define K_SAMPLE 25
#define K_ERASE 26
#define K_PERTURB 27
#define K_LIN_CLEAR 28
#define K_LIN_LIGHT 29
#define K_GATHER 30
#define K_EXCL_CULL 31
#define K_CLADE_CLEAR 32
#define K_CLADE_COUNT 33
#define K_JUMP_CHECK 34
#define K_JUMP_UNDO 35
#define K_GRID_SCAN3 36
#define K_PICK 37
#define K_SUGAR 38

shared float red[64 * 20];

// ---- helpers
float af(int i, int k) { return AF[i * AFS + k]; }
void saf(int i, int k, float v) { AF[i * AFS + k] = v; }
int ai(int i, int k) { return AI[i * AIS + k]; }
void sai(int i, int k, int v) { AI[i * AIS + k] = v; }
vec3 pos_of(int i) { int b = i * AFS + F_POS; return vec3(AF[b], AF[b + 1], AF[b + 2]); }
void set_pos(int i, vec3 p) { int b = i * AFS + F_POS; AF[b] = p.x; AF[b + 1] = p.y; AF[b + 2] = p.z; }
vec3 vec_of(int i, int k) { int b = i * AFS + k; return vec3(AF[b], AF[b + 1], AF[b + 2]); }
void set_vec(int i, int k, vec3 v) { int b = i * AFS + k; AF[b] = v.x; AF[b + 1] = v.y; AF[b + 2] = v.z; }
vec4 elem_of(int i) { int b = i * AFS + F_ELEM; return vec4(AF[b], AF[b + 1], AF[b + 2], AF[b + 3]); }
void set_elem(int i, vec4 e) { int b = i * AFS + F_ELEM; AF[b] = e.x; AF[b + 1] = e.y; AF[b + 2] = e.z; AF[b + 3] = e.w; }
float gene(int i, int g) { return GEN[i * G + g]; }
float size_of(float m) { return sqrt(max(m, 0.0)); }
int count() { return HDR[H_COUNT]; }

float wrapd(float d, float s) { return d - s * round(d / s); }
vec3 wdelta(vec3 a, vec3 b) {
	vec3 d = b - a;
	d.x = wrapd(d.x, P[P_WX]);
	d.z = wrapd(d.z, P[P_WZ]);
	return d;
}
vec3 wrap_pos(vec3 p) { return vec3(mod(p.x, P[P_WX]), p.y, mod(p.z, P[P_WZ])); }
int cell_in(vec3 p, float cell, int W, int H) {
	return clamp(int(p.x / cell), 0, W - 1) + W * clamp(int(p.z / cell), 0, H - 1);
}
// Is this place under water? (EvoSoil.wet)
bool under_water(vec3 p) {
	int W = PI[PI_SOIL_W], H = PI[PI_SOIL_H];
	int x = clamp(int(p.x / P[P_SOIL_CELL] * 4.0), 0, W * 4 - 1), z = clamp(int(p.z / P[P_SOIL_CELL] * 4.0), 0, H * 4 - 1);
	return ((SOIL[2 * W * H * NE + (x >> 2) + W * (z >> 2)] >> ((x & 3) + 4 * (z & 3))) & 1) == 1;
}
// The sugar of the living, per patch, after `wet` (EvoSoil): made by leaves, moved from food less into bodies (SF per
// unit), what leaves make here (x 1000), what all living there hold (energy x SE: K_SUGAR),
// sugar a unit of the nitrogen there costs (x 1000)
const float SF = 4096.0, SE = 256.0;
int sugar_at(int c, int what) { int n = PI[PI_SOIL_W] * PI[PI_SOIL_H]; return n * (2 * NE + 1 + what) + c; }
float fixing(int c, float nitrogen) { return nitrogen * float(SOIL[sugar_at(c, 4)]) * 0.001 * P[P_SUGAR]; }   // energy (sys_metabolism._fixing)
int soil_cell(vec3 p) { return cell_in(p, P[P_SOIL_CELL], PI[PI_SOIL_W], PI[PI_SOIL_H]); }

// pcg hash random: deterministic per (agent, tick, salt), not between runs of the same world
uint pcg(uint v) {
	uint state = v * 747796405u + 2891336453u;
	uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
	return (word >> 22u) ^ word;
}
uint rng_state;
void rng_seed(int i, int salt) {
	rng_state = pcg(uint(i) ^ pcg(uint(PI[PI_TICK]) * 7919u ^ pcg(uint(salt) * 104729u ^ uint(PI[PI_SEED]))));
}
// the dice of agent i's child number k: the same child until she can pay for it
void rng_child(int i, int k) {
	rng_state = pcg(uint(i) ^ pcg(uint(ai(i, I_BORN)) * 7919u ^ pcg(uint(k) * 104729u ^ uint(PI[PI_SEED]))));
}
float rnd() { rng_state = pcg(rng_state); return float(rng_state) / 4294967296.0; }
float rndn() {
	float u = max(rnd(), 1e-7);
	float v = rnd();
	return sqrt(-2.0 * log(u)) * cos(6.2831853 * v);
}

// Dies (a corpse), counted in header slot h
vec4 body_of(int o, float s);   // (below)
vec4 comp_of(int o);            // (below)
void sugar(int c, int what, float v) { if (v != 0.0) atomicAdd(SOIL[sugar_at(c, what)], int(floor(v * SF + rnd()))); }
int lin_idx(int i) {
	int b = PI[PI_LBASE];
	if (b < 0) return -1;
	int k = ai(i, I_LINEAGE) - b;
	return (k >= 0 && k < LIN_MAX) ? k : -1;
}
// (EvoWorld.trait_of) trait g of agent i in life stage s (-1, or past its last: its last);
// g = G: how many stages it has
float trait(int i, int s, int g) {
	int n = max(ai(i, I_NST), 1);
	return g >= G ? float(n) : LIFE[i * LG + (s < 0 ? n - 1 : min(s, n - 1)) * G + g];
}
void kill_h(int i, int h) {
	if (ai(i, I_STATE) != ALIVE) return;
	int lk = lin_idx(i);
	if (lk >= 0) { atomicAdd(LIN[lk * LINS + 1], 1); atomicAdd(LIN[lk * LINS + 2], ai(i, I_KIDS)); }
	if (ai(i, I_TIER) == 0) {                            // a plant: its life, in the death record
		int b = (atomicAdd(HDR[H_DLOG], 1) % DLOG_MAX) * DLS;
		int o = i * G;
		for (int g = 0; g < DLOG_NG; g++) DLOG[b + g] = trait(i, -1, PI[PI_DLG + g]);
		float s = af(i, F_SIZE);
		b += DLOG_NG;
		DLOG[b] = float(ai(i, I_LINEAGE));
		DLOG[b + 1] = float(ai(i, I_KIDS));
		DLOG[b + 2] = af(i, F_AGE);
		DLOG[b + 3] = af(i, F_BIOMASS);
		DLOG[b + 4] = s;
		DLOG[b + 5] = P[P_TIME];
		DLOG[b + 6] = body_of(o, s).w;
		DLOG[b + 7] = 0.0;
	}
	sai(i, I_STATE, CORPSE);
	saf(i, F_BIOMASS, af(i, F_BIOMASS) + af(i, F_STOCK));   // its stock goes with its body (EvoPopulation.die)
	saf(i, F_STOCK, 0.0);
	saf(i, F_STAGET, 0.0);                                  // (from now on: since when it is dead)
	set_vec(i, F_VEL, vec3(0.0));
	vec3 p = pos_of(i);
	p.y = 0.0;
	set_pos(i, p);
	atomicAdd(HDR[h], 1);
}
void kill(int i, int cause) { kill_h(i, H_DEATH + cause); }

// a corpse lighter than this is given to the soil whole and disappears
#define CORPSE_GONE 0.02
// gives float amount v of element k to soil cell c in whole units; returns what was given
float give_soil(int c, int k, float v) {
	int u = int(floor(max(v, 0.0) * P[P_SS]));
	if (u > 0) atomicAdd(SOIL[(PI[PI_SOIL_W] * PI[PI_SOIL_H] + c) * NE + k], u);   // (what died: the planet takes it from there)
	return float(u) / P[P_SS];
}

// ---- grids (counting sort): which = 0 movers, 1 still (plants + corpses)
bool in_grid(int i, int which) {
	int st = ai(i, I_STATE);
	int t = ai(i, I_TIER);
	if (which == 0) return st == ALIVE && t == 1;
	return st == CORPSE || (st == ALIVE && t == 0);
}
int grid_cell(int i, int which) {
	vec3 p = pos_of(i);
	if (which == 0) return cell_in(p, P[P_MG_CELL], PI[PI_MG_W], PI[PI_MG_H]);
	return cell_in(p, P[P_SG_CELL], PI[PI_SG_W], PI[PI_SG_H]);
}
// Contact grids (counting sort): `which` 0 movers, 1 plants and corpses, 2 both at once
// (fused: one dispatch for both grids; items or cells of grid 0 first, then grid 1's).
// START holds cells + 1 starts, then one sum per block of GBLK cells (the scan's middle).
#define GBLK 256
int g_cells(int w) { return w == 0 ? PI[PI_MG_W] * PI[PI_MG_H] : PI[PI_SG_W] * PI[PI_SG_H]; }
int g_blocks(int w) { return (g_cells(w) + GBLK - 1) / GBLK; }
// Item o of a dispatch over `per(0)` then `per(1)` things (which 2), or of one grid: its grid
// (o made relative to it), -1 past the end
int g_split(inout int o, int which, int n0, int n1) {
	if (which != 2) return o < (which == 0 ? n0 : n1) ? which : -1;
	if (o < n0) return 0;
	o -= n0;
	return o < n1 ? 1 : -1;
}
int g_fill(int w, int c) { return w == 0 ? MG_FILL[c] : SG_FILL[c]; }
int g_bsum(int w, int b) { return w == 0 ? MG_START[g_cells(0) + 1 + b] : SG_START[g_cells(1) + 1 + b]; }
void g_set_bsum(int w, int b, int v) { if (w == 0) MG_START[g_cells(0) + 1 + b] = v; else SG_START[g_cells(1) + 1 + b] = v; }
void k_grid_clear(int c, int which) {
	int w = g_split(c, which, g_cells(0) + 1, g_cells(1) + 1);
	if (w < 0) return;
	int cells = g_cells(w);
	if (w == 0) { MG_START[c] = 0; if (c < cells) MG_FILL[c] = 0; }
	else { SG_START[c] = 0; if (c < cells) SG_FILL[c] = 0; }
}
// Its grid, if it is in one wanted (an agent is in one grid at most)
int g_of(int i, int which) {
	if (i >= count()) return -1;
	if (which != 1 && in_grid(i, 0)) return 0;
	if (which != 0 && in_grid(i, 1)) return 1;
	return -1;
}
void k_grid_count(int i, int which) {
	int w = g_of(i, which);
	if (w < 0) return;
	int c = grid_cell(i, w);
	if (w == 0) atomicAdd(MG_FILL[c], 1); else atomicAdd(SG_FILL[c], 1);
}
// The scan (start[c] = the counts before c; fill = start), in 3 passes, the same sums as one
// thread walking every cell: 1) per block of GBLK cells, its sum; 2) one thread: the block
// sums into starts (and the total); 3) per block, its cells' starts.
void k_grid_scan1(int b, int which) {
	int w = g_split(b, which, g_blocks(0), g_blocks(1));
	if (w < 0) return;
	int c1 = min(g_cells(w), (b + 1) * GBLK);
	int acc = 0;
	for (int c = b * GBLK; c < c1; c++) acc += g_fill(w, c);
	g_set_bsum(w, b, acc);
}
void k_grid_scan2(int t, int which) {
	int w = g_split(t, which, 1, 1);
	if (w < 0) return;
	int acc = 0;
	int nb = g_blocks(w);
	for (int b = 0; b < nb; b++) { int n = g_bsum(w, b); g_set_bsum(w, b, acc); acc += n; }
	if (w == 0) MG_START[g_cells(0)] = acc; else SG_START[g_cells(1)] = acc;
}
void k_grid_scan3(int b, int which) {
	int w = g_split(b, which, g_blocks(0), g_blocks(1));
	if (w < 0) return;
	int c1 = min(g_cells(w), (b + 1) * GBLK);
	int acc = g_bsum(w, b);
	for (int c = b * GBLK; c < c1; c++) {
		if (w == 0) { int n = MG_FILL[c]; MG_START[c] = acc; MG_FILL[c] = acc; acc += n; }
		else { int n = SG_FILL[c]; SG_START[c] = acc; SG_FILL[c] = acc; acc += n; }
	}
}
void k_grid_scatter(int i, int which) {
	int w = g_of(i, which);
	if (w < 0) return;
	int c = grid_cell(i, w);
	if (w == 0) MG_ITEMS[atomicAdd(MG_FILL[c], 1)] = i;
	else SG_ITEMS[atomicAdd(SG_FILL[c], 1)] = i;
}
// the idx-th cell of ring k around (cx, cz), in EvoSpatial.cells_around's order
int ring_cell(int cx, int cz, int k, int idx, int W, int H) {
	if (k == 0) return cx + W * cz;
	int top = 2 * (2 * k + 1);
	if (idx < top) {
		int x = (cx - k + idx / 2 + W * 8) % W;
		int z = (idx % 2 == 0) ? (cz - k + H * 8) % H : (cz + k) % H;
		return x + W * z;
	}
	int j = idx - top;
	int z = (cz - k + 1 + j / 2 + H * 8) % H;
	int x = (j % 2 == 0) ? (cx - k + W * 8) % W : (cx + k) % W;
	return x + W * z;
}

// ---- light (EvoLight)
void k_light_clear(int o) {
	if (o < PI[PI_L_W] * PI[PI_L_H] * LAYERS) { LAI[o] = 0; LDARK[o] = 0; }
}
// Light slot of a crown this high at p (EvoLight.layer_of)
// Height layers (EvoLight.layer_of): each P_LAYERH thick, the last takes the rest
int layer_of(float h) {
	return clamp(int((h + 0.001) / max(P[P_LAYERH], 0.01)), 0, LAYERS - 1);
}
int light_slot(vec3 p, float h) {
	return cell_in(p, P[P_L_CELL], PI[PI_L_W], PI[PI_L_H]) * LAYERS + layer_of(h);
}
// A body (EvoLight.body): one cylinder, height H from the ground, width W. At size s:
// (0, 0, radius, height)
// Lifespan at aging speed a (EvoRegistry.life_of)
float life_of(float a) { return a < 0.05 ? 1e30 : max(mix(P[P_MAXAGE], P[P_MINAGE], (a - 0.1) / 0.9), 1.0); }   // (0: immortal)
// Mass per unit of its area (height x width) (EvoLight.leaf_density): thin shade leaves weigh less
float leaf_density(float lo, float photo) {
	return P[P_LME] > 0.0 ? 1.0 - min(photo * 2.0, 1.0) * (1.0 - pow(clamp(lo, 1e-4, 1.0), P[P_LME])) : 1.0;
}
vec4 body_v(float H, float W, float s, float dens) {
	float f = s / sqrt(max(H * W * dens, 1e-6));
	return vec4(0.0, 0.0, f * 0.5 * W, f * H);
}
vec4 body_of(int o, float s) { return body_v(GEN[o + G_MAXS], GEN[o + G_WIDTH], s, leaf_density(GEN[o + G_LOPT], GEN[o + G_PHOTO])); }
vec4 body_q(int qg, float s) { return body_v(QGEN[qg + G_MAXS], QGEN[qg + G_WIDTH], s, leaf_density(QGEN[qg + G_LOPT], QGEN[qg + G_PHOTO])); }
float height_of(int o, float s) { return body_of(o, s).w; }
float crown_of(int o, float s) { return 2.0 * body_of(o, s).z; }     // crown width
float adult_mass(int o) { float W = GEN[o + G_WIDTH]; return max(GEN[o + G_MAXS] * W * leaf_density(GEN[o + G_LOPT], GEN[o + G_PHOTO]), 1e-6); }
// Mass that costs upkeep (EvoLight.upkeep_mass): a plant none (its leaves cost by their area)
// Life stages (EvoPopulation.stage_mass): the adult mass of agent i's stage s
float stage_mass(int i, int s) {
	int b = i * LG + clamp(s, 0, max(ai(i, I_NST), 1) - 1) * G;
	float W = LIFE[b + G_WIDTH];
	return max(LIFE[b + G_MAXS] * W * leaf_density(LIFE[b + G_LOPT], LIFE[b + G_PHOTO]), 1e-6);
}
// its body is its life stage's (within the soil's whole units: a jump's stock may
// stop a unit short per element, and healing can't take less than a unit)
bool is_whole(float mass, float adult) { return mass >= adult * 0.999 - float(NE) / P[P_SS]; }
// the mass its stores and jumps count by: its life stage's once it is whole
float whole_mass(int i) {
	float m = af(i, F_BIOMASS), a = adult_mass(i * G);
	return is_whole(m, a) ? max(m, a) : m;
}
// What a body of mass m must have in its stores to become one of mass m2 (EvoCosts.jump_needs):
// elements, energy; nothing for a smaller body
vec2 jump_needs(float m, float m2, float reserve) {
	return m2 <= m ? vec2(0.0) : vec2(m2 - m, (m2 - m) * P[P_GROW_COST] + reserve * P[P_ECAP] * m2);
}
bool can_hold(float m, vec2 need) {               // can its stores ever hold that? (EvoCosts.can_hold)
	return need.x <= P[P_ELCAP] * m * 1.00001 + 1e-4 && need.y <= P[P_ECAP] * m * 1.00001 + 1e-4;
}
// Offspring mass it can pay from this stock and energy, beyond `keep` (EvoCosts.seed_mass)
float seed_mass(float m, float stock, float e, vec2 keep) {
	return min(stock - keep.x, (e - max(P[P_KEEP] * P[P_ECAP] * m, keep.y)) / max(P[P_GROW_COST] + P[P_CHILD_E], 1e-6));
}
float upkeep_mass(float m, float photo) {
	return m - min(photo * 2.0, 1.0) * m;
}
void outer_seen(vec4 bd) { atomicMax(HDR[H_OUTER], floatBitsToInt(max(bd.x * 0.5, bd.z) + 0.01)); }
// Exclusion (EvoWorld.fits): does body a at p touch the stem or crown of a living plant
// (not i)? Plants in the plant grid (rebuilt every few steps) within reach.
// crowns: crown against crown counts (seeds); growing, crowns may overlap (crowd_share)
// Solid parts (EvoLight.solid_hit): its core (core_share x its crown's width, at least
// size_step, at most its crown; from the ground to its top) and its top (top_thickness m of its
// crown under its top); exclusion 1: its whole crown (crowns: crown against crown counts)
float core_radius(float r) { return P[P_CORE] > 0.0 ? max(P[P_CORE] * r, min(P[P_CORE_MIN] * 0.5, r)) : 0.0; }
bool solid_on() { return P[P_EXCL] > 0.5 || P[P_CORE] > 0.0 || P[P_TOPT] > 0.0; }
bool touches(vec4 a, vec4 b, float d2, bool crowns) {
	float sa = a.x * 0.5, sb = b.x * 0.5;
	float far = max(sa, a.z) + max(sb, b.z);
	if (d2 >= far * far) return false;
	if (P[P_EXCL] > 0.5) {                        // its crown and its stem under it
		if (crowns && a.y < b.w && b.y < a.w && d2 < (a.z + b.z) * (a.z + b.z)) return true;   // crowns
		if (a.y > 0.0 && b.y > 0.0 && d2 < (sa + sb) * (sa + sb)) return true;       // stems
		if (a.y > b.y && d2 < (sa + b.z) * (sa + b.z)) return true;                  // its stem in a crown
		return b.y > a.y && d2 < (a.z + sb) * (a.z + sb);                            // its crown on a stem
	}
	float ra = core_radius(a.z), rb = core_radius(b.z);
	float ta = min(P[P_TOPT], a.w), tb = min(P[P_TOPT], b.w);
	if (ra > 0.0 && rb > 0.0 && d2 < (ra + rb) * (ra + rb)) return true;                    // core and core
	if (ra > 0.0 && tb > 0.0 && a.w > b.w - tb + 0.01 && d2 < (ra + b.z) * (ra + b.z)) return true; // its core into the other's top
	if (rb > 0.0 && ta > 0.0 && b.w > a.w - ta + 0.01 && d2 < (a.z + rb) * (a.z + rb)) return true; // the other's core into its top
	if (ta > 0.0 && tb > 0.0 && a.w - ta < b.w - 0.01 && b.w - tb < a.w - 0.01) return true;              // top and top
	return false;
}
// step > 0 (growth): a neighbour that grows in the same step (same metabolism turn) is
// taken at the most it can grow in it (both side by side: neither grows into the other)
bool fits(int i, vec3 p, vec4 a, float step) {
	int S = max(PI[PI_METAB_EVERY], 1);
	int W = PI[PI_SG_W], H = PI[PI_SG_H];
	float cell = P[P_SG_CELL];
	float reach = max(a.x * 0.5, a.z) + intBitsToFloat(max(HDR[H_OUTER], 0)) + 0.01;
	int r = min(int(ceil(reach / cell)), (min(W, H) - 1) / 2);
	int cx = clamp(int(p.x / cell), 0, W - 1), cz = clamp(int(p.z / cell), 0, H - 1);
	float sx = P[P_WX], sz = P[P_WZ];
	for (int k = 0; k <= r; k++) {
		int per = k == 0 ? 1 : 8 * k;
		for (int idx = 0; idx < per; idx++) {
			int c = ring_cell(cx, cz, k, idx, W, H);
			for (int t = SG_START[c]; t < SG_START[c + 1]; t++) {
				int j = SG_ITEMS[t];
				if (j == i || ai(j, I_STATE) != ALIVE || ai(j, I_TIER) != 0) continue;
				vec3 q = pos_of(j);
				float dx = wrapd(q.x - p.x, sx), dz = wrapd(q.z - p.z, sz);
				float sj = af(j, F_SIZE);
				if (step > 0.0 && j % S == i % S) {
					float mj = af(j, F_BIOMASS);
					sj = max(sj, size_of(mj + GEN[j * G + G_GROWTH] * P[P_GROW_RATE] * mj * step));
				}
				if (touches(a, body_of(j * G, sj), dx * dx + dz * dz, step <= 0.0)) return false;
			}
		}
	}
	return true;
}
// Rule adult_room (EvoWorld.room_to_grow): would the adult body a at p fit among its neighbours'
// adult bodies? The adult body: its last life stage's, full size (w 0: it moves, flies or is
// dormant: no limit). bi >= 0 (k_excl_cull): against older plants only (born before bi, or then
// with a lower slot than i); seeds (k_jump_check): not against those that sprouted with it in a higher slot.
vec4 adult_of(int i) {
	int b = i * LG + (max(ai(i, I_NST), 1) - 1) * G;
	if (LIFE[b + G_MOB] > 0.05 || LIFE[b + G_FLY] > 0.05 || LIFE[b + G_DORM] > 0.5) return vec4(0.0);
	return vec4(0.0, 0.0, 0.5 * LIFE[b + G_WIDTH], LIFE[b + G_MAXS]);
}
bool room_to_grow(int i, vec3 p, vec4 a, int bi, bool seeds) {
	if (P[P_AROOM] < 0.5 || a.w <= 0.0) return true;
	int W = PI[PI_SG_W], H = PI[PI_SG_H];
	float cell = P[P_SG_CELL];
	float reach = a.z + intBitsToFloat(max(HDR[H_ADULT_OUTER], 0)) + 0.01;
	int r = min(int(ceil(reach / cell)), (min(W, H) - 1) / 2);
	int cx = clamp(int(p.x / cell), 0, W - 1), cz = clamp(int(p.z / cell), 0, H - 1);
	for (int k = 0; k <= r; k++) {
		int per = k == 0 ? 1 : 8 * k;
		for (int idx = 0; idx < per; idx++) {
			int c = ring_cell(cx, cz, k, idx, W, H);
			for (int t = SG_START[c]; t < SG_START[c + 1]; t++) {
				int j = SG_ITEMS[t];
				if (j == i || ai(j, I_STATE) != ALIVE || ai(j, I_TIER) != 0) continue;
				if (bi >= 0 && (ai(j, I_BORN) > bi || (ai(j, I_BORN) == bi && j > i))) continue;
				if (seeds && j > i && af(j, F_STAGET) == -0.5) continue;   // (SPROUTED)
				vec3 q = pos_of(j);
				float dx = wrapd(q.x - p.x, P[P_WX]), dz = wrapd(q.z - p.z, P[P_WZ]);
				float d2 = dx * dx + dz * dz;
				if (d2 >= reach * reach) continue;
				vec4 b = adult_of(j);
				if (b.w > 0.0 && touches(a, b, d2, true)) return false;
			}
		}
	}
	return true;
}
// Area two discs (radii r1, r2, centres d apart) share (EvoLight.disc_overlap)
float disc_overlap(float r1, float r2, float d) {
	if (d >= r1 + r2) return 0.0;
	float rm = min(r1, r2);
	if (d <= abs(r1 - r2)) return 3.14159265 * rm * rm;
	float a1 = r1 * r1 * acos(clamp((d * d + r1 * r1 - r2 * r2) / (2.0 * d * r1), -1.0, 1.0));
	float a2 = r2 * r2 * acos(clamp((d * d + r2 * r2 - r1 * r1) / (2.0 * d * r2), -1.0, 1.0));
	float a3 = 0.5 * sqrt(max((-d + r1 + r2) * (d + r1 - r2) * (d - r1 + r2) * (d + r1 + r2), 0.0));
	return a1 + a2 - a3;
}
// Exclusion (EvoWorld._crowd_shares): the part of plant i's crown (a, at p) inside other
// crowns (heights overlapping) gets no light, unless its top is higher (it overtops them; as
// tall: both lose it): its share is 1 - that part / its crown
float crowd_share(int i, vec3 p, vec4 a) {
	float area = 3.14159265 * a.z * a.z;
	if (area <= 0.0) return 1.0;
	int W = PI[PI_SG_W], H = PI[PI_SG_H];
	float cell = P[P_SG_CELL];
	float reach = a.z + intBitsToFloat(max(HDR[H_OUTER], 0)) + 0.01;
	int r = min(int(ceil(reach / cell)), (min(W, H) - 1) / 2);
	int cx = clamp(int(p.x / cell), 0, W - 1), cz = clamp(int(p.z / cell), 0, H - 1);
	float sx = P[P_WX], sz = P[P_WZ];
	float lost = 0.0;
	for (int k = 0; k <= r; k++) {
		int per = k == 0 ? 1 : 8 * k;
		for (int idx = 0; idx < per; idx++) {
			int c = ring_cell(cx, cz, k, idx, W, H);
			for (int t = SG_START[c]; t < SG_START[c + 1]; t++) {
				int j = SG_ITEMS[t];
				if (j == i || ai(j, I_STATE) != ALIVE || ai(j, I_TIER) != 0) continue;
				vec4 b = body_of(j * G, af(j, F_SIZE));
				if (!(a.y < b.w && b.y < a.w) || a.w > b.w) continue;
				vec3 q = pos_of(j);
				float dx = wrapd(q.x - p.x, sx), dz = wrapd(q.z - p.z, sz);
				lost += disc_overlap(a.z, b.z, sqrt(dx * dx + dz * dz));
			}
		}
	}
	return clamp(1.0 - lost / area, 0.0, 1.0);
}
// A crown (disc of diameter crown_of) counts one crown per unit of ground, spread
// over the cells whose centre it covers (all in one cell when it's smaller than a cell).
float crown_leaf(float d) { float inv = 1.0 / P[P_L_CELL]; return d * d * 0.7853982 * inv * inv; }
bool in_crown(int dx, int dz, int cx, int cz, float fx, float fz, float r2) {
	float ddx = float(cx + dx) - fx;
	float ddz = float(cz + dz) - fz;
	return ddx * ddx + ddz * ddz <= r2 || (dx == 0 && dz == 0);
}
// Leaf area the plant puts in each of its cells (quantized as stored); m: how many cells
float crown_per(vec3 q, float d, out int m) {
	float inv = 1.0 / P[P_L_CELL];
	float r = 0.5 * d * inv;
	float leaf = crown_leaf(d);
	m = 1;
	if (r > 0.5) {
		int W = PI[PI_L_W], H = PI[PI_L_H];
		int cx = clamp(int(q.x * inv), 0, W - 1), cz = clamp(int(q.z * inv), 0, H - 1);
		float fx = q.x * inv - 0.5, fz = q.z * inv - 0.5;
		int R = int(ceil(r));
		m = 0;
		for (int dz = -R; dz <= R; dz++)
			for (int dx = -R; dx <= R; dx++)
				if (in_crown(dx, dz, cx, cz, fx, fz, r * r)) m++;
	}
	return float(int(min(leaf / float(m), 1.0) * LS)) / LS;   // (one crown's worth per cell at most, as EvoLight)
}
// In the canopy: plants, and movers that live on light (photo > 0.05)
bool in_canopy(int i) {
	int t = ai(i, I_TIER);
	return ai(i, I_STATE) == ALIVE && t != 2 && (t == 0 || GEN[i * G + G_PHOTO] > 0.05);
}
// Germination (EvoWorld.light_ok): light L near best light lo, further for a low
// specialisation s (EvoLight.germ_factor)
bool light_ok(float L, float lo, float s) {
	float wdw = pow(max(P[P_GWIN], 1.0), 0.5 / max(s, 1e-3));
	return L >= lo / wdw - 1e-6 && L <= lo * wdw + 1e-6;
}
// Its tier from its genes at o (EvoPopulation._tier_of): 2 dormant, 1 moves, 0 not
int tier_of(int o) {
	if (GEN[o + G_DORM] > 0.5) return 2;
	return (GEN[o + G_MOB] > 0.05 || GEN[o + G_FLY] > 0.05) ? 1 : 0;
}
// Darkness of one crown's worth (EvoLight: dark): crown_darkness, every crown alike
float crown_dark(vec4 bd) { return P[P_DARK]; }
void k_light_add(int i) {
	if (i >= count() || !in_canopy(i)) return;
	vec4 bd = body_of(i * G, af(i, F_SIZE));
	vec3 q = pos_of(i);
	float d = 2.0 * bd.z;
	int m;
	int per = int(crown_per(q, d, m) * LS);
	int pd = int(float(per) * crown_dark(bd));
	float h = bd.w;
	int b = layer_of(h);
	if (m == 1) { int sl = light_slot(q, h); atomicAdd(LAI[sl], per); atomicAdd(LDARK[sl], pd); return; }
	int W = PI[PI_L_W], H = PI[PI_L_H];
	float inv = 1.0 / P[P_L_CELL];
	float r = 0.5 * d * inv;
	int cx = clamp(int(q.x * inv), 0, W - 1), cz = clamp(int(q.z * inv), 0, H - 1);
	float fx = q.x * inv - 0.5, fz = q.z * inv - 0.5;
	int R = int(ceil(r));
	for (int dz = -R; dz <= R; dz++)
		for (int dx = -R; dx <= R; dx++)
			if (in_crown(dx, dz, cx, cz, fx, fz, r * r)) {
				int c = ((cx + dx) % W + W) % W + W * (((cz + dz) % H + H) % H);
				atomicAdd(LAI[c * LAYERS + b], per);
				atomicAdd(LDARK[c * LAYERS + b], pd);
			}
}
void k_light_cells(int c) {
	if (c >= PI[PI_L_W] * PI[PI_L_H]) return;
	float acc = 0.0;
	int o = c * LAYERS;
	for (int b = LAYERS - 1; b >= 0; b--) {
		LABOVE[o + b] = acc;
		acc += float(LDARK[o + b]) / LS;
	}
	LTOTAL[c] = acc;
}
// A plant's share of what its layer makes in a cell (EvoLight.update): 1 / the crowns'
// worth of leaves in it (its own too; less than one: 1)
float layer_share(float L) { return 1.0 / max(L, 1.0); }
// Shade: in each cell of its crown, the light reaching its layer (what the crowns above let
// through) and its share of the layer; the plant gets the averages over its crown
void k_light_plants(int i) {
	if (i >= count() || !in_canopy(i)) return;
	float s = af(i, F_SIZE);
	vec4 bd = body_of(i * G, s);
	if (ai(i, I_TIER) == 0) outer_seen(bd);
	vec3 root = pos_of(i);
	vec3 q = root;
	float h = bd.w;
	float d = 2.0 * bd.z;
	int o = light_slot(q, h);
	int m;
	float own = crown_per(q, d, m);
	float L;
	float part;
	if (m == 1) {
		L = exp(-LABOVE[o]);
		part = layer_share(float(LAI[o]) / LS);
	} else {
		int W = PI[PI_L_W], H = PI[PI_L_H];
		int b = o % LAYERS;
		float inv = 1.0 / P[P_L_CELL];
		float r = 0.5 * d * inv;
		int cx = clamp(int(q.x * inv), 0, W - 1), cz = clamp(int(q.z * inv), 0, H - 1);
		float fx = q.x * inv - 0.5, fz = q.z * inv - 0.5;
		int R = int(ceil(r));
		float sum = 0.0;
		float ps = 0.0;
		for (int dz = -R; dz <= R; dz++)
			for (int dx = -R; dx <= R; dx++)
				if (in_crown(dx, dz, cx, cz, fx, fz, r * r)) {
					int c = (((cx + dx) % W + W) % W + W * (((cz + dz) % H + H) % H)) * LAYERS + b;
					sum += exp(-LABOVE[c]);
					ps += layer_share(float(LAI[c]) / LS);
				}
		L = sum / float(m);
		part = ps / float(m);
	}
	saf(i, F_LIGHT, L);
	saf(i, F_SHARE, P[P_EXCL] > 0.5 ? (ai(i, I_TIER) == 0 ? crowd_share(i, root, bd) : 1.0) : part);   // (exclusion: overlap gets no light)
}
// Light reaching a seed this high at p: every leaf at its height or above
float sprout_light(vec3 p, float h) {
	int o = light_slot(p, h);
	return exp(-(LABOVE[o] + float(LDARK[o]) / LS));
}
float shade_at(vec3 p, float h) { return exp(-LABOVE[light_slot(p, h)]); }
// Its leaves' light curve (EvoLight.response): energy in per unit of leaf x lo: a Gaussian on
// the log of light, peak at L = lo, s (its specialisation) high, light_spread / s wide
float response(float L, float lo, float s) {
	if (L <= 0.0) return 0.0;
	float z = log(L / max(lo, 1e-3)) * s / max(P[P_LSPREAD], 0.01);
	return s * exp(-0.5 * z * z);
}

// ---- scent (EvoScent)
int scent_cell(vec3 p) { return cell_in(p, P[P_SC_CELL], PI[PI_SC_W], PI[PI_SC_H]); }
void k_scent_deposit(int i) {
	if (i >= count()) return;
	int E = max(PI[PI_SCENT_EVERY], 1);
	if (i % E != PI[PI_TICK] % E) return;
	int st = ai(i, I_STATE);
	if (st == FREE) return;
	int c = scent_cell(pos_of(i)) * SCH;
	if (st == CORPSE) {
		atomicAdd(SCD[c + NE], int(af(i, F_BIOMASS) * SCS));
	} else {
		vec4 e = elem_of(i);
		for (int k = 0; k < NE; k++) atomicAdd(SCD[c + k], int(e[k] * SCS));
	}
}
void k_scent_spread(int c) {
	int W = PI[PI_SC_W];
	int H = PI[PI_SC_H];
	if (c >= W * H) return;
	int x = c % W;
	int z = c / W;
	int l = (x - 1 + W) % W + W * z;
	int r = (x + 1) % W + W * z;
	int u = x + W * ((z - 1 + H) % H);
	int d = x + W * ((z + 1) % H);
	float fade = P[P_FADE];
	float spread = P[P_SPREAD];
	float keep = fade * (1.0 - 4.0 * spread);
	for (int k = 0; k < SCH; k++) {
		float v = SCF[c * SCH + k] * keep + fade * spread * (SCF[l * SCH + k] + SCF[r * SCH + k]
				+ SCF[u * SCH + k] + SCF[d * SCH + k]);
		SCT[c * SCH + k] = v + float(SCD[c * SCH + k]) / SCS;
		SCD[c * SCH + k] = 0;
	}
}
void k_scent_copy(int o) { if (o < PI[PI_SC_W] * PI[PI_SC_H] * SCH) SCF[o] = SCT[o]; }
float smell_value(int x, int z, vec4 diet, float scav) {
	int o = (x + PI[PI_SC_W] * z) * SCH;
	float v = SCF[o + NE] * scav;
	for (int k = 0; k < NE; k++) v += SCF[o + k] * diet[k];
	return v;
}

// ---- brain (sys_brain.gd): sense, then the best action
float food_value(int j, vec4 diet) {
	vec4 e = elem_of(j);
	return dot(diet, e) / max(af(j, F_BIOMASS), 1e-6);
}
float curve(int kind, float x, float mid, float steep, bool inv) {
	x = clamp(x, 0.0, 1.0);
	if (inv) x = 1.0 - x;
	if (kind == 1) return pow(x, max(steep, 0.01));
	if (kind == 2) return 1.0 / (1.0 + exp(-steep * (x - mid)));
	return x;
}
void sense(int i) {
	int o = i * G;
	vec3 me = pos_of(i);
	float my_size = af(i, F_SIZE);
	float rng = GEN[o + G_RANGE];
	float r2 = rng * rng;
	float bite = GEN[o + G_BITE];
	float scav = GEN[o + G_SCAV];
	vec4 diet = vec4(1.0, 0.0, 0.0, 0.0);         // (what food is worth: its sugar)
	int best_food = -1;
	float best_score = 0.0;
	float food_d = 1e30;
	float food_v = 0.0;
	int thr = -1;
	float thr_d = 1e30;
	int kin = 0;
	vec3 kin_sum = vec3(0.0);
	int crowd = 0;
	float sx = P[P_WX];
	float sz = P[P_WZ];
	int my_line = ai(i, I_LINEAGE);
	vec4 my_elem = elem_of(i);
	float my_mass = max(af(i, F_BIOMASS), 1e-6);

	// 1) movers around
	{
		int W = PI[PI_MG_W];
		int H = PI[PI_MG_H];
		float cell = P[P_MG_CELL];
		int r = min(int(ceil(rng / cell)), (min(W, H) - 1) / 2);
		int cx = clamp(int(me.x / cell), 0, W - 1);
		int cz = clamp(int(me.z / cell), 0, H - 1);
		int seen = 0;
		int scan = 0;
		for (int k = 0; k <= r && scan < SCAN_MAX; k++) {
			if (k > 0 && seen >= MOVERS_MAX) break;
			int per = k == 0 ? 1 : 8 * k;
			for (int idx = 0; idx < per && scan < SCAN_MAX; idx++) {
				int c = ring_cell(cx, cz, k, idx, W, H);
				for (int t = MG_START[c]; t < MG_START[c + 1]; t++) {
					if (++scan > SCAN_MAX) break;
					int j = MG_ITEMS[t];
					if (j == i) continue;
					vec3 q = pos_of(j);
					float dx = wrapd(q.x - me.x, sx);
					float dz = wrapd(q.z - me.z, sz);
					float d2 = dx * dx + dz * dz;
					if (d2 > r2) continue;
					seen++;
					crowd++;
					if (seen > MOVERS_MAX * 2) break;
					float sj = af(j, F_SIZE);
					if (bite > 0.05 && my_size >= sj * 0.8) {
						float v = food_value(j, diet);
						if (v > 0.12) {
							float dist = sqrt(d2);
							float s = v * min(af(j, F_BIOMASS), 1.0) / (1.0 + dist);
							if (s > best_score) { best_score = s; best_food = j; food_d = dist; food_v = v; }
						}
					}
					if (ai(j, I_LINEAGE) == my_line) {
						kin++;
						kin_sum += vec3(dx, q.y - me.y, dz);
					}
					int jo = j * G;
					if (sj >= my_size * 0.8 && GEN[jo + G_BITE] > 0.05 && d2 < thr_d * thr_d) {
						if (my_elem.x / my_mass > 0.12) { thr = j; thr_d = sqrt(d2); }
					}
				}
			}
		}
	}
	// 2) plants and corpses
	if (bite > 0.05) {
		int W = PI[PI_SG_W];
		int H = PI[PI_SG_H];
		float cell = P[P_SG_CELL];
		int r = min(int(ceil(rng / cell)), (min(W, H) - 1) / 2);
		int cx = clamp(int(me.x / cell), 0, W - 1);
		int cz = clamp(int(me.z / cell), 0, H - 1);
		int checks = 0;
		bool done = false;
		int scan = 0;
		for (int k = 0; k <= r && !done && scan < SCAN_MAX; k++) {
			if (k > 0 && (checks >= FOOD_MAX || (best_food >= 0 && checks >= FOOD_ENOUGH))) break;
			int per = k == 0 ? 1 : 8 * k;
			for (int idx = 0; idx < per && scan < SCAN_MAX; idx++) {
				int c = ring_cell(cx, cz, k, idx, W, H);
				for (int t = SG_START[c]; t < SG_START[c + 1]; t++) {
					if (++scan > SCAN_MAX) break;
					int j = SG_ITEMS[t];
					int st = ai(j, I_STATE);
					if (st == FREE || (st == ALIVE && ai(j, I_TIER) != 0)) continue;
					vec3 q = pos_of(j);
					float dx = wrapd(q.x - me.x, sx);
					float dz = wrapd(q.z - me.z, sz);
					float d2 = dx * dx + dz * dz;
					if (d2 > r2) continue;
					float v = 0.0;
					if (st == CORPSE) {
						if (scav <= 0.01) continue;
						v = scav * (0.5 + 0.5 * food_value(j, diet));
					} else {
						v = food_value(j, diet);
					}
					checks++;
					if (v > 0.12) {
						float dist = sqrt(d2);
						float s = v * min(af(j, F_BIOMASS), 1.0) / (1.0 + dist);
						if (s > best_score) { best_score = s; best_food = j; food_d = dist; food_v = v; }
					}
					if (checks >= FOOD_MAX) break;
				}
				if (checks >= FOOD_MAX) { done = true; break; }
			}
		}
	}
	sai(i, I_FOOD, best_food);
	sai(i, I_THREAT, thr);
	set_vec(i, F_KIN, kin > 0 ? kin_sum / float(kin) : vec3(0.0));

	// smell
	float smell = GEN[o + G_SMELL];
	float scent = 0.0;
	set_vec(i, F_SDIR, vec3(0.0));
	if (smell > 0.01 && bite > 0.05) {
		int W = PI[PI_SC_W];
		int H = PI[PI_SC_H];
		float cell = P[P_SC_CELL];
		int x = clamp(int(me.x / cell), 0, W - 1);
		int z = clamp(int(me.z / cell), 0, H - 1);
		float here = smell_value(x, z, diet, scav);
		float gx = smell_value((x + 1) % W, z, diet, scav) - smell_value((x - 1 + W) % W, z, diet, scav);
		float gz = smell_value(x, (z + 1) % H, diet, scav) - smell_value(x, (z - 1 + H) % H, diet, scav);
		scent = clamp(here * smell * P[P_SCENT_SCALE], 0.0, 1.0);
		vec3 g = vec3(gx, 0.0, gz);
		if (dot(g, g) > 1e-8) set_vec(i, F_SDIR, normalize(g));
	}

	// inputs
	float cap = max(af(i, F_BIOMASS) * P[P_ECAP], 1e-6);
	int b = i * AFS + F_INPUTS;
	AF[b + IN_HUNGER] = clamp(1.0 - af(i, F_ENERGY) / cap, 0.0, 1.0);
	AF[b + IN_GROWN] = clamp(af(i, F_BIOMASS) / max(adult_mass(o), 1e-6), 0.0, 1.0);
	AF[b + IN_FOOD_NEAR] = best_food >= 0 ? clamp(1.0 - food_d / rng, 0.0, 1.0) : 0.0;
	AF[b + IN_FOOD_QUALITY] = clamp(food_v, 0.0, 1.0);
	AF[b + IN_FOOD_SCENT] = scent;
	AF[b + IN_FOOD_ANY] = max(best_food >= 0 ? 1.0 : 0.0, scent);
	AF[b + IN_THREAT_NEAR] = thr >= 0 ? clamp(1.0 - thr_d / rng, 0.0, 1.0) : 0.0;
	AF[b + IN_KIN_NEAR] = clamp(float(kin) / 5.0, 0.0, 1.0);
	AF[b + IN_CROWD] = clamp(float(crowd) / 12.0, 0.0, 1.0);
	AF[b + IN_LIGHT] = P[P_SKY];
	AF[b + IN_AGE] = clamp(af(i, F_AGE) / life_of(GEN[o + G_AGING]), 0.0, 1.0);   // its wear
}
void choose(int i) {
	int o = i * G;
	int b = i * AFS + F_INPUTS;
	int mode = ai(i, I_MODE);
	int best = 0;
	float best_s = -1.0;
	for (int a = 0; a < NA; a++) {
		float s = GEN[o + ACT_W[a]];
		if (s > 0.0) {
			for (int c = 0; c < NCONS; c++) {
				int ci = o + CONS_IDX[a * NCONS + c];
				int inp = int(GEN[ci]);
				if (inp <= 0 || inp >= NI) continue;
				s *= curve(int(GEN[ci + 1]), AF[b + inp], GEN[ci + 2], GEN[ci + 3], GEN[ci + 4] > 0.5);
			}
			if (a == mode) s *= GEN[o + G_COMMIT];
		}
		if (a == 0 || s > best_s) { best_s = s; best = a; }
	}
	sai(i, I_MODE, best);
}
void k_brain(int i) {
	if (i >= count() || ai(i, I_STATE) != ALIVE || ai(i, I_TIER) != 1) return;
	int think = max(int(GEN[i * G + G_THINK]) * PI[PI_BRAIN_EVERY], 1);
	if ((i + PI[PI_TICK]) % think != 0) return;
	sense(i);
	choose(i);
}

// ---- act (sys_act.gd): movement; a forager next to its food asks for a bite
vec2 move_toward2(vec2 from, vec2 to, float delta) {
	vec2 d = to - from;
	float l = length(d);
	if (l <= delta || l < 1e-9) return to;
	return from + d / l * delta;
}
float move_toward1(float from, float to, float delta) {
	if (abs(to - from) <= delta) return to;
	return from + sign(to - from) * delta;
}
vec3 wander(int i, float speed, float dt) {
	float a = af(i, F_WANDER) + (rnd() * 4.0 - 2.0) * dt;
	saf(i, F_WANDER, a);
	return vec3(cos(a), 0.0, sin(a)) * speed;
}
vec3 desired(int i, float speed, float dt) {
	int mode = ai(i, I_MODE);
	if (mode == ACT_FORAGE) {
		int f = ai(i, I_FOOD);
		if (f >= 0 && ai(f, I_STATE) != FREE) {
			vec3 d = wdelta(pos_of(i), pos_of(f));
			d.y = 0.0;
			float reach = (af(i, F_SIZE) + af(f, F_SIZE)) * 0.5 + 0.3;
			if (length(d) <= reach) {
				float have = af(f, F_BIOMASS);
				if (have > 1e-6) {
					float amount = min(GEN[i * G + G_BITE] * P[P_BITE_RATE] * max(af(i, F_SIZE), 0.2) * dt, have);
					saf(i, F_BITE_AMT, amount);
					atomicAdd(AI[f * AIS + I_DEMAND], int(ceil(amount * BS)));
				}
				return vec3(0.0);
			}
			return length(d) > 1e-9 ? normalize(d) * speed : vec3(0.0);
		}
		vec3 sd = vec_of(i, F_SDIR);
		if (dot(sd, sd) > 0.0) return sd * speed;
		return wander(i, speed * 0.6, dt);
	}
	if (mode == ACT_FLEE) {
		int t = ai(i, I_THREAT);
		if (t >= 0 && ai(t, I_STATE) == ALIVE) {
			vec3 d = wdelta(pos_of(t), pos_of(i));
			d.y = 0.0;
			if (dot(d, d) > 1e-6) return normalize(d) * speed;
		}
		return wander(i, speed, dt);
	}
	if (mode == ACT_FLOCK) {
		vec3 k = vec_of(i, F_KIN);
		k.y = 0.0;
		vec3 to_kin = length(k) > 2.0 ? normalize(k) * speed * 0.6 : vec3(0.0);
		return to_kin + wander(i, speed * 0.3, dt);
	}
	if (mode == ACT_REST) return vec3(0.0);
	return wander(i, speed * 0.5, dt);
}
void k_act(int i) {
	if (i >= count() || ai(i, I_STATE) != ALIVE || ai(i, I_TIER) != 1) return;
	atomicAdd(HDR[H_MOVERS_NOW], 1);
	rng_seed(i, 1);
	saf(i, F_BITE_AMT, 0.0);
	float dt = P[P_DT];
	int o = i * G;
	float speed = GEN[o + G_MOB] * P[P_MAX_SPEED];
	float flyer = GEN[o + G_FLY];
	if (flyer > 0.05) speed = max(speed, flyer * P[P_MAX_SPEED]);
	vec3 want = i == PI[PI_CTRL] ? vec3(P[P_CTRL], 0.0, P[P_CTRL + 1]) * speed : desired(i, speed, dt);
	vec3 v = vec_of(i, F_VEL);
	vec2 hv = move_toward2(v.xz, want.xz, max(speed, 0.5) * 3.0 * dt);
	vec3 p0 = pos_of(i);
	vec3 q = p0 + vec3(hv.x, 0.0, hv.y) * dt;
	float alt = 0.0;
	if (flyer > 0.05) {
		alt = flyer * P[P_FLY_H];
		int mode = ai(i, I_MODE);
		int f = ai(i, I_FOOD);
		if (mode == ACT_REST || (mode == ACT_FORAGE && f >= 0 && length(wdelta(p0, pos_of(f))) < 6.0)) alt = 0.0;
	}
	q.y = move_toward1(p0.y, alt, max(speed, 1.0) * 0.8 * dt);
	set_vec(i, F_VEL, vec3(hv.x, (q.y - p0.y) / max(dt, 1e-6), hv.y));
	set_pos(i, wrap_pos(q));
}
// each food: gives min(demand, what it has), shared by its eaters
void k_bite_resolve(int j) {
	if (j >= count()) return;
	int dem = AI[j * AIS + I_DEMAND];
	if (dem <= 0) return;
	AI[j * AIS + I_DEMAND] = 0;
	float D = float(dem) / BS;
	saf(j, F_BITE_DEM, D);
	int st = ai(j, I_STATE);
	sai(j, I_WASC, st == CORPSE ? 1 : 0);
	float have = af(j, F_BIOMASS);
	if (have <= 1e-6 || st == FREE) {
		set_vec(j, F_BITTEN, vec3(0.0));
		AF[j * AFS + F_BITTEN + 3] = 0.0;
		return;
	}
	float take = min(D, have);
	float s = take / have;
	vec4 e = elem_of(j);
	vec4 bit = e * s * (have / max(have + af(j, F_STOCK), 1e-6));   // (a bite takes body: its elements less its stock's)
	set_elem(j, e - bit);
	int b = j * AFS + F_BITTEN;
	AF[b] = bit.x; AF[b + 1] = bit.y; AF[b + 2] = bit.z; AF[b + 3] = bit.w;
	float left = have - take;
	saf(j, F_BIOMASS, left);
	if (st != ALIVE || ai(j, I_TIER) != 0) saf(j, F_SIZE, min(af(j, F_SIZE), size_of(left)));   // (a living plant keeps its shape; a corpse never grows)
	if (st == ALIVE) {
		if (left < 0.005) {
			kill(j, D_EATEN);
		} else if (ai(j, I_TIER) == 1) {
			int jo = j * G;
			float adult = adult_mass(jo);
			if (left < adult * 0.6) kill(j, D_EATEN);   // (below 60 % of its life stage's body)
		}
	}
}
void k_eat(int i) {
	if (i >= count() || ai(i, I_STATE) != ALIVE) return;
	float amt = af(i, F_BITE_AMT);
	if (amt <= 0.0) return;
	saf(i, F_BITE_AMT, 0.0);
	int f = ai(i, I_FOOD);
	if (f < 0) return;
	float D = af(f, F_BITE_DEM);
	if (D <= 0.0) return;
	float frac = amt / D;
	int fb = f * AFS + F_BITTEN;
	vec4 got = vec4(AF[fb], AF[fb + 1], AF[fb + 2], AF[fb + 3]) * frac;
	bool corpse = ai(f, I_WASC) == 1;
	int o = i * G;
	float mass = af(i, F_BIOMASS);
	float cap = mass * P[P_ECAP];
	float e = af(i, F_ENERGY);
	// healing from food (its own proportions): back to its life stage's body
	float target = adult_mass(o);
	vec4 el = elem_of(i);
	if (mass < target && e > 0.0) {
		vec4 comp = comp_of(o);
		float g = min(target - mass, e / max(P[P_GROW_COST], 1e-6));
		for (int k = 0; k < NE; k++) if (comp[k] > 1e-6) g = min(g, got[k] / comp[k]);
		if (g > 1e-6) {
			el += comp * g;
			got -= comp * g;
			mass += g;
			e -= g * P[P_GROW_COST];
		}
	}
	// Its element stock (for its next life stage's body and its offspring): what it eats beyond
	// its body fills it, in its proportions, at its growth rate at most, up to element_cap x
	// its mass (sys_act)
	if (is_whole(mass, target)) {
		vec4 comp = comp_of(o);
		float stock = af(i, F_STOCK);
		float put = min(GEN[o + G_GROWTH] * P[P_GROW_RATE] * mass * P[P_DT], P[P_ELCAP] * mass - stock);
		for (int k = 0; k < NE; k++) if (comp[k] > 1e-6) put = min(put, got[k] / comp[k]);
		if (put > 1e-6) {
			el += comp * put;
			got -= comp * put;
			saf(i, F_STOCK, stock + put);
		}
	}
	// the rest: droppings to the soil (whole units; the last fraction stays in the body)
	int c = soil_cell(pos_of(i));
	// (first the sugar left in it: what it digests is energy; of the dead only what a scavenger can)
	rng_seed(i, 79);
	float fed = min(max(got.x, 0.0) * GEN[o + G_DIGEST] * (corpse ? GEN[o + G_SCAV] : 1.0), max(cap - e, 0.0) / P[P_SUGAR]);
	got.x -= fed;
	e += fed * P[P_SUGAR];
	sugar(c, 1, fed);
	for (int k = 0; k < NE; k++) {
		float v = max(got[k], 0.0);
		float given = give_soil(c, k, v);
		el[k] += v - given;
		mass += v - given;
	}
	set_elem(i, el);
	saf(i, F_BIOMASS, mass);
	saf(i, F_SIZE, size_of(mass));
	saf(i, F_ENERGY, e);
}

// ---- metabolism (sys_metabolism.gd): energy, then growth from the soil in two passes
bool metab_turn(int i, out float step) {
	step = 0.0;
	if (ai(i, I_TIER) == 2) return false;          // dormant: no costs, no growth (sys_metabolism)
	if (ai(i, I_TIER) == 1) { step = P[P_DT]; return true; }
	int S = max(PI[PI_METAB_EVERY], 1);
	step = P[P_DT] * float(S);
	return i % S == PI[PI_TICK] % S;
}
vec4 comp_of(int o) {
	int i = o / G, b = i * LG + (max(ai(i, I_NST), 1) - 1) * G;      // (EvoBody: from its last life stage)
	return body_mix(LIFE[b + G_MAXS], LIFE[b + G_PHOTO], max(LIFE[b + G_MOB], LIFE[b + G_FLY]));
}
void finish_energy(int i, float e) {
	float rs = af(i, F_RESERVE);
	if (e < 0.0 && rs > 0.0) {                      // short: its seed reserve pays
		float take = min(rs, -e);
		e += take;
		saf(i, F_RESERVE, rs - take);
	}
	float full = whole_mass(i) * P[P_ECAP];
	if (e > full) {                                // its store holds no more: its leaves stop
		rng_seed(i, 80);
		if (GEN[i * G + G_PHOTO] > 0.0) sugar(soil_cell(pos_of(i)), 0, (full - e) / P[P_SUGAR]);
		e = full;
	}
	saf(i, F_ENERGY, e);
	if (e < 0.0) {
		if (i == PI[PI_IMMORTAL]) saf(i, F_ENERGY, 0.0);
		else kill(i, D_STARVED);
	}
}
void k_metab_request(int i) {
	saf(i, F_GREQ, 0.0);
	saf(i, F_SREQ, 0.0);
	if (i >= count() || ai(i, I_STATE) != ALIVE) return;
	float step;
	if (!metab_turn(i, step)) return;
	int o = i * G;
	float mass = af(i, F_BIOMASS);
	float s = af(i, F_SIZE);
	vec4 bd = body_of(o, s);
	// its leaves (EvoLight.leaf_areas): leaf = its height x width (what they cost), work = its top area
	float hc = max(bd.w - bd.y, 0.0), A = 3.14159265 * bd.z * bd.z;
	float leaf = 2.0 * bd.z * hc;
	float work = A + P[P_SIDE] * 6.2831853 * bd.z * hc;   // top + side x side area
	float photo = GEN[o + G_PHOTO];
	float adult = adult_mass(o);
	float um = upkeep_mass(mass, photo);
	float lo = GEN[o + G_LOPT];
	float e = af(i, F_ENERGY), gain, spent;
	int here = soil_cell(pos_of(i));
	float power = float(SOIL[sugar_at(here, 2)]) * 0.001;     // (what the air and the water here let leaves make)
	if (ai(i, I_TIER) == 0) {
		float Lt = P[P_SKY] * af(i, F_LIGHT);
		float pr = response(Lt, lo, GEN[o + G_SPEC]) * af(i, F_SHARE);
		float lc = pow(max(lo, 1e-3), P[P_LCEXP]);           // its leaves cost x best light^leaf_cost_exp
		float off = log(max(hc, 1e-3) / (P[P_SHH] * pow(max(2.0 * bd.z, 1e-3), P[P_SHSLOPE])));   // off the best height for its width
		float side = P[P_GUP] * GEN[o + G_GROWTH] * leaf    // its growth capacity (rule growth_upkeep)
				* lc                                         // x best light^leaf_cost_exp
				+ work * P[P_SHK] * off * off * lo;           // its shape (EvoCosts.shape_cost), x best light
		// (all its upkeep x its aging speed's saving: EvoCosts.age_cost)
		gain = photo * work * lo * pr * P[P_PHOTO_RATE] * step * power;
		spent = (1.0 - P[P_AGESAVE] * GEN[o + G_AGING])
				* (photo * leaf * lc * P[P_PHOTO_C] + um * P[P_UPKEEP] + side
				+ mass * (P[P_DEF_C] * GEN[o + G_DEF]
					+ P[P_MOVE_C] * 0.3 * GEN[o + G_MOB] + P[P_FLY_C] * 0.3 * GEN[o + G_FLY])) * step;
	} else {
		float moving = clamp(length(vec_of(i, F_VEL)) / max(P[P_MAX_SPEED], 0.01), 0.0, 1.0);
		float pr = 0.0;
		if (photo > 0.0) {                        // in the canopy (photo > 0.05): its shade from there
			float sh = af(i, F_LIGHT);
			if (photo <= 0.05) { sh = shade_at(pos_of(i), bd.w); saf(i, F_LIGHT, sh); saf(i, F_SHARE, 1.0); }
			pr = response(P[P_SKY] * sh, lo, GEN[o + G_SPEC]) * af(i, F_SHARE);
		}
		gain = photo * work * lo * pr * P[P_PHOTO_RATE] * step * power;
		spent = photo * leaf * pow(max(lo, 1e-3), P[P_LCEXP]) * P[P_PHOTO_C] * step + um * P[P_UPKEEP] * step
				+ mass * (P[P_DEF_C] * GEN[o + G_DEF]
					+ (P[P_MOVE_C] * GEN[o + G_MOB] + P[P_FLY_C] * GEN[o + G_FLY]) * (0.3 + moving)) * step;
	}
	spent *= P[P_BREATH];
	e += gain - spent;
	rng_seed(i, 78);
	sugar(here, 0, gain / P[P_SUGAR]);
	vec4 comp = comp_of(o);
	float dear = max(sugar_part(comp) * P[P_SUGAR] + fixing(here, comp.z), 1e-6);   // (energy: the sugar that becomes body)
	float sreq = 0.0, g = 0.0;
	// healing wanted (bitten: back to its life stage's body; it takes the soil's answer in
	// K_METAB_APPLY)
	if (e > 0.0 && GEN[o + G_UPTAKE] > 0.0) {
		bool plant = ai(i, I_TIER) == 0;
		float target = adult;
		if (mass < target) {
			g = min(GEN[o + G_GROWTH] * P[P_GROW_RATE] * mass * step, target - mass);
			g = min(g, GEN[o + G_UPTAKE] * P[P_UPTAKE_RATE] * s * s * step);   // roots: size²
			g = min(g, e / (P[P_GROW_COST] + dear));
			// exclusion: a plant only grows if its new body touches no other plant
			float ns = size_of(mass + g);
			if (g > 1e-6 && plant && solid_on() && ns > s && !fits(i, pos_of(i), body_of(o, ns), step)) g = 0.0;
			if (g <= 1e-6) g = 0.0;
		}
	}
	// Its element stock, once its body is whole: its own sugar (half of what it has over, all once its
	// energy store is nearly full), the rest from the soil through its roots (uptake x
	// uptake_rate x size²), at most growth x grow_rate x its mass per s, up to element_cap x its
	// mass. Its next body (k_life) and its seeds (k_repro) are made from it and paid then.
	// (sys_metabolism._fill_stock)
	if (is_whole(mass, adult) && GEN[o + G_UPTAKE] > 0.0) {
		sreq = min(min(GEN[o + G_GROWTH] * P[P_GROW_RATE] * mass * step, P[P_ELCAP] * mass - af(i, F_STOCK)),
				GEN[o + G_UPTAKE] * P[P_UPTAKE_RATE] * s * s * step);
		sreq = min(sreq, min(0.5 * max(gain - spent, 0.0) + max(e - 0.9 * P[P_ECAP] * mass, 0.0), max(e, 0.0)) / dear);
		if (sreq <= 1e-6) sreq = 0.0;
	}
	if (g + sreq > 0.0) {                         // body and stock: from the soil under it
		int c = here;
		for (int k = 1; k < NE; k++)
			if (comp[k] > 1e-6) atomicAdd(SDEM[c * NE + k], int(ceil((g + sreq) * comp[k] * P[P_SS])));
		saf(i, F_ENERGY, e);
		saf(i, F_GREQ, g);
		saf(i, F_SREQ, sreq);
		return;
	}
	finish_energy(i, e);
}
// The sugar all living hold, per patch (cleared before)
void k_sugar(int i) {
	if (i >= count() || ai(i, I_STATE) != ALIVE) return;
	atomicAdd(SOIL[sugar_at(soil_cell(pos_of(i)), 3)], int(floor((max(af(i, F_ENERGY), 0.0) + af(i, F_RESERVE)) * SE + 0.5)));
}
void k_soil_scale(int o) {
	if (o >= PI[PI_SOIL_W] * PI[PI_SOIL_H] * NE) return;
	int dem = SDEM[o];
	SSCALE[o] = dem > 0 ? min(1.0, float(SOIL[o]) / float(dem)) : 1.0;
	SDEM[o] = 0;
}
void k_metab_apply(int i) {
	if (i >= count()) return;
	float gb = af(i, F_GREQ), sr = af(i, F_SREQ);
	if (gb + sr <= 0.0) return;
	saf(i, F_GREQ, 0.0);
	saf(i, F_SREQ, 0.0);
	int o = i * G;
	vec4 comp = comp_of(o);
	int c = soil_cell(pos_of(i));
	float s = 1.0;
	for (int k = 1; k < NE; k++) if (comp[k] > 1e-6) s = min(s, SSCALE[c * NE + k]);
	float g = (gb + sr) * s;
	vec4 el = elem_of(i);
	float added = 0.0;
	// Whole soil units: a small take is a fraction of a unit per element. Enough soil (s = 1:
	// it holds every demand, ceil'd): rounded at random, up by its fraction, so on average it
	// gets what it asked (the CPU's amount); rounding down would starve its scarce elements
	// (under 1 unit a step: none at all). Short (s < 1): down, never more than the soil holds.
	rng_seed(i, 77);
	float e = af(i, F_ENERGY);
	{
		float v = min(g * sugar_part(comp), max(e, 0.0) / P[P_SUGAR]);      // (its sugar)
		e -= v * P[P_SUGAR];
		if (comp.x > 0.0) { el.x += v; added += v; sugar(c, 1, -v); }
		e -= min(fixing(c, g * comp.z), max(e, 0.0));   // (burnt)
	}
	for (int k = 1; k < NE; k++) {
		float x = g * comp[k] * P[P_SS];
		int u = int(floor(s >= 1.0 ? x + rnd() : x));
		if (u > 0) {
			atomicAdd(SOIL[c * NE + k], -u);
			float v = float(u) / P[P_SS];
			el[k] += v;
			added += v;
		}
	}
	if (added > 0.0) {
		set_elem(i, el);
		float put = added * sr / (gb + sr);        // (its stock's part: same elements, paid when used)
		float body = added - put;
		saf(i, F_STOCK, af(i, F_STOCK) + put);
		// (its body: never more than the energy it had; float rounding of the element units
		// could leave a tiny debt and starve a plant that spent all on growth)
		e -= min(body * P[P_GROW_COST], max(e, 0.0));
		if (body > 0.0) {
			float mass = af(i, F_BIOMASS) + body;
			saf(i, F_BIOMASS, mass);
			float ns = size_of(mass);
			if (ns > af(i, F_SIZE) || ai(i, I_TIER) != 0) saf(i, F_SIZE, ns);   // (a plant's shape never shrinks)
			if (ai(i, I_TIER) == 0) outer_seen(body_of(o, af(i, F_SIZE)));
		}
	}
	finish_energy(i, e);
}

// ---- lifecycle (sys_lifecycle.gd)
void k_life(int i) {
	if (i >= count() || ai(i, I_STATE) != ALIVE) return;
	int S = max(PI[PI_LIFE_EVERY], 1);
	if (i % S != PI[PI_TICK] % S) return;
	int o = i * G;
	float step = P[P_DT] * float(S);
	float age = af(i, F_AGE) + step;
	saf(i, F_AGE, age);
	float st = af(i, F_STAGET);
	if (st >= 0.0) { st += step; saf(i, F_STAGET, st); }   // (below 0: sprouted in the last step, k_jump_check)
	if (age >= life_of(GEN[o + G_AGING]) && i != PI[PI_IMMORTAL]) { kill(i, D_OLD); return; }   // worn out
	// Its next life stage (sys_lifecycle): after stage_time in this one; a bigger body once its
	// element stock holds the extra matter and it can pay it (grow_cost per unit) and keep
	// stage_reserve x the next body's store; a plant only if the new body has room.
	int stage = ai(i, I_STAGE);
	if (stage >= ai(i, I_NST) - 1 || st < GEN[o + G_STIME]) return;
	float jumped = 0.0;                           // a plant grown by a jump: what it took + 1 (k_jump_check)
	int s = stage + 1;
	int b = i * LG + s * G;
	float m = af(i, F_BIOMASS);
	float m2 = stage_mass(i, s);
	float d = m2 - m;
	float e = af(i, F_ENERGY);
	bool was_seed = ai(i, I_TIER) == 2;
	if (was_seed) {                               // dormant: germinates (hatches)? (sys_lifecycle)
		if (d > 1e-4) { kill_h(i, H_SEED_DUD); return; }   // its next body is heavier than itself: never
		if (LIFE[b + G_DORM] <= 0.5 && LIFE[b + G_MOB] <= 0.05 && LIFE[b + G_FLY] <= 0.05) {
			if (under_water(pos_of(i))) { kill_h(i, H_SEED_WET); return; }
			vec4 bd = body_v(LIFE[b + G_MAXS], LIFE[b + G_WIDTH], size_of(m2), leaf_density(LIFE[b + G_LOPT], LIFE[b + G_PHOTO]));
			if ((solid_on() && !(fits(i, pos_of(i), bd, 0.0) && room_to_grow(i, pos_of(i), adult_of(i), -1, false)))
					|| (LIFE[b + G_PHOTO] > 0.05 && !light_ok(sprout_light(pos_of(i), bd.w), LIFE[b + G_LOPT], LIFE[b + G_SPEC]))) {
				kill_h(i, H_SEED_DUD);            // no room, or light off its best: it dies (sys_lifecycle)
				return;
			}
			jumped = 1.0;                         // (side by side: k_jump_check)
		}
	}
	if (d > 0.0 && !was_seed) {
		// (the soil gives whole units: its store may stop a unit short per element; healing
		// makes up for that after the jump)
		if (af(i, F_STOCK) < d - float(NE) / P[P_SS] - 1e-4) return;
		if (e < jump_needs(whole_mass(i), m2, GEN[o + G_SRES]).y * 0.99999 - 1e-4) return;   // (its store may hold exactly that: float rounding)
		if (solid_on() && ai(i, I_TIER) == 0) {
			vec4 bd = body_v(LIFE[b + G_MAXS], LIFE[b + G_WIDTH], size_of(m2), leaf_density(LIFE[b + G_LOPT], LIFE[b + G_PHOTO]));
			if (!fits(i, pos_of(i), bd, 1e-6)) return;   // (step > 0: crowns may overlap, as it grows: sys_lifecycle)
		}
		float take = min(d, af(i, F_STOCK));
		saf(i, F_STOCK, af(i, F_STOCK) - take);
		m += take;
		saf(i, F_ENERGY, max(e - take * P[P_GROW_COST], 0.0));
		jumped = take + 1.0;
	} else if (d < 0.0) {                         // smaller: what it loses to the soil (litter, no energy back), and what its stock can't hold any more
		vec4 el = elem_of(i);
		float over = max(af(i, F_STOCK) - P[P_ELCAP] * m2, 0.0), lost = over - d, gone = 0.0;
		float f = lost / max(el.x + el.y + el.z + el.w, 1e-6);
		int c = soil_cell(pos_of(i));
		for (int k = 0; k < NE; k++) {
			float given = give_soil(c, k, el[k] * f);
			el[k] -= given;
			gone += given;
		}
		m -= gone * -d / lost;
		saf(i, F_STOCK, af(i, F_STOCK) - gone * over / lost);
		set_elem(i, el);
	}
	saf(i, F_BIOMASS, m);
	saf(i, F_SIZE, size_of(m));
	for (int k = 0; k < G; k++) GEN[o + k] = LIFE[b + k];   // its genes: the new stage's
	sai(i, I_STAGE, s);
	saf(i, F_STAGET, 0.0);
	float cap = P[P_ECAP] * m, en = af(i, F_ENERGY);
	if (en > cap) {                               // what its new store can't hold: lost (out of a seed: kept in its reserve)
		if (was_seed) saf(i, F_RESERVE, af(i, F_RESERVE) + en - cap);
		saf(i, F_ENERGY, cap);
	}
	sai(i, I_TIER, tier_of(o));
	if (ai(i, I_TIER) == 0) outer_seen(body_of(o, size_of(m)));
	if (jumped > 0.0 && solid_on() && ai(i, I_TIER) == 0) saf(i, F_STAGET, -jumped);   // (k_jump_check)
}

// Plants that jumped to their next stage in the same step (k_life, side by side) each saw the
// other's old body: one whose new body now hits the solid parts (touches) of another that
// jumped too, in a lower slot, undoes its jump (k_jump_undo) and tries again on its next turn
// (the lowest slot of a group keeps its jump: each gets its turn). As the CPU, where plants
// jump one after the other. Marked: F_STAGET -(what it took + 1); undone: I_STAGE -(stage + 1).
// Seeds germinating side by side too, a step later: seeds aren't in the plant grid, so they
// are checked once they are in it as plants (marked -1, then SPROUTED), against every plant
// (the lowest slot among those that sprouted together stays; the others die, as on the CPU;
// what a seed dropped to grow into a lighter seedling stays dropped).
#define SPROUTED -0.5
void k_jump_check(int i) {
	if (i >= count() || ai(i, I_STATE) != ALIVE || af(i, F_STAGET) >= 0.0 || af(i, F_STAGET) == -1.0) return;
	bool seed = af(i, F_STAGET) == SPROUTED;
	vec3 p = pos_of(i);
	vec4 a = body_of(i * G, af(i, F_SIZE));
	int W = PI[PI_SG_W], H = PI[PI_SG_H];
	float cell = P[P_SG_CELL];
	float reach = max(a.x * 0.5, a.z) + intBitsToFloat(max(HDR[H_OUTER], 0)) + 0.01;
	int r = min(int(ceil(reach / cell)), (min(W, H) - 1) / 2);
	int cx = clamp(int(p.x / cell), 0, W - 1), cz = clamp(int(p.z / cell), 0, H - 1);
	if (seed && !room_to_grow(i, p, adult_of(i), -1, true)) {   // (a seed: rule adult_room)
		sai(i, I_STAGE, -ai(i, I_STAGE) - 1);
		return;
	}
	for (int k = 0; k <= r; k++) {
		int per = k == 0 ? 1 : 8 * k;
		for (int idx = 0; idx < per; idx++) {
			int c = ring_cell(cx, cz, k, idx, W, H);
			for (int t = SG_START[c]; t < SG_START[c + 1]; t++) {
				int j = SG_ITEMS[t];
				if (j == i || ai(j, I_STATE) != ALIVE || ai(j, I_TIER) != 0) continue;
				if (seed ? (j > i && af(j, F_STAGET) == SPROUTED) : (j > i || af(j, F_STAGET) >= 0.0)) continue;
				vec3 q = pos_of(j);
				float dx = wrapd(q.x - p.x, P[P_WX]), dz = wrapd(q.z - p.z, P[P_WZ]);
				if (touches(a, body_of(j * G, af(j, F_SIZE)), dx * dx + dz * dz, false)) {
					sai(i, I_STAGE, -ai(i, I_STAGE) - 1);
					return;
				}
			}
		}
	}
}
void k_jump_undo(int i) {
	if (i >= count() || af(i, F_STAGET) >= 0.0) return;
	float take = max(-af(i, F_STAGET) - 1.0, 0.0);
	int s = ai(i, I_STAGE);
	if (s >= 0) { saf(i, F_STAGET, af(i, F_STAGET) == -1.0 ? SPROUTED : 0.0); return; }   // it keeps its jump (a seed: checked next step)
	s = -s - 1;
	int o = i * G;
	int b = i * LG + (s - 1) * G;                 // back to its stage before
	for (int k = 0; k < G; k++) GEN[o + k] = LIFE[b + k];
	sai(i, I_STAGE, s - 1);
	float m = af(i, F_BIOMASS) - take;
	saf(i, F_BIOMASS, m);
	saf(i, F_SIZE, size_of(m));
	saf(i, F_STOCK, af(i, F_STOCK) + take);
	saf(i, F_ENERGY, af(i, F_ENERGY) + take * P[P_GROW_COST]);
	saf(i, F_STAGET, GEN[o + G_STIME]);           // (its time there done: it tries again on its next turn)
	sai(i, I_TIER, tier_of(o));                   // (a plant, or back to a seed)
	if (ai(i, I_TIER) == 2) kill_h(i, H_SEED_DUD);  // a seed that lost its spot to a neighbour: no room, it dies (as the CPU)
}

// ---- reproduction (sys_reproduction.gd): children are queued, born in K_SPAWN
void k_repro(int i) {
	if (i >= count() || ai(i, I_STATE) != ALIVE) return;
	int S = max(PI[PI_REPRO_EVERY], 1);
	if (i % S != PI[PI_TICK] % S) return;
	int o = i * G;
	if (GEN[o + G_SEEDS] < 0.5) return;           // this life stage makes no seeds (its store waits)
	int litter = max(int(GEN[o + G_LITTER]), 1);
	if (ai(i, I_TIER) == 2) return;               // (dormant: makes nothing)
	float child_mass = stage_mass(i, 0);          // (a child: born with its first stage's body)
	float mass_cost = child_mass * float(litter);
	float biomass = af(i, F_BIOMASS);
	bool plant = ai(i, I_TIER) == 0;
	if (!is_whole(biomass, adult_mass(o))) return;   // bitten: it heals first
	float m = whole_mass(i), stock = af(i, F_STOCK), e = af(i, F_ENERGY);
	vec2 keep = vec2(0.0);                        // what its next life stage needs: served first
	if (ai(i, I_STAGE) < ai(i, I_NST) - 1) {
		keep = jump_needs(m, stage_mass(i, ai(i, I_STAGE) + 1), GEN[o + G_SRES]);
		if (!can_hold(m, keep)) keep = vec2(0.0);  // (it can never store that: it stays in this stage)
	}
	float per = max(P[P_GROW_COST] + P[P_CHILD_E], 1e-6);   // energy per unit of offspring mass
	float have = seed_mass(m, stock, e, keep);
	if (have < mass_cost - 1e-4) return;          // can't pay a litter yet
	// every whole litter it can pay (a plant: up to 20 at once)
	int litters = plant ? int(clamp(floor((have + 1e-4) / mass_cost), 1.0, 20.0)) : 1;
	float most = seed_mass(m, P[P_ELCAP] * m, P[P_ECAP] * m, keep) * 0.99;   // (all she can ever pay at once)
	float crown = body_of(o, af(i, F_SIZE)).z;
	int brood = ai(i, I_BROOD);
	if (have < intBitsToFloat(ai(i, I_NEED)) - 1e-4) return;   // still saving for a heavier child
	float need = 0.0;
	vec4 el = elem_of(i);
	vec3 p = pos_of(i);
	int made = 0;
	for (int c = 0; c < litter * litters; c++) {
		int q = atomicAdd(HDR[H_QUEUE_N], 1);
		if (q >= PI[PI_QCAP]) break;              // queue full: no birth, nothing moved
		QI[q * QIS + 3] = 0;                      // (no child in this place of the queue yet)
		rng_child(i, brood);                      // (the same child until she can pay for it)
		QI[q * QIS] = ai(i, I_LINEAGE);
		QI[q * QIS + 1] = i;
		QI[q * QIS + 2] = ai(i, I_CLADE);
		// mutated copy of the genome (EvoGenome.mutate): each gene once, at the mutation gene of
		// the stage it is in now, in every stage alike (chance linked_mutation) or in one; then,
		// with chance stage_mutation, a stage more (a copy of one, after it) or one less
		// (MAX_STAGES at most, 1 at least)
		int n = ai(i, I_NST);
		int qg = q * LG;
		for (int x = 0; x < n * G; x++) QGEN[qg + x] = LIFE[i * LG + x];
		float rate = GEN[o + G_MUTATION] * P[P_MUT_SCALE];
		for (int k = 0; k < G && rate > 0.0; k++) {
			int gb = k * 4;
			int flags = int(GINFO[gb + 3]);
			if ((flags & 2) == 0 || rnd() > rate) continue;
			float z = rndn() * GINFO[gb + 2];
			int t0 = 0, t1 = n;
			if (n > 1 && (flags & 16) == 0 && rnd() >= P[P_LINKM]) {   // one stage only
				t0 = min(int(rnd() * float(n)), n - 1);
				t1 = t0 + 1;
			} else if (n > 1 && (flags & 32) != 0) t0 = 1;   // a width or height, linked: the first stage keeps its size
			for (int t = t0; t < t1; t++) {
				float v = QGEN[qg + t * G + k];
				float lo = GINFO[gb];
				float hi = GINFO[gb + 1];
				if ((flags & 32) != 0 && P[P_SSTEP] > 0.0) {   // by whole steps of size_step, at least one (EvoGenome._moved_size)
					float ss = P[P_SSTEP];
					float mv = max(floor(abs(z) * v / ss + 0.5), 1.0);
					QGEN[qg + t * G + k] = min(max(floor(v / ss + 0.5) + (z >= 0.0 ? mv : -mv), 1.0) * ss, hi);
					continue;
				}
				if ((flags & 4) != 0) v = clamp(v * exp(z), lo, hi);   // by a factor
				else v = clamp(v + z * (hi - lo), lo, hi);
				if ((flags & 1) != 0) v = (flags & 4) != 0 ? clamp(floor(v) + (rnd() < fract(v) ? 1.0 : 0.0), lo, hi) : round(v);   // (by a factor: random rounding, EvoGenome._moved)
				if ((flags & 8) != 0) v = round(v * 10.0) * 0.1;   // (in steps of 0.1: aging speed)
				QGEN[qg + t * G + k] = v;
			}
		}
		if (P[P_SMUT] > 0.0 && P[P_MUT_SCALE] > 0.0 && rnd() < P[P_SMUT] * P[P_MUT_SCALE]) {
			int sa = min(int(rnd() * float(n)), n - 1);
			if (rnd() < 0.5) {
				if (n < MS) {                         // a copy of stage sa, after it
					for (int t = n - 1; t > sa; t--)
						for (int k = 0; k < G; k++) QGEN[qg + (t + 1) * G + k] = QGEN[qg + t * G + k];
					for (int k = 0; k < G; k++) QGEN[qg + (sa + 1) * G + k] = QGEN[qg + sa * G + k];
					n++;
				}
			} else if (n > 1) {                       // stage sa gone
				for (int t = sa; t < n - 1; t++)
					for (int k = 0; k < G; k++) QGEN[qg + t * G + k] = QGEN[qg + (t + 1) * G + k];
				n--;
			}
		}
		// its width and height in steps of size_step, every stage, at least one step
		// (EvoGenome.snap_size: random rounding, so small changes still move it on average)
		if (P[P_SSTEP] > 0.0) {
			for (int t = 0; t < n * 2; t++) {
				int k = (t & 1) == 0 ? G_MAXS : G_WIDTH;
				int x = qg + (t >> 1) * G + k;
				float v = QGEN[x] / P[P_SSTEP];
				v = max(floor(v) + (rnd() < fract(v) ? 1.0 : 0.0), 1.0) * P[P_SSTEP];
				QGEN[x] = min(v, GINFO[k * 4 + 1]);
			}
		}
		// She pays what this child's own first body weighs (sys_reproduction)
		float W0 = QGEN[qg + G_WIDTH];
		float own = max(QGEN[qg + G_MAXS] * W0 * leaf_density(QGEN[qg + G_LOPT], QGEN[qg + G_PHOTO]), 1e-6);
		if (own > most) {                         // more than her stores can ever pay: never born
			atomicAdd(HDR[H_SEED_HEAVY], 1);
			brood++;
			continue;
		}
		if (have < own - 1e-4) {                 // not enough yet: she goes on saving for it
			need = own;
			break;
		}
		vec4 body = el * (own / max(biomass + stock, 1e-6));   // (from her stock; her body stays)
		el -= body;
		stock = max(stock - own, 0.0);
		e = max(e - own * per, 0.0);
		have -= own;
		float a = rnd() * 6.2831853;
		float d = rnd() * (crown + P[P_REACH] / size_of(own));   // 0 .. her crown's radius + reach (rule seed_reach)
		vec3 at = p + vec3(cos(a) * d, 0.0, sin(a) * d);
		at.y = 0.0;
		at = wrap_pos(at);
		int qb = q * QFS;
		QF[qb] = at.x; QF[qb + 1] = at.y; QF[qb + 2] = at.z; QF[qb + 3] = own * P[P_CHILD_E];
		QF[qb + 4] = body.x; QF[qb + 5] = body.y; QF[qb + 6] = body.z; QF[qb + 7] = body.w;
		QI[q * QIS + 3] = n;
		brood++;
		made++;
	}
	sai(i, I_BROOD, brood);
	sai(i, I_NEED, floatBitsToInt(need));
	if (made > 0) {
		set_elem(i, el);
		saf(i, F_STOCK, stock);
		saf(i, F_ENERGY, e);
	}
}

// ---- decay (sys_decay.gd): corpses give their elements back; gone = slot freed
void free_slot(int i) {
	sai(i, I_STATE, FREE);
	FREEL[atomicAdd(HDR[H_FREE_N], 1)] = i;
}
// Without carbon (EvoBody.CARBON), as sys_decay: its water goes into the air (sugar_at 6, in soil units), the drier the faster (7);
// after decay_time what is left goes into the ground of the columns under it (after 8, a count of the rest: whole units, 16 per patch).
void dry_up(int i, float f) {
	int c = soil_cell(pos_of(i));
	vec4 el = elem_of(i);
	float t = af(i, F_STAGET) + P[P_DT] * float(max(PI[PI_DECAY_EVERY], 1)), w = el.y;
	saf(i, F_STAGET, t);
	bool gone = w < CORPSE_GONE;
	int u = int(floor((gone ? w : w * clamp(f * float(SOIL[sugar_at(c, 7)]) * 0.001, 0.0, 1.0)) * P[P_SS]));
	if (u > 0) { atomicAdd(SOIL[sugar_at(c, 6)], u); w = max(w - float(u) / P[P_SS], 0.0); }
	saf(i, F_BIOMASS, w);
	saf(i, F_SIZE, min(af(i, F_SIZE), size_of(w)));
	if (gone || t >= P[P_DTIME]) {
		int n = int(floor(w)), wide = PI[PI_SOIL_W] * 4, high = PI[PI_SOIL_H] * 4;
		int rest = int(floor((w - float(n)) * P[P_SS]));
		if (rest > 0) { atomicAdd(SOIL[c * NE + 1], rest); atomicAdd(SOIL[sugar_at(c, 8)], rest); }      // (under a unit: for the roots there)
		if (n > 0) {
			float side = P[P_SOIL_CELL] * 0.25, r = body_of(i * G, af(i, F_SIZE)).z / side;
			vec2 at = pos_of(i).xz / side;
			ivec2 me = ivec2(floor(at)), a = ivec2(floor(at - r)), b = ivec2(floor(at + r));
			for (int pass_ = 0, m = 0; pass_ < 2; pass_++) {
				int k = 0;
				for (int z = a.y; z <= b.y; z++) for (int x = a.x; x <= b.x; x++) {
					if (length(vec2(x, z) + 0.5 - at) > r && ivec2(x, z) != me) continue;
					int v = pass_ == 0 ? 0 : n / m + int(k < n % m);
					if (v > 0) atomicAdd(SOIL[sugar_at(0, 9) + (x + wide) % wide + wide * ((z + high) % high)], v);
					k++;
				}
				m = k;
			}
		}
		w = 0.0;
		saf(i, F_BIOMASS, 0.0);
		free_slot(i);
	}
	el.y = w;
	set_elem(i, el);
}
void k_decay(int i) {
	if (i >= count() || ai(i, I_STATE) != CORPSE) return;
	int S = max(PI[PI_DECAY_EVERY], 1);
	if (i % S != PI[PI_TICK] % S) return;
	float f = clamp(P[P_DECAY] * P[P_DT] * float(S), 0.0, 1.0);
	if (WATERY) { dry_up(i, f); return; }
	int c = soil_cell(pos_of(i));
	bool gone = af(i, F_BIOMASS) < CORPSE_GONE;
	vec4 el = elem_of(i);
	float left = 0.0;
	float given = 0.0;
	for (int k = 0; k < NE; k++) {
		float out_v = gone ? el[k] : el[k] * f;
		float g = give_soil(c, k, out_v);
		el[k] -= g; given += g; left += el[k];
		if (k == 0 && ai(i, I_TIER) == 0) sugar(c, 5, g * min(0.3 * height_of(i * G, af(i, F_SIZE)), 7.0));   // (how deep its roots went: EvoBody.roots)
	}
	// nothing could be given (soil counts whole units): it would never shrink, so it ends now
	if (!gone && given <= 0.0) {
		gone = true;
		for (int k = 0; k < NE; k++) { el[k] -= give_soil(c, k, el[k]); }
		left = 0.0;
	}
	set_elem(i, el);
	saf(i, F_BIOMASS, left);
	saf(i, F_SIZE, min(af(i, F_SIZE), size_of(left)));   // (its stores are in `left` too: never bigger than when it died)
	if (gone) free_slot(i);
}

// Exclusion: seeds born in the same step don't see each other (K_SPAWN runs them side by
// side). The step after, with the plant grid rebuilt, a plant born then that touches another
// one (older, or as old with a lower slot) is undone: its matter back to the soil, counted
// as a seed with no room (EvoWorld.SEED_SPACE), as on the CPU.
void k_excl_cull(int i) {
	if (i >= count() || ai(i, I_STATE) != ALIVE || ai(i, I_TIER) != 0) return;
	int born = ai(i, I_BORN);
	if (born != PI[PI_TICK] - 1) return;
	vec3 p = pos_of(i);
	vec4 a = body_of(i * G, af(i, F_SIZE));
	int W = PI[PI_SG_W], H = PI[PI_SG_H];
	float cell = P[P_SG_CELL];
	float reach = max(a.x * 0.5, a.z) + intBitsToFloat(max(HDR[H_OUTER], 0)) + 0.01;
	int r = min(int(ceil(reach / cell)), (min(W, H) - 1) / 2);
	int cx = clamp(int(p.x / cell), 0, W - 1), cz = clamp(int(p.z / cell), 0, H - 1);
	bool hit = !room_to_grow(i, p, adult_of(i), born, false);
	for (int k = 0; k <= r && !hit; k++) {
		int per = k == 0 ? 1 : 8 * k;
		for (int idx = 0; idx < per && !hit; idx++) {
			int c = ring_cell(cx, cz, k, idx, W, H);
			for (int t = SG_START[c]; t < SG_START[c + 1]; t++) {
				int j = SG_ITEMS[t];
				if (j == i || ai(j, I_STATE) != ALIVE || ai(j, I_TIER) != 0) continue;
				int bj = ai(j, I_BORN);
				if (bj > born || (bj == born && j > i)) continue;   // (the younger one goes)
				vec3 q = pos_of(j);
				float dx = wrapd(q.x - p.x, P[P_WX]), dz = wrapd(q.z - p.z, P[P_WZ]);
				if (touches(a, body_of(j * G, af(j, F_SIZE)), dx * dx + dz * dz, true)) { hit = true; break; }
			}
		}
	}
	if (!hit) return;
	int c = soil_cell(p);
	vec4 el = elem_of(i);
	for (int k = 0; k < NE; k++) give_soil(c, k, el[k]);
	int par = ai(i, I_PARENT);
	int lk = lin_idx(i);
	if (par >= 0 && lk >= 0) {
		if (ai(par, I_LINEAGE) == ai(i, I_LINEAGE)) atomicAdd(AI[par * AIS + I_KIDS], -1);
		atomicAdd(LIN[lk * LINS], -1);
	}
	set_elem(i, vec4(0.0));
	saf(i, F_BIOMASS, 0.0);
	saf(i, F_SIZE, 0.0);
	atomicAdd(HDR[H_BIRTHS], -1);
	atomicAdd(HDR[H_SEED_SPACE], par >= 0 ? 1 : 0);
	free_slot(i);
}

// ---- clades (EvoWorld.clade_for_birth): a child's clade, its parent's or a new branch
float clade_val(int i, int s, int k) {
	float v = trait(i, s, PI[PI_DLG + k]);
	return (CL[2 * k] > 0.5 ? log(max(v, 1e-4)) : v) * CL[2 * k + 1];
}
int clade_for_birth(int i, int pc, int line) {
	int n = max(ai(i, I_NST), 1);
	if (pc >= 0) {                                 // how far from its founder, in any life stage
		float d = 0.0;
		int pb = CLH + pc * CLS + 3;
		for (int s = 0; s < n; s++)
			for (int k = 0; k < CLADE_NG; k++)
				if (CL[2 * k + 1] > 0.0) d = max(d, abs(clade_val(i, s, k) - CL[pb + s * CLADE_NG + k]));
		if (d <= CLADE_R) return pc;
	}
	int c = atomicAdd(HDR[H_CLADES], 1);
	if (c >= CLADE_MAX) return pc;                 // (table full: it stays in its parent's)
	int b = CLH + c * CLS;
	CL[b] = float(pc);
	CL[b + 1] = P[P_TIME];
	CL[b + 2] = float(line);
	for (int s = 0; s < MS; s++)
		for (int k = 0; k < CLADE_NG; k++) CL[b + 3 + s * CLADE_NG + k] = s < n ? clade_val(i, s, k) : 0.0;
	return c;
}
void k_clade_count(int i) {
	if (i >= count() || ai(i, I_STATE) != ALIVE) return;
	int c = ai(i, I_CLADE);
	if (c >= 0 && c < CLADE_MAX) atomicAdd(CLN[c], 1);
}

// ---- births and placements: a free slot (or a new one) per queued child
void k_spawn(int q) {
	if (q >= min(HDR[H_QUEUE_N], PI[PI_QCAP]) || QI[q * QIS + 3] < 1) return;   // (< 1: a child its mother still saves for)
	int qb = q * QFS;
	vec3 p = vec3(QF[qb], QF[qb + 1], QF[qb + 2]);
	vec4 body = vec4(QF[qb + 4], QF[qb + 5], QF[qb + 6], QF[qb + 7]);
	// (EvoWorld._sprouts) A seed (its first stage dormant) lands anywhere and waits. Else, one
	// that lives on light sprouts only where the light is near its best (light_ok); a plant
	// (doesn't move) doesn't sprout inside another plant's solid parts. No dice.
	int qg = q * LG;                              // (its genome: every life stage, the first first)
	bool born = QI[q * QIS + 1] >= 0;
	bool seed = QGEN[qg + G_DORM] > 0.5;
	bool plant = !seed && QGEN[qg + G_MOB] <= 0.05 && QGEN[qg + G_FLY] <= 0.05;
	bool sunny = !seed && QGEN[qg + G_PHOTO] > 0.05;
	if (plant && under_water(p)) {                // no land plant sprouts under water
		if (born) {
			int c = soil_cell(p);
			for (int e = 0; e < NE; e++) give_soil(c, e, body[e]);
			atomicAdd(HDR[H_SEED_WET], 1);
		} else atomicAdd(HDR[H_PLACE_ROOM], 1);
		return;
	}
	if (plant || sunny) {
		float s0 = size_of(body.x + body.y + body.z + body.w);
		vec4 bd0 = body_q(qg, s0);
		float sl = sprout_light(p, bd0.w);
		if (born && sunny && !light_ok(sl, QGEN[qg + G_LOPT], QGEN[qg + G_SPEC])) {
			int c = soil_cell(p);
			for (int e = 0; e < NE; e++) give_soil(c, e, body[e]);
			atomicAdd(HDR[H_SEED_FAIL], 1);
			return;
		}
		int qa = qg + (clamp(QI[q * QIS + 3], 1, MS) - 1) * G;   // its adult body (adult_of)
		vec4 ad = QGEN[qa + G_MOB] > 0.05 || QGEN[qa + G_FLY] > 0.05 || QGEN[qa + G_DORM] > 0.5 ? vec4(0.0)
				: vec4(0.0, 0.0, 0.5 * QGEN[qa + G_WIDTH], QGEN[qa + G_MAXS]);
		// it would sprout inside another plant, or never have room to grow (rule adult_room)
		if (plant && solid_on() && !(fits(-1, p, bd0, 0.0) && room_to_grow(-1, p, ad, -1, false))) {
			if (born) {
				int c = soil_cell(p);
				for (int e = 0; e < NE; e++) give_soil(c, e, body[e]);
				atomicAdd(HDR[H_SEED_SPACE], 1);
			} else {
				atomicAdd(HDR[H_PLACE_ROOM], 1);
			}
			return;
		}
		if (plant) outer_seen(bd0);
		int sl0 = light_slot(p, bd0.w), per0 = int(crown_leaf(2.0 * bd0.z) * LS);
		atomicAdd(LAI[sl0], per0);
		atomicAdd(LDARK[sl0], int(float(per0) * crown_dark(bd0)));
	}
	int k = atomicAdd(HDR[H_FREE_TAKEN], 1);
	int fn = HDR[H_FREE_N];
	int i;
	if (k < fn) {
		i = FREEL[fn - 1 - k];
	} else {
		i = atomicAdd(HDR[H_COUNT], 1);
		if (i >= PI[PI_LIMIT] || i >= PI[PI_CAP]) {         // world full: its matter to the soil
			int c = soil_cell(p);
			for (int e = 0; e < NE; e++) give_soil(c, e, body[e]);
			atomicAdd(HDR[H_SPAWN_FAIL], 1);
			return;
		}
	}
	int b = i * AFS;
	for (int x = 0; x < AFS; x++) AF[b + x] = 0.0;
	set_pos(i, p);
	set_elem(i, body);
	float m = body.x + body.y + body.z + body.w;
	saf(i, F_BIOMASS, m);
	saf(i, F_SIZE, size_of(m));
	float e0 = QF[qb + 3], cap0 = m * P[P_ECAP];      // what it can't hold: its reserve
	saf(i, F_ENERGY, min(e0, cap0));
	saf(i, F_RESERVE, max(e0 - cap0, 0.0));
	saf(i, F_LIGHT, 1.0);
	saf(i, F_SHARE, 1.0);
	saf(i, F_WANDER, float(i % 628) * 0.01);
	int nst = clamp(QI[q * QIS + 3], 1, MS);
	for (int g = 0; g < G; g++) GEN[i * G + g] = QGEN[qg + g];   // its first life stage's genes
	for (int g = 0; g < LG; g++) LIFE[i * LG + g] = g < nst * G ? QGEN[qg + g] : 0.0;
	int o = i * G;
	sai(i, I_TIER, tier_of(o));
	if (ai(i, I_TIER) == 1) atomicAdd(HDR[H_MOVERS_NOW], 1);
	sai(i, I_STAGE, 0);
	sai(i, I_NST, nst);
	atomicMax(HDR[H_ADULT_OUTER], floatBitsToInt(adult_of(i).z));
	sai(i, I_LINEAGE, QI[q * QIS]);
	sai(i, I_PARENT, QI[q * QIS + 1]);
	sai(i, I_CLADE, born ? clade_for_birth(i, QI[q * QIS + 2], QI[q * QIS]) : QI[q * QIS + 2]);
	sai(i, I_KIDS, 0);
	sai(i, I_BROOD, 0);
	sai(i, I_NEED, 0);
	{
		int par = QI[q * QIS + 1];
		int lk = lin_idx(i);
		if (par >= 0 && lk >= 0) {
			if (ai(par, I_LINEAGE) == ai(i, I_LINEAGE)) atomicAdd(AI[par * AIS + I_KIDS], 1);
			atomicAdd(LIN[lk * LINS], 1);
		}
	}
	sai(i, I_BORN, PI[PI_TICK]);
	sai(i, I_MODE, 0);
	sai(i, I_FOOD, -1);
	sai(i, I_THREAT, -1);
	sai(i, I_WASC, 0);
	AI[i * AIS + I_DEMAND] = 0;
	sai(i, I_STATE, ALIVE);
	atomicAdd(HDR[H_BIRTHS], 1);
}
void k_fixup() {
	int taken = HDR[H_FREE_TAKEN];
	HDR[H_FREE_N] = max(HDR[H_FREE_N] - taken, 0);
	HDR[H_FREE_TAKEN] = 0;
	HDR[H_QUEUE_N] = 0;
	HDR[H_COUNT] = min(HDR[H_COUNT], min(PI[PI_LIMIT], PI[PI_CAP]));
	HDR[H_MOVERS] = HDR[H_MOVERS_NOW];
	HDR[H_MOVERS_NOW] = 0;
	HDR[H_DRAW_M] = 0;                                   // (the draw and sample passes after it)
	HDR[H_DRAW_S] = 0;
	HDR[H_SAMPLE_N] = 0;
}

// ---- drawing (EvoView): one multimesh instance per agent (transform 3x4 + colour)
// The draw colour table (EvoView.draw_table), after the gene info in GINFO
#define DT (G * 4)
vec3 dt_pal(int k) {
	if (k < 0) return vec3(0.6);
	int b = DT + 784 + (k % 7) * 3;
	return vec3(GINFO[b], GINFO[b + 1], GINFO[b + 2]);
}
vec3 dt_color(int i, bool groups) {
	if (!groups) {                                 // by species: its lineage's colour (pairs)
		int ln = ai(i, I_LINEAGE), nl = int(GINFO[DT + 1]);
		for (int k = 0; k < nl; k++)
			if (int(GINFO[DT + 808 + 2 * k]) == ln) return dt_pal(int(GINFO[DT + 809 + 2 * k]));
		return dt_pal(-1);
	}
	int ng = int(GINFO[DT + 2]), nq = int(GINFO[DT]);   // by genetic group: its nearest centre
	int best = -1;
	float bd = 1e30;
	for (int q = 0; q < nq; q++) {
		float d = 0.0;
		for (int g = 0; g < ng; g++) {
			float v = trait(i, PI[PI_ANA], int(GINFO[DT + 4 + g]));
			float x = (GINFO[DT + 24 + g] > 0.5 ? log(max(v, 1e-4)) : v) / GINFO[DT + 44 + g];
			d = max(d, abs(x - GINFO[DT + 104 + q * 17 + g]));
		}
		if (d < bd) { bd = d; best = q; }
	}
	return dt_pal(best >= 0 ? int(GINFO[DT + 64 + best]) : -1);
}

// Colour of clade code c (EvoView.clade_colour): a hue per code, the same forever
vec3 clade_colour(float c) {
	if (c < 0.0) return vec3(0.6);
	vec3 k = clamp(abs(fract(fract(c * 0.618034) + vec3(1.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0) - 1.0, 0.0, 1.0);
	return 0.9 * mix(vec3(1.0), k, 0.65);
}
void k_draw(int i, int still) {
	if (i >= count()) return;
	int st = ai(i, I_STATE);
	if (st == FREE) return;
	bool mover = st == ALIVE && ai(i, I_TIER) == 1;
	if ((still == 0) != mover) return;
	if (still == 1 && pc.a1 >= 0 && i % DRAW_CHUNKS != pc.a1) return;   // one part of the plants
	int k = still == 0 ? atomicAdd(HDR[H_DRAW_M], 1) : atomicAdd(HDR[H_DRAW_S], 1);
	float s = max(af(i, F_SIZE), 0.15);
	float sw = s, sh = s;                         // a plant's shape (alive or dead): crown width, top
	float cw = 0.0, ch = 0.0;                     // its stem (EvoView: column 0's y, column 2's y)
	if (GEN[i * G + G_PHOTO] > 0.05) {
		vec4 bd = body_of(i * G, af(i, F_SIZE));
		sw = max(2.0 * bd.z, 0.15);
		sh = max(bd.w, 0.15);
		cw = bd.x;
		ch = bd.y;
	}
	vec3 q = pos_of(i);
	vec3 col = vec3(0.34, 0.19, 0.09);              // dead: brown
	if (st == ALIVE && pc.f0 < -3.5) {              // by clade (-4): its code
		int c = ai(i, I_CLADE);
		col = clade_colour(c >= 0 && c < CLADE_MAX ? CL[CLD + c] : -1.0);
	} else if (st == ALIVE && pc.f0 < -1.5) {       // by species (-2) or genetic group (-3)
		col = dt_color(i, pc.f0 < -2.5);
	} else if (st == ALIVE && pc.f0 >= 0.0) {       // by a gene: gold (low) to blue (high)
		float v = trait(i, PI[PI_ANA], int(pc.f0));
		float lo = abs(pc.f1), hi = pc.f2;
		float f = pc.f1 < 0.0
				? (log(clamp(v, lo, hi)) - log(lo)) / max(log(hi) - log(lo), 1e-6)
				: (clamp(v, lo, hi) - lo) / max(hi - lo, 1e-6);
		col = mix(vec3(1.0, 0.8, 0.25), vec3(0.35, 0.55, 1.0), f);
	} else if (st == ALIVE) {
		int b = i * LG + (max(ai(i, I_NST), 1) - 1) * G;      // (its tissues: EvoBody)
		col = body_tint(body_tissues(LIFE[b + G_MAXS], LIFE[b + G_PHOTO], max(LIFE[b + G_MOB], LIFE[b + G_FLY])));
	}
	int o = k * 16;
	if (still == 0) {
		DRAW_M[o] = sw; DRAW_M[o + 1] = 0.0; DRAW_M[o + 2] = 0.0; DRAW_M[o + 3] = q.x;
		DRAW_M[o + 4] = cw; DRAW_M[o + 5] = sh; DRAW_M[o + 6] = ch; DRAW_M[o + 7] = q.y + sh * 0.5;
		DRAW_M[o + 8] = 0.0; DRAW_M[o + 9] = 0.0; DRAW_M[o + 10] = sw; DRAW_M[o + 11] = q.z;
		DRAW_M[o + 12] = col.x; DRAW_M[o + 13] = col.y; DRAW_M[o + 14] = col.z; DRAW_M[o + 15] = 1.0;
	} else {
		DRAW_S[o] = sw; DRAW_S[o + 1] = 0.0; DRAW_S[o + 2] = 0.0; DRAW_S[o + 3] = q.x;
		DRAW_S[o + 4] = cw; DRAW_S[o + 5] = sh; DRAW_S[o + 6] = ch; DRAW_S[o + 7] = q.y + sh * 0.5;
		DRAW_S[o + 8] = 0.0; DRAW_S[o + 9] = 0.0; DRAW_S[o + 10] = sw; DRAW_S[o + 11] = q.z;
		DRAW_S[o + 12] = col.x; DRAW_S[o + 13] = col.y; DRAW_S[o + 14] = col.z; DRAW_S[o + 15] = 1.0;
	}
}

// ---- the agent under the mouse (EvoView.pick; the same shapes as EvoView's shader draws)
vec3 pick_v(int k) { return vec3(P[P_PICK + k], P[P_PICK + k + 1], P[P_PICK + k + 2]); }
// (EvoView._quad_key) the ray's key on a quad (or ellipse) centred at c, axes X and Y, half sizes hw, hh
float quad_key(vec3 c, vec3 X, vec3 Y, float hw, float hh, bool rnd) {
	vec3 o = pick_v(0), d = pick_v(3), N = cross(X, Y);
	float dn = dot(d, N);
	if (abs(dn) < 1e-5) return 1e30;
	float t = dot(c - o, N) / dn;
	if (t <= 0.0) return 1e30;
	vec3 v = o + d * t - c;
	float x = dot(v, X), y = dot(v, Y), miss;
	if (rnd) {
		float r = length(vec2(x / hw, y / hh));
		miss = r <= 1.0 ? 0.0 : length(vec2(x, y)) * (1.0 - 1.0 / r);
	} else miss = length(max(vec2(abs(x) - hw, abs(y) - hh), vec2(0.0)));
	if (miss <= 0.0) return t;
	return miss / t <= P[P_PICK + 22] ? 1e6 * (1.0 + miss / t) : 1e30;
}
// (EvoView._agent_key) agent i's key: its distance where the ray hits it, over 1e6: a near miss, 1e30: none
float pick_key(int i) {
	int st = ai(i, I_STATE);
	if (st == FREE) return 1e30;
	bool mover = st == ALIVE && ai(i, I_TIER) == 1;
	if (P[P_PICK + (mover ? 20 : 21)] < 0.5) return 1e30;   // (its layer is hidden)
	float sw = max(af(i, F_SIZE), 0.15), sh = sw;
	if (GEN[i * G + G_PHOTO] > 0.05) {
		vec4 bd = body_of(i * G, af(i, F_SIZE));
		sw = max(2.0 * bd.z, 0.15);
		sh = max(bd.w, 0.15);
	}
	vec3 q = pos_of(i), X = pick_v(6), U = vec3(0.0, 1.0, 0.0);
	float sc = P[P_PICK + 12];
	if (P[P_PICK + 15] < 0.5 && P[P_PICK + 17] > 1.5) {   // a blob: an egg, seen from any side
		vec3 up = pick_v(9);
		return quad_key(q + U * sh * 0.5, X, up, 0.5 * sw * sc, 0.5 * sc * sqrt(mix(sw * sw, sh * sh, up.y * up.y)), true);
	}
	if (mover || P[P_PICK + 15] < 0.5)            // one shape
		return quad_key(q + U * sh * 0.5, X, P[P_PICK + 17] > 0.5 ? U : pick_v(9), 0.5 * sw * sc, 0.5 * sh * sc, P[P_PICK + 16] > 0.5);
	float r = 0.5 * sw * sc, bh = sh * sc, top = r * P[P_PICK + 14];
	float bw = (P[P_PICK + 18] > 0.0 ? max(P[P_PICK + 18] * r, min(P[P_PICK + 19] * 0.5 * sc, r)) : r) * P[P_PICK + 13];
	float k = quad_key(q + U * bh * 0.5, X, U, bw, bh * 0.5, false);           // its body
	k = min(k, quad_key(q + U * (bh + 0.01), vec3(1.0, 0.0, 0.0), vec3(0.0, 0.0, -1.0), top, top, true));   // its top
	float th = min(P[P_PICK + 23] * sc, bh);
	if (th > 0.0) k = min(k, quad_key(q + U * (bh - th * 0.5), X, U, top, th * 0.5, false));   // its solid top
	return k;
}
void k_pick(int i, int pass) {
	if (i >= count()) return;
	float k = pick_key(i);
	if (k >= 1e30) return;
	if (pass == 0) atomicMin(HDR[H_PICK], floatBitsToInt(k));
	else if (floatBitsToInt(k) == HDR[H_PICK]) atomicMax(HDR[H_PICK + 1], i);
}

// ---- stats: per workgroup, the sums (EvoGpu adds the groups up)
//   0 alive, 1 corpses, 2 movers, 3 eaters, 4 biomass alive, 5..8 elements in bodies, 9..15 modes, 16..19 elements in corpses
void k_stats(int i, uint lid, uint gid) {
	float v[20];
	for (int k = 0; k < 20; k++) v[k] = 0.0;
	if (i < count()) {
		int st = ai(i, I_STATE);
		if (st != FREE) {
			vec4 e = elem_of(i);
			v[5] = e.x; v[6] = e.y; v[7] = e.z; v[8] = e.w;
			if (st == CORPSE) { v[16] = e.x; v[17] = e.y; v[18] = e.z; v[19] = e.w; }
		}
		if (st == CORPSE) v[1] = 1.0;
		if (st == ALIVE) {
			v[0] = 1.0;
			v[4] = af(i, F_BIOMASS);
			if (ai(i, I_TIER) == 1) {
				v[2] = 1.0;
				int m = ai(i, I_MODE);
				if (m >= 0 && m < 7) v[9 + m] = 1.0;
			}
			if (GEN[i * G + G_BITE] > 0.05) v[3] = 1.0;
		}
	}
	for (int k = 0; k < 20; k++) red[lid * 20 + k] = v[k];
	barrier();
	for (uint s = 32u; s > 0u; s >>= 1u) {
		if (lid < s) for (int k = 0; k < 20; k++) red[lid * 20 + k] += red[(lid + s) * 20 + k];
		barrier();
	}
	if (lid == 0u && int(gid * 64u) < pc.n) for (int k = 0; k < 20; k++) PART[gid * 20 + k] = red[k];
}
void k_sample(int i) {
	if (i >= count() || ai(i, I_STATE) != ALIVE) return;
	if (i % max(PI[PI_SAMPLE_STRIDE], 1) != 0) return;
	int k = atomicAdd(HDR[H_SAMPLE_N], 1);
	if (k >= PI[PI_SAMPLE_MAX]) return;
	for (int g = 0; g < G; g++) SAMP[k * (G + 1) + g] = trait(i, -1, g);   // (its last life stage)
	SAMP[k * (G + 1) + G] = af(i, F_BIOMASS);         // (biomass-weighted gene means)
}

// ---- erase (EvoWorld.erase): f0, f1 = x, z; f2 = radius (< 0: all); a0 = pick; a1 = remove
bool picked(int i, int pick) {
	int st = ai(i, I_STATE);
	if (pick == 0) return st != FREE;
	if (pick == 1) return st == ALIVE && ai(i, I_TIER) == 0;
	if (pick == 2) return st == ALIVE && ai(i, I_TIER) == 1;
	return st == CORPSE;
}
// light intercepted by each strategy's plants now (light x leaf area, x100), for the stats
void k_lin_light(int i) {
	if (i >= count() || ai(i, I_STATE) != ALIVE || ai(i, I_TIER) != 0) return;
	int lk = lin_idx(i);
	if (lk < 0) return;
	int o = i * G;
	vec4 bd = body_of(o, af(i, F_SIZE));
	float leaf = 3.14159265 * bd.z * bd.z + P[P_SIDE] * 6.2831853 * bd.z * max(bd.w - bd.y, 0.0);   // its working leaves (EvoLight.leaf_areas)
	atomicAdd(LIN[lk * LINS + 3], int(af(i, F_LIGHT) * af(i, F_SHARE) * leaf * 100.0));
}
// a sample of the living plants (EvoWorld.sample_living): each taken with chance P_GATHER
void k_gather(int i) {
	if (i >= count() || ai(i, I_STATE) != ALIVE || ai(i, I_TIER) != 0) return;
	rng_seed(i, 4242);
	if (rnd() >= P[P_GATHER]) return;
	int k = atomicAdd(HDR[H_GATHER], 1);
	if (k >= GATH_MAX) return;
	int b = k * DLS, o = i * G;
	for (int g = 0; g < DLOG_NG; g++) GATH[b + g] = trait(i, PI[PI_ANA], PI[PI_DLG + g]);
	float s = af(i, F_SIZE);
	vec4 bd = body_of(o, s);
	b += DLOG_NG;
	GATH[b] = float(ai(i, I_LINEAGE));
	GATH[b + 1] = float(ai(i, I_KIDS));
	GATH[b + 2] = af(i, F_AGE);
	GATH[b + 3] = af(i, F_BIOMASS);
	GATH[b + 4] = s;
	GATH[b + 5] = af(i, F_LIGHT);
	GATH[b + 6] = bd.w;
	GATH[b + 7] = 2.0 * bd.z;
}
// A perturbation (EvoWorld.perturb): pc.a0 who (0 all alive, 1 plants, 2 movers), pc.a1
// 1 = bodies back to the soil, pc.f0 / f1 its centre, pc.f2 its radius (< 0: everywhere);
// the chance to die: P_PT strength, aimed at a gene (or the height now) or not
void k_perturb(int i) {
	if (i >= count() || ai(i, I_STATE) != ALIVE) return;
	int t = ai(i, I_TIER);
	if ((pc.a0 == 1 && t != 0) || (pc.a0 == 2 && t != 1)) return;
	if (pc.f2 >= 0.0) {
		vec3 d = wdelta(vec3(pc.f0, 0.0, pc.f1), pos_of(i));
		if (d.x * d.x + d.z * d.z > pc.f2 * pc.f2) return;
	}
	float chance = P[P_PT];
	int target = int(P[P_PT + 1]);
	if (target != -1) {
		int o = i * G;
		float v = target == -2
				? height_of(o, af(i, F_SIZE))
				: GEN[o + target];
		float lo = P[P_PT + 2], hi = P[P_PT + 3];
		v = clamp(v, lo, hi);
		float f = P[P_PT + 4] > 0.5
				? (log(v) - log(lo)) / max(log(hi) - log(lo), 1e-6)
				: (v - lo) / max(hi - lo, 1e-6);
		if (P[P_PT + 5] < 0.5) f = 1.0 - f;
		chance *= pow(max(f, 0.0), P[P_PT + 6]);
	}
	rng_seed(i, 9001 + int(P[P_PT + 7]));
	if (rnd() >= chance) return;
	kill_h(i, H_PERTURB);
	if (pc.a1 == 1) {                                // gone: its body back to the soil
		int c = soil_cell(pos_of(i));
		vec4 el = elem_of(i);
		for (int k = 0; k < NE; k++) give_soil(c, k, el[k]);
		set_elem(i, vec4(0.0));
		saf(i, F_BIOMASS, 0.0);
		saf(i, F_SIZE, 0.0);
		free_slot(i);
	}
}
void k_erase(int i) {
	if (i >= count() || !picked(i, pc.a0)) return;
	if (pc.f2 < -1.5) {                                 // -2: those rooted in this light tile
		int W = PI[PI_L_W], H = PI[PI_L_H];
		if (cell_in(pos_of(i), P[P_L_CELL], W, H) != cell_in(vec3(pc.f0, 0.0, pc.f1), P[P_L_CELL], W, H)) return;
	} else if (pc.f2 >= 0.0) {
		vec3 d = wdelta(vec3(pc.f0, 0.0, pc.f1), pos_of(i));
		if (d.x * d.x + d.z * d.z > pc.f2 * pc.f2) return;
	}
	if (pc.a1 == 1) {
		kill(i, D_ERASED);
		int c = soil_cell(pos_of(i));
		vec4 el = elem_of(i);
		for (int k = 0; k < NE; k++) give_soil(c, k, el[k]);
		set_elem(i, vec4(0.0));
		saf(i, F_BIOMASS, 0.0);
		saf(i, F_SIZE, 0.0);
		free_slot(i);
	} else if (ai(i, I_STATE) == ALIVE) {
		kill(i, D_ERASED);
	} else {
		return;
	}
	atomicAdd(HDR[H_ERASED], 1);
}

void main() {
	// Groups in 2D (a GPU takes at most 65535 per axis): their linear index, then the item
	uint group = gl_WorkGroupID.x + gl_WorkGroupID.y * uint(pc.gx);
	int i = int(group * 64u + gl_LocalInvocationID.x);
	int k = pc.kernel;
	if (k == K_STATS) { k_stats(i, gl_LocalInvocationID.x, group); return; }
	if (i >= pc.n) return;
	if (k == K_GRID_CLEAR) k_grid_clear(i, pc.a0);
	else if (k == K_GRID_COUNT) k_grid_count(i, pc.a0);
	else if (k == K_GRID_SCAN) { if (pc.a1 == 0) k_grid_scan1(i, pc.a0); else k_grid_scan2(i, pc.a0); }
	else if (k == K_GRID_SCAN3) k_grid_scan3(i, pc.a0);
	else if (k == K_GRID_SCATTER) k_grid_scatter(i, pc.a0);
	else if (k == K_LIGHT_CLEAR) k_light_clear(i);
	else if (k == K_LIGHT_ADD) k_light_add(i);
	else if (k == K_LIGHT_CELLS) k_light_cells(i);
	else if (k == K_LIGHT_PLANTS) k_light_plants(i);
	else if (k == K_SCENT_DEPOSIT) k_scent_deposit(i);
	else if (k == K_SCENT_SPREAD) k_scent_spread(i);
	else if (k == K_SCENT_COPY) k_scent_copy(i);
	else if (k == K_BRAIN) k_brain(i);
	else if (k == K_ACT) k_act(i);
	else if (k == K_BITE_RESOLVE) k_bite_resolve(i);
	else if (k == K_EAT) k_eat(i);
	else if (k == K_METAB_REQUEST) k_metab_request(i);
	else if (k == K_SOIL_SCALE) k_soil_scale(i);
	else if (k == K_METAB_APPLY) k_metab_apply(i);
	else if (k == K_LIFE) k_life(i);
	else if (k == K_REPRO) k_repro(i);
	else if (k == K_DECAY) k_decay(i);
	else if (k == K_SPAWN) k_spawn(i);
	else if (k == K_FIXUP) { if (i == 0) k_fixup(); }
	else if (k == K_DRAW) k_draw(i, pc.a0);
	else if (k == K_SAMPLE) k_sample(i);
	else if (k == K_PICK) k_pick(i, pc.a0);
	else if (k == K_ERASE) k_erase(i);
	else if (k == K_PERTURB) k_perturb(i);
	else if (k == K_LIN_CLEAR) { if (i < LIN_MAX) LIN[i * LINS + 3] = 0; }
	else if (k == K_LIN_LIGHT) k_lin_light(i);
	else if (k == K_GATHER) k_gather(i);
	else if (k == K_EXCL_CULL) k_excl_cull(i);
	else if (k == K_CLADE_CLEAR) { if (i < CLADE_MAX) CLN[i] = 0; }
	else if (k == K_CLADE_COUNT) k_clade_count(i);
	else if (k == K_JUMP_CHECK) k_jump_check(i);
	else if (k == K_JUMP_UNDO) k_jump_undo(i);
	else if (k == K_SUGAR) k_sugar(i);
}
"""
