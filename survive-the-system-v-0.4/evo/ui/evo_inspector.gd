class_name EvoInspector
extends PanelContainer
## One agent, live: what it is, what it does, what it perceives (inputs) and why
## (each action's score, like the Sims' needs). Set `world` and `agent`.

## (It never sets its own `visible`: in a TabContainer that would switch to this tab.)

signal copy_requested                          # "Copy to designer": the lab opens it there
signal control_requested                       # "Control": the player drives it (the lab)

var world: EvoWorld
var agent := -1
var _text := Label.new()
var _bars := BarList.new()
var _copy := Button.new()
var _ctrl := Button.new()
var _genes_btn := Button.new()                   # folds the complete gene list
var _genes := Label.new()


func _ready() -> void:
	custom_minimum_size = Vector2(300, 0)
	_genes.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_genes.custom_minimum_size.x = 290
	var col := VBoxContainer.new()
	add_child(col)
	_copy.text = "Copy to designer"
	_copy.tooltip_text = "Opens this agent's genes in the Designer (edit, save or place it)"
	_copy.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_copy.pressed.connect(func(): copy_requested.emit())
	var brow := HBoxContainer.new()
	col.add_child(brow)
	brow.add_child(_copy)
	_ctrl.text = "Control"
	_ctrl.tooltip_text = ("Drive this agent yourself, in third person (WASD; right drag: look; " +
			"wheel: zoom; Esc: let go). It can still die. A plant can only be followed")
	_ctrl.pressed.connect(func(): control_requested.emit())
	brow.add_child(_ctrl)
	_text.add_theme_font_size_override("font_size", 12)
	col.add_child(_text)
	col.add_child(_bars)
	_genes_btn.flat = true
	_genes_btn.toggle_mode = true
	_genes_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_genes_btn.tooltip_text = "Every gene of this agent, by group"
	_genes_btn.toggled.connect(func(on: bool):
		_genes.visible = on
		_genes_btn.text = ("▼ " if on else "▶ ") + "All genes")
	_genes_btn.text = "▶ All genes"
	col.add_child(_genes_btn)
	_genes.add_theme_font_size_override("font_size", 11)
	_genes.visible = false
	col.add_child(_genes)


func _process(_delta: float) -> void:
	if not is_visible_in_tree():                  # another tab, or the dock closed: no work
		return
	var ok := world != null and agent >= 0 and agent < world.pop.count \
			and world.pop.state[agent] != EvoPopulation.FREE
	_copy.disabled = not ok
	_ctrl.disabled = not ok or (ok and world.pop.state[agent] != EvoPopulation.ALIVE)
	if not ok:
		_text.text = "No agent selected.\nInspect tool: click an agent in the world."
		_bars.items = []
		_bars.queue_redraw()
		_genes.text = ""
		return
	var p := world.pop
	var i := agent
	var st: String = ["free", "alive", "corpse"][p.state[i]]
	var cap: float = p.biomass[i] * world.rules.energy_cap
	var lines := PackedStringArray()
	lines.append("Agent #%d   %s   lineage %d   clade %d" % [i, st, p.lineage[i], p.clade[i]])
	lines.append("doing: %s" % EvoBrainDefs.ACTIONS[p.mode[i]]["label"] if p.tier[i] == 1 else "doing: (plant: doesn't think)")
	lines.append("energy %.1f / %.1f   stock %.2f / %.2f   mass %.2f   size %.2f" % [p.energy[i], cap, p.stock[i],
			EvoCosts.holds(p.biomass[i], world.rules).x, p.biomass[i], p.size[i]])
	lines.append("stage %d / %d   age %ds" % [p.stage[i] + 1, p.nstages[i], int(p.age[i])])
	var body := "elements (body + stock):"
	for e in EvoRegistry.ELEMENTS:
		if EvoGenome.Body.uses(e):
			body += " %s %.2f" % [EvoRegistry.ELEMENT_NAMES[e], p.elem[i * EvoRegistry.ELEMENTS + e]]
	lines.append(body)
	if EvoGenome.Body.CARBON:
		lines.append("sugar held: %.2f units (its energy)" % ((p.energy[i] + p.reserve[i]) / maxf(float(world.rules.get("sugar_energy", 4.0)), 1e-3)))
	lines.append("mobility %.2f  flight %.2f  photo %.2f  bite %.2f" % [p.gene(i, "mobility"),
			p.gene(i, "flight"), p.gene(i, "photo"), p.gene(i, "bite")])
	if p.gene(i, "photo") > 0.0:
		var lo := p.gene(i, "light_opt")
		var L: float = world.soil.light * p.light[i]
		lines.append("light %.2f (sky %.2f x shade %.2f)   best light %.2f   specialisation %.2f   share %.2f   photosynthesis x%.2f" % [
				L, world.soil.light, p.light[i], lo, p.gene(i, "specialisation"), p.share[i], lo * EvoLight.response(L, lo, p.gene(i, "specialisation"), float(world.rules.get("light_spread", 0.25))) * p.share[i]])
	_text.text = "\n".join(lines)
	if _genes.visible:
		_genes.text = _gene_list(i)
	# Inputs and scores
	var items: Array = []
	if p.tier[i] == 1:
		for k in range(1, EvoBrainDefs.INPUTS.size()):
			items.append([EvoBrainDefs.INPUTS[k]["label"], p.inputs[i * EvoPopulation.NI + k], Color(0.5, 0.8, 1.0)])
		var scores: PackedFloat32Array = preload("res://evo/systems/sys_brain.gd").score_all(p, i)
		var top := 0.0
		for v in scores:
			top = maxf(top, v)
		for a in scores.size():
			var c := Color(1.0, 0.8, 0.3) if a == p.mode[i] else Color(0.8, 0.8, 0.8)
			items.append(["→ " + EvoBrainDefs.ACTIONS[a]["label"], scores[a] / maxf(top, 1e-6), c])
	_bars.items = items
	_bars.queue_redraw()


## Every gene of agent i, by group (and what follows from them: lifespan, stem width).
func _gene_list(i: int) -> String:
	var p := world.pop
	var o := i * p.genes
	var groups := {}
	var order: Array = []
	for k in EvoRegistry.GENES.size():
		var d: Dictionary = EvoRegistry.GENES[k]
		var grp := String(d.get("group", "other"))
		if not groups.has(grp):
			groups[grp] = PackedStringArray()
			order.append(grp)
		var v := p.genome[o + k]
		var txt := str(int(v)) if d.get("int", false) else String.num(v, 3 if absf(v) >= 0.01 else 5)
		groups[grp].append("%s %s" % [String(d.get("label", d["id"])).get_slice(" (", 0), txt])
	var out := PackedStringArray()
	for grp in order:
		out.append("[%s]  %s" % [grp, ",  ".join(groups[grp])])
	var bd := world.body_of(i)
	out.append("[follows]  lifespan %s,  stem %.2f m wide x %.2f m (now)" % [
			"forever" if p.gene(i, "age_speed") < 0.05 else "%.0f s" % EvoRegistry.life_of(p.gene(i, "age_speed"), world.rules), bd.x, bd.y])
	return "\n".join(out)


## Rows of "label [bar]".
class BarList extends Control:
	var items: Array = []

	func _draw() -> void:
		custom_minimum_size = Vector2(280, items.size() * 15 + 4)
		var font := get_theme_default_font()
		for k in items.size():
			var y := 2 + k * 15
			draw_string(font, Vector2(0, y + 11), items[k][0], HORIZONTAL_ALIGNMENT_LEFT, 150, 11)
			draw_rect(Rect2(155, y + 2, 120, 10), Color(0, 0, 0, 0.5))
			draw_rect(Rect2(155, y + 2, 120 * clampf(items[k][1], 0.0, 1.0), 10), items[k][2])
