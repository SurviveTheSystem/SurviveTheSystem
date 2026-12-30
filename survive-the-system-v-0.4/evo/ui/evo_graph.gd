class_name EvoGraph
extends Control
## Line graph of one world's stats (EvoStats). Series to draw are chosen with show_*():
##   population   alive, movers, corpses
##   gene         the mean of one gene by number, with its spread (mean ± sd) as a band,
##                and its mean weighted by biomass (gold)
##   soil         each element in the soil
##   behaviour    how many movers do each action
##   strategies   plants (or biomass) of each sown strategy: the TOP_STRATEGIES biggest
##                now, by name, the rest summed as "others"
##   genetic      plants (or biomass) of each genetic group (EvoStats.record_genotypes):
##                the biggest now, named by their most distinctive genes
## Several worlds: compare_worlds draws the same series for every world (one colour each).

var runner: EvoRunner
var world: EvoWorld
var mode := "population"
var gene := 0
var compare_worlds := false
var strat_biomass := false                     # strategies: biomass (else plants)
var log_scale := false                         # y on a log scale (log10(1 + v): 0 stays at the bottom)
const TOP_STRATEGIES := 6
const STRAT_COLORS := [Color(0.4, 0.8, 1.0), Color(1.0, 0.6, 0.3), Color(0.6, 1.0, 0.5),
		Color(1.0, 0.45, 0.7), Color(0.95, 0.9, 0.4), Color(0.75, 0.6, 1.0)]

const WORLD_COLORS := [Color(0.4, 0.8, 1.0), Color(1.0, 0.6, 0.3), Color(0.6, 1.0, 0.5),
		Color(1.0, 0.45, 0.7), Color(0.85, 0.85, 0.4), Color(0.7, 0.6, 1.0)]


func _ready() -> void:
	custom_minimum_size = Vector2(380, 180)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _process(_delta: float) -> void:
	queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.55))
	if world == null:
		return
	if runner != null:
		runner.sync()
	var lines: Array = []                          # [values, color, label]
	var bands: Array = []                          # [low, high, color]
	var worlds: Array = runner.worlds if compare_worlds and runner != null else [world]
	for wi in worlds.size():
		var st: EvoStats = worlds[wi].stats
		if mode == "strategies":                  # (the shown world only)
			if wi == 0:
				_strategy_lines(world, lines)
			continue
		if mode == "genetic":
			if wi == 0:
				_geno_lines(world, lines)
			continue
		var wc: Color = WORLD_COLORS[wi % WORLD_COLORS.size()]
		match mode:
			"population":
				if compare_worlds:
					lines.append([st.alive, wc, worlds[wi].name])
				else:
					lines.append([st.alive, Color(0.5, 1.0, 0.5), "alive"])
					lines.append([st.movers, Color(1.0, 0.6, 0.3), "moving"])
					lines.append([st.eaters, Color(1.0, 0.35, 0.35), "eaters"])
					lines.append([st.corpses, Color(0.6, 0.6, 0.6), "corpses"])
			"gene":
				var m: PackedFloat32Array = st.gene_mean[gene]
				var sd: PackedFloat32Array = st.gene_sd[gene]
				var lo := PackedFloat32Array()
				var hi := PackedFloat32Array()
				for k in m.size():
					lo.append(m[k] - sd[k])
					hi.append(m[k] + sd[k])
				var c := wc if compare_worlds else Color(0.5, 0.85, 1.0)
				bands.append([lo, hi, Color(c, 0.2)])
				lines.append([m, c, (worlds[wi].name + " by number") if compare_worlds
						else EvoRegistry.GENES[gene]["label"] + " by number"])
				lines.append([st.gene_bmean[gene], c.lerp(Color(1.0, 0.8, 0.3), 0.6), (worlds[wi].name + " by biomass")
						if compare_worlds else "by biomass"])
			"behaviour":
				for a in EvoBrainDefs.ACTIONS.size():
					lines.append([st.modes[a], WORLD_COLORS[a % WORLD_COLORS.size()],
							EvoBrainDefs.ACTIONS[a]["id"]])
			"soil":
				for e in [1, 2]:                  # (what roots bring)
					if EvoGenome.Body.uses(e):
						lines.append([st.soil[e], EvoRegistry.ELEMENT_COLORS[e], "soil " + EvoRegistry.ELEMENT_NAMES[e]])
	# Scale: every series together
	var lo_v := INF
	var hi_v := -INF
	var n := 0
	for l in lines:
		for v in l[0]:
			lo_v = minf(lo_v, v)
			hi_v = maxf(hi_v, v)
		n = maxi(n, l[0].size())
	for b in bands:
		for v in b[0]:
			lo_v = minf(lo_v, v)
		for v in b[1]:
			hi_v = maxf(hi_v, v)
	if n < 2 or not is_finite(lo_v):
		draw_string(get_theme_default_font(), Vector2(8, 20), "no strategy sown in this world (Strategies panel)"
				if mode == "strategies" and world.strategies.is_empty() else "waiting for data... (genetic groups: a sample every few seconds)"
				if mode == "genetic" else "waiting for data...")
		return
	if mode == "population" or mode == "behaviour" or mode == "strategies" or mode == "genetic":
		lo_v = 0.0
	var hi_raw := hi_v
	if log_scale:                                 # (the scale in log10(1 + v))
		lo_v = _lg(lo_v)
		hi_v = _lg(hi_v)
	if hi_v - lo_v < 1e-6:
		hi_v = lo_v + 1.0
	var pad := 8.0
	var area := Rect2(pad, 22.0, size.x - pad * 2, size.y - 30.0)
	var lg := log_scale
	var to_pt := func(k: int, v: float, count: int) -> Vector2:
		var y := _lg(v) if lg else v
		return Vector2(area.position.x + area.size.x * k / float(maxi(count - 1, 1)),
				area.end.y - area.size.y * (y - lo_v) / (hi_v - lo_v))
	if log_scale:                                 # a line at each power of ten
		var font0 := get_theme_default_font()
		var p := 1.0
		while p <= hi_raw * 1.0001:
			var y := _lg(p)
			if y >= lo_v:
				var yy := area.end.y - area.size.y * (y - lo_v) / (hi_v - lo_v)
				draw_line(Vector2(area.position.x, yy), Vector2(area.end.x, yy), Color(1, 1, 1, 0.08))
				draw_string(font0, Vector2(area.position.x + 2, yy - 2), _fmt(p), HORIZONTAL_ALIGNMENT_LEFT,
						-1, 9, Color(1, 1, 1, 0.4))
			p *= 10.0
	# Bands (mean +- spread): one quad per segment, drawn as is (a polygon of the whole band
	# fails to triangulate when its edges touch or cross)
	for b in bands:
		var cnt: int = b[0].size()
		var cols := PackedColorArray([b[2], b[2], b[2], b[2]])
		for k in cnt - 1:
			var vals := [b[0][k], b[1][k], b[0][k + 1], b[1][k + 1]]
			if not (is_finite(vals[0]) and is_finite(vals[1]) and is_finite(vals[2]) and is_finite(vals[3])):
				continue
			draw_primitive(PackedVector2Array([to_pt.call(k, b[1][k], cnt), to_pt.call(k + 1, b[1][k + 1], cnt),
					to_pt.call(k + 1, b[0][k + 1], cnt), to_pt.call(k, b[0][k], cnt)]), cols, PackedVector2Array())
	var font := get_theme_default_font()
	var x := pad
	for l in lines:
		var pts := PackedVector2Array()
		for k in l[0].size():
			pts.append(to_pt.call(k, l[0][k], l[0].size()))
		if pts.size() >= 2:
			draw_polyline(pts, l[1], 1.5, true)
		var label := "%s %s" % [l[2], _fmt(l[0][l[0].size() - 1]) if l[0].size() > 0 else ""]
		draw_string(font, Vector2(x, 16), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, l[1])
		x += font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x + 12
	draw_string(font, Vector2(size.x - 70, size.y - 4), _fmt(hi_raw) + (" log" if log_scale else ""),
			HORIZONTAL_ALIGNMENT_LEFT, -1, 10)


static func _lg(v: float) -> float:
	return log(1.0 + maxf(v, 0.0)) / log(10.0)


## The biggest strategies now (one line each, by name) and the rest summed ("others").
func _strategy_lines(w: EvoWorld, lines: Array) -> void:
	var src: Dictionary = w.stats.strat_mass if strat_biomass else w.stats.strat_n
	if src.is_empty():
		return
	var rank: Array = []
	for ln in src:
		var a: PackedFloat32Array = src[ln]
		rank.append([a[a.size() - 1] if a.size() > 0 else 0.0, ln])
	rank.sort_custom(func(x, y): return x[0] > y[0])
	var others := PackedFloat32Array()
	var alive_others := 0
	for k in rank.size():
		var a: PackedFloat32Array = src[rank[k][1]]
		if k < TOP_STRATEGIES and rank[k][0] > 0.0:
			var nm: String = w.strategies[rank[k][1]]["name"] if w.strategies.has(rank[k][1]) else str(rank[k][1])
			lines.append([a, STRAT_COLORS[k % STRAT_COLORS.size()], nm])
			continue
		if rank[k][0] > 0.0:
			alive_others += 1
		if others.size() < a.size():
			others.resize(a.size())
		for j in a.size():
			others[j] += a[j]
	if others.size() > 0:
		lines.append([others, Color(0.6, 0.6, 0.6), "others (%d)" % alive_others])


## The biggest genetic groups now (one line each) and the rest summed ("others").
func _geno_lines(w: EvoWorld, lines: Array) -> void:
	var st := w.stats
	if st.geno.is_empty():
		return
	var key := "m" if strat_biomass else "n"
	var rank: Array = []
	for q in st.geno.size():
		var a: PackedFloat32Array = st.geno[q][key]
		rank.append([a[a.size() - 1] if a.size() > 0 else 0.0, q])
	rank.sort_custom(func(x, y): return x[0] > y[0])
	var others := PackedFloat32Array()
	var alive_others := 0
	for k in rank.size():
		var a: PackedFloat32Array = st.geno[rank[k][1]][key]
		if k < TOP_STRATEGIES and rank[k][0] > 0.0:
			lines.append([a, STRAT_COLORS[k % STRAT_COLORS.size()], st.geno_name(rank[k][1])])
			continue
		if rank[k][0] > 0.0:
			alive_others += 1
		if others.size() < a.size():
			others.resize(a.size())
		for j in a.size():
			others[j] += a[j]
	if alive_others > 0:
		lines.append([others, Color(0.6, 0.6, 0.6), "others (%d)" % alive_others])


static func _fmt(v: float) -> String:
	return str(roundi(v)) if absf(v) >= 100.0 else str(snappedf(v, 0.01))
