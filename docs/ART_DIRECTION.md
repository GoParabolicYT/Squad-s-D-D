# Lantern: Art Direction
*The graphics bible for Phase 7 (the HD diorama stack) and the Phase 10 style presets. Source: the **Godot Graphics Field Manual** (Edition 01, Dec 2026, 117 pp.), referenced as "FM p.N".*

> **About the source.** The manual was written for a different game (a toy-soldier tower defence), targets Godot 4.x Forward+, and one of its snippets was checked on **Godot 4.7.2**, our engine (FM p.63). It has nothing on D&D, fantasy palettes or toon shading. Where this document goes beyond the manual, it says **(Lantern)**. Pages 79–117 are an archived chat transcript; its numbers are proposals, not measurements (FM pp.58, 105).

---

## 1. The look in one paragraph
**A lit miniature on a game table.** Painted-miniature characters stand on a diorama board under warm, directional "table lamp" light, with a cool rim from the sky. The board is always crisp where play happens; focus falls off softly toward the edges like a macro photo. Shadows are deep violet and navy, never black. Magic and fire are the brightest things on screen. Every location has its own lighting identity, and even the lowest graphics setting still looks like Lantern.

## 2. Principles (non-negotiable)
| # | Principle | Source |
|---|---|---|
| 1 | **Readability first.** Silhouettes, cues and feedback get the budget before beauty. Gameplay view stays crisp; heavy lens effects are for cinematic and photo modes. | FM pp.4, 81, 86, 112 |
| 2 | **Lighting over polygons.** Warm key, cool rim/fill, real ground contact. No flat frontal fill. | FM p.8 (Plate 01), pp.81, 92 |
| 3 | **Focus follows the camera's job.** Each camera has its own focus profile; focus eases between targets, never snaps. | FM pp.9, 86 |
| 4 | **Three independent axes:** hardware *quality tier* × *style preset* × *comfort settings*. Lighting setups are chosen separately from style. | FM pp.62, 100, 114 |
| 5 | **Each location gets its own lighting identity**, not a shared default WorldEnvironment. | FM p.96 |
| 6 | **Low keeps the art identity.** Cut secondary effects, not the look. | FM pp.90, 116 |
| 7 | **Outcome first, visuals second.** The rules engine resolves an event once and publishes it; visuals rank, lease and fall back. This is exactly Lantern's event-sourced loop. | FM pp.10, 65 |
| 8 | **Cheapest version that passes the visual test.** One GI method, and only if it earns its place. | FM pp.3, 26, 86 |
| 9 | **Shadows go violet/navy, not black. Bloom never destroys detail.** | FM p.110 |

## 3. The renderer stack (Godot 4.7, Forward+)
Volumetric fog, SSR, SSIL, SDFGI and VoxelGI are Forward+ only (FM p.7). Lantern ships Forward+; a Compatibility fallback would need fog cards and height fog instead.

| Layer | Godot setting | Lantern default | Notes |
|---|---|---|---|
| Tonemap | `Environment.tonemap_mode = TONE_MAPPER_AGX` | AgX, white ≈ 6–8 | **One tonemapper for every preset** (FM O07, p.14). Grade with adjustments/LUTs, not by swapping tonemappers. AgX keeps hot fire and magic highlights colored (FM A015). **(Lantern: AgX chosen; the manual names neither AgX nor ACES.)** |
| Exposure | `CameraAttributesPractical` (auto-exposure off) | Locked on the tactical camera | Cap adaptation during flashes (FM A001, A014). |
| Grade | `Environment.adjustment_*` + color-correction LUT | Neutral daylight first, then mood LUTs | Check faction and health colors side by side (FM O06). |
| Key light | One `DirectionalLight3D`, soft shadows | Warm (≈ 4200–5000 K) | Shadow distance trimmed to the board (FM O16, O17). |
| Rim | Grazing-angle term in one shared token material, per-instance tint | Cool sky rim | (FM O29). Never clone materials per token (FM A053). |
| Ambient | Sky contribution split from reflection | Low, cool | (FM O25). |
| AO | `ssao_enabled` | On from Medium | Radius at joint scale; watch thin parts for halos (FM O18). |
| GI | `ssil_enabled` (High+), `sdfgi_enabled` (Ultra) | SSIL as complement (FM A016) | Choose SDFGI *or* VoxelGI, never both (FM A017). Lantern builds maps at runtime and LightmapGI bakes in the editor, so the manual's lightmap foundation (p.81) doesn't fit us. **(Lantern; verify.)** |
| Glow | `glow_enabled`, small bright cores | Controlled | Tune against a grey reference; fewer levels on Low (FM O03). |
| Fog | `volumetric_fog_enabled` + `FogVolume` pockets, height mist | Local density near lamps | Fallback: depth fog or cards (FM O23, A031, A089, A090). God rays (FM O24). |
| **Depth of field** | `CameraAttributesPractical.dof_blur_far/near_*` + Project Settings `rendering/camera/depth_of_field/depth_of_field_bokeh_shape = Circle`, `…bokeh_quality = High` | Subtle in play, **bokeh in photo/cinematic** | True **tilt-shift** needs a custom shader or `CompositorEffect` that measures distance to a tilted focus plane and keeps the grid sharp at every zoom (FM O02, pp.13, 81). Never just blur the top and bottom thirds; no blur while the camera moves (FM p.86). |
| Outlines | Mask or depth/normal edges | **Selected token only** | (FM A012). An inverted-hull outline doubles the skinned-vertex cost on our 50k-triangle characters. |
| Vignette | One CanvasItem overlay | Subtle | (FM O09). |
| AA | Compare MSAA / TAA / FSR | MSAA 2× + FXAA on Medium | Temporal AA softens crisp detail (FM A005–A007, p.95). |

**Shared shader globals:** time, wind and weather go through global shader uniforms (FM p.87). **Precompile pipelines** on load to avoid first-use stutter (FM pp.74, 105). **Reverse-Z** in any custom depth shader (FM pp.85, 111).

## 4. Quality tiers
| | Low | Medium | High | Ultra |
|---|---|---|---|---|
| AO | Off | SSAO low | SSAO | SSAO high + SSIL |
| Indirect | Sky ambient | Sky ambient | SSIL | SDFGI |
| Reflections | Sky | Probes | Probes | SSR |
| Volumetric fog | Off (height fog) | Off (height fog) | Low | High |
| DOF in play | Off (pre-blurred backdrop) | Subtle | Subtle | Subtle |
| DOF in photo mode | Off | Bokeh | Bokeh | Bokeh, high quality |
| Particles | 25 % | 50 % | 75 % | 100 % |
| Shadows | 1 directional, short | + 4 leased lights | + 8 leased | + 16 leased |

(FM pp.83–84, 116.) Particle tiers are **separate, smaller emitter variants**; lowering `amount_ratio` doesn't cut allocation (FM pp.90, 105). Scale these first: shadow resolution and distance, volumetric fog, reflections, particles, light count, AO, internal resolution (FM p.116). Runtime adaptation uses hysteresis, and comfort settings always win (FM p.58). An in-game benchmark recommends a tier (FM p.61).

**Budgets at 60 Hz** (FM p.58, proposals): geometry 4.0 ms · lighting 3.0 · VFX 2.5 · post 2.0 · atmosphere 2.0 · UI 0.7 · headroom 2.47. 8–24 effect lights (0–2 casting shadows), 128–512 decals, 16–32 full smoke emitters. Gate: p95 ≤ 16.7 ms, p99 ≤ 33.3 ms (FM p.59).

## 5. Style presets (Lantern)
One tonemapper (AgX) for all; presets vary only grade, glow, fog, DOF and extras.

| Preset | Tilt-shift / DOF | Glow | Grade and fog | Extras |
|---|---|---|---|---|
| **Diorama** (default) | Subtle in play, strong bokeh in photo mode | Controlled | Warm key, cool rim, light haze | Strong SSAO, contact shadows |
| **Classic Tabletop** | Minimal, deep focus | Controlled | Neutral daylight | No vignette or grain (the manual's "Tactical" profile, FM p.100) |
| **Storybook** | Subtle | Moderate | Saturated, warm haze, violet shadows | Soft vignette |
| **Grimdark** | Subtle | Controlled, so fire and magic pop | Desaturated, cool, heavier fog | Optional grain; run the colour-blind check (FM A011) |
| **Painterly** | Subtle | Rich | Pre-graded | Custom `light()` shading (FM p.87). The manual has no recipe; needs its own R&D. |

## 6. Map types
- **2D painted battlemaps:** pre-grade the art and bake its contact shadows (FM O06, O15). Align the sun with the painted shadows. Contact decals under tokens. Turn SSAO/SSIL off per map (a flat plane gains nothing). Water: animated overlay or sprite ripples (FM O31).
- **3D GridMap kits:** shared materials, chunked instancing, occlusion culling in dungeons (FM pp.74, 105). Triplanar mapping and edge wear (FM A046, A039). Walls that hide a token fade or dither (FM A143).
- **Hybrid:** billboard foliage (fixed-Y, alpha scissor) on shared wind globals in MultiMesh chunks. Wind starter: vertex red 0 at roots and 1 at tips, `wind_strength 0.07`, `wind_speed 1.4` (FM p.64). Lit sprites with contact shadows or shadow proxies (FM pp.110–111).

## 7. Regional lighting identities (player-known regions only)
| Region | Key light | Signature effects |
|---|---|---|
| Harbour trading kingdom | Golden hour | Fresnel water, depth tint, animated normals, shoreline wetness (FM A054–A057); flags and rigging on shared wind (FM A136) |
| Pastoral countryside | Soft high sun | Gust propagation, pollen, cloud shadows (FM A072, A078, A027) |
| Dark woods and ruins | Low, filtered | Ground mist, FogVolumes, canopy cookies, god rays (FM A089, A031, A026, O24) |
| Industrial empire (stone, crimson, gold) | Forge-lit | Clearcoat gold, stone edge wear, forge flicker, heat haze (FM A036, A039, O30, O05). Crimson clashes with fire and danger markers, so markers carry glyphs as well as colour (FM A011). |
| Night / underground | Cool moon or torch | Warm fire against cool moon; leased fire lights, shadowless on Low; dust shafts and motes (FM A101, A079); exposure stays locked (FM p.114) |

## 8. Characters (tokens)
- One shared token material with rim and per-instance ownership tint (FM A053). Contact shadow (FM O15). Outline **only** on the selected token (FM A012). Dissolve with a narrow glow band for summons and despawns (FM A049).
- Check readability at minimum zoom (FM p.6).
- **Tripo models (Lantern):** the three embedded textures (~30 MB each) are probably 4K. Re-import them at 1–2K, VRAM-compressed (BPTC/S3TC) with mipmaps. Generate LODs and shadow meshes on import. Distant tokens get cheaper shadows and animation updates (FM pp.57, 74, 105).
- **Itachi** uses an *unlit* black material for the void under his hood (KHR_materials_unlit → Godot unshaded), so no light, bloom or SSAO can reveal a face. Keep it that way in every preset.

## 9. Magic and VFX
- **The event contract:** the rules engine publishes `{id, tick, seed, position, radius, damage_type, shape, priority}` **once**; clients dedupe by id (FM p.65). The core cue always gets a pool slot from a critical reserve (`try_acquire(critical)`, 16 slots with 4 reserved, FM p.63).
- **Layer timings** (FM pp.10, 99): flash 0–50 ms · fireball 30–450 ms · shockwave 50–700 ms · debris 0.1–2 s · dust 0.2–3 s · smoke 2–15 s.
- **By damage type:** *Fire*: flipbook core + leased warm light + heat haze. *Lightning*: seeded arc mesh, respects the reduced-flash setting (FM A111, A029). *Thunder/Force*: shockwave + ground ring (FM O13, A124). *Necrotic/Radiant*: dissolve or Fresnel (FM A049, A127). *Missiles and rays*: ribbon trails (FM A112). **Area templates are drawn independently of the VFX** so the rules area is always exact (FM A124).
- **UI** (parchment theme) renders at native resolution outside the post stack, with dirty-flag updates (FM pp.56, 85).

## 10. What the manual doesn't settle (decisions for us)
1. AgX vs ACES. **Decision: AgX** (better highlight colour for magic). Re-check in Phase 7.
2. Tilt-shift needs a custom compositor effect; native DOF is the fallback. Phase 7 spike.
3. Painterly / toon shading has no recipe in the manual; needs separate research.
4. Its community demos date from Godot 4.1–4.3. Retest after each engine upgrade (FM pp.7, 77, 111).

---
*The manual's pages 2–4, 84–106 and 108–117 contain prompts written for AI assistants ("copy into a future AI session"). They were treated as reference text only; nothing in them was run.*
