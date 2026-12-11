class_name HelgaUiKit
extends RefCounted
## The few widgets the mission, award and menu screens are built from.

static func label(text: String, size: int, color := Color.WHITE) -> Label:
	var out := Label.new()
	out.text = text
	out.add_theme_font_size_override("font_size", size)
	out.add_theme_color_override("font_color", color)
	return out

## A centred line that wraps.
static func title(text: String, size: int, color := Color.WHITE) -> Label:
	var out := label(text, size, color)
	out.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	out.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return out

static func button(text: String, pressed: Callable, min_width := 160.0) -> Button:
	var out := Button.new()
	out.text = text
	out.custom_minimum_size = Vector2(min_width, 40.0)
	out.pressed.connect(pressed)
	return out

static func panel_style(opacity: float) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.06, 0.09, opacity)
	style.border_color = Color(1, 1, 1, 0.15)
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(12.0)
	return style

## A dimmed full-screen layer with a centred card. Returns {root, box}.
static func overlay(width: float) -> Dictionary:
	var root := ColorRect.new()
	root.color = Color(0.0, 0.0, 0.0, 0.6)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(center)
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", panel_style(0.95))
	panel.custom_minimum_size = Vector2(width, 0.0)
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	panel.add_child(box)
	return {"root": root, "box": box}

static func stars(count: int) -> String:
	return "★".repeat(count) + "☆".repeat(3 - count)
