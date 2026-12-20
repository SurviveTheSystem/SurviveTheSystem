class_name EvoPerf
extends PanelContainer
## Performance panel (F3 shows / hides it):
##   the frame (FPS, ms, draw calls), how long the main thread waited for the worlds,
##   one line per world (agents, step time, real speed),
##   and for the shown world the time of each part of a step, with bars.
## Updated 4 times a second; every time is a smoothed average.

var runner: EvoRunner
var shown := 0                                 # world whose step is broken down

var _text := RichTextLabel.new()
var _timer := 0.0
var _last_tick := PackedInt64Array()           # per world, for steps per second
var _last_time := 0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_text.bbcode_enabled = true
	_text.fit_content = true
	_text.scroll_active = false
	_text.autowrap_mode = TextServer.AUTOWRAP_OFF
	_text.custom_minimum_size = Vector2(440, 0)
	_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_text.add_theme_font_size_override("normal_font_size", 12)
	_text.add_theme_font_size_override("mono_font_size", 12)
	add_child(_text)


func _process(delta: float) -> void:
	_timer -= delta
	if _timer > 0.0 or runner == null or not visible:
		return
	_timer = 0.25
	runner.sync()                              # the worlds write their timings on their threads
	_text.text = _report()


func _report() -> String:
	var now := Time.get_ticks_msec()
	var secs := maxf((now - _last_time) / 1000.0, 0.001)
	_last_time = now
	if _last_tick.size() != runner.worlds.size():
		_last_tick.resize(runner.worlds.size())
		_last_tick.fill(-1)

	var t := "[b]Performance[/b]   (F3)\n[code]"
	var fps := Performance.get_monitor(Performance.TIME_FPS)
	var proc_ms := Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
	var draws := int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	t += "FPS %3d   frame %5.1f ms   scripts %5.1f ms   draw calls %d\n" % [
			int(fps), 1000.0 / maxf(fps, 1.0), proc_ms, draws]
	var wait_col := "lime" if runner.wait_ms < 0.5 else ("yellow" if runner.wait_ms < 4.0 else "tomato")
	t += "waiting for the worlds [color=%s]%5.1f ms[/color] per frame   (%d worlds, %d cores)\n" % [
			wait_col, runner.wait_ms, runner.worlds.size(), OS.get_processor_count()]
	t += ("[/code][color=gray]The worlds get %.0f ms per frame (Settings): heavy ones do fewer " +
			"steps (marked 'budget') instead of slowing the frame. Waiting > 0: one step alone " +
			"is longer than that.[/color]\n[code]") % runner.budget_ms

	# One line per world
	t += "\n%-12s %-4s %6s %6s %6s %8s %7s %6s %6s\n" % ["world", "eng", "alive", "moves", "slots", "step ms", "steps/s", "x real", "/frame"]
	var total_step := 0.0
	for k in runner.worlds.size():
		var w := runner.worlds[k]
		var st := w.stats
		var alive := int(st.alive[st.alive.size() - 1]) if st.alive.size() > 0 else 0
		var movers := int(st.movers[st.movers.size() - 1]) if st.movers.size() > 0 else 0
		var sps := 0.0
		if _last_tick[k] >= 0:
			sps = (w.tick - _last_tick[k]) / secs
		_last_tick[k] = w.tick
		total_step += w.step_ms * w.frame_steps
		var mark := ">" if k == shown else " "
		var capped := "" if w.frame_steps >= runner.steps_per_frame else " budget"
		var eng := ("LOST" if w.engine.lost else "GPU") if w.engine != null else "GD"
		var slots := w.engine.count if w.engine != null else w.pop.count
		t += "%s%-11s %-4s %6d %6d %6d %8.2f %7d %6.1f %6d%s\n" % [mark, w.name.left(11), eng, alive,
				movers, slots, w.step_ms, int(sps), sps * runner.dt, w.frame_steps, capped]
	t += "worlds' work per frame: %.1f ms in all (shared by the threads)\n" % total_step

	# The shown world, part by part
	if shown >= 0 and shown < runner.worlds.size():
		var w := runner.worlds[shown]
		var alive := w.stats.alive[w.stats.alive.size() - 1] if w.stats.alive.size() > 0 else 0.0
		t += "\n%s: one step %.2f ms" % [w.name, w.step_ms]
		if alive > 0.0:
			t += "  (%.2f µs per agent)" % (w.step_ms * 1000.0 / alive)
		t += "\n"
		var top := 0.001
		for ms in w.perf_ms:
			top = maxf(top, ms)
		for k in w.perf_names.size():
			var ms := w.perf_ms[k]
			var bar := "█".repeat(int(round(ms / top * 24.0)))
			var pct := ms / maxf(w.step_ms, 0.0001) * 100.0
			t += "%-13s %6.3f ms %4d%% [color=#6fc3ff]%s[/color]\n" % [w.perf_names[k], ms, int(pct), bar]
	t += "[/code]"
	return t
