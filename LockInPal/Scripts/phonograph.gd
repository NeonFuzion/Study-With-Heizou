extends Window
## Phonograph widget, shown only while music is playing.
##  - Phonograph (drag it to move the widget; the spot is reported via `moved` so it can be saved).
##  - Volume dial: drag up/down or scroll the mouse wheel over it.
##  - Arrows either side of the dial skip to the previous / next study track.
##  - Current track name under the dial.

signal moved(pos: Vector2i)
signal volume_changed(volume: float)
signal skip_requested(direction: int)   # -1 = previous, +1 = next

const TEX := preload("res://Sprites/Item_Classic_Phonograph.png")
const NAME_FONT := preload("res://Fonts/CormorantGaramond-SemiBold.woff2")
const PCT_FONT := preload("res://Fonts/Alegreya-Bold.woff2")

const GOLD := Color("d9b97a")
const GOLD_DIM := Color(0.85, 0.73, 0.48, 0.25)
const CREAM := Color("ece4d2")
const FACE := Color(0.12, 0.13, 0.16)
const PANEL := Color(0.17, 0.18, 0.22, 0.85)   # same tint as the clock

const PHONO := 140.0                 # phonograph size on screen
const PANEL_RECT := Rect2(146, 6, 128, 150)
const DIAL_C := Vector2(210, 66)     # dial centre
const DIAL_R := 34.0
const ARROW_DX := 48.0               # arrow distance from the dial centre
const ARC_START := 135.0             # degrees; the volume arc runs clockwise 270 deg from bottom-left
const ARC_SPAN := 270.0
const DRAG_PIXELS := 150.0           # vertical drag distance for 0 -> 100 %
const WHEEL_STEP := 0.05
const MARGIN := 16
const GAP_BELOW_CLOCK := 252         # default spot: just under the clock's default spot
const BASE_FPS := 30
const SMOOTH_FPS := 60

var volume := 0.8
var title_text := ""
var can_skip := true
var showing := false
var fade := 0.0
var t := 0.0
var pct_left := 0.0                  # seconds the "65%" readout stays visible

var has_custom_pos := false
var custom_pos := Vector2i.ZERO
var moving := false                  # dragging the whole widget
var move_offset := Vector2i.ZERO
var turning := false                 # dragging the volume dial
var turn_start_y := 0.0
var turn_start_vol := 0.0

var notes: Array[Dictionary] = []    # floating music notes: {pos, vel, life}
var note_timer := 0.0

var canvas: Control
var panel_box: StyleBoxFlat


func _init() -> void:
	title = "LockInPal phonograph"
	visible = false
	borderless = true
	transparent = true
	transparent_bg = true
	always_on_top = true
	unresizable = true
	size = Vector2i(int(PANEL_RECT.end.x) + 4, 162)


func _ready() -> void:
	panel_box = StyleBoxFlat.new()
	panel_box.bg_color = PANEL
	panel_box.set_corner_radius_all(14)
	canvas = Control.new()
	canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	canvas.draw.connect(_on_draw)
	canvas.gui_input.connect(_on_gui_input)
	add_child(canvas)
	# only the phonograph and the dial panel catch the mouse
	mouse_passthrough_polygon = Geometry2D.convex_hull(PackedVector2Array([
		Vector2(20, 8), Vector2(110, 8), Vector2(10, 90), Vector2(14, PHONO + 10), Vector2(128, PHONO + 10),
		PANEL_RECT.position, Vector2(PANEL_RECT.end.x, PANEL_RECT.position.y), PANEL_RECT.end,
		Vector2(PANEL_RECT.position.x, PANEL_RECT.end.y)]))


# --- Public API -------------------------------------------------------------
func appear(screen: int, track: String, vol: float, skippable: bool) -> void:
	title_text = track
	can_skip = skippable
	if not turning:
		volume = vol
	if not moving:
		var p := _clamped(custom_pos) if has_custom_pos else _default_pos(screen)
		if position != p:
			position = p
	showing = true
	if not visible:
		fade = 0.0
		show()


func disappear() -> void:
	showing = false


func set_custom_position(p: Vector2i) -> void:
	custom_pos = p
	has_custom_pos = true


func reset_position() -> void:
	has_custom_pos = false


# --- Update -----------------------------------------------------------------
func _process(delta: float) -> void:
	if not visible:
		return
	t += delta
	pct_left = maxf(0.0, pct_left - delta)
	fade = move_toward(fade, 1.0 if showing else 0.0, delta * 4.0)
	if fade <= 0.0 and not showing:
		hide()
		return
	canvas.modulate.a = fade

	var m := Vector2(DisplayServer.mouse_get_position() - position)
	if moving:
		position = DisplayServer.mouse_get_position() - move_offset
		if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
			_end_move()
	elif turning:
		_set_volume(turn_start_vol + (turn_start_y - m.y) / DRAG_PIXELS)
		if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
			_end_turn()
	canvas.mouse_default_cursor_shape = _cursor_for(m)

	_update_notes(delta)
	canvas.queue_redraw()


func _update_notes(delta: float) -> void:
	note_timer -= delta
	if showing and note_timer <= 0.0:
		note_timer = randf_range(0.6, 1.1)
		notes.append({"pos": Vector2(42, 34) + Vector2(randf_range(-8, 8), randf_range(-6, 6)),
			"vel": Vector2(randf_range(-14, -4), randf_range(-22, -14)), "life": 0.0})
	for n in notes:
		n.life += delta
		n.pos += n.vel * delta
		n.pos.x += sin(n.life * 4.0) * 0.4
	notes = notes.filter(func(n): return n.life < 2.2)


# --- Input ------------------------------------------------------------------
func _on_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		var p: Vector2 = event.position
		match event.button_index:
			MOUSE_BUTTON_WHEEL_UP:
				_set_volume(volume + WHEEL_STEP)
				volume_changed.emit(volume)
			MOUSE_BUTTON_WHEEL_DOWN:
				_set_volume(volume - WHEEL_STEP)
				volume_changed.emit(volume)
			MOUSE_BUTTON_LEFT:
				match _part_at(p):
					"dial":
						turning = true
						turn_start_y = p.y
						turn_start_vol = volume
						Engine.max_fps = SMOOTH_FPS
					"prev":
						if can_skip:
							skip_requested.emit(-1)
					"next":
						if can_skip:
							skip_requested.emit(1)
					"phono":
						moving = true
						move_offset = DisplayServer.mouse_get_position() - position
						Engine.max_fps = SMOOTH_FPS
	elif event is InputEventMouseButton and not event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		_end_move()
		_end_turn()


func _set_volume(v: float) -> void:
	volume = clampf(v, 0.0, 1.0)
	pct_left = 1.2
	if turning:
		volume_changed.emit(volume)


func _end_turn() -> void:
	if not turning:
		return
	turning = false
	Engine.max_fps = BASE_FPS
	volume_changed.emit(volume)


func _end_move() -> void:
	if not moving:
		return
	moving = false
	Engine.max_fps = BASE_FPS
	position = _clamped(position)
	set_custom_position(position)
	moved.emit(position)


func _part_at(p: Vector2) -> String:
	if p.distance_to(DIAL_C) <= DIAL_R + 8.0:
		return "dial"
	if p.distance_to(DIAL_C + Vector2(-ARROW_DX, 0)) <= 13.0:
		return "prev"
	if p.distance_to(DIAL_C + Vector2(ARROW_DX, 0)) <= 13.0:
		return "next"
	if p.x < PANEL_RECT.position.x:
		return "phono"
	return ""


func _cursor_for(p: Vector2) -> Control.CursorShape:
	match _part_at(p):
		"phono":
			return Control.CURSOR_MOVE
		"dial":
			return Control.CURSOR_VSIZE
		"prev", "next":
			return Control.CURSOR_POINTING_HAND if can_skip else Control.CURSOR_ARROW
	return Control.CURSOR_ARROW


# --- Placement --------------------------------------------------------------
func _default_pos(screen: int) -> Vector2i:
	var r := DisplayServer.screen_get_usable_rect(screen)
	return Vector2i(r.end.x - size.x - MARGIN, r.position.y + GAP_BELOW_CLOCK)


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


# --- Drawing ----------------------------------------------------------------
func _on_draw() -> void:
	# phonograph, swaying gently from its base
	var base := Vector2(PHONO / 2.0, PHONO + 8.0)
	var sway := sin(t * 2.0) * 0.035
	canvas.draw_set_transform(base, sway, Vector2.ONE * (PHONO / TEX.get_width()))
	canvas.draw_texture(TEX, Vector2(-TEX.get_width() / 2.0, -TEX.get_height()))
	canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	for n in notes:
		_draw_note(n.pos, clampf(1.0 - n.life / 2.2, 0.0, 1.0) * clampf(n.life * 4.0, 0.0, 1.0))

	# dial panel
	canvas.draw_style_box(panel_box, PANEL_RECT)
	var c := DIAL_C
	var a0 := deg_to_rad(ARC_START)
	var a1 := deg_to_rad(ARC_START + ARC_SPAN)
	var av := deg_to_rad(ARC_START + ARC_SPAN * volume)
	for i in 11:  # tick marks
		var a := deg_to_rad(ARC_START + ARC_SPAN * i / 10.0)
		var lit := float(i) / 10.0 <= volume + 0.001
		canvas.draw_line(c + Vector2.from_angle(a) * (DIAL_R + 6.0), c + Vector2.from_angle(a) * (DIAL_R + 10.0),
			GOLD if lit else GOLD_DIM, 1.5, true)
	canvas.draw_arc(c, DIAL_R + 2.0, a0, a1, 48, GOLD_DIM, 3.0, true)
	if volume > 0.0:
		canvas.draw_arc(c, DIAL_R + 2.0, a0, av, 48, GOLD, 3.0, true)
	canvas.draw_circle(c, DIAL_R - 2.0, FACE)
	canvas.draw_arc(c, DIAL_R - 2.0, 0.0, TAU, 48, GOLD, 1.5, true)
	canvas.draw_arc(c, DIAL_R - 7.0, 0.0, TAU, 48, Color(GOLD, 0.35), 1.0, true)
	canvas.draw_line(c + Vector2.from_angle(av) * 8.0, c + Vector2.from_angle(av) * (DIAL_R - 9.0), GOLD, 3.0, true)
	canvas.draw_circle(c, 5.0, GOLD)

	# prev / next
	var arrow_col := CREAM if can_skip else Color(CREAM, 0.3)
	_draw_arrow(c + Vector2(-ARROW_DX, 0), -1.0, arrow_col)
	_draw_arrow(c + Vector2(ARROW_DX, 0), 1.0, arrow_col)

	# volume readout while adjusting
	if pct_left > 0.0:
		var pct := "%d%%" % roundi(volume * 100.0)
		canvas.draw_string(PCT_FONT, Vector2(c.x - 30.0, c.y + DIAL_R + 26.0), pct, HORIZONTAL_ALIGNMENT_CENTER, 60.0, 13,
			Color(GOLD, minf(1.0, pct_left * 3.0)))

	# track name
	var name_y := PANEL_RECT.end.y - 12.0
	canvas.draw_string(NAME_FONT, Vector2(PANEL_RECT.position.x + 8.0, name_y), _fit(title_text, PANEL_RECT.size.x - 16.0, 16),
		HORIZONTAL_ALIGNMENT_CENTER, PANEL_RECT.size.x - 16.0, 16, CREAM)


func _draw_arrow(at: Vector2, dir: float, col: Color) -> void:
	var s := 7.0
	canvas.draw_colored_polygon(PackedVector2Array([at + Vector2(dir * s, 0), at + Vector2(-dir * s * 0.7, -s), at + Vector2(-dir * s * 0.7, s)]), col)


func _draw_note(p: Vector2, a: float) -> void:
	var col := Color(GOLD, a)
	canvas.draw_set_transform(p, -0.35, Vector2(1.0, 0.75))
	canvas.draw_circle(Vector2.ZERO, 3.6, col)
	canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	canvas.draw_line(p + Vector2(3.0, -1.0), p + Vector2(3.0, -13.0), col, 1.5, true)
	canvas.draw_line(p + Vector2(3.0, -13.0), p + Vector2(8.0, -9.0), col, 1.5, true)


## Shorten `text` with "..." so it fits `width` pixels.
func _fit(text: String, width: float, fs: int) -> String:
	if NAME_FONT.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x <= width:
		return text
	var s := text
	while s.length() > 1 and NAME_FONT.get_string_size(s + "...", HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > width:
		s = s.left(s.length() - 1)
	return s.strip_edges() + "..."
