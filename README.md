# Lantern: the Squad's D&D table

A 3D virtual tabletop for D&D 5e, built in **Godot 4.7** (Forward+, typed GDScript). The Dungeon Master hosts, players join remotely, and voice stays on Discord. It's a tool first: character sheets, declarations ("here's what I'm going to do", then the DM calls for the roll), dice, maps, fog of war and every DM tool, in an HD diorama style with animated 3D characters.

**Priorities, in order:** extremely user-friendly · saves that never lose anything · then graphics, effects and style.

## What's here
| Path | What it is |
|---|---|
| [docs/MASTER_PLAN.md](docs/MASTER_PLAN.md) | The 10-phase engineering plan: architecture, phases, quality gates, campaign layer |
| [docs/FEATURE_BIBLE.md](docs/FEATURE_BIBLE.md) | Every 5e mechanic and VTT feature, tagged by phase |
| [docs/ART_DIRECTION.md](docs/ART_DIRECTION.md) | Graphics bible: renderer stack, quality tiers, style presets, regional lighting, VFX |
| [docs/ANIMATION_LIBRARY.md](docs/ANIMATION_LIBRARY.md) | Guide to the 462 Mixamo animations and where each one is used |
| [docs/DM_REQUIREMENTS_BRIEF.md](docs/DM_REQUIREMENTS_BRIEF.md) | Rules-only questions for the DM |
| [assets/animations/animation_library.json](assets/animations/animation_library.json) | Machine-readable animation library (the game loads this) |
| [assets/characters/party_roster.json](assets/characters/party_roster.json) | The party, their models and their animation sets |
| `assets/characters/<name>/` | Character models (Git LFS). `*_original.glb` is the untouched source |
| [tools/](tools/) | Asset tools: animation-library builder, GLB editor, preview renderer, GPU texture upscaler |
| [showcase/](showcase/) | The party showcase scene and its renders (`showcase/renders/`, native 4K in `renders/4k/`) |

## No spoilers in this repo
Players can read everything here, and the repo is public. **Campaign story, secrets and DM notes never go in this repository.** They live only in the DM's own Lantern vault on the DM's machine. The plan and the tools are built around mechanics only.

## Assets
- **Characters**: Tripo-generated models on the Mixamo skeleton, so every clip in the animation library plays on all of them.
  - `itachi_void.glb`: the face, neck and everything under the hood use an unlit pure-black material.
  - `brisky_nohair.glb`: the stray hair behind the head is removed and the back of the head and neck rebuilt.
  - Rebuild either one from its original:
    ```
    python -I tools/glb_edit.py itachi_void   assets/characters/itachi/itachi_original.glb   assets/characters/itachi/itachi_void.glb
    python -I tools/glb_edit.py brisky_nohair assets/characters/brisky/brisky_original.glb assets/characters/brisky/brisky_nohair.glb
    ```
    These need Python 3 with `numpy` and `Pillow`.
- **8K textures** (optional, local only): the models ship with 4K textures. `tools/upscale_textures.py` makes an 8K copy of a model on the GPU with [Real-ESRGAN](https://github.com/xinntao/Real-ESRGAN) (its `realesrgan-ncnn-vulkan` release runs on any Vulkan GPU). Base colour goes through the AI model; normal and metal/rough maps get a filtered resize, because the AI erases faint bumps. The copies (`*_8k.glb`) are kept out of git, and the showcase uses them automatically when they exist.
    ```
    python -I tools/upscale_textures.py --esrgan <folder with realesrgan-ncnn-vulkan> assets/characters/greythorn/greythorn.glb
    ```
- **Animations**: the Mixamo FBX packs are **not** in this repo, because Mixamo's license doesn't allow redistributing them on their own. Download the packs listed in the animation library from Mixamo with your own account, then run:
  ```
  python -I tools/build_animation_library.py <folder with the zips> assets/animations/animation_library.json docs/ANIMATION_LIBRARY.md
  ```

## Cloning
Models are stored with Git LFS. Install it once (`git lfs install`), then clone as usual.
