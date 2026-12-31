extends VBoxContainer
## The main scene's Terrain tool, its planet as a whole: save it as it is, load another, make a new one, and
## tune its air and its distance from the sun. One row of buttons; the one pressed opens its own row above.

const Land := preload("res://evo/core/evo_land.gd")
const Moment := preload("res://evo/core/evo_moment.gd")
const Stuff := preload("res://evo/core/evo_planet_chemistry.gd")
const AirBox := preload("res://evo/ui/evo_air_box.gd")
enum { SAVE, LOAD, NEW, AIR }

signal edit_asked(l: RefCounted)                # open the terrain editor on this one

var runner: EvoRunner
var world: EvoWorld                            # the shown world
var air := AirBox.new()
var row := HBoxContainer.new()                 # the buttons; the lab puts the brush's line beside them
var news := ""                                 # what was done, shown for a while
var name_ := LineEdit.new()
var list := OptionButton.new()                 # metadata: [is a saved planet (else a terrain), its name]
var hills := SpinBox.new()
var wet := SpinBox.new()
var sun := HSlider.new()                       # the planet's distance from its sun

var _buttons: Array[Button] = []
var _rows: Array[Control] = []
var _warm := Label.new()
var _sun_at := Label.new()
var _ask := ConfirmationDialog.new()
var _then := Callable()
var _task := -1
var _out := {}
var _kept := {}                                # planet view -> its changes by hand when it was saved
var _until := 0


func _ready() -> void:
	for k in 4:
		var r := HBoxContainer.new()
		r.alignment = BoxContainer.ALIGNMENT_CENTER
		r.visible = false
		add_child(r)
		_rows.append(r)
		var b := Button.new()
		b.text = ["Save", "Load", "New", "Air, sun"][k]
		b.tooltip_text = ["Saves this planet exactly as it is now: ground, water, air and what they hold (its life: save the world, in Settings)",
				"Another planet under this world: one you saved, or a terrain of the editor. Its life stays",
				"A new planet under this world. Its life stays", "The gases of the air and the distance from the sun: see and change them. Both change the temperature"][k]
		b.toggle_mode = true
		b.focus_mode = FOCUS_NONE
		b.toggled.connect(func(on: bool): open(k if on else -1))
		row.add_child(b)
		_buttons.append(b)
	name_.placeholder_text = "Name"
	name_.custom_minimum_size.x = 220
	name_.text_submitted.connect(func(_t): save())
	_rows[SAVE].add_child(name_)
	_button(_rows[SAVE], "Save planet", "Load brings it back, here and in the terrain editor (its moments)", save)
	list.custom_minimum_size.x = 260
	list.clip_text = true
	list.fit_to_longest_item = false
	list.focus_mode = FOCUS_NONE
	_rows[LOAD].add_child(list)
	_button(_rows[LOAD], "Load it", "This planet is replaced", load_)
	_button(_rows[LOAD], "Open this planet in the editor", "The terrain editor, on a copy of this planet's ground", edit)
	for x in [["Hills number", hills, 999999, 1, "Each number gives other hills"], ["Under water", wet, 90, 30, "Part of the planet under water"]]:
		var l := Label.new()
		l.text = x[0]
		_rows[NEW].add_child(l)
		x[1].max_value = x[2]
		x[1].value = x[3]
		x[1].tooltip_text = x[4]
		_rows[NEW].add_child(x[1])
	wet.suffix = "%"
	_button(_rows[NEW], "Make hills", "Gentle hills, as large as the planet there is now", func(): make(null))
	_button(_rows[NEW], "Bare obsidian", "No element at all, no air: you add everything", func():
		var l := Land.new(_side())
		l.empty()
		make(l))
	air.all = false
	air.columns = 8
	_rows[AIR].add_child(air)
	var l_ := Label.new()
	l_.text = "Sun distance"
	_rows[AIR].add_child(l_)
	sun.min_value = Stuff.NEAR
	sun.max_value = Stuff.FAR
	sun.step = 0.01
	sun.value = 1.0
	sun.custom_minimum_size.x = 90
	sun.size_flags_vertical = SIZE_SHRINK_CENTER
	sun.focus_mode = FOCUS_NONE
	sun.tooltip_text = Stuff.SUN_TIP + ". Water freezes at 0 °C and boils at 100 °C"
	sun.value_changed.connect(func(x: float):
		var v := planet()
		if v != null and v.stuff != null:
			v.stuff.far = x
			v.edited += 1)
	_rows[AIR].add_child(sun)
	_sun_at.custom_minimum_size.x = 34
	_rows[AIR].add_child(_sun_at)
	_warm.tooltip_text = "Carbon gas keeps the planet warm: twice as much, a few degrees more. So does a nearer sun"
	_warm.mouse_filter = MOUSE_FILTER_PASS
	_rows[AIR].add_child(_warm)
	_ask.confirmed.connect(func(): _then.call())
	add_child(_ask)


func _button(to: Control, t: String, tip: String, then: Callable) -> void:
	var b := Button.new()
	b.text = t
	b.tooltip_text = tip
	b.focus_mode = FOCUS_NONE
	b.pressed.connect(then)
	to.add_child(b)


## Opens one of the rows (-1: none).
func open(k: int) -> void:
	for i in 4:
		_buttons[i].set_pressed_no_signal(i == k)
		_rows[i].visible = i == k
	name_.release_focus()
	if k == LOAD:
		fill()


func planet() -> Node3D:
	var v: Node3D = runner.planet(world) if runner != null and world != null else null
	return v if v != null and v.gpu != null and v.land == world.land else null


## The planets saved, then the editor's terrains.
func fill() -> void:
	var was = list.get_selected_metadata() if list.selected >= 0 else null
	list.clear()
	for x in [[true, Moment.names()], [false, Land.names()]]:
		for n in x[1]:
			list.add_item(("Planet: " if x[0] else "Terrain: ") + n)
			list.set_item_metadata(-1, [x[0], n])
			if was == [x[0], n]:
				list.select(list.item_count - 1)
	list.disabled = list.item_count == 0
	if list.disabled:
		list.text = "Nothing saved yet"


func say(t: String) -> void:
	news = t
	_until = Time.get_ticks_msec() + 6000


func save() -> void:
	var v := planet()
	if v == null or _task >= 0:
		return
	var n := name_.text.strip_edges().validate_filename()
	if n == "":
		n = ("%s, step %d" % [world.land.name if world.land.name != "" else "Planet", v.gpu.steps]).validate_filename()
	name_.release_focus()
	var go := func():
		if planet() != v or _task >= 0:
			return
		var d: Dictionary = v.moment()
		_kept[v] = v.edited
		say("Saving “%s”…" % n)
		_out = {"name": n, "of": v}
		var out := _out
		_task = WorkerThreadPool.add_task(func(): out.bad = Moment.save(n, d))
	if Moment.exists(n):
		_question("There is already a planet “%s”. Replace it?" % n, go)
	else:
		go.call()


func _finish() -> void:
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	if _out.bad != "":
		_kept.erase(_out.of)
		say("Not saved: " + _out.bad)
		return
	name_.text = ""
	say("Saved the planet “%s”" % _out.name)
	open(-1)


func load_() -> void:
	if list.selected < 0 or list.disabled:
		return
	var x: Array = list.get_selected_metadata()
	var l := Land.new()
	var d := {}
	if x[0]:
		d = Moment.open(x[1])
		if d.is_empty():
			say("“%s” can't be read" % x[1])
			return
		l = Land.new(Moment.side(d))
		l.set_planet(1, 0.0)
		l.planet = d.planet.duplicate(true)
		l.name = d.name
	else:
		var from := Land.new()
		var e: String = from.open(x[1])
		if e != "":
			say("Not loaded: " + e)
			return
		l.set_planet(1, 0.3, from)
	_replace(l, d, "Loaded “%s”" % x[1])


## Blocks per side of the planet there is.
func _side() -> int:
	return world.land.N if world != null and world.land != null else 256


## A new planet: hills, or made from a terrain.
func make(from: RefCounted) -> void:
	var l := Land.new(_side())
	l.set_planet(int(hills.value), wet.value / 100.0, from)
	_replace(l, {}, "A new planet")


func _replace(l: RefCounted, d: Dictionary, done: String) -> void:
	var w := world
	var go := func():
		if not runner.worlds.has(w):
			return
		_kept.erase(runner.planet(w))
		runner.sync()
		var was := w.size
		var cut := w.put_on(l)
		w.kept = d
		say(done + (". The world is %d x %d m now" % [w.size.x, w.size.y] if w.size != was else "") + (": %d living things were outside" % cut if cut > 0 else ""))
		open(-1)
	var v := planet()
	if v != null and v.edited > _kept.get(v, 0):
		_question("You changed this planet by hand and didn't save it. Replace it?", go)
	else:
		go.call()


## A copy of the ground as it is now goes to the editor.
func edit() -> void:
	if world.land == null:
		return
	var l := Land.new()
	var e: String = l.from_dict(world.land.to_dict())
	if e != "":
		say("Not opened: " + e)
		return
	if not l.planet.is_empty():
		l.off_planet()
	if planet() != null:
		l.sun = planet().stuff.far
	edit_asked.emit(l)


func _question(t: String, then: Callable) -> void:
	_then = then
	_ask.dialog_text = t
	_ask.popup_centered()


func _process(_d: float) -> void:
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		_finish()
	if news != "" and Time.get_ticks_msec() > _until:
		news = ""
	var v := planet()
	air.view = v
	if v != null:
		sun.set_value_no_signal(v.stuff.far)       # (another planet: its own)
		_sun_at.text = "%.2f" % v.stuff.far
		_warm.text = "%.0f °C" % (v.stuff.warm(v.gpu.air[Stuff.CARBON]) - 273.15)      # (also while it is paused)


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
