# Saved backdrop: the night landscape (2026-12-06)

A frozen copy of the main menu's 3D night scene, kept at the owner's request in case the cozy cabin
main menu doesn't stick. Godot ignores this folder (`ui/theme/saved/.gdignore`), so these copies are
never loaded. Their `class_name` lines are also commented out, because tools that walk the folders
themselves (such as `tools/qa/load_all.gd`) would otherwise find two classes with one name (QA-028).

![The night landscape](preview.jpg)

What it shows:
- a giant arcane circle turning in a starry violet and teal sky, with a lantern burning at its heart and
  its warm glow on the air;
- far ridges;
- a castle standing on a plateau of its own hill at the lower right, on a stone base sunk into the rock,
  with its windows and beacon lit (see [preview_castle.jpg](preview_castle.jpg));
- a village and a lamplit path with planted posts on the slopes below it, and farms in the valley;
- a dark near ridge, mist banks and rising embers.

It is shot like a film: the lens focuses on the sky and the castle, so the near ground softens and
every lit window becomes a bokeh disc.
- Each distant light throws faint six-point god rays and wavers more the farther it is.
- The land shimmers with distance.
- A screen-space god-ray pass streams from the circle over the ridges.
- The beacon's heat shimmers.
- The floating-object audit (`tools/qa/floating_audit.tscn`, target `menu`) measured 0 floating
  objects among 168 meshes when this copy was saved.

## Files

| Saved copy | Live file it came from |
|---|---|
| `menu_scene_3d.gd` | `ui/theme/menu_scene_3d.gd` (class `MenuScene3D`, the 3D scene) |
| `menu_backdrop.gd` | `ui/theme/menu_backdrop.gd` (class `MenuBackdrop`, the viewport, god rays, vignette and dim) |
| `menu_scene/*.gdshader` | `ui/theme/menu_scene/` (sky, terrain, runes, glow, bokeh, mist, haze, rays) |
| `light_haze.gdshader` | `ui/theme/fx/light_haze.gdshader` (Graphics' heat haze over lights; the beacon uses it) |

## Restoring it

On 2026-12-06 the live files were still in use behind Join, Host, the lobby and Settings, as well as
the main menu. Restoring is only needed if they have since been changed or removed.
1. Copy `menu_scene_3d.gd` and `menu_backdrop.gd` back to `ui/theme/`, the shaders back to
   `ui/theme/menu_scene/`, and `light_haze.gdshader` back to `ui/theme/fx/` (only if it's missing).
   In the two `.gd` files, turn the commented first line back into `class_name MenuScene3D` /
   `class_name MenuBackdrop`.
2. Main menu: in `ui/screens/main_menu.gd` `_init()`, add the backdrop as the first child:
   `add_child(MenuBackdrop.new())`. Other screens use `MenuBackdrop.new(MenuBackdrop.Mode.LIVE, dim)`, or
   `Mode.STILL` behind a screen with 3D of its own (the lobby).

It relies on these, which live elsewhere:
- the `Graphics` autoload (it scales the environment and depth of field, and attaches the beacon's heat
  haze through the `haze_size` meta);
- the shader globals `lantern_distortion` and `lantern_god_rays` (project.godot `[shader_globals]`);
- the `Settings` autoload (`access/reduce_motion` holds the scene still);
- `UiTokens`.
