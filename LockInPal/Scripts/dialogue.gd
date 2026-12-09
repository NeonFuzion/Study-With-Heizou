extends Window
## Game-style dialogue overlay: speaker name and title, gold divider, typewriter text,
## and choice buttons, shown across the bottom middle of the screen.
##
## say(screen, text, options, hold):
##   - with options: waits for a click (or keys 1-9) and emits choice_made(index)
##   - without options: click-through, never takes focus, closes itself after `hold` seconds

signal choice_made(index: int)

const SPEAKER := "Heizou"
const SPEAKER_TITLE := "Study Buddy"

const GOLD := Color("f2c14e")
const GOLD_SOFT := Color("dcbc6a")
const PILL := Color(0.16, 0.19, 0.24, 0.82)
const PILL_HOVER := Color(0.25, 0.29, 0.36, 0.94)
const PILL_EDGE := Color(1, 1, 1, 0.26)
const PILL_EDGE_HOVER := Color(1, 1, 1, 0.7)
const ICON_INK := Color("3a4250")
const TEXT_OUTLINE := Color(0.1, 0.1, 0.16, 0.6)
const TYPE_SPEED := 45.0   # characters per second
const FADE_SPEED := 6.0    # fade-in speed (1 / seconds)
const FALLBACK_SCREEN := Vector2i(1920, 1080)  # no real screen (e.g. headless); avoids a zero scale

const FONT_BODY := preload("res://Fonts/Alegreya-SemiBold.woff2")
const FONT_BOLD := preload("res://Fonts/Alegreya-Bold.woff2")

var s := 1.0               # UI scale: 1.0 on a 1080p screen
var text := ""
var options := PackedStringArray()
var shown := 0.0
var hold_left := 0.0
var hover := -1
var fade := 0.0

var divider_y := 0.0
var title_half := 0.0
var opt_rects: Array[Rect2] = []

var canvas: Control
var name_label: Label
var title_label: Label
var body_label: Label


func _init() -> void:
	title = "LockInPal dialogue"
	visible = false
	borderless = true
	transparent = true
	transparent_bg = true
	always_on_top = true
	unresizable = true


func _ready() -> void:
	canvas = Control.new()
	canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	canvas.focus_mode = Control.FOCUS_ALL
	canvas.draw.connect(_on_canvas_draw)
	canvas.gui_input.connect(_on_gui_input)
	add_child(canvas)

	name_label = _make_label(FONT_BOLD, GOLD)
	title_label = _make_label(FONT_BODY, GOLD_SOFT)
	body_label = _make_label(FONT_BOLD, Color.WHITE)
	body_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body_label.visible_characters_behavior = TextServer.VC_CHARS_AFTER_SHAPING
	name_label.text = SPEAKER
	title_label.text = SPEAKER_TITLE


func _make_label(font: Font, color: Color) -> Label:
	var l := Label.new()
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_override("font", font)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_outline_color", TEXT_OUTLINE)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.35))
	canvas.add_child(l)
	return l


# --- Public API -------------------------------------------------------------
func say(screen: int, msg: String, opts: PackedStringArray = PackedStringArray(), hold := 3.0) -> void:
	var interactive := not opts.is_empty()
	if visible:
		hide()
	unfocusable = not interactive      # plain lines never steal focus from what you're doing
	mouse_passthrough = not interactive
	var screen_size := DisplayServer.screen_get_size(screen)
	if screen_size.x <= 0 or screen_size.y <= 0:
		screen_size = FALLBACK_SCREEN
	position = DisplayServer.screen_get_position(screen)
	# 1px short of full height so Windows doesn't treat it as an exclusive fullscreen window
	size = screen_size - Vector2i(0, 1)
	s = screen_size.y / 1080.0

	text = msg.replace("\n", " ")
	options = opts
	shown = 0.0
	hold_left = hold
	hover = -1
	fade = 0.0
	_layout()
	show()
	if interactive:
		grab_focus()
		canvas.grab_focus()


func is_asking() -> bool:
	return visible and not options.is_empty()


func close() -> void:
	hide()
	options = PackedStringArray()


# --- Layout -----------------------------------------------------------------
func _layout() -> void:
	var w := float(size.x)
	var h := float(size.y + 1)
	var cx := w / 2.0
	var body_w := minf(1240.0 * s, w - 40.0)
	var name_fs := int(46.0 * s)
	var title_fs := int(27.0 * s)
	var body_fs := int(39.0 * s)
	divider_y = h * 0.78

	for l: Label in [name_label, title_label, body_label]:
		l.add_theme_constant_override("outline_size", int(7.0 * s))
		l.add_theme_constant_override("shadow_offset_x", 0)
		l.add_theme_constant_override("shadow_offset_y", int(2.0 * s))
		l.add_theme_constant_override("shadow_outline_size", int(10.0 * s))
	name_label.add_theme_font_size_override("font_size", name_fs)
	title_label.add_theme_font_size_override("font_size", title_fs)
	body_label.add_theme_font_size_override("font_size", body_fs)

	name_label.position = Vector2(cx - 400.0 * s, divider_y - 22.0 * s - FONT_BOLD.get_ascent(name_fs))
	name_label.size = Vector2(800.0 * s, 0)
	title_label.position = Vector2(cx - 400.0 * s, divider_y + title_fs * 0.35 - FONT_BODY.get_ascent(title_fs))
	title_label.size = Vector2(800.0 * s, 0)
	title_half = FONT_BODY.get_string_size(SPEAKER_TITLE, HORIZONTAL_ALIGNMENT_LEFT, -1, title_fs).x / 2.0

	body_label.text = text
	body_label.visible_characters = 0
	body_label.position = Vector2(cx - body_w / 2.0, divider_y + 20.0 * s)
	body_label.size = Vector2(body_w, 0)
	var body_h := FONT_BOLD.get_multiline_string_size(text, HORIZONTAL_ALIGNMENT_CENTER, body_w, body_fs).y

	# choice buttons stack upward from just above the divider, right of centre
	opt_rects.clear()
	var ph := 66.0 * s
	var gap := 14.0 * s
	var x0 := cx + 255.0 * s
	var pw := minf(720.0 * s, w - x0)
	var bottom := divider_y - 18.0 * s
	var n := options.size()
	for i in n:
		var top := bottom - (n - i) * ph - (n - 1 - i) * gap
		opt_rects.append(Rect2(x0, top, pw, ph))

	# only the dialogue block and buttons catch the mouse
	var hit := Rect2(cx - body_w / 2.0, name_label.position.y, body_w, body_label.position.y + body_h + 10.0 * s - name_label.position.y)
	for r in opt_rects:
		hit = hit.merge(r)
	mouse_passthrough_polygon = PackedVector2Array([hit.position, Vector2(hit.end.x, hit.position.y), hit.end, Vector2(hit.position.x, hit.end.y)])


# --- Update / input ---------------------------------------------------------
func _process(delta: float) -> void:
	if not visible:
		return
	fade = minf(1.0, fade + delta * FADE_SPEED)
	canvas.modulate.a = fade
	var total := body_label.get_total_character_count()
	if shown < total:
		shown = minf(total, shown + TYPE_SPEED * delta)
		body_label.visible_characters = int(shown)
	elif options.is_empty():
		hold_left -= delta
		if hold_left <= 0.0:
			close()
			return

	hover = -1
	if _typing_done():
		var m := Vector2(DisplayServer.mouse_get_position() - position)
		for i in opt_rects.size():
			if opt_rects[i].has_point(m):
				hover = i
	canvas.queue_redraw()


func _typing_done() -> bool:
	return shown >= body_label.get_total_character_count()


func _skip_typing() -> void:
	shown = body_label.get_total_character_count()
	body_label.visible_characters = -1


func _on_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if not _typing_done():
			_skip_typing()
		elif hover >= 0:
			_choose(hover)
	elif event is InputEventKey and event.pressed and not event.echo:
		var k: Key = event.keycode
		if not _typing_done() and (k == KEY_SPACE or k == KEY_ENTER):
			_skip_typing()
		elif _typing_done() and k >= KEY_1 and k <= KEY_9 and k - KEY_1 < options.size():
			_choose(k - KEY_1)


func _choose(i: int) -> void:
	close()
	choice_made.emit(i)


# --- Drawing ----------------------------------------------------------------
func _on_canvas_draw() -> void:
	var cx := size.x / 2.0
	var gap := maxf(title_half + 34.0 * s, 150.0 * s)
	_draw_divider(cx - gap, cx - 600.0 * s)
	_draw_divider(cx + gap, cx + 600.0 * s)

	if not _typing_done():
		return
	var fs := int(35.0 * s)
	for i in opt_rects.size():
		var r := opt_rects[i]
		var hovered := i == hover
		_draw_pill(r, PILL_HOVER if hovered else PILL, PILL_EDGE_HOVER if hovered else PILL_EDGE)
		var cy := r.position.y + r.size.y / 2.0
		_draw_chat_icon(Vector2(r.position.x + r.size.y * 0.56, cy), r.size.y * 0.3)
		var base := Vector2(r.position.x + r.size.y * 1.02, cy + (FONT_BOLD.get_ascent(fs) - FONT_BOLD.get_descent(fs)) / 2.0)
		canvas.draw_string_outline(FONT_BOLD, base, options[i], HORIZONTAL_ALIGNMENT_LEFT, -1, fs, int(5.0 * s), TEXT_OUTLINE)
		canvas.draw_string(FONT_BOLD, base, options[i], HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)


## Gold line from `inner` (near the title) to `outer`, with a swirl at the inner end
## and a small diamond at the outer end.
func _draw_divider(inner: float, outer: float) -> void:
	var dir := signf(outer - inner)         # +1 = right segment, -1 = left segment
	var y := divider_y
	var wdt := maxf(1.5, 2.0 * s)
	var col := Color(GOLD_SOFT, 0.95)
	var swirl_end := inner + dir * 30.0 * s
	canvas.draw_line(Vector2(swirl_end, y), Vector2(outer - dir * 7.0 * s, y), col, wdt, true)
	# swirl: a curl hooking back toward the title, plus a small leaf
	var curl_c := Vector2(inner + dir * 16.0 * s, y - 5.0 * s)
	var a0 := PI / 2.0
	canvas.draw_arc(curl_c, 6.0 * s, a0, a0 + dir * 1.6 * PI, 16, col, wdt, true)
	canvas.draw_line(Vector2(swirl_end, y), curl_c + Vector2(0, 6.0 * s), col, wdt, true)
	var leaf := Vector2(inner + dir * 3.0 * s, y - 2.0 * s)
	canvas.draw_arc(leaf, 3.5 * s, 0.0, TAU, 10, col, wdt * 0.8, true)
	# diamond tip
	var tip := Vector2(outer, y)
	var d := 4.5 * s
	canvas.draw_colored_polygon(PackedVector2Array([tip + Vector2(-d, 0), tip + Vector2(0, -d), tip + Vector2(d, 0), tip + Vector2(0, d)]), col)


## Dark pill with a round left end that fades out to the right, plus a thin inset border.
func _draw_pill(r: Rect2, fill: Color, edge: Color) -> void:
	var rad := r.size.y / 2.0
	var lc := Vector2(r.position.x + rad, r.position.y + rad)
	var top := r.position.y
	var bot := r.end.y
	var clear := Color(fill, 0.0)

	var cap := PackedVector2Array()
	for k in 25:
		var ang := PI / 2.0 + PI * k / 24.0
		cap.append(lc + Vector2(cos(ang), sin(ang)) * rad)
	canvas.draw_colored_polygon(cap, fill)

	var solid_end := lc.x + (r.end.x - lc.x) * 0.4
	canvas.draw_colored_polygon(PackedVector2Array([Vector2(lc.x, top), Vector2(solid_end, top), Vector2(solid_end, bot), Vector2(lc.x, bot)]), fill)
	canvas.draw_polygon(PackedVector2Array([Vector2(solid_end, top), Vector2(r.end.x, top), Vector2(r.end.x, bot), Vector2(solid_end, bot)]),
		PackedColorArray([fill, clear, clear, fill]))

	var inset := 3.5 * s
	var lw := maxf(1.0, 1.5 * s)
	var edge_clear := Color(edge, 0.0)
	canvas.draw_arc(lc, rad - inset, PI / 2.0, PI * 1.5, 32, edge, lw, true)
	for yy in [top + inset, bot - inset]:
		canvas.draw_polyline_colors(PackedVector2Array([Vector2(lc.x, yy), Vector2(solid_end, yy), Vector2(r.end.x - 20.0 * s, yy)]),
			PackedColorArray([edge, edge, edge_clear]), lw, true)


## White speech bubble with three dots.
func _draw_chat_icon(c: Vector2, r: float) -> void:
	canvas.draw_circle(c, r, Color.WHITE)
	canvas.draw_colored_polygon(PackedVector2Array([c + Vector2(-0.8 * r, 0.35 * r), c + Vector2(-0.95 * r, 1.05 * r), c + Vector2(-0.2 * r, 0.9 * r)]), Color.WHITE)
	for dx in [-1.0, 0.0, 1.0]:
		canvas.draw_circle(c + Vector2(dx * 0.42 * r, 0.0), 0.13 * r, ICON_INK)
