extends Node2D
## LockInPal: a tiny desktop companion that lives on your taskbar and helps you focus.
##
## Left-click: poke.  Left-drag: pick up and throw.  Right-click: menu (focus timers, settings, quit).
## The pet is drawn from four sticker PNGs in Sprites/; _current_face() picks which one to show.
## The dialogue box, corner clock, big pop-up and music live in their own scripts (see _ready()).

# --- Layout -----------------------------------------------------------------
const WIN_SIZE := Vector2i(180, 190)
const PET_X := 90.0              # window-local x of the pet's centre
const FEET_Y := 186.0            # window-local y where the pet's bottom touches the "floor"

# --- Motion -----------------------------------------------------------------
const GRAVITY := 2400.0
const WALK_SPEED := 55.0
const SLEEP_AFTER := 240.0       # seconds without interaction before it may nap

# --- Frame rate -------------------------------------------------------------
const BASE_FPS := 30             # matches application/run/max_fps in project.godot
const SMOOTH_FPS := 60           # while dragging or fading the screen flash

# --- Look -------------------------------------------------------------------
const ZZZ_INK := Color("2b2b3a") # colour of the sleeping "z"s

const SAVE_PATH := "user://lockinpal.cfg"

const DialogueBox := preload("res://Scripts/dialogue.gd")
const CornerClock := preload("res://Scripts/clock.gd")
const BigPopup := preload("res://Scripts/popup.gd")
const MusicPlayer := preload("res://Scripts/music.gd")
const PhonographWidget := preload("res://Scripts/phonograph.gd")

# --- Sprites (cut from Sprites/HeizouStickers.jpg) ---------------------------
const TEX_HAPPY := preload("res://Sprites/heizou_happy.png")            # idle, poked, carried
const TEX_DETERMINED := preload("res://Sprites/heizou_determined.png")  # focus session
const TEX_SUSPICIOUS := preload("res://Sprites/heizou_suspicious.png")  # caught you on YouTube
const TEX_SLEEPY := preload("res://Sprites/heizou_sleepy.png")          # napping

# --- Menu ids ---------------------------------------------------------------
const M_FOCUS_25 := 0
const M_FOCUS_50 := 1
const M_BREAK := 2
const M_STOP := 3
const M_WANDER := 4
const M_STATS := 5
const M_QUIT := 6
const M_WATCH := 7
const M_FLASH := 8
const M_MUSIC := 9
const M_MUSIC_OPEN := 10
const M_MUSIC_CHOOSE := 11
const M_CLOCK_RESET := 12

# --- Distraction watch ------------------------------------------------------
# Matched (case-insensitive) against the title of whatever window you're using.
# Browsers put the site name in the title, e.g. "Some Video - YouTube - Google Chrome".
# Add more entries to catch other sites, e.g. "Reddit", "Netflix".
const DISTRACTIONS := ["YouTube"]
const NAG_COOLDOWN := 30.0       # min seconds between nudges
const FOCUS_RENAG := 120.0       # re-nudge this often if you stay on it during a focus session
const FLASH_PEAK := 0.85         # how white the screen flash starts (0..1)
const FLASH_TIME := 0.6          # seconds for the flash to fade out

# Windows-only helper: a hidden PowerShell process that prints the active window's title
# every 1.5 s. It exits on its own if LockInPal closes (it checks our process id).
const WATCH_PS := """
$ErrorActionPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
Add-Type -TypeDefinition 'using System; using System.Text; using System.Runtime.InteropServices; public static class LipFg { [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow(); [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n); }'
$parent = %d
while ($true) {
	if (-not (Get-Process -Id $parent)) { exit }
	$sb = New-Object System.Text.StringBuilder 512
	[void][LipFg]::GetWindowText([LipFg]::GetForegroundWindow(), $sb, 512)
	[Console]::Out.WriteLine($sb.ToString())
	[Console]::Out.Flush()
	Start-Sleep -Milliseconds 1500
}
"""

const POKE_LINES := [
	"Hehe, that tickles!",
	"Boop.",
	"I believe in you.",
	"Hydrate check! Water nearby?",
	"Right-click me to lock in.",
	"Ready when you are.",
]
const FOCUS_LINES := [
	"Still locked in? Proud of you.",
	"One thing at a time.",
	"Deep breath. Keep going.",
	"Phone face-down?",
	"You're doing great. Stay on it.",
]
const IDLE_LINES := [
	"*hums quietly*",
	"What are we working on today?",
	"Psst. Want to lock in?",
]

enum State { IDLE, WALK, DRAG, FALL, SLEEP }
enum Phase { NONE, FOCUS, BREAK }

var state: State = State.IDLE
var phase: Phase = Phase.NONE

var win_pos := Vector2.ZERO      # window position in screen pixels (float for smooth motion)
var vel := Vector2.ZERO
var facing := 1.0
var walk_target_x := 0.0
var idle_left := 3.0
var since_interaction := 0.0
var wander_enabled := true

var drag_offset := Vector2.ZERO
var drag_start_mouse := Vector2.ZERO
var drag_moved := false
var was_sleeping := false        # pet was napping when the current click/drag started

var phase_left := 0.0
var phase_total := 1.0
var next_encourage := 0.0
var sessions_today := 0
var stats_date := ""

var dialogue: DialogueBox
var pending_actions: Array[Callable] = []

var t := 0.0                     # seconds since start; drives the bob/tilt/zzz animations
var squash := 1.0
var happy_left := 0.0

var watch_enabled := true
var watch_thread: Thread
var watch_pipe: FileAccess
var watch_pid := -1
var on_distraction := ""
var nagged := false
var nag_cooldown := 0.0
var renag_left := 0.0
var stern_left := 0.0
var flash_enabled := true
var flash_alpha := 0.0
var flash_windows: Array[Window] = []

var pet_size := Vector2(130, 150)  # grown in _ready() to fit the largest sticker
var menu: PopupMenu
var font: Font                   # fallback font, used for the sleeping "z"s
var clock: CornerClock
var popup: BigPopup
var music: MusicPlayer
var last_phase: Phase = Phase.NONE
var music_folder := ""
var music_enabled := true
var clock_pos: Variant = null    # Vector2i once the user has dragged the clock
var phono: PhonographWidget
var phono_pos: Variant = null    # Vector2i once the user has dragged the phonograph
var music_volume := 0.8
var last_poly := PackedVector2Array()


func _ready() -> void:
	randomize()
	font = ThemeDB.fallback_font
	get_window().size = WIN_SIZE
	for tex: Texture2D in [TEX_HAPPY, TEX_DETERMINED, TEX_SUSPICIOUS, TEX_SLEEPY]:
		pet_size = pet_size.max(tex.get_size())
	get_viewport().transparent_bg = true

	dialogue = DialogueBox.new()
	add_child(dialogue)
	dialogue.choice_made.connect(_on_choice)

	clock = CornerClock.new()
	add_child(clock)
	clock.moved.connect(_on_clock_moved)
	popup = BigPopup.new()
	add_child(popup)

	_load_stats()
	if clock_pos is Vector2i:
		clock.set_custom_position(clock_pos)
	music = MusicPlayer.new()
	add_child(music)
	music.folder = music_folder
	music.enabled = music_enabled
	music.set_volume(music_volume)
	phono = PhonographWidget.new()
	add_child(phono)
	phono.moved.connect(_on_phono_moved)
	phono.volume_changed.connect(_on_volume_changed)
	phono.skip_requested.connect(music.skip)
	if phono_pos is Vector2i:
		phono.set_custom_position(phono_pos)
	music.ensure_folder()
	_build_menu()

	var r := _usable_rect()
	win_pos = Vector2(r.end.x - WIN_SIZE.x - 60.0, _floor_y())
	_apply_window_pos()
	_ask("Hey, you made it. Ready to lock in?", [
		["Lock in for 25 minutes.", _start_phase.bind(Phase.FOCUS, 25.0)],
		["Lock in for 50 minutes.", _start_phase.bind(Phase.FOCUS, 50.0)],
		["Not yet.", _say.bind("Alright. Click me whenever you're ready.", 3.0)],
	])
	if watch_enabled:
		_start_watcher()


func _exit_tree() -> void:
	_stop_watcher()


# --- Main loop --------------------------------------------------------------
func _process(delta: float) -> void:
	t += delta
	since_interaction += delta
	_update_timer(delta)
	happy_left = maxf(0.0, happy_left - delta)
	_update_distraction(delta)
	_update_flash(delta)

	match state:
		State.IDLE:
			_process_idle(delta)
		State.WALK:
			_process_walk(delta)
		State.DRAG:
			_process_drag(delta)
		State.FALL:
			_process_fall(delta)
		State.SLEEP:
			win_pos.y = _floor_y()

	squash = lerpf(squash, 1.0, 1.0 - exp(-10.0 * delta))
	_apply_window_pos()
	_update_passthrough()
	_update_clock()
	_update_phonograph()
	if popup.is_active() and not dialogue.is_asking():
		popup.dismiss()  # answered (or closed) -> big Heizou leaves
	if music.is_caught and not dialogue.is_asking():
		music.end_caught()  # back to the study playlist
	if phase != last_phase:
		_on_phase_changed()
	queue_redraw()


func _process_idle(delta: float) -> void:
	win_pos.y = _floor_y()
	idle_left -= delta
	if idle_left > 0.0:
		return
	idle_left = randf_range(3.0, 7.0)
	var focusing := phase == Phase.FOCUS
	# no naps during a focus session; he keeps you company instead
	if not focusing and since_interaction > SLEEP_AFTER and randf() < 0.5:
		state = State.SLEEP
		return
	if wander_enabled and randf() < 0.65:
		_start_walk()
	elif not focusing and randf() < 0.08:
		_say(IDLE_LINES.pick_random(), 3.5)  # quiet while you work (focus has its own check-ins)


func _start_walk() -> void:
	var b := _x_bounds()
	walk_target_x = clampf(win_pos.x + randf_range(-300.0, 300.0), b.x, b.y)
	if absf(walk_target_x - win_pos.x) < 20.0:
		return
	facing = signf(walk_target_x - win_pos.x)
	state = State.WALK


func _process_walk(delta: float) -> void:
	win_pos.y = _floor_y()
	var step := WALK_SPEED * delta
	var dx := walk_target_x - win_pos.x
	if absf(dx) <= step:
		win_pos.x = walk_target_x
		state = State.IDLE
		idle_left = randf_range(4.0, 10.0)
	else:
		win_pos.x += signf(dx) * step


func _process_drag(delta: float) -> void:
	var m := Vector2(DisplayServer.mouse_get_position())
	if m.distance_to(drag_start_mouse) > 4.0:
		drag_moved = true
	var new_pos := m - drag_offset
	if delta > 0.0:
		vel = vel.lerp((new_pos - win_pos) / delta, 0.35)
	if absf(new_pos.x - win_pos.x) > 2.0:
		facing = signf(new_pos.x - win_pos.x)
	win_pos = new_pos
	if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_end_drag()


func _process_fall(delta: float) -> void:
	vel.y += GRAVITY * delta
	win_pos += vel * delta

	var b := _x_bounds()
	if win_pos.x < b.x:
		win_pos.x = b.x
		vel.x = -vel.x * 0.5
	elif win_pos.x > b.y:
		win_pos.x = b.y
		vel.x = -vel.x * 0.5

	var top := _usable_rect().position.y - (FEET_Y - pet_size.y)
	if win_pos.y < top:
		win_pos.y = top
		vel.y = absf(vel.y) * 0.3

	var fy := _floor_y()
	if win_pos.y >= fy:
		win_pos.y = fy
		if vel.y > 500.0:
			squash = 0.65
			vel.y = -vel.y * 0.3
			vel.x *= 0.7
		else:
			if vel.y > 150.0:
				squash = 0.85
			vel = Vector2.ZERO
			state = State.IDLE
			idle_left = randf_range(2.0, 4.0)


# --- Input ------------------------------------------------------------------
func _input(event: InputEvent) -> void:
	if not event is InputEventMouseButton:
		return
	var mb := event as InputEventMouseButton

	if mb.pressed:
		if not _pet_rect().has_point(mb.position):
			return
		since_interaction = 0.0
		if mb.button_index == MOUSE_BUTTON_LEFT:
			was_sleeping = state == State.SLEEP
			state = State.DRAG
			Engine.max_fps = SMOOTH_FPS  # smoother while held
			drag_start_mouse = Vector2(DisplayServer.mouse_get_position())
			drag_offset = drag_start_mouse - win_pos
			drag_moved = false
			vel = Vector2.ZERO
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			_show_menu()
	elif mb.button_index == MOUSE_BUTTON_LEFT:
		_end_drag()


func _end_drag() -> void:
	if state != State.DRAG:
		return
	if flash_alpha <= 0.0:
		Engine.max_fps = BASE_FPS
	if drag_moved:
		vel = vel.limit_length(2500.0)
		if absf(vel.x) > 300.0 or vel.y < -300.0:
			_say("Wheee!", 1.5)
	else:
		vel = Vector2.ZERO
		_poke()
	state = State.FALL


func _poke() -> void:
	happy_left = 1.2
	squash = 0.8
	if was_sleeping:
		_say("Huh? Oh! I'm up.", 3.0)
	elif phase == Phase.FOCUS:
		_say("Shh... %s left. Stay locked in!" % _fmt(phase_left), 3.0)
	elif phase == Phase.BREAK:
		_say("Break: %s left. Stretch!" % _fmt(phase_left), 3.0)
	else:
		_ask(POKE_LINES.pick_random(), [
			["Let's lock in. (25 min)", _start_phase.bind(Phase.FOCUS, 25.0)],
			["Let's lock in. (50 min)", _start_phase.bind(Phase.FOCUS, 50.0)],
			["Nothing, just saying hi.", _say.bind("Hi! I'll be down here.", 2.5)],
		])


# --- Focus timer ------------------------------------------------------------
func _start_phase(p: Phase, minutes: float) -> void:
	phase = p
	phase_total = minutes * 60.0
	phase_left = phase_total
	next_encourage = randf_range(300.0, 480.0)
	_stand_still()
	if p == Phase.FOCUS:
		_say("Locked in for %d minutes. Let's go!" % int(minutes), 4.0)
	else:
		_say("Break time! Stretch and drink some water.", 4.0)
	happy_left = 1.0
	squash = 0.8


func _update_timer(delta: float) -> void:
	if phase == Phase.NONE:
		return
	phase_left -= delta
	if phase == Phase.FOCUS:
		next_encourage -= delta
		if next_encourage <= 0.0 and phase_left > 60.0:
			next_encourage = randf_range(360.0, 600.0)
			_say(FOCUS_LINES.pick_random(), 4.0)
	if phase_left <= 0.0:
		_finish_phase()


func _finish_phase() -> void:
	if phase == Phase.FOCUS:
		if stats_date != _today():
			stats_date = _today()
			sessions_today = 0
		sessions_today += 1
		_save_stats()
		_ask("Session done! That's %d today. Take a break?" % sessions_today, [
			["Take a 5 minute break.", _start_phase.bind(Phase.BREAK, 5.0)],
			["Keep going, 25 more.", _start_phase.bind(Phase.FOCUS, 25.0)],
			["I'm done for now.", _say.bind("Nice work today. I'm proud of you.", 3.5)],
		])
		# celebratory hop
		state = State.FALL
		vel = Vector2(0.0, -800.0)
		happy_left = 2.5
	else:
		_ask("Break's over. Ready to lock in again?", [
			["Lock in for 25 minutes.", _start_phase.bind(Phase.FOCUS, 25.0)],
			["Five more minutes...", _start_phase.bind(Phase.BREAK, 5.0)],
			["Not right now.", _say.bind("Okay. I'll be here when you need me.", 3.0)],
		])
	phase = Phase.NONE
	get_window().request_attention()


# --- Distraction watch ------------------------------------------------------
func _start_watcher() -> void:
	if OS.get_name() != "Windows" or watch_pid != -1:
		return
	var script := WATCH_PS % OS.get_process_id()
	var encoded := Marshalls.raw_to_base64(script.to_utf16_buffer())
	var info := OS.execute_with_pipe("powershell.exe",
		["-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-EncodedCommand", encoded])
	if info.is_empty():
		push_warning("LockInPal: couldn't start the window watcher.")
		return
	watch_pipe = info["stdio"]
	watch_pid = info["pid"]
	watch_thread = Thread.new()
	watch_thread.start(_watch_loop.bind(watch_pipe))


func _stop_watcher() -> void:
	if watch_pid != -1:
		OS.kill(watch_pid)  # ends the pipe, which lets the reader thread finish
		watch_pid = -1
	if watch_thread != null and watch_thread.is_started():
		watch_thread.wait_to_finish()
	watch_thread = null
	if watch_pipe != null:
		watch_pipe.close()
		watch_pipe = null
	on_distraction = ""


# Runs on a background thread: blocking reads of one title per line.
func _watch_loop(pipe: FileAccess) -> void:
	while pipe.is_open():
		var line := pipe.get_line()
		if pipe.get_error() != OK:
			break
		_on_foreground_title.call_deferred(line.strip_edges())


func _on_foreground_title(title: String) -> void:
	if not watch_enabled or _is_own_window(title):
		return  # our own windows (e.g. while you drag the pet) don't count
	var lower := title.to_lower()
	var hit := ""
	for site: String in DISTRACTIONS:
		if site.to_lower() in lower:
			hit = site
			break

	if hit == "":
		if on_distraction != "" and nagged and phase == Phase.FOCUS:
			happy_left = 1.5
			_say("Thank you. Back to it!", 2.5)  # skipped if a question is still open
		on_distraction = ""
		nagged = false
		return

	if hit != on_distraction:
		on_distraction = hit
		nagged = false
		_nag(hit)


## The pet's window is titled after the project name; the overlay windows all start with "LockInPal".
func _is_own_window(title: String) -> bool:
	var app_name: String = ProjectSettings.get_setting("application/config/name", "LockInPal")
	return title.begins_with("LockInPal") or (app_name != "" and title.begins_with(app_name))


func _update_distraction(delta: float) -> void:
	nag_cooldown = maxf(0.0, nag_cooldown - delta)
	stern_left = maxf(0.0, stern_left - delta)
	if on_distraction != "" and phase == Phase.FOCUS:
		renag_left -= delta
		if renag_left <= 0.0 or not nagged:
			_nag(on_distraction)


func _nag(site: String) -> void:
	if nag_cooldown > 0.0:
		return
	nag_cooldown = NAG_COOLDOWN
	renag_left = FOCUS_RENAG
	nagged = true
	since_interaction = 0.0
	_stand_still()
	match phase:
		Phase.FOCUS:
			_ask("Hey! %s? We're supposed to be locked in. There's still %s left." % [site, _fmt(phase_left)], [
				["You're right, closing it.", _say.bind("Good. Back to it!", 2.5)],
				["It's for studying, I swear.", _excuse_accepted],
				["End the session.", _end_session_early],
			])
			stern_left = 8.0
			squash = 0.75
			get_window().request_attention()
			_flash_screen()
			_pop_up_big()
			music.play_caught()
		Phase.BREAK:
			_say("Enjoy the break! I'll ping you when it's over.", 3.5)
		_:
			_ask("%s, huh? Want to lock in first?" % site, [
				["Fine, let's lock in.", _start_phase.bind(Phase.FOCUS, 25.0)],
				["Just one video, I promise.", _say.bind("I'm holding you to that.", 3.0)],
				["Leave me alone.", _say.bind("Hmph. Fine.", 2.5)],
			])
			_flash_screen()
			_pop_up_big()
			music.play_caught()


# --- Screen flash -----------------------------------------------------------
# One click-through, non-focusable white window per monitor, faded out in _update_flash().
func _flash_screen() -> void:
	if not flash_enabled:
		return
	var count := DisplayServer.get_screen_count()
	while flash_windows.size() < count:  # created once per monitor, then reused
		var w := Window.new()
		w.title = "LockInPal flash"
		w.visible = false
		w.borderless = true
		w.transparent = true
		w.transparent_bg = true
		w.always_on_top = true
		w.unfocusable = true       # don't steal focus from the browser
		w.mouse_passthrough = true # clicks go straight through
		var rect := ColorRect.new()
		rect.set_anchors_preset(Control.PRESET_FULL_RECT)
		rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		w.add_child(rect)
		add_child(w)
		flash_windows.append(w)
	for i in count:
		var w := flash_windows[i]
		w.position = DisplayServer.screen_get_position(i)
		# 1px short of full height so Windows doesn't treat it as an exclusive fullscreen window
		w.size = DisplayServer.screen_get_size(i) - Vector2i(0, 1)
		(w.get_child(0) as ColorRect).color = Color(1, 1, 1, FLASH_PEAK)
		w.show()
	flash_alpha = FLASH_PEAK
	Engine.max_fps = SMOOTH_FPS  # smoother fade


func _update_flash(delta: float) -> void:
	if flash_alpha <= 0.0:
		return
	flash_alpha = maxf(0.0, flash_alpha - FLASH_PEAK * delta / FLASH_TIME)
	for w in flash_windows:
		if w.visible:
			(w.get_child(0) as ColorRect).color = Color(1, 1, 1, flash_alpha)
			if flash_alpha <= 0.0:
				w.hide()
	if flash_alpha <= 0.0 and state != State.DRAG:
		Engine.max_fps = BASE_FPS


## Big Heizou in the middle of the screen, timed to land as the white flash fades.
func _pop_up_big() -> void:
	var after := FLASH_TIME * 0.5 if flash_enabled else 0.0
	popup.pop(get_window().current_screen, after)


# --- Music -----------------------------------------------------------------
func _on_phase_changed() -> void:
	last_phase = phase
	if phase == Phase.FOCUS:
		if not music.start_study() and music.enabled:
			_say("Your study music folder is empty. Right-click me and pick \"Open study music folder\" to add songs.", 5.0)
	else:
		music.stop_study()


func _choose_music_folder() -> void:
	if not DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		OS.shell_open(music.folder)
		return
	DisplayServer.file_dialog_show("Choose your study music folder", music.folder, "", false,
		DisplayServer.FILE_DIALOG_MODE_OPEN_DIR, PackedStringArray(), _on_music_folder_chosen)


func _on_music_folder_chosen(ok: bool, paths: PackedStringArray, _filter: int) -> void:
	if not ok or paths.is_empty():
		return
	music.folder = paths[0]
	music_folder = paths[0]
	_save_stats()
	var n := music.track_count()
	if n == 0:
		_say("Got it. No songs in there yet, so I'll keep playing the default mix.", 3.5)
	else:
		_say("Got it. %d song%s in that folder." % [n, "" if n == 1 else "s"], 3.0)
	if phase == Phase.FOCUS:
		music.stop_study()
		music.start_study()


# --- Menu -------------------------------------------------------------------
func _build_menu() -> void:
	menu = PopupMenu.new()
	add_child(menu)
	menu.always_on_top = true
	menu.id_pressed.connect(_on_menu)


func _refresh_menu() -> void:
	menu.clear()
	menu.add_item("Lock in - 25 min", M_FOCUS_25)
	menu.add_item("Lock in - 50 min", M_FOCUS_50)
	menu.add_item("Short break - 5 min", M_BREAK)
	if phase != Phase.NONE:
		menu.add_item("Stop timer", M_STOP)
	menu.add_separator()
	menu.add_check_item("Wander around", M_WANDER)
	menu.set_item_checked(menu.get_item_index(M_WANDER), wander_enabled)
	if OS.get_name() == "Windows":
		menu.add_check_item("Nudge me about YouTube", M_WATCH)
		menu.set_item_checked(menu.get_item_index(M_WATCH), watch_enabled)
		menu.add_check_item("Flash screen on YouTube", M_FLASH)
		menu.set_item_checked(menu.get_item_index(M_FLASH), flash_enabled)
		menu.set_item_disabled(menu.get_item_index(M_FLASH), not watch_enabled)
	menu.add_separator()
	menu.add_check_item("Study music", M_MUSIC)
	menu.set_item_checked(menu.get_item_index(M_MUSIC), music_enabled)
	menu.add_item("Open study music folder", M_MUSIC_OPEN)
	menu.add_item("Choose study music folder...", M_MUSIC_CHOOSE)
	menu.add_item("Reset clock & phonograph positions", M_CLOCK_RESET)
	menu.add_separator()
	var count := sessions_today if stats_date == _today() else 0
	menu.add_item("Sessions today: %d" % count, M_STATS)
	menu.set_item_disabled(menu.get_item_index(M_STATS), true)
	menu.add_separator()
	menu.add_item("Quit", M_QUIT)


func _show_menu() -> void:
	_refresh_menu()
	menu.reset_size()
	menu.position = DisplayServer.mouse_get_position()
	menu.popup()


func _on_menu(id: int) -> void:
	match id:
		M_FOCUS_25:
			_start_phase(Phase.FOCUS, 25.0)
		M_FOCUS_50:
			_start_phase(Phase.FOCUS, 50.0)
		M_BREAK:
			_start_phase(Phase.BREAK, 5.0)
		M_STOP:
			phase = Phase.NONE
			_say("Timer stopped.", 2.5)
		M_WANDER:
			wander_enabled = not wander_enabled
			if not wander_enabled and state == State.WALK:
				state = State.IDLE
			_save_stats()
		M_WATCH:
			watch_enabled = not watch_enabled
			if watch_enabled:
				_start_watcher()
				_say("I'll keep an eye out.", 2.5)
			else:
				_stop_watcher()
				_say("Okay, no more nudges.", 2.5)
			_save_stats()
		M_FLASH:
			flash_enabled = not flash_enabled
			_say("Screen flash on." if flash_enabled else "Screen flash off.", 2.0)
			_save_stats()
		M_MUSIC:
			music_enabled = not music_enabled
			music.set_enabled(music_enabled)
			_save_stats()
		M_MUSIC_OPEN:
			music.ensure_folder()
			OS.shell_open(music.folder)
		M_MUSIC_CHOOSE:
			_choose_music_folder()
		M_CLOCK_RESET:
			clock.reset_position()
			clock_pos = null
			phono.reset_position()
			phono_pos = null
			_save_stats()
		M_QUIT:
			get_tree().quit()


# --- Dialogue ---------------------------------------------------------------
## A line with no choices. Shown in the middle-bottom of the screen; click-through, closes itself.
## Ignored while a question is waiting for an answer, so it can't wipe out your choices.
func _say(text: String, seconds: float) -> void:
	if dialogue.is_asking():
		return
	pending_actions.clear()
	dialogue.say(get_window().current_screen, text, PackedStringArray(), seconds)


## A line with choices: each entry is [label, Callable]. The Callable runs when it's picked.
func _ask(text: String, choices: Array) -> void:
	var labels := PackedStringArray()
	pending_actions.clear()
	for c in choices:
		labels.append(c[0])
		pending_actions.append(c[1])
	dialogue.say(get_window().current_screen, text, labels)


func _on_choice(index: int) -> void:
	if index < 0 or index >= pending_actions.size():
		return
	var action := pending_actions[index]
	pending_actions.clear()
	action.call()


func _excuse_accepted() -> void:
	renag_left = INF  # no more nagging until you leave and come back
	stern_left = 3.0
	_say("...Suspicious. But okay. I'm watching you.", 3.5)


func _end_session_early() -> void:
	phase = Phase.NONE
	stern_left = 0.0
	_say("Session ended. We'll get it next time.", 3.0)


# --- Phonograph -------------------------------------------------------------
func _update_phonograph() -> void:
	if music.is_playing():
		phono.appear(get_window().current_screen, music.current_title(), music.volume, music.can_skip())
	else:
		phono.disappear()


func _on_volume_changed(v: float) -> void:
	music.set_volume(v)
	music_volume = v
	if not phono.turning:  # while the dial is being dragged, save once on release
		_save_stats()


func _on_phono_moved(pos: Vector2i) -> void:
	phono_pos = pos
	_save_stats()


# --- Corner clock -----------------------------------------------------------
func _on_clock_moved(pos: Vector2i) -> void:
	clock_pos = pos
	_save_stats()


func _update_clock() -> void:
	if phase == Phase.NONE:
		clock.disappear()
		return
	var caption := "LOCKED IN" if phase == Phase.FOCUS else "BREAK"
	clock.set_time(1.0 - phase_left / phase_total, _fmt(phase_left), caption)
	clock.appear(get_window().current_screen)


# --- Geometry helpers -------------------------------------------------------
func _usable_rect() -> Rect2:
	return Rect2(DisplayServer.screen_get_usable_rect(get_window().current_screen))


func _floor_y() -> float:
	return _usable_rect().end.y - FEET_Y


func _x_bounds() -> Vector2:
	# Lets the pet itself (not the invisible window) touch the screen edges.
	var r := _usable_rect()
	return Vector2(r.position.x - (PET_X - pet_size.x / 2.0), r.end.x - (PET_X + pet_size.x / 2.0))


func _pet_rect() -> Rect2:
	return Rect2(PET_X - pet_size.x / 2.0, FEET_Y - pet_size.y, pet_size.x, pet_size.y)


func _apply_window_pos() -> void:
	var p := Vector2i(win_pos.round())
	if get_window().position != p:
		get_window().position = p


func _update_passthrough() -> void:
	# Only the pet catches the mouse; clicks elsewhere go to the desktop.
	var r := _pet_rect()
	var poly := PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)])
	if poly != last_poly:
		get_window().mouse_passthrough_polygon = poly
		last_poly = poly


## Stop walking / wake up, e.g. when a session starts or he catches you on a distraction.
func _stand_still() -> void:
	if state == State.WALK or state == State.SLEEP:
		state = State.IDLE


func _fmt(seconds: float) -> String:
	var s := int(ceil(maxf(seconds, 0.0)))
	return "%02d:%02d" % [int(s / 60.0), s % 60]


func _today() -> String:
	return Time.get_date_string_from_system()


# --- Save / load ------------------------------------------------------------
func _load_stats() -> void:
	var cfg := ConfigFile.new()
	cfg.load(SAVE_PATH)  # missing file is fine; defaults below apply
	stats_date = cfg.get_value("stats", "date", _today())
	sessions_today = cfg.get_value("stats", "sessions", 0)
	wander_enabled = cfg.get_value("prefs", "wander", true)
	watch_enabled = cfg.get_value("prefs", "watch", true)
	flash_enabled = cfg.get_value("prefs", "flash", true)
	music_enabled = cfg.get_value("prefs", "music", true)
	music_folder = cfg.get_value("prefs", "music_folder", "")
	clock_pos = cfg.get_value("prefs", "clock_pos") if cfg.has_section_key("prefs", "clock_pos") else null
	phono_pos = cfg.get_value("prefs", "phono_pos") if cfg.has_section_key("prefs", "phono_pos") else null
	music_volume = cfg.get_value("prefs", "music_volume", 0.8)


func _save_stats() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("stats", "date", stats_date)
	cfg.set_value("stats", "sessions", sessions_today)
	cfg.set_value("prefs", "wander", wander_enabled)
	cfg.set_value("prefs", "watch", watch_enabled)
	cfg.set_value("prefs", "flash", flash_enabled)
	cfg.set_value("prefs", "music", music_enabled)
	cfg.set_value("prefs", "music_folder", music_folder)
	if clock_pos is Vector2i:
		cfg.set_value("prefs", "clock_pos", clock_pos)
	if phono_pos is Vector2i:
		cfg.set_value("prefs", "phono_pos", phono_pos)
	cfg.set_value("prefs", "music_volume", music_volume)
	cfg.save(SAVE_PATH)


# --- Drawing ----------------------------------------------------------------
func _draw() -> void:
	_draw_pet()


func _current_face() -> Texture2D:
	if state == State.SLEEP:
		return TEX_SLEEPY
	if stern_left > 0.0:
		return TEX_SUSPICIOUS
	if happy_left > 0.0 or state == State.DRAG or state == State.FALL:
		return TEX_HAPPY
	if phase == Phase.FOCUS:
		return TEX_DETERMINED
	return TEX_HAPPY


func _draw_pet() -> void:
	var tex := _current_face()
	var sz := tex.get_size()
	var bob := 0.0
	var tilt := 0.0
	match state:
		State.WALK:
			bob = -absf(sin(t * 10.0)) * 4.0
			tilt = sin(t * 10.0) * 0.06
		State.IDLE:
			bob = sin(t * 2.0) * 1.5
		State.SLEEP:
			tilt = sin(t * 1.2) * 0.04
		State.DRAG, State.FALL:
			tilt = clampf(-vel.x / 3000.0, -0.35, 0.35)  # dangle when carried/thrown

	# soft shadow on the "floor"
	if state != State.DRAG and state != State.FALL:
		_draw_ellipse(Vector2(PET_X, FEET_Y - 2.0), pet_size.x * 0.38, 5.0, Color(0, 0, 0, 0.2))

	# sticker, anchored at its bottom centre so squash keeps it on the ground
	var flip := -1.0 if facing < 0.0 else 1.0
	draw_set_transform(Vector2(PET_X, FEET_Y + bob), tilt, Vector2((2.0 - squash) * flip, squash))
	draw_texture(tex, Vector2(-sz.x / 2.0, -sz.y))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# zzz
	if state == State.SLEEP:
		for i in 3:
			var p := fmod(t * 0.4 + i / 3.0, 1.0)
			var zp := Vector2(PET_X + sz.x * 0.3 + p * 22.0, FEET_Y - sz.y + 20.0 - p * 36.0)
			var fs := int(13 + p * 9)
			draw_string_outline(font, zp, "z", HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 4, Color(1, 1, 1, 1.0 - p))
			draw_string(font, zp, "z", HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(ZZZ_INK, 1.0 - p))


func _draw_ellipse(center: Vector2, rx: float, ry: float, color: Color) -> void:
	var pts := PackedVector2Array()
	for i in 32:
		var ang := TAU * i / 32.0
		pts.append(center + Vector2(cos(ang) * rx, sin(ang) * ry))
	draw_colored_polygon(pts, color)
