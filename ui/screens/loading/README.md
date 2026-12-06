# The travelling loading screen

`SceneLoadingScreen` (scene_loading_screen.gd) covers the swap when the view moves between places: the overland world, a tavern, a dungeon level, or another hero's location when the turn passes. It shows a drifting picture of the game's own scenery, where you're going, a rotating tip with a concrete example, and a progress bar. It is presentation only and never touches game state.

## For the space director

```gdscript
var screen := SceneLoadingScreen.new()
screen.open_in(get_tree())          # the app's loading layer, under dialogs and toasts
screen.show_destination({
	"title": "The Sunken Chapel",       # the place
	"subtitle": "Second level",         # optional
	"mode": "enter",                    # "travel" | "enter" | "turn" | "focus"
	"who": "",                          # the hero's name for "turn" ("FOLLOWING TAMSIN'S TURN")
	"art_tags": ["dungeon", "interior"],# picks the best-matching picture, else any
	"tips_tags": ["dungeon"],           # general, travel, interior, tavern, dungeon, cave, combat, dm, dice, declare, social
	"seed": turn_number,                # change it each time so players see different tips
})
await screen.covered                  # fully on screen and drawn: swap the place underneath now
screen.set_progress(0.4, "")          # 0 to 1; below 0 = unknown (shimmer); "" = a stage line is picked
# ... load ...
screen.finish()                       # fills the bar, fades out, emits `finished`, frees itself
```

- Heavy synchronous loading must start after `covered`, or the fade-in can't play.
- The screen stays up at least `min_visible_seconds` (1 s) so a fast load doesn't flash. Set `free_when_finished = false` to reuse it.
- Mode labels: travel = "TRAVELLING TO", enter = "ENTERING", turn = "FOLLOWING <NAME>'S TURN", focus = "THE DM IS SHOWING YOU" (in DM crimson; turn is in player blue).

## The one-line hook for the app owner

In `App._ready()`, after the `overlays` layer is created:

```gdscript
overlays.add_to_group(SceneLoadingScreen.LAYER_GROUP)
```

Without it, `open_in()` puts the screen on top of everything in the window, which also works.

## Data

- `data/loading_tips.json`: the tips (id, tags, title, text, example, keys). The screen adds the quotation marks around the example. Keep the text under about 240 characters. No campaign names.
- `data/loading_art.json`: the pictures (path, tags, credit, optional crop, focus and hires). The showcase renders carry a baked-in caption, which `crop` leaves out. They live in a `.gdignore` folder, so they are read from disk while developing and are missing from exported builds. The screen then falls back to the world map preview or to its painted backdrop: a lamp-lit game table under a night sky.

## Settings

Reduce motion holds the picture still, stops the shimmer and the painted grid, and makes every fade instant. High contrast darkens the shade under the text. With Post-processing set to Low, the vignette is softer; with Off, there is no vignette or dithering. The interface size scales the screen like every other screen.

## Try it

`godot --path <project> res://ui/screens/loading/loading_preview.tscn -- [--size 1366x768] [--shot <folder>]`: Space shows the next look, F advances the progress, Esc finishes. Tests: `tests/unit/test_loading_screen.gd`.
