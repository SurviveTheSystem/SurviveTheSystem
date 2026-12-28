class_name EvoPlanet
## A star and its planets, from a seed and a chemistry (EvoChemistry: what the cloud they
## come from is made of). On its own for now (screen evo_planets.tscn); a planet can be passed
## on to the terrain screen (chosen). The simulation doesn't use it.
##
##   star     its mass gives its light, colour and life
##   disc     hot near the star: only what melts at high temperature is solid there; farther
##            out, ices too (each compound has its own frost line)
##   bodies   many small ones, made of what is solid where they are; the closest ones (in
##            their gravity's reach) merge until all are far enough apart; now and then an
##            outer one falls on an inner one and brings its ices. A big one far out also
##            pulls in gas: a giant
##   planet   mass and matter -> size, gravity; light, reflection and greenhouse gases ->
##            temperature; that and gravity -> which gases stay; what is liquid -> its sea
## Units: masses and sizes in Earths, distances in AU (Earth - Sun), pressure in bars, K.
## The constants are near real ones, but the whole is simple: good for variety, not for science.

const BODIES := 60                             # small bodies at the start
const INNER := 0.12                            # AU, x the star's light^0.5
const OUTER := 30.0
const DUST := 28.0                             # g/cm² of matter at 1 AU if all of it were solid
const FROST := 0.62                            # it becomes solid (from thin gas) at this x its melting point
const TRACE := 0.005                           # part of what isn't solid, trapped anyway
const GIANT := 8.0                             # a core this heavy, in the cold, pulls in gas
const KEEP := 6.0                              # a gas stays if escaping takes this x its own speed
const HIGH_AIR := 3.5                          # the top of the air is this x hotter than the ground

static var chosen: Planet = null               # passed on to the other screens

var seed_value := 0
var chem: RefCounted                           # the cloud's
var star := {}                                 # mass, light, radius, temp, age, life (billions of years)
var bodies: Array[Dictionary] = []             # a, mass, atoms (N), gas (mass of a giant's gas)
var history: Array = []                        # as they merge: lists of [a, mass, gas]
var planets: Array[Planet] = []

var _rng := RandomNumberGenerator.new()


static func generate(s: int, c: RefCounted) -> RefCounted:
	var sys = new()
	sys.seed_value = s
	sys.chem = c
	sys._rng.seed = hash("system %d" % s)
	sys._star(exp(sys._rng.randfn(0.0, 0.25)))
	sys._disc()
	sys._merge()
	for b in sys.bodies:
		if b.mass > 0.03:                          # (smaller: only a rock)
			sys.planets.append(sys._planet(b))
	return sys


## The first system from seed `s` on with a planet fit for life; null: none in `tries`.
static func next_livable(s: int, c: RefCounted, tries := 40) -> RefCounted:
	for k in tries:
		var sys = generate(s + k, c)
		if sys.planets.any(func(p): return p.livable()):
			return sys
	return null


func _star(mass: float) -> void:
	mass = clampf(mass, 0.5, 1.7)
	star = {"mass": mass, "light": pow(mass, 3.8), "radius": pow(mass, 0.85)}
	star.temp = 5772.0 * pow(star.light / (star.radius * star.radius), 0.25)
	star.life = 10.0 * mass / star.light
	star.age = minf(star.life, 13.0) * _rng.randf_range(0.2, 0.8)


## Temperature of the disc (and of a black ball) at this distance.
func disc_temp(a: float) -> float:
	return 278.5 * pow(star.light, 0.25) / sqrt(a)


## Part of a compound that is solid at this distance.
func solid(c: Dictionary, a: float) -> float:
	var at: float = c.melts * FROST
	return 1.0 / (1.0 + exp((disc_temp(a) - at) / (0.06 * at)))


## Where it starts to be solid (AU).
func frost_line(c: Dictionary) -> float:
	return pow(278.5 * pow(star.light, 0.25) / (c.melts * FROST), 2.0)


# --- Formation ------------------------------------------------------------------------------

func _disc() -> void:
	bodies.clear()
	var from: float = INNER * sqrt(star.light)
	var step := log(OUTER / from) / BODIES
	var rich: float = star.mass * exp(_rng.randfn(0.0, 0.3))
	var n: int = chem.elements.size()
	for k in BODIES:
		var a := from * exp(step * (k + _rng.randf()))
		var atoms := PackedFloat64Array()
		atoms.resize(n)
		var all := 0.0
		var got := 0.0
		for c in chem.compounds:
			if c.share <= 0.0:
				continue
			var part: float = maxf(solid(c, a), TRACE)
			for e in n:
				var x: float = c.share * c.n[e] / c.atoms.size()
				atoms[e] += x * part
				all += x * chem.elements[e].weight
				got += x * part * chem.elements[e].weight
		# (a ring's mass: 2 pi a² x matter per area, which falls as a^-1.5; 0.0375: to Earths)
		var mass: float = TAU * 0.0375 * DUST * rich * sqrt(a) * step * got / all * exp(_rng.randfn(0.0, 0.4))
		for e in n:
			atoms[e] *= mass / got
		bodies.append({"a": a, "mass": mass, "atoms": atoms, "gas": 0.0})
	_note()


func _merge() -> void:
	var apart := _rng.randf_range(18.0, 28.0)      # in reaches of their gravity (without a giant's gas: it came last)
	var turn := 0
	while bodies.size() > 1:
		turn += 1
		var one := -1
		var two := -1
		if turn % 5 == 0 and bodies.size() > 6:      # an outer one falls on an inner one
			two = _rng.randi_range(bodies.size() / 2, bodies.size() - 1)
			one = _rng.randi_range(0, bodies.size() / 2 - 1)
			if bodies[two].mass > 0.3:
				one = -1
		if one < 0:
			var least := INF
			for k in bodies.size() - 1:
				var x := bodies[k]
				var y := bodies[k + 1]
				var reach: float = pow((x.mass + y.mass) / (3.0 * 333000.0 * star.mass), 1.0 / 3.0) * (x.a + y.a) * 0.5
				var gap: float = (y.a - x.a) / reach
				if gap < least:
					least = gap
					one = k
					two = k + 1
			if least > apart:
				break
		var p := bodies[one]
		var q := bodies[two]
		var m: float = p.mass + q.mass
		p.a = pow((p.mass * sqrt(p.a) + q.mass * sqrt(q.a)) / m, 2.0) if two == one + 1 else p.a
		for e in p.atoms.size():
			p.atoms[e] += q.atoms[e]
		p.mass = m
		p.gas += q.gas
		if p.gas == 0.0 and p.mass > GIANT and disc_temp(p.a) < 220.0:
			p.gas = p.mass * _rng.randf_range(3.0, 30.0)
		bodies.remove_at(two)
		bodies.sort_custom(func(x, y): return x.a < y.a)
		_note()


func _note() -> void:
	history.append(bodies.map(func(b): return [b.a, b.mass, b.gas]))


# --- Planets --------------------------------------------------------------------------------

func _planet(b: Dictionary) -> Planet:
	var p := Planet.new()
	p.number = planets.size() + 1
	p.system = seed_value
	p.a = b.a
	p.mass = b.mass + b.gas
	p.giant = b.gas > 0.0
	p.year = sqrt(pow(p.a, 3.0) / star.mass)
	p.flux = star.light / (p.a * p.a)
	p.tilt = minf(absf(_rng.randfn(0.0, 22.0)), 80.0)
	p.day = exp(_rng.randf_range(log(8.0), log(60.0)))
	if p.a < 0.45 * pow(star.mass, 1.0 / 3.0):       # its star slowed it: always the same side lit
		p.day = p.year * 8766.0
		p.locked = true
		p.tilt = 0.0
	var leak := exp(_rng.randfn(0.0, 0.7))         # how much gas its volcanoes let out
	var atoms: PackedFloat64Array = b.atoms.duplicate()
	var start := 0.0
	var weight := 0.0
	for e in atoms.size():
		start += atoms[e]
		weight += atoms[e] * chem.elements[e].weight
	weight /= start                                # (its mean atom)
	var dense := clampf(pow(weight / 20.0, 0.5), 0.35, 1.7)
	p.radius = pow(b.mass / dense, 1.0 / 3.0)
	if p.giant:
		p.radius = minf(4.0 * pow(p.mass / 17.0, 0.5), 11.5)
	p.gravity = p.mass / (p.radius * p.radius)
	p.escape = 11.2 * sqrt(p.mass / p.radius)
	for turn in 4:
		p.chem = _of(atoms)
		_climate(p, leak)
		# Light gases leave for good, over billions of years
		var gone := 0.0
		for c in p.chem.compounds:
			if c.share > 0.0 and p.chem.state(c, p.temp) == 2 and not p.giant:
				var speed := 0.158 * sqrt(p.temp * HIGH_AIR / c.weight)
				var stays: float = 1.0 / (1.0 + exp(clampf((KEEP - p.escape / speed) * 4.0, -50.0, 50.0)))
				var sum := 0.0
				for x in atoms:
					sum += x
				for e in atoms.size():
					var v: float = minf(sum * c.share * c.n[e] / c.atoms.size() * (1.0 - stays), atoms[e] * 0.9999)
					atoms[e] -= v
					gone += v
		p.lost += gone / start
		if gone < start * 1e-4:
			break
	p.chem.temperature = p.temp
	# Heat left inside: big planets keep it longer
	p.heat = clampf(p.mass / (p.radius * p.radius) * exp((4.5 - star.age) / 6.0), 0.1, 4.0)
	p.season = clampf(8.0 * p.tilt / 23.4 / sqrt(clampf(p.pressure, 0.1, 10.0)), 0.0, 40.0)
	p.light = p.flux * (1.0 - p.reflects) / 0.7 * clampf(star.temp / 5772.0, 0.5, 1.2)
	return p


## The cloud's chemistry with other parts of each element.
func _of(atoms: PackedFloat64Array) -> RefCounted:
	return chem.with_parts(atoms)


## Temperature, air and sea, worked out together: each changes the others.
func _climate(p: Planet, leak: float) -> void:
	p.reflects = 0.2
	p.temp = disc_temp(p.a)
	for turn in 24:
		var gas := 0.0
		var warm := 0.0                              # gases that hold heat back: 3 atoms or more, or lopsided
		var liquid := 0.0
		var ice := 0.0
		for c in p.chem.compounds:
			if c.share <= 0.0:
				continue
			match p.chem.state(c, p.temp):
				2:
					gas += c.share
					if c.atoms.size() > 2 or c.polar > 0.3:
						warm += c.share
				1: liquid += c.share
				0:
					if c.melts < 500.0:
						ice += c.share
		var per := leak * p.gravity * p.mass / (p.radius * p.radius)
		p.pressure = pow(gas * 100.0, 0.8) * per if gas > 1e-5 else 0.0
		p.warm = pow(warm * 100.0, 0.8) * per if warm > 1e-5 else 0.0
		p.sea = clampf(1.0 - exp(-60.0 * liquid), 0.0, 0.95) if liquid > 0.001 else 0.0   # (a thin skin: 2 % of it covers 70 %)
		p.reflects = lerpf(p.reflects, clampf(0.12 + 0.35 * (1.0 - exp(-60.0 * ice)) + 0.15 * minf(p.pressure, 1.0), 0.05, 0.6), 0.5)
		var bare := disc_temp(p.a) * pow(1.0 - p.reflects, 0.25)
		var t := bare * pow(1.0 + 0.75 * 1.0 * pow(p.warm, 0.5), 0.25)
		p.temp = lerpf(p.temp, minf(t, 1500.0), 0.5)


## One planet of a system.
class Planet extends RefCounted:
	var system := 0                               # its system's seed
	var number := 1
	var a := 1.0                                  # AU
	var mass := 1.0
	var radius := 1.0
	var gravity := 1.0                            # x Earth's
	var escape := 11.2                            # km/s
	var giant := false
	var year := 1.0                               # Earth years
	var day := 24.0                               # hours
	var locked := false
	var tilt := 0.0                               # degrees
	var flux := 1.0                               # light on top of the air, x Earth's
	var light := 1.0                              # what plants could use, x Earth's
	var reflects := 0.3
	var temp := 288.0                             # K, mean on the ground
	var pressure := 1.0                           # bars
	var warm := 0.0                               # bars of greenhouse gases
	var sea := 0.0                                # part of its surface
	var season := 0.0                             # K, summer above the mean
	var heat := 1.0                               # from inside, x Earth's
	var lost := 0.0                               # part of its atoms lost to space
	var chem: RefCounted                          # the chemistry with this planet's parts, at its temperature

	## [name, ok, what was found]
	func checks() -> Array:
		var out: Array = [["Ground to stand on", not giant, "a gas giant" if giant else "gravity %.1f x Earth's" % gravity],
				["Enough air", pressure > 0.05 and pressure < 100.0, "%.2f bar" % pressure if pressure < 100.0 else "%.0f bar" % pressure]]
		if not giant:
			out.append_array(chem.checks(temp))
		return out

	func livable() -> bool:
		return checks().all(func(c): return c[1])

	## What it changes in a land (EvoTerrain's params).
	func land() -> Dictionary:
		return {"sea": snappedf(clampf(sea, 0.0, 0.9), 0.05), "sea_temp": temp,
				"relief": clampf(snappedf(20.0 / maxf(gravity, 0.1), 1.0), 3.0, 60.0),   # (mountains sink under their weight)
				"cooling": snappedf(clampf(2.0 * gravity, 0.0, 10.0), 0.5),
				"rain": snappedf(clampf(2.0 * sea, 0.2, 4.0), 0.1)}

	func plates() -> int:
		return clampi(roundi(3.0 + 4.0 * heat), 2, 12)

	func volcano_years() -> float:                # between two volcanoes, on average
		return clampf(20.0 / heat, 5.0, 200.0)
