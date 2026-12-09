extends Window
## Ornate clock shown during focus sessions and breaks; top-right corner by default.
## The hand sweeps once around (clockwise from 12) over the session; the digits count down.
## Drag it to move it. Only the dial and digits panel catch the mouse; the see-through
## corners stay click-through. The new spot is reported via `moved` so it can be saved.

signal moved(pos: Vector2i)

const DIAL := preload("res://Sprites/Clock/clock_dial.png")
const HAND := preload("res://Sprites/Clock/clock_hand.png")      # pivot = image centre
const ORN_TOP := preload("res://Sprites/Clock/ornament_top.png")
const ORN_BOTTOM := preload("res://Sprites/Clock/ornament_bottom.png")
const DIGIT_FONT := preload("res://Fonts/CormorantGaramond-SemiBold.woff2")
const LABEL_FONT := preload("res://Fonts/Alegreya-SemiBold.woff2")

const CREAM := Color("ece4d2")
const GOLD := Color("d9b97a")
const PANEL := Color(0.17, 0.18, 0.22, 0.85)   # same tint as the dial's backdrop
const SHADOW := Color(0, 0, 0, 0.45)
const MARGIN := 16                              # distance from the screen corner
const TEXT_W := 128.0
const DIGIT_SIZE := 46
const LABEL_SIZE := 13
const PANEL_H := 124.0
const BASE_FPS := 30             # same as main.gd / application/run/max_fps
const SMOOTH_FPS := 60           # while being dragged

var progress := 0.0
var digits := "25:00"
var label := "LOCKED IN"
var showing := false
var fade := 0.0

var has_custom_pos := false     # true once the user has dragged it somewhere
var custom_pos := Vector2i.ZERO
var dragging := false
var drag_offset := Vector2i.ZERO

var canvas: Control
var panel_box: StyleBoxFlat
var digit_font: FontVariation


func _init() -> void:
	title = "LockInPal clock"
	visible = false
	borderless = true
	transparent = true
	transparent_bg = true
	always_on_top = true
	unresizable = true
	size = Vector2i(DIAL.get_width() + int(TEXT_W) + 6, DIAL.get_height())


func _ready() -> void:
	# lining + tabular figures: even-height digits that don't shift as they change
	var ts := TextServerManager.get_primary_interface()
	digit_font = FontVariation.new()
	digit_font.base_font = DIGIT_FONT
	digit_font.opentype_features = {ts.name_to_tag("lnum"): 1, ts.name_to_tag("tnum"): 1}

	panel_box = StyleBoxFlat.new()
	panel_box.bg_color = PANEL
	panel_box.set_corner_radius_all(14)
	canvas = Control.new()
	canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	canvas.mouse_default_cursor_shape = Control.CURSOR_MOVE
	canvas.draw.connect(_on_draw)
	canvas.gui_input.connect(_on_gui_input)
	add_child(canvas)
	mouse_passthrough_polygon = _hit_shape()


## progress: 0..1 of the session elapsed. Call every frame while a session runs.
func set_time(p: float, text: String, caption: String) -> void:
	progress = clampf(p, 0.0, 1.0)
	digits = text
	label = caption


func appear(screen: int) -> void:
	if not dragging:
		var p := _clamped(custom_pos) if has_custom_pos else _corner(screen)
		if position != p:
			position = p
	showing = true
	if not visible:
		fade = 0.0
		show()


func disappear() -> void:
	showing = false


## Use a saved position (screen pixels).
func set_custom_position(p: Vector2i) -> void:
	custom_pos = p
	has_custom_pos = true


## Back to the default top-right corner.
func reset_position() -> void:
	has_custom_pos = false


# --- Dragging ---------------------------------------------------------------
func _on_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			dragging = true
			drag_offset = DisplayServer.mouse_get_position() - position
			Engine.max_fps = SMOOTH_FPS
		else:
			_end_drag()


func _end_drag() -> void:
	if not dragging:
		return
	dragging = false
	Engine.max_fps = BASE_FPS
	position = _clamped(position)
	set_custom_position(position)
	moved.emit(position)


## Default spot: top-right corner of the given screen's usable area.
func _corner(screen: int) -> Vector2i:
	var r := DisplayServer.screen_get_usable_rect(screen)
	return Vector2i(r.end.x - size.x - MARGIN, r.position.y + MARGIN)


## Keep the clock fully on whichever screen its centre is on (or the primary one,
## e.g. if the monitor it was saved on has been unplugged).
func _clamped(p: Vector2i) -> Vector2i:
	var center := p + size / 2
	var r := DisplayServer.screen_get_usable_rect(DisplayServer.get_primary_screen())
	for i in DisplayServer.get_screen_count():
		var ri := DisplayServer.screen_get_usable_rect(i)
		if ri.has_point(center):
			r = ri
			break
	return Vector2i(
		clampi(p.x, r.position.x, maxi(r.position.x, r.end.x - size.x)),
		clampi(p.y, r.position.y, maxi(r.position.y, r.end.y - size.y)))


## The dial circle plus the digits panel, as one convex outline.
func _hit_shape() -> PackedVector2Array:
	var pts := PackedVector2Array()
	var c := Vector2(DIAL.get_width(), DIAL.get_height()) / 2.0
	var r := minf(c.x, c.y) - 2.0
	for i in 32:
		pts.append(c + Vector2.from_angle(TAU * i / 32.0) * r)
	var x := float(DIAL.get_width()) + 4.0
	var mid := size.y / 2.0
	for corner in [Vector2(x, mid - PANEL_H / 2.0), Vector2(x + TEXT_W, mid - PANEL_H / 2.0),
			Vector2(x + TEXT_W, mid + PANEL_H / 2.0), Vector2(x, mid + PANEL_H / 2.0)]:
		pts.append(corner)
	return Geometry2D.convex_hull(pts)


func _process(delta: float) -> void:
	if not visible:
		return
	if dragging:
		position = DisplayServer.mouse_get_position() - drag_offset
		if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
			_end_drag()  # release happened outside our window
	fade = move_toward(fade, 1.0 if showing else 0.0, delta * 4.0)
	if fade <= 0.0 and not showing:
		hide()
		return
	canvas.modulate.a = fade
	canvas.queue_redraw()


func _on_draw() -> void:
	# dial + rotating hand
	var c := Vector2(DIAL.get_width(), DIAL.get_height()) / 2.0
	canvas.draw_texture(DIAL, Vector2.ZERO)
	canvas.draw_set_transform(c, progress * TAU, Vector2.ONE)
	canvas.draw_texture(HAND, -HAND.get_size() / 2.0)
	canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# digits column, framed by the two gold ornaments
	var x := float(DIAL.get_width()) + 4.0
	var mid := size.y / 2.0
	canvas.draw_style_box(panel_box, Rect2(x, mid - PANEL_H / 2.0, TEXT_W, PANEL_H))
	var cx := x + TEXT_W / 2.0
	canvas.draw_texture(ORN_TOP, Vector2(cx - ORN_TOP.get_width() / 2.0, mid - 50.0))
	canvas.draw_texture(ORN_BOTTOM, Vector2(cx - ORN_BOTTOM.get_width() / 2.0, mid + 14.0))

	var base := mid + 9.0
	canvas.draw_string(digit_font, Vector2(x + 1.5, base + 2.0), digits, HORIZONTAL_ALIGNMENT_CENTER, TEXT_W, DIGIT_SIZE, SHADOW)
	canvas.draw_string(digit_font, Vector2(x, base), digits, HORIZONTAL_ALIGNMENT_CENTER, TEXT_W, DIGIT_SIZE, CREAM)
	canvas.draw_string(LABEL_FONT, Vector2(x, mid + 52.0), label, HORIZONTAL_ALIGNMENT_CENTER, TEXT_W, LABEL_SIZE, GOLD)
