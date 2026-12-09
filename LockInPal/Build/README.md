# LockInPal

A tiny desktop companion that lives on top of your taskbar and helps you focus.

## Run it
1. Open Godot 4.3 or newer, choose **Import**, and select this folder's `project.godot`.
2. Press **F5**. Godot shows a transparent, borderless, always-on-top window, so only the pet is visible.

## Controls
- **Left-click** the pet: poke it.
- **Left-drag**: pick it up. Let go while moving to throw it.
- **Right-click**: menu with 25 or 50 min focus sessions, a 5 min break, stop timer, wander on/off, YouTube nudge and screen-flash toggles (Windows), study music options, today's session count, and quit.

While you're locked in, Heizou stays put and checks in now and then. An ornate clock appears in the top-right corner of the screen. Its hand sweeps once around over the session and the digits count down. Drag it wherever you like. It remembers the spot, and **Reset clock position** in the right-click menu puts it back in the corner. It fades away when the session ends. The clock art is in `Sprites/Clock/` and the code is in `Scripts/clock.gd`. When a session ends it hops and flashes the taskbar icon.

## Dialogue
Heizou talks through a game-style dialogue box across the bottom middle of the screen, with his name, a gold divider, and typewriter text. When he asks a question, choice buttons appear on the right. Click one, or press **1**, **2** or **3**. Click the text to skip the typing. Lines without choices close by themselves, don't take focus, and let clicks pass through.

To change his name or title, edit `SPEAKER` and `SPEAKER_TITLE` at the top of `dialogue.gd`. To add your own questions in `main.gd`:
```gdscript
_ask("Want a snack break?", [
    ["Yes please.", _start_phase.bind(Phase.BREAK, 5.0)],
    ["No, keep going.", _say.bind("Respect.", 2.0)],
])
```
The fonts are Alegreya and Cormorant Garamond, both under the SIL Open Font License (see `Fonts/`).

## Music
- **Study music:** during a focus session LockInPal plays the .mp3, .ogg and .wav files in the **Study Music** folder in a random order, never the same song twice in a row. If the folder is empty it plays the bundled default mix, `Music/Rainy Konda Village Lo-Fi Mix...mp3`. To change the default, edit `DEFAULT_TRACK` in `Scripts/music.gd`. It's created automatically next to the exported .exe (the project folder when you run from the editor, so with the exe in `Build/` the two are different folders). Right-click Heizou and pick **Open study music folder** to drop songs in, or **Choose study music folder...** to use a different one. Songs you add are picked up when the current song ends. Turn music off with **Study music** in the same menu.
- **Caught track:** when Heizou catches you on YouTube, the music crossfades to `Music/Comedy of Errors.mp3`, which loops until you answer him. Then your study song fades back in where it left off. To use a different track, replace that file or change `CAUGHT_TRACK` at the top of `Scripts/music.gd`.
- **Phonograph:** whenever music is playing, a phonograph with a volume dial appears under the clock. Drag the dial up or down, or scroll over it, to change the volume. The ▶ arrow jumps to another random song and ◀ goes back to the previous one (they're dimmed while the caught track plays), and the song name shows underneath. Drag the phonograph to move it. **Reset clock & phonograph positions** in the right-click menu puts both back. The volume is saved. The code is in `Scripts/phonograph.gd`.
- The Study Music folder has a `.gdignore` file, so Godot doesn't import those songs or pack them into the game.

## YouTube nudges (Windows)
When the window you're using has "YouTube" in its title, the pet speaks up. Normally it asks if you want to lock in first. During a focus session it frowns, tells you how much time is left, flashes the screen white, pops up a big Heizou, switches to the caught track, flashes the taskbar, and repeats every 2 minutes if you stay. Outside a session it also flashes the screen and pops up. When you switch away it thanks you. You can turn this off with **Nudge me about YouTube** in the right-click menu, or keep the nudges but turn off the white flash with **Flash screen on YouTube**.

To watch other sites too, add them to `DISTRACTIONS` at the top of `main.gd` (for example `["YouTube", "Reddit", "Netflix"]`).

It only sees the *active* tab, because that's what browsers put in the window title. A YouTube tab in the background won't trigger it. It works through a hidden PowerShell process that reads the foreground window title every 1.5 seconds and closes when LockInPal closes.

## How it works
`main.gd` is the pet and wires everything up. `dialogue.gd`, `clock.gd`, `popup.gd` and `music.gd` each handle one window or feature.

- **Transparent window:** set in Project Settings (`borderless`, `transparent`, `always_on_top`, `per_pixel_transparency`, `transparent_background`). Uses the Compatibility renderer, which handles transparency most reliably on Windows.
- **Click-through:** `Window.mouse_passthrough_polygon` is updated each frame so only the pet catches the mouse. The dialogue, pop-up and flash are separate click-through windows. The clock catches the mouse only on its dial and digits panel, so it can be dragged.
- **Walking and physics:** the whole *window* moves. `DisplayServer.screen_get_usable_rect()` gives the taskbar's top edge as the floor.
- **Right-click menu:** `embed_subwindows=false` makes the PopupMenu a real OS window, so it isn't clipped to the 180x190 pet window.
- **Art:** `_draw_pet()` draws one of four sticker PNGs from `Sprites/` (`_current_face()` picks which). Replace those files to change the look.
- **Save data:** stats and preferences go to `user://lockinpal.cfg` (on Windows that's `%APPDATA%\Godot\app_userdata\LockInPal`).

## Export as an .exe
Project > Export > Add **Windows Desktop**, install export templates if asked, then Export Project. Godot keeps the export settings in `export_presets.cfg` at the project root.
