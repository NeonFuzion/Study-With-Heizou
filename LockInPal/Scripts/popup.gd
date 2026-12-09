extends Window
## Big Heizou that pops up in the middle of the screen (just above the dialogue box)
## when he catches you on a distraction. Click-through and never takes focus.
##
## pop(screen, after): bounce in after `after` seconds (e.g. once the white flash fades).
## dismiss(): shrink away.

const TEX := preload("res://Sprites/heizou_suspicious_large.png")
const HEIGHT_FRAC := 0.42       # sprite height as a fraction of the screen height
const CENTER_Y_FRAC := 0.45     # vertical centre; keeps him above the dialogue text
const POP_TIME := 0.45          # seconds for the bounce in
const OUT_TIME := 0.25          # seconds to shrink away
const FADE_IN_TIME := 0.12      # seconds to go from transparent to opaque while popping in
const BASE_FPS := 30            # same as main.gd / application/run/max_fps
const SMOOTH_FPS := 60          # while animating
const FALLBACK_SCREEN := Vector2i(1920, 1080)  # no real screen (e.g. headless)

enum PopMode { IDLE, IN, OUT }

var pop_mode: PopMode = PopMode.IDLE
var delay := 0.0                # seconds left before the bounce starts
var t := 0.0                    # seconds into the current IN/OUT animation
var disp_scale := 1.0
var anim := 0.0                 # 0..1+ animated scale
var alpha := 0.0
var canvas: Control


func _init() -> void:
	title = "LockInPal popup"
	visible = false
	borderless = true
	transparent = true
	transparent_bg = true
	always_on_top = true
	unfocusable = true
	mouse_passthrough = true
	unresizable = true


func _ready() -> void:
	canvas = Control.new()
	canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	canvas.draw.connect(_on_draw)
	add_child(canvas)


func pop(screen: int, after := 0.0) -> void:
	var ss := DisplayServer.screen_get_size(screen)
	if ss.x <= 0 or ss.y <= 0:
		ss = FALLBACK_SCREEN
	disp_scale = ss.y * HEIGHT_FRAC / TEX.get_height()
	var win := Vector2i((TEX.get_size() * disp_scale * 1.3).ceil())   # room for the overshoot
	size = win
	position = DisplayServer.screen_get_position(screen) + Vector2i(ss.x / 2 - win.x / 2, int(ss.y * CENTER_Y_FRAC) - win.y / 2)
	delay = after
	t = 0.0
	anim = 0.0
	alpha = 0.0
	pop_mode = PopMode.IN
	show()


func dismiss() -> void:
	if pop_mode == PopMode.IN:
		pop_mode = PopMode.OUT
		t = 0.0
		Engine.max_fps = SMOOTH_FPS


func is_active() -> bool:
	return pop_mode == PopMode.IN


func _process(delta: float) -> void:
	if not visible:
		return
	if delay > 0.0:
		delay -= delta
		if delay <= 0.0:
			Engine.max_fps = SMOOTH_FPS  # smooth bounce
		return
	t += delta
	match pop_mode:
		PopMode.IN:
			var k := clampf(t / POP_TIME, 0.0, 1.0)
			anim = _ease_out_back(k)
			alpha = clampf(t / FADE_IN_TIME, 0.0, 1.0)
			if t > POP_TIME and t - delta <= POP_TIME:
				Engine.max_fps = BASE_FPS
		PopMode.OUT:
			var k := clampf(t / OUT_TIME, 0.0, 1.0)
			anim = lerpf(1.0, 0.6, k * k)
			alpha = 1.0 - k
			if k >= 1.0:
				pop_mode = PopMode.IDLE
				hide()
				Engine.max_fps = BASE_FPS
				return
	canvas.queue_redraw()


## Overshoots past 1.0 and settles back, for the "boing" as he lands.
func _ease_out_back(k: float) -> float:
	var c1 := 1.9                   # overshoot amount
	var c3 := c1 + 1.0
	return 1.0 + c3 * pow(k - 1.0, 3.0) + c1 * pow(k - 1.0, 2.0)


func _on_draw() -> void:
	if delay > 0.0 or alpha <= 0.0:
		return
	var c := Vector2(size) / 2.0
	var bob := 0.0
	var tilt := 0.0
	if pop_mode == PopMode.IN:
		bob = sin(t * 2.2) * 4.0 if t > POP_TIME else 0.0
		tilt = sin(t * 18.0) * 0.08 * maxf(0.0, 1.0 - t / POP_TIME)   # little wobble as he lands
	canvas.draw_set_transform(c + Vector2(0.0, bob), tilt, Vector2.ONE * disp_scale * anim)
	canvas.draw_texture(TEX, -TEX.get_size() / 2.0, Color(1, 1, 1, alpha))
	canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
