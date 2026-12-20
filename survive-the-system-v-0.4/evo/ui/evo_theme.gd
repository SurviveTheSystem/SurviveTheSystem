class_name EvoTheme
## The look of the evo screens (lab, design studio): dark, slightly see-through rounded
## panels, so the world stays visible behind the UI.

const ACCENT := Color(1.0, 0.8, 0.4)           # titles, changed genes
const GOOD := Color(0.55, 0.9, 0.5)
const BAD := Color(1.0, 0.5, 0.42)
const DIM := Color(1, 1, 1, 0.6)


static func make() -> Theme:
	var t := Theme.new()
	t.default_font_size = 13
	var panel := StyleBoxFlat.new()
	panel.bg_color = Color(0.08, 0.1, 0.12, 0.86)
	panel.border_color = Color(1, 1, 1, 0.08)
	panel.set_border_width_all(1)
	panel.set_corner_radius_all(8)
	panel.set_content_margin_all(10)
	t.set_stylebox("panel", "PanelContainer", panel)
	var tab_panel := StyleBoxFlat.new()
	tab_panel.bg_color = Color(1, 1, 1, 0.03)
	tab_panel.set_corner_radius_all(6)
	tab_panel.set_content_margin_all(8)
	t.set_stylebox("panel", "TabContainer", tab_panel)
	return t


## A flat card (a box inside a panel), for grouping rows.
static func card() -> PanelContainer:
	var c := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.04)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(8)
	c.add_theme_stylebox_override("panel", sb)
	return c
