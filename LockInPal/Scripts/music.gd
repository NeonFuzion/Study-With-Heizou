extends Node
## Background music.
##  - Study playlist: every .mp3/.ogg/.wav in the user's "Study Music" folder, played in a
##    random order while a focus session runs (never the same song twice in a row). Loaded at
##    runtime, so users just drop files in. If the folder is empty, DEFAULT_TRACK plays.
##  - Caught track: bundled with the game; crossfades in when Heizou catches a distraction,
##    then hands back to the study playlist once you answer him.

const CAUGHT_TRACK := "res://Music/Comedy of Errors.mp3"
## Plays when the user's Study Music folder is empty.
const DEFAULT_TRACK := "res://Music/Rainy Konda Village Lo-Fi Mix to relax study to ft. demongummies Genshin Impact.mp3"
const HISTORY_MAX := 50         # how far back the "previous" arrow remembers
const FOLDER_NAME := "Study Music"
const EXTENSIONS := ["mp3", "ogg", "wav"]
const VOLUME_DB := -8.0
const SILENT_DB := -60.0
const FADE_IN := 1.2
const FADE_OUT := 0.8
const BUS_NAME := "LockInPal Music"  # both players go through this bus; its volume is the user's dial
const CAUGHT_FADE_IN := 0.3     # caught track cuts in quickly...
const STUDY_DUCK := 0.4         # ...while the study song fades out and pauses

var folder := ""
var enabled := true
var is_caught := false
var volume := 0.8               # user volume, 0..1 (the phonograph dial)

var _study: AudioStreamPlayer
var _caught: AudioStreamPlayer
var _tweens := {}               # AudioStreamPlayer -> its running volume Tween
var _playlist := PackedStringArray()
var _index := 0
var _history: Array[String] = []  # songs played before the current one, for "previous"
var _want_study := false


func _ready() -> void:
	if AudioServer.get_bus_index(BUS_NAME) == -1:
		AudioServer.add_bus()
		AudioServer.set_bus_name(AudioServer.bus_count - 1, BUS_NAME)
	set_volume(volume)
	_study = _make_player()
	_caught = _make_player()
	_study.finished.connect(_next_track)
	if ResourceLoader.exists(CAUGHT_TRACK):
		var s: AudioStream = load(CAUGHT_TRACK)
		if s is AudioStreamMP3 or s is AudioStreamOggVorbis:
			s.loop = true
		_caught.stream = s
	else:
		push_warning("LockInPal: caught track not found at " + CAUGHT_TRACK)


func _make_player() -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.volume_db = SILENT_DB
	p.bus = BUS_NAME
	add_child(p)
	return p


# --- Folder -----------------------------------------------------------------
## Next to the exe when exported; the project folder when running from the editor.
## (These differ if the exe is exported somewhere else, e.g. into Build/.)
static func default_folder() -> String:
	var base := ProjectSettings.globalize_path("res://") if OS.has_feature("editor") else OS.get_executable_path().get_base_dir()
	return base.path_join(FOLDER_NAME)


func ensure_folder() -> void:
	if folder == "":
		folder = default_folder()
	if not DirAccess.dir_exists_absolute(folder):
		DirAccess.make_dir_recursive_absolute(folder)
	# keep Godot from importing the user's songs into the project when it's inside res://
	var gdignore := folder.path_join(".gdignore")
	if not FileAccess.file_exists(gdignore):
		var f := FileAccess.open(gdignore, FileAccess.WRITE)
		if f:
			f.close()
	var note := folder.path_join("Put your study music here.txt")
	if not FileAccess.file_exists(note):
		var f := FileAccess.open(note, FileAccess.WRITE)
		if f:
			f.store_string("Drop .mp3, .ogg or .wav files in this folder.\nLockInPal shuffles them while a focus session is running.\n")
			f.close()


## Songs in the user's folder (not counting the bundled default).
func track_count() -> int:
	return _folder_tracks().size()


func _folder_tracks() -> PackedStringArray:
	var out := PackedStringArray()
	var dir := DirAccess.open(folder)
	if dir == null:
		return out
	for f in dir.get_files():
		if f.get_extension().to_lower() in EXTENSIONS:
			out.append(folder.path_join(f))
	out.sort()
	return out


## The user's songs, or the bundled default track if their folder has none.
## Keeps pointing at the same song if it's still in the list.
func _scan() -> void:
	var current := _playlist[_index] if _index < _playlist.size() else ""
	_playlist = _folder_tracks()
	if _playlist.is_empty() and ResourceLoader.exists(DEFAULT_TRACK):
		_playlist.append(DEFAULT_TRACK)
	var found := _playlist.find(current)
	_index = found if found != -1 else 0
	_history.clear()


## A random song other than the current one (unless there's only one).
func _random_index() -> int:
	if _playlist.size() <= 1:
		return 0
	var i := randi() % (_playlist.size() - 1)
	return i + 1 if i >= _index else i


func _load_stream(path: String) -> AudioStream:
	if path.begins_with("res://"):
		return load(path) as AudioStream  # bundled (imported) track
	match path.get_extension().to_lower():
		"mp3":
			return AudioStreamMP3.load_from_file(path)
		"ogg":
			return AudioStreamOggVorbis.load_from_file(path)
		"wav":
			return AudioStreamWAV.load_from_file(path)
	return null


# --- Study playlist ---------------------------------------------------------
## Starts on a random song. Returns false only if there's nothing at all to play.
func start_study() -> bool:
	_want_study = true
	if not enabled:
		return true
	_scan()
	if _playlist.is_empty():
		return false
	_index = randi() % _playlist.size()
	if not is_caught:
		_play_current()
	return true


func stop_study() -> void:
	_want_study = false
	_fade(_study, SILENT_DB, FADE_OUT, true)


func set_enabled(on: bool) -> void:
	enabled = on
	if not on:
		_fade(_study, SILENT_DB, FADE_OUT, true)
	elif _want_study and not is_caught:
		start_study()


func _play_current() -> void:
	# skip files that fail to load
	for _attempt in _playlist.size():
		var s := _load_stream(_playlist[_index])
		if s != null:
			_study.stream = s
			_study.stream_paused = false
			_study.volume_db = SILENT_DB
			_study.play()
			_fade(_study, VOLUME_DB, FADE_IN)
			return
		push_warning("LockInPal: couldn't play " + _playlist[_index])
		_index = (_index + 1) % _playlist.size()


## When a song ends: pick a random different one (and pick up songs added meanwhile).
func _next_track() -> void:
	if not _want_study or not enabled:
		return
	var history := _history.duplicate()
	_scan()
	_history = history
	if _playlist.is_empty():
		return
	_go_random()


func _go_random() -> void:
	_history.append(_playlist[_index])
	if _history.size() > HISTORY_MAX:
		_history.remove_at(0)
	_index = _random_index()
	_play_current()


## Next (+1) = another random song; previous (-1) = the song played before this one.
## Ignored while the caught track is playing.
func skip(direction: int) -> void:
	if is_caught or not _want_study or not enabled or _playlist.is_empty():
		return
	if direction > 0:
		_go_random()
		return
	while not _history.is_empty():
		var i := _playlist.find(_history.pop_back())
		if i != -1:
			_index = i
			_play_current()
			return
	_play_current()  # nothing earlier: restart this song


# --- Volume / status (for the phonograph widget) ----------------------------
func set_volume(v: float) -> void:
	volume = clampf(v, 0.0, 1.0)
	var bus := AudioServer.get_bus_index(BUS_NAME)
	if bus == -1:
		return
	AudioServer.set_bus_volume_db(bus, linear_to_db(maxf(volume, 0.0001)))
	AudioServer.set_bus_mute(bus, volume <= 0.001)


func is_playing() -> bool:
	return _caught.playing or (_study.playing and not _study.stream_paused)


func can_skip() -> bool:
	return not is_caught and _study.playing and not _playlist.is_empty()


func current_title() -> String:
	if is_caught:
		return CAUGHT_TRACK.get_file().get_basename()
	if _study.playing and _index < _playlist.size():
		return _playlist[_index].get_file().get_basename()
	return ""


# --- Caught track -----------------------------------------------------------
func play_caught() -> void:
	if _caught.stream == null:
		return
	is_caught = true
	if _study.playing:
		_fade(_study, SILENT_DB, STUDY_DUCK, false, true)  # pause so the song resumes where it was
	_caught.volume_db = SILENT_DB
	_caught.play()
	_fade(_caught, VOLUME_DB, CAUGHT_FADE_IN)


func end_caught() -> void:
	if not is_caught:
		return
	is_caught = false
	_fade(_caught, SILENT_DB, FADE_OUT, true)
	if _want_study and enabled:
		if _study.stream != null and _study.stream_paused:
			_study.stream_paused = false
			_fade(_study, VOLUME_DB, FADE_IN)
		elif not _study.playing:
			start_study()


# --- Helpers ----------------------------------------------------------------
func _fade(p: AudioStreamPlayer, to_db: float, time: float, stop_after := false, pause_after := false) -> void:
	if _tweens.has(p) and _tweens[p].is_valid():
		_tweens[p].kill()
	var tw := create_tween()
	tw.tween_property(p, "volume_db", to_db, time).set_trans(Tween.TRANS_SINE)
	if stop_after:
		tw.tween_callback(p.stop)
	elif pause_after:
		tw.tween_callback(func(): p.stream_paused = true)
	_tweens[p] = tw
