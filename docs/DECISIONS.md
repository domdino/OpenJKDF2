# Decisions log

Short running log of what was tried, what worked, what didn't and why. Read this first.

## 2026-11-11 - Stage 1: native build

**Repo setup**
- Source is upstream OpenJKDF2 master at ae6ed8a8 (2026-11-01). Remotes: `origin` = github.com/domdino/OpenJKDF2 (fork), `upstream` = shinyquagsire23/OpenJKDF2.
- Upstream already gitignores *.gob, JK.EXE, episode/, MOVIE etc. We added /gamedata/, /hd/, /logs/ and the loose asset types (.mat, .3do, .key, .wav, .ogg, .smk, .san, .cnd, .jkl). No tracked upstream files match those.
- Upstream also gitignores CLAUDE.md and AGENTS.md, so our CLAUDE.md stays local unless force-added.

**Build**
- Builds on Apple Silicon (macOS 26, Xcode 27, Apple clang) with `scripts/build.sh`. Output: `OpenJKDF2.app` at the repo root, arm64 only, Release, no ASAN.
- SDL3, SDL_mixer, OpenAL Soft, zlib, libpng, GLEW, physfs, protobuf and GameNetworkingSockets are git submodules built by CMake. Homebrew extras used: libmodplug, protobuf, innoextract (plus cmake, imagemagick, openal-soft, glew, libpng, openssl@3, already installed).
- **Fix: paths with spaces.** Our folder is `.../JEDI KNIGHT/JEDI KNIGHT`. `cmake_modules/precompile_globals.cmake` wrapped paths in literal quotes, which turned into `JEDI\ KNIGHT` and broke the cog code generator. Removed the quotes and added `VERBATIM` so CMake quotes each argument itself. Small, generic, worth offering upstream.
- The macOS bundle step calls `generate-iconset` (a pip package). build.sh keeps it, and cogapp, in a private venv at `build_openjkdf2_venv/` (gitignored upstream) so the system/conda Python is untouched.
- Harmless warning in the log: install_name_tool "no LC_RPATH" on png.framework. Build continues fine.

**Game data**
- Extracted from the GOG offline installer (build 17966, GOG id 1422286819) with `innoextract --language english -I app` into `gamedata/jk1/`. Layout matches what OpenJKDF2 expects: JK.EXE, Episode/JK1*.GOB, Resource/{JK_.CD, Res1hi.gob, Res2.gob, VIDEO/*.SMK x25}, MUSIC/Track12-32.ogg.
- `scripts/run.sh` points the engine at it with `OPENJKDF2_ROOT`. That env var beats every other data path, so nothing goes in ~/Library/Application Support. Saves, player profiles and settings are written inside gamedata/jk1/player/.
- macOS filesystem is case-insensitive, so GOG's `Resource/` and `Episode/` capitalisation is fine.

**First run**
- `scripts/run.sh -- -autostart -sp -episode JK1 -map 01narshadda.jkl` launches straight into level 1. Confirmed the level loads (engine wrote its level-start autosave `_JKAUTO_01narshadda.jks`).
- Hand playtest by Dom (player "Dom", HiDPI on, windowed): cutscenes play in sync, music plays, menu save and load work, Force powers work (via cheat). Looks like the original. Baseline screenshot: docs/screenshots/stage1-baseline-01narshadda.webp.
- Lightsaber not tested yet: Kyle doesn't get it until a later level and no cheat gives it early. Check when we reach it.
- Stage 1 done 2026-11-11.

**Settings worth knowing (per player, Setup > Display)**
- `windowishidpi` is off by default. Turn on HiDPI for native Retina resolution.
- Already built in: bloom, SSAO, SSAA multiplier, texture filtering, FOV, fps limit, vsync. Audit these properly in Stage 2.
- `bEnableJkgm` is on by default. OpenJKDF2 can load JKGFXMOD-style HD material packs (jkgm/). Upstream PR #487 (Oct 2026) also mentions "HD PNG uploads". Big head start for Stage 3: check this before writing our own texture loader.

**Mysteries of the Sith**
- Supported via the `-motsCompat` flag with data in `OPENJKMOTS_ROOT`. `scripts/run.sh mots` is wired for `gamedata/mots/`.
- Actively maintained: 18 MotS-related upstream commits in 2026, latest 2026-11-01.
- GOG MotS installer is in USEFUL STUFF. Full gap check deferred until JK1 is done, per the brief.

**Community packs on hand (USEFUL STUFF), for Stage 3 research**
- Jedi Knight Remastered 3.3 (General Tantor, 2024): bundles OpenJKDF2 v0.9.1 + Neural Upscale texture pack + Vurt's Extreme Definition pack + HD Kyle + model fixes. Windows installer, but it targets OpenJKDF2, so the content should drop into our build.
- Jedi Knight Ultimate 1.1: needs JKR, adds HD skies, weapon/Kyle skins and a gameplay mod (Saber Battle X) in EnhancementMod.gob.
- JK Enhanced (JKE.gob, 2007) and a saber colour mod for JKR.
- MotS Remastered 3.0 (OpenJKDF2-based) and 5.11 (JKGFXMOD-based). Keep both until the MotS stage.

**Rejected: Smith (smith.bah.wtf)**
- A separate Sith-engine emulator: closed source, C#/.NET Framework, Windows only, and its own site says gameplay is mostly broken. OpenJKDF2 is a faithful reimplementation of the real engine, so Smith adds nothing as a base. Installer binned.
- Ideas only: it generates bumpmaps from the original textures, which is one route for Stage 2 lighting. Its physics notes (Research.pdf) aren't needed, as OpenJKDF2 has the real constants.

## 2026-11-11 - Stage 2: rendering audit (nothing changed yet)

What OpenJKDF2's OpenGL renderer already does, from reading std3D.c, Window.c, jkPlayer.c and the shaders. Settings are per player (Setup > Display, plus Advanced) and are also cvars (r_*).

**Already there**
- Resolution: HiDPI toggle (off by default), fullscreen, window resizes freely. GL 3.3 core context, well under macOS's 4.1 cap.
- FOV: 40-170, "vertical (Hor+)" mode, default 90 vertical. That's wider than the 1997 original (90 horizontal at 4:3 = about 74 vertical).
- Frame rate: fps cap 0-360 or uncapped, vsync. Physics and cog scripts run on fixed ticks, so high fps is safe.
- Texture filtering: optional bilinear. For the original 8-bit textures it's done inside the shader (4 palette lookups blended), so the original light-level colour tables still apply. True-colour textures use normal GL filtering.
- Anti-aliasing: SSAA only (render at a multiple of the resolution and shrink). No MSAA.
- Bloom: built in. Fullbright palette colours (lights, glowing grates, saber, blaster bolts) write to a separate emissive buffer, which is blurred over 4 downsampled levels and added back.
- SSAO: built in. The main pass writes position and normal buffers for it.
- Gamma and HUD scale.
- HD materials: JKGFXMOD (jkgm) packs supported, including emissive and displacement maps. Custom saber RGB colours supported in the shader.
- F12 saves a PNG screenshot (SHOT####.PNG). A cog verb can trigger it too, so before/after captures can be scripted.

**Missing or weak**
- No mipmaps on any texture (MAX_LEVEL 0) and no anisotropic filtering. Distant surfaces shimmer and alias, worse at Retina resolution. Easy for true-colour textures. Hard for the original 8-bit ones, because palette indices can't be averaged. Stage 3's true-colour path fixes that naturally.
- Lighting is the original model: one light value per vertex, run through the game's 8-bit light tables. JK levels have big, low-poly faces, so lighting is blotchy and dynamic lights (saber, blaster bolts, explosions) light whole vertices rather than pools on surfaces. No per-pixel lighting.
- No MSAA. SSAA covers it at a higher cost.
- HiDPI is off by default for new players.

## 2026-11-11 - North star (art direction)

docs/screenshots/northstar-01narshadda.webp is an AI reimagining of the Stage 1 baseline shot (same room, same layout). It's the target look, not a literal spec. What it's made of, and where each part lands:

| Ingredient in the image | Needs | Stage |
|---|---|---|
| Crisp brushed metal, panel seams, rivets | HD albedo plus normal and roughness/specular maps per texture | 3 |
| Highlights on the copper pillar, sheen on the floor | Per-pixel lighting with specular, plus some reflection (cubemaps or screen-space) | 2 |
| Pools of light from the floor grates, glow | Per-pixel dynamic lights, bloom (exists, needs tuning) | 2 |
| Dark corners, contact shading | SSAO (exists, needs tuning) | 2 |
| Filmic contrast, cool teal grade | HDR tone mapping plus a colour-grade LUT (.cube) exported from Resolve/AE | 2 |
| Round handrails, bevelled panels, real ceiling depth | Mostly faked with normal/parallax maps. True silhouettes need level geometry edits (.jkl), which is a big job | 3+ |
| Detailed body and pistol | New models | 4 |

Priority change: per-pixel lighting must support normal and specular maps, and Stage 3 must produce material maps, not just upscaled colour. JKGM currently handles albedo, emissive and displacement only.

## 2026-11-11 - Stage 2: first batch (capture tool, HiDPI, filtering, grading)

**Capture tool (scripts/capture.sh)**
- Autostarts a level, applies display settings, freezes the AI and makes the player invulnerable, waits, times N frames, writes a PNG to logs/captures/ and quits. Muted (silent OpenAL Soft and SDL audio drivers). Runs from its own data root (gamedata/capture, links to the game data), so real profiles and saves are never touched.
- Gotchas found on the way: autostart never loads a player's saved settings (it builds a fresh default profile), so capture settings are applied in-engine from OPENJKDF2_CAPTURE_CVARS. The "press a key" mission text screen blocks autostart unless skipped. HiDPI is a global (registry) setting, not just per player.
- Not perfectly frozen: idle animations and animated textures (blinking signs, floor lights) still move between runs. Fine for before/after shots, worth knowing when diffing.

**HiDPI default**: on for macOS for new installs and new players (WINDOW_DEFAULT_HIDPI). Existing profiles keep their setting.

**Mipmaps + anisotropic**: true-colour textures (16-bit MATs, HD jkgm materials) get a full mip chain and up to 16x anisotropic when texture filtering is on. Filtering off keeps the original crisp look. JK1's own textures are all 8-bit, so there's nothing to see until HD textures load in Stage 3. Couldn't test with the JKR 3.3 pack yet: its installer isn't Inno Setup, so innoextract can't open it.

**Colour grading**
- Off by default (r_enableGrade). When on, the scene composites into a half-float buffer, then one pass applies exposure, a soft highlight roll-off above 0.8 (so bloom eases into white instead of clipping) and a 3D LUT, before the HUD is drawn. The HUD stays ungraded.
- LUTs are standard .cube files (Resolve, After Effects), 3D only. Default path grade/default.cube, relative to the data folder; run.sh links the repo's grade/ folder in. The file is re-checked twice a second and reloaded on change.
- Verified: identity LUT matches the ungraded image (differences only where things animate). Teal test LUT loads and grades as expected. Before/after: logs/captures/compare-teal.png.
- Workflow for real grades: grab an ungraded frame (F12 in game, or a capture with r_enableGrade=0), grade it in Resolve on a Rec.709 timeline, export a 33-point .cube to grade/default.cube.

## 2026-11-11 - North star 2 (art direction)

A second AI reimagining of the same spawn room, same enemy pose as our capture view. File: docs/screenshots/northstar2-01narshadda.webp. Darker and grimier than north star 1: lived-in industrial rather than clean sci-fi. New ingredients beyond north star 1:

| Ingredient | Needs | Stage |
|---|---|---|
| Wet, glossy grime on every surface, sharp highlights | Roughness maps with low roughness plus per-pixel specular. Wetness is mostly a material choice | 2 + 3 |
| Light shafts from the skylight, haze in the air | Screen-space god rays (radial blur from bright sources) plus light distance haze. Fairly cheap post effects | 2 |
| Lens flare streak across the skylight | Anamorphic streak from the bloom buffer. Cheap, but easy to overdo | 2 |
| Darker, desaturated, warm-brown grade with dense blacks | A LUT, plus a lower exposure. Already possible with the grading pass | 2 (done) |
| Detailed corpse and enemy models | New models | 4 |

Open question for Dom: north star 1 (clean, teal, readable) or north star 2 (grimy, wet, dark, atmospheric), or a blend. Affects the default grade, how strong the specular is, and whether haze and god rays are worth building.

**Effect costs (1280x960 Retina window, Apple Silicon, vsync off, 900 frames each)**

| Setting | avg fps | avg ms | p99 ms |
|---|---|---|---|
| Baseline (all off) | 208 / 200 (two runs) | 4.8 / 5.0 | 8.9 |
| Texture filtering | 207 | 4.8 | 8.8 |
| Bloom | 182 | 5.5 | 9.1 |
| SSAO | 177 | 5.6 | 8.8 |
| SSAA 1.5x | 145 | 6.9 | 12.8 |
| SSAA 2x | 208 | 4.8 | 9.1 |
| Grade (LUT + roll-off) | 224 | 4.5 | 8.3 |
| All on (bloom, SSAO, grade, filtering, SSAA 1.5x) | 131 | 7.6 | 9.4 |

- Honest read: everything is cheap at this size. Even all on stays above 130 fps, and p99 stays under 10 ms. Individual costs are mostly inside run-to-run noise: frame times jump between about 4.2 and 8.2 ms as the GPU changes clock states, and SSAA 2x coming out "free" while 1.5x looks slow is that noise, not a real result.
- Good enough to decide: no need for MSAA, and nothing here is too expensive to leave on. Proper per-effect numbers need GPU timer queries and a fullscreen native-resolution run, which is about 5x the pixels. Worth doing once per-pixel lighting adds real load.
- Contact sheet: docs/screenshots/stage2-effects-base-bloom-ssao-all.png (top: base, bloom; bottom: SSAO, all on with the teal test grade).

**Capture mode, final form**: borderless window parked at -30000,-30000, background app (no Dock icon, no focus), never grabs or warps the mouse (logged as mousegrab=0), mouse input ignored, camera re-warped with the head levelled before timing. Hiding the window outright doesn't work on macOS: a hidden window has no drawable and everything renders black.

## 2026-11-11 - Art direction chosen: north star 2 (grimy)

Dom picked north star 2: dark, wet, grimy, atmospheric. What that sets:
- Default grade: darker, desaturated, warm-brown midtones, dense blacks (grade/grimy-test.cube is the starter until Dom grades one in Resolve).
- Materials (Stage 3): low-roughness, wet-looking grime, so roughness/specular maps matter as much as colour.
- Per-pixel lighting must support strong, sharp specular highlights.
- Haze and light shafts from bright sources (skylights, windows) are worth building. Lens streaks: maybe, subtly.
- Grimy grade v2: the first version crushed the low end on top of an already dark game (average brightness 0.055 vs 0.158 ungraded) and Dom couldn't see anything. v2 keeps only 30% of the toe crush and desaturates to 0.7 instead of 0.6: average 0.135, moody but readable. Lesson: the darkness in north star 2 comes from lighting contrast (pools of light against dark), not from crushing the whole image. docs/screenshots/stage2-grimy-grade-test.png now shows original | v1 | v2.

## 2026-11-11 - Stage 2: per-pixel lighting, phase 1

Done, off by default (`r_perPixelLighting 1` in the in-game console to try it; backtick opens the console). Plan: docs/stage2-lighting-plan.md.

**How it works**
- Depth: the render cache already stores 1/(32 x view depth) in each GPU vertex (`D3DVERTEX.nx`). It's passed to the shader as `v_invz` with `noperspective` interpolation (1/depth is linear in screen space), which gives exact camera-space depth per pixel. No change to the CPU vertex pipeline was needed. (The vertex `z` turned out not to be usable: with `rdCache_dword_865258 == 16` it's 1/(depth x farPlane), not a 0-1 depth.)
- Position: inverts `rdCamera_PerspProject` (x = halfW + X*f/Y, y = halfH - Z*f/Y) using `gl_FragCoord`, canvas size and focal length. Normal: flat face normal from screen-space derivatives of that position.
- Lights: every world draw uploads the camera's light list (up to 32), transformed to camera space with `rdCamera.orient`. Same linear falloff as the original (intensity - distance x attenuationMax, cut at maxRadius). Diffuse is slightly wrapped, because the original applied dynamic light to level geometry with no angle term at all.
- Highlights: Blinn-Phong, shininess 8 to 128 from `r_wetness` (default 0.6), strength `r_specular` (default 1.0). None on see-through, additive or fullbright faces. Highlights also feed the bloom buffer, so wet glints glow.
- No double lighting: with per-pixel on, `sithRender_BuildDynamicLights` leaves the per-vertex dynamic term at zero and `rdModel3` skips gathering camera lights. Baked static light is untouched.
- Important correction to the plan: on the GL path, lighting isn't applied through the 8-bit light tables; it arrives as the per-vertex colour (`f_color`). The light tables only feed the glow buffer. So per-pixel light adds to that colour.

**Verification (silent captures, spawn room)**
- Test light: capture-only `OPENJKDF2_CAPTURE_LIGHT="x y z intensity radius"` injects a fixed dynamic light into the normal light list, so both paths light the same thing.
- With the test light: the per-vertex original barely shows it (spread thin across big faces). Per-pixel gives a clear pool on the far wall and a wet glint on the ceiling ring. docs/screenshots/stage2-perpixel-light-before-after.png.
- Brightness match: whole-frame average 0.174 per-vertex vs 0.181 per-pixel (+4%). With no test light, models in the room (the body, the gun) come out 3-5% brighter per-pixel. The level has a dynamic light here, now applied with a different shape. Acceptable.
- Frame rate: no measurable cost at 1280x960; run-to-run noise (135-173 fps) is bigger than any difference.

**Known limits / next**
- Flat derivative normals: correct on JK's flat level faces, faceted on models. Fine for now; Stage 4 models can bring real normals.
- Light colour is white for JK1. MotS coloured lights plug into the colour uniform later.
- Needs a play session from Dom (blaster fights, sabers, explosions) before it's switched on by default.
- Phase 2 (highlights from skylights and glowing surfaces) is what makes the static scene look wet. Today's highlights only come from dynamic lights.

## 2026-11-11 - Capture views moved to later levels

Dom asked for screenshots from later in the game. Standard set from now on (`scripts/capture_set.sh NAME [settings]`, silent, one contact sheet per run), each at level start:
- 12escape: dark hangar, shuttle, glowing red floor strips and white wall strips
- 17asarris: outdoors under a stormy sky
- 20aboc: Boc with his saber lit (a live dynamic light). Boc still moves between runs (his cog drives him even with AI frozen), so this one isn't pixel-identical.

Dom also supplied AI reimaginings of these exact views (plus 07yun, 10cargo, 14tower). Common to all of them: wet, reflective floors that mirror light strips, sky and objects; coloured light from sources (Boc's saber throws a pink pool); haze; moonlit sky light.

## 2026-11-11 - Stage 2: glow lights (phase 2), experimental, off by default

`src/Engine/sithGlowLights.c`: at level load, finds glowing level surfaces (texels that stay bright at the darkest light level of the world's light table; the dark end is detected from the data: level 0 in JK1) and places one light per glowing surface, coloured by those texels. Each frame the nearest 24 in visible sectors go to the shader as highlight-mostly lights. `r_glowLights` (needs `r_perPixelLighting`). `OPENJKDF2_GLOW_DEBUG=1` prints what's gathered.
- 12escape: 26 glowing palette colours, 319 glow lights from 4335 surfaces.
- First pass did nothing visible (0.4% change): strength was tied to how much of the texture glows, so thin strips on big floor textures clamped to the minimum, and lights sat flush on their own surface so the floor around a strip got no light. Fixed by fixed strength (0.5 to 1.0) and a 0.12 offset off the surface.
- Second pass: visible, but as soft pinkish blobs on the walls next to the light strips (docs/screenshots/stage2-glowlights-hangar-test.png). Doesn't read as wet, and still no glints on the floor.
- Conclusion: the wet look in every goal image is reflections, not point-light highlights. Floors mirror the strips, the shuttle and the sky. The technique for that is screen-space reflections. Glow lights stay in the engine, off by default; their positions are still useful as sources for haze and light shafts.

**Next candidates**
- Screen-space reflections on glossy surfaces (the wet floors). The shader already rebuilds camera-space position and normal per pixel, so these can go into the existing G-buffer targets for a post pass.
- Coloured light for sabers (and other coloured dynamic lights): currently white.
- Haze and light shafts (phase 3).

## 2026-11-11 - Coloured saber light, update check off

**Saber light colour (needs r_perPixelLighting)**
- The original only lights the player's saber (things flagged EMITLIGHT). Boc's sabers emit nothing in the game data, so the pink pool in the goal images needed an addition: with per-pixel lighting on, every AI actor with a lit saber (JKFLAG_SABERON, a saber polyline) casts a light in its blade's colour. Off = original behaviour.
- Position: AI wielders don't keep `saberBladePos` up to date, so the light sits at the wielder's position. The pool lands on the floor around them, which is what the goal images show.
- Colour: average of the blade material's clearly saturated texels (a blade is a white core with coloured edges; a plain average comes out white). The player's custom saberrgb colour wins when enabled. Colours live in a side table beside sithRender_aThingLights, not in rdLight.color, which MotS lighting uses.
- Result: Boc throws a pink pool on the floor (docs/screenshots/stage2-saber-light-colour.png). The player's saber is now properly green.
- Debug: OPENJKDF2_PPL_DEBUG=1 logs the light list every 120 frames, actors seen by the gather, and saber colour lookup failures.

**Update check off by default**: the engine checked GitHub for upstream releases on every launch (Little Snitch flagged it each time, as every rebuild changes the checksum). This fork shouldn't offer upstream builds anyway. `net_disableUpdates` now defaults to 1 and is set in the local saved settings.

## 2026-11-11 - Screen-space reflections

`r_reflections 1` (needs `r_perPixelLighting 1`; strength `r_reflectionStrength`, default 1; amount follows `r_wetness`). Off by default until playtested.

**How it works**
- The world shader writes a fifth render target (`tex4`, RGBA16F): octahedral camera-space normal, depth (negative = surface doesn't reflect), alpha 1 on solid surfaces. See-through faces write all zeros with alpha 0, so the blend modes leave the buffer untouched.
- A post pass (`ssr_f.glsl`) runs after the scene is composited and before bloom. Per reflective pixel it rebuilds the position, marches the reflection ray in camera space (48 growing steps, then a 6-step binary refine against the stored depth), and adds the scene colour where it hits. Floors (normal close to world up) reflect most, walls 20%, with Fresnel boost at grazing angles and a fade at screen edges.
- Debug view: a negative `r_reflectionStrength` colours pixels instead: green = hit, red = reflective but missed, blue = not reflective, cyan = amount ~0.

**Bugs found on the way (worth remembering)**
- Shaders are compiled into the binary at build time (embedded resources). Copying an edited .glsl into the app bundle does nothing; rebuild.
- Solid surfaces draw with blend mode `D3DBLEND_ONE`; only flags 0x600 (`SRCALPHA`/`INVSRCALPHA`) are see-through. Treating `ONE` as additive silently disabled reflection data, and the wet highlights, on every solid surface.
- "Vertex light at full brightness" is not a test for light sources: brightly lit floors are at full light too. Removed from both highlights and reflections.
- Capture runs now set every remaster lighting setting explicitly; a leftover `r_glowLights` from an earlier run had leaked into a "reflections off" capture.

**Result** (docs/screenshots/stage2-reflections-off-on.png, top off, bottom on): the hangar floor faintly mirrors the shuttle and wall strips; the Sarris rooftop reflects the figures in the wet stone. Subtle at default wetness 0.6, which suits a first pass. No measurable cost at 1280x960.

**Limits**: only what's on screen can reflect (screen-space). Reflections of the sky and off-screen lights need environment probes later. The north star images go much further (glossy material maps, haze, stronger contrast), which is Stage 3 materials plus phase 3 atmosphere.

Reference images added: northstar-later-levels-a/b (the later-level views reimagined), northstar-dream-saber-room and -2 (the saber room as a long-term mood target: saber-coloured pool, haze, red rim light).

## 2026-11-11 - Stage 2 phase 3: haze and light shafts

Both off by default, both need `r_perPixelLighting 1` (they read the depth target the world pass writes; it's now written whenever reflections, haze or shafts are on).

**Haze** (`r_haze`, `r_hazeDensity` default 0.08 per world unit, `r_hazeStrength`): fog = 1 - exp(-density x depth), capped at 0.75, alpha-blended over the scene after reflections and before bloom. Its colour comes from the scene blurred twice (1/4 then 1/16 resolution) plus a small dark base, so haze glows with nearby light (pink near a saber, red near red strips) instead of flat grey. Where nothing was drawn it counts as 40 units away.

**Light shafts** (`r_lightShafts`, `r_shaftStrength`): screen-space light scattering towards up to 4 glow lights (phase 2 positions): in front of the camera, near the screen, ranked by intensity over distance. Each pixel samples 32 steps towards each light with decay 0.95, accumulating the glow buffer plus a bright-pass of the scene (luminance above 0.7, so white strips and sky count), fading with screen distance from the light. A per-pixel jittered start removes 32-step banding.
- First version was nearly invisible (2% change at 4x strength) and banded: the glow buffer alone is mostly dark. The bright-pass and jitter fixed both.

**Result** (docs/screenshots/stage2-haze-shafts-off-on.png, left off, right on): hangar gets a hazy glow around the shuttle and soft light spilling from the wall strips; the Sarris rooftop's sky and far building sit back in hazy air. Subtle, which suits defaults. No measurable frame cost at 1280x960. Note: the two Sarris shots aren't framed identically (that level's start view shifted between runs).

**Not yet**: shafts don't check occlusion (depth target is bound but unused), and there's no sky-sourced shaft (the Sarris storm or a skylight) since the sky isn't a glow light. Both are natural next steps if the look calls for stronger rays.

## 2026-11-11 - One-switch remaster preset

Console command `remaster 1` turns on the whole Stage 2 look with tuned values; `remaster 0` returns to the original game; `remaster` on its own reports what's on. It sets the individual cvars (so anything can still be fine-tuned afterwards) and saves the player profile. Capture runs accept `remaster=1`.

Preset values (in `jkPlayer_aRemasterPreset`, jkPlayer.c): per-pixel lighting on (specular 1, wetness 0.6), reflections on (strength 1), haze on (density 0.08, strength 1), light shafts on (strength 1), grade on with grade/default.cube (the grimy starter), bloom on, SSAO on. Glow lights stay off (experimental). `remaster 0` switches those features off; strengths and the LUT path are left at their defaults.

Result: docs/screenshots/stage2-remaster-preset-off-on.png (top original, bottom preset). Frame rate the same either way at 1280x960 (~147 fps in that run). The 1997 textures are now the most obvious gap; Boc's saber pools may be a touch hot and are the first thing to judge in a playtest.

## 2026-11-11 - Stage 3 start: HD textures

**OpenJKDF2 already has an HD texture loader (jkgm, from JKGFXMOD).** Packs live in `<game data>/jkgm/materials/<pack>/metadata.json` plus PNGs. Each entry has `albedo_map` (colour), optional `emissive_map` (glow), optional `displacement_map` (parallax), tint factors, and says what it replaces either by name (`"replaces": [{"name": "mat/x.mat", "cel": 0}]`) or by `replaces_signatures` (MD5 of the original texture's pixels converted to 16-bit, plus width and height). No normal or roughness maps; those would be our addition later. Loaded textures now get mipmaps and anisotropic filtering (Stage 2 work).

**Extraction tool: `tools/mat_extract.py`.** Reads Res2.gob, Res1hi.gob and JK1.GOB directly (later ones override, like the engine) and writes every cel of every MAT to `hd/extracted/<mat>.cel<N>.png` at full resolution, with `manifest.json`. 1934 MATs, 2155 PNGs, 0 errors, 8 seconds. 8-bit textures use a colormap palette (default `dflt.cmp`; `--cmp` for others; magenta texels are palette entries only meaningful in other levels' colormaps). Pure Python, no dependencies. MAT layout: 76-byte header (magic, revision, type, texinfo count, texture count, 14-word format), 24-byte texinfo records (+16 if bit 8 set), then per texture a 24-byte header (width, height, alpha, 2 unknown, mips) and all mip levels.

**Jedi Knight Remastered 3.3 pack.** Its installer isn't Inno Setup; 7-Zip (`brew install sevenzip`, `7zz x -t#`) splits it into 1391 raw chunks: bzip2 streams, plus zlib streams behind a 0x01 marker byte. Inside: 1055 PNGs, four jkgm metadata files (the main "Jedi Knight Neural Upscale Pack" with 2010 entries, plus jkgfxext1, saber19, projectile19), and Windows OpenJKDF2 binaries. The PNGs have no names (the file table is encoded somewhere not yet found), and the installer carries fewer images than the metadata lists (1055 vs 2414).
- `tools/jkgm_rebuild.py` matches unnamed PNGs to metadata entries by comparing 16x16 thumbnails with the original texture each entry replaces (same aspect ratio, each PNG used once). Glow maps only go with an entry whose colour map matched. Entries without a confident match are dropped from the written metadata, so those textures keep their originals.
- Calibration by eye: error < 0.02 is reliably right; around 0.045 about half are wrong. Cut-off 0.03. Result: 555 entries (607 images, 230 MB) in `hd/jkgm/materials/jk_neural_upscale_pack`, 2 in jkgfxext1.
- `scripts/build_hd_pack.sh <installer.exe>` redoes the whole thing. `scripts/run.sh` links `hd/jkgm` into the game data; captures use it unless `CAPTURE_HD=0`.

**Result** (docs/screenshots/stage3-hd-pack-off-on.png; top originals, bottom HD; both with `remaster=1` and texture filtering on): the Sarris building panels and Boc's rock wall get real HD detail. The hangar barely changes (few of its textures matched). No load errors, no frame cost.

**Open questions**
- Where the other ~1360 images are. Possibly in JKR 1.0/2.0.1 (in the Trash, recoverable) or a file table I haven't decoded. Worth checking before upscaling those textures ourselves.
- The upscale pack is ~2020-era neural upscaling: good detail, but colour only. The grimy wet look needs roughness (and ideally normal) maps, which neither the pack nor the loader has yet.

## 2026-11-11 - Stage 3: more of the pack, palettes, and the CD

**Sources.** Remastered 2.0.1 adds 1462 PNGs (JKR 1.0 is byte-identical to 2.0.1). With 3.3 that's 1838 unique images for ~2400 pack slots, so ~600 textures aren't in any installer. Same-name packs from different installers are merged.

**Matching, second round**
- A palette-independent structure pass (brightness-pattern correlation plus a brightness-difference penalty, cut-off 0.12) placed ~190 more, and the colour pass now also requires the brightness pattern to correlate (plain colour distance let any two dark textures "match").
- But it exposed the real problem: **level palettes.** Each level colours textures through its own colormap (21 in JK1), so one MAT can be lit city windows in one level and dark wall panels in another. The engine checks MAT names before hashes, and a name match applies one image in every level: the hangar's red floor strips turned yellow, its walls became city windows, and Boc's wall blew out orange.
- Hash-only with the pack's own signatures fixed that but dropped almost everything (the engine's hashes rarely equal the pack's recorded ones).
- **`tools/jkgm_signatures.py`**: for each entry, renders the original under every level palette, keeps the palettes that reproduce the HD image, and writes the engine's own hash for each (MD5 over width, height and pixels converted to 16-bit through the palette, 565 for alpha textures, 1555 otherwise, as jkgm_get_tex_hash does). Names are dropped. 950 entries, 2197 signatures.
- Result: palette-correct and safe (hangar untouched, nothing wrong anywhere in the capture set), but few textures apply in these three views; the Sarris building's HD panels that showed with name matching don't appear. **Next step:** confirm my hashes equal the engine's (add a debug print of jkgm_get_tex_hash for textures in view) before trusting coverage numbers.
- `scripts/build_hd_pack.sh` now takes several installers and runs rebuild then signatures.

**Original CD-ROM (Dom's boxed copy).** Two disc rips (data + CD audio tracks, cue sheets) and box/manual scans. Disc 1's data track (MODE1/2352) converts to ISO by keeping bytes 16..2064 of each sector. Res2.gob and Res1hi.gob are byte-identical to GOG's; JK1.GOB and JK.EXE differ (GOG ships the 1.01 patch). So the extracted textures are the genuine originals. The CD audio is the original soundtrack, lossless; OpenJKDF2 reads CD numbering (MUSIC/1/TrackN, MUSIC/2/TrackN), so a higher-quality soundtrack encode is possible later.

## 2026-11-11 - Known issue: everything is equally shiny (Dom's note)

Rock gets the same gloss as metal: `r_wetness` is one global value, because the engine has no idea what a surface is made of. Rocks aren't shiny like this even when wet. Proper fix: per-texture roughness maps. Texture God (Dom's pipeline) outputs roughness/ORM per texture, so the plan is jkgm loader + shader support for a roughness map (and later normal maps), with a sensible default (fairly rough) for textures without one. Until then, a lower global wetness is the stopgap.

## 2026-11-11 - Engine fix: HD texture hashes now use the level's palette

**Root cause of the low HD coverage.** OpenJKDF2 hashes each texture (for HD pack signatures) while a level loads, using `worldpal_data`. That buffer is only refreshed when a frame is drawn, and the loading bar keeps overwriting it with UI palettes, so hashes were computed with a stale palette and almost never matched. Shared textures first loaded by the menu world (static.jkl, which has no colormap) were hashed against the buffer's initial contents: all white (0xFF). Proven with a debug log (`OPENJKDF2_JKGM_DEBUG=1`: name, cel, alpha, size, hash, match type per texture) compared against `tools/jkgm_signatures.py`.

**Fix** (jkgm.cpp/.h, sithWorld.c): the HD loader gets its own hash palette (`jkgm_set_hash_palette`). Before a level's text is parsed, `sithWorld_SetHashPaletteFromLevel` reads the level file, finds the first `world colormaps` entry (the georesource section comes after materials, so it has to be found up front), loads that colormap and hands it over. Levels without one (the menu world) use dflt.cmp. Falls back to the old behaviour if nothing is set.

**Result.** Sarris view: my tool reproduces the engine hash for 292/292 textures (was 103), and 61 textures load HD replacements (was 0). Boc's room: 84 HD textures. Hangar and Sarris still show no wrong textures. docs/screenshots/stage3-hd-hashfix-off-on.png (the Boc pair isn't comparable: the boss script advanced to a different framing with HD on).

**Performance problem found.** Boc's room with HD textures plus the full remaster look: ~33-40 fps at 1280x960 (vs 112 with HD but no remaster, ~120 with remaster but no HD). Bisect, one effect off at a time: bloom off 61, per-pixel lighting off 53, haze off 47, reflections off 46, SSAO off 42, shafts off 40. Cumulative, not one culprit: heavier main pass with HD (more texture bandwidth, 16x anisotropic) plus every full-screen pass. Next: half-res bloom first level and reflections, lower anisotropy, GPU profile in Xcode, then re-measure at full-screen Retina (about 5x these pixels).

## 2026-11-11 - Performance pass 1 (HD textures + full remaster look)

Changes, none of which change the look (checked in the hangar; Sarris differs only by its unstable start camera):
- Bloom's first blur at half resolution (was full: the blur shader takes 49 samples per pixel). Radius halved to match.
- Scene colour texture capped at 2 mip levels. The haze pass rebuilds its mips every frame, and the default meant a full chain of the whole scene each time.
- Haze blurs use 8 directions x 2 rings (17 samples, was 49): haze colour is very soft anyway.
- Light shafts: 16 steps (was 32) with stronger per-step decay to cover the same distance, and lights too far from a pixel to contribute are skipped. This was the heaviest pass: up to 4 lights x 32 steps x 2 texture reads per pixel.
- Reflections: 32 marching steps with faster growth (was 48) and a 4-step refine (was 6).
- `r_anisotropy` (default 8, range 1-16) caps anisotropic filtering, which was 16x.

**Not measured yet.** During this work a Texture God FLUX job was running on the GPU (another session), so timings were meaningless (the hangar read 27-31 fps against 175 earlier with the same settings). Re-measure the Boc room, hangar and Sarris with the GPU idle before deciding on pass 2 (half-res reflections, GPU profile in Xcode, full-screen Retina numbers). Rule for later: don't benchmark while Texture God is running.

## 2026-11-11 - Reflection fixes from Dom's playtest screenshots

Dom: reflections in the hangar smeared diagonally off the wall light strips ("surely they should go straight down"), and rock reflected like a mirror.
- **Streaks:** an SSR artifact. A ray skimming past a thin light strip counted as a hit from behind, and every floor pixel along that line took the same strip end. Fixed: tighter depth tolerance (max(0.01, step) instead of max(0.02, 2x step)), only surfaces facing the ray count as hits (dot(hit normal, ray) < -0.05), and long rays fade out.
- **Mirror rock:** reflections were perfectly sharp on everything. Now glossy: the shader mixes in a blurred copy of the scene (the same 1/4-res blur the haze uses, now built once when reflections or haze are on) by `r_reflectionRoughness` (default 0.5; walls and slopes +0.3; longer rays blurrier), and rough surfaces reflect a bit less. Reads as a wet sheen, not a mirror.
- Preset wetness lowered to 0.4 (was 0.6), since one gloss value still applies to every surface. Per-texture roughness (from Texture God) is the real fix.
- Before/after: docs/screenshots/stage2-reflection-streak-fix.png (hangar), stage2-reflection-glossy-rock.png (Sarris; framing differs between runs).

## 2026-11-11 - Material maps: roughness, metalness, AO, normals

**Pack format extension** (optional, backwards compatible): `orm_map` (glTF convention, R = ambient occlusion, G = roughness, B = metalness) and `normal_map` (tangent-space, OpenGL +Y). Texture God outputs exactly these.

**Engine**
- jkgm loader: parses both, decodes and uploads them with mips and anisotropic filtering (always smooth-filtered) via `jkgm_load_extra_map`. New surface fields `orm_texture_id`, `normal_texture_id`; reset, freed and refreshed wherever the displacement map is.
- Packs now load in alphabetical order and later ones win where they overlap, so `texturegod` overrides the community `jk_neural_upscale_pack`.
- Renderer binds ORM on texture unit 5 and normal on unit 6 per surface, with `u_hasOrm` / `u_hasNormal`. A sixth render target (`tex5`, RGBA8: roughness, metalness) carries material to the reflection pass.
- Shader: roughness sets the highlight exponent (2/r^4 - 2) and strength ((1 - r)^2); metal tints highlights with the surface colour and cuts diffuse; AO darkens lighting; the normal map bends the face normal through a tangent frame built from screen derivatives of position and UV (no tangents in JK's vertex data). Surfaces without maps default to roughness 0.75, non-metal, no AO, so rock and plaster stop reading as polished. `r_wetness` now smooths the whole world on top of the material (roughness x (1 - 0.6 x wetness)) instead of being the only gloss control.
- Reflections take each pixel's roughness from the material target: smooth surfaces reflect, rough ones barely, floors still favoured.

**Importer: `tools/texturegod_import.py <Texture God run>`**. Reads the run's manifest (keyed `<mat>.cel<N>.png`), imports albedo/ORM/normal/emissive for every texture that passed QC into `hd/jkgm/materials/texturegod`, then runs `jkgm_signatures.py` for palette-correct engine hashes.

**Test** with Dom's fast run (`out/jk_fast`, PBRify only): 30 imported, 29 matched a palette (66 signatures). Level 1 spawn view: 10 Texture God textures confirmed loading via `OPENJKDF2_JKGM_DEBUG`. The visible difference is small (2.8%), as expected from the colour-locked fast pass (docs/screenshots/stage3-texturegod-fast-zoom.png). Defaults on everything else: hangar floor reflects a little less, Sarris rock highlight broader and dimmer (docs/screenshots/stage3-material-defaults.png). Frame rate unaffected (hangar 152, Sarris 164 fps, GPU idle).

**Unverified**: normal-map handedness (JK's V direction vs the PNG's) can't be judged on the fast pass; check on the first full Texture God run, where bumps should light from the correct side. If inverted, flip the green channel in the shader.

## 2026-11-11 - Stage 5: HD cutscenes

**Originals.** 25 Smacker files in `Resource/VIDEO` (GOG copy), all 640x300, 15.0015 fps (66,660 us per frame), 22 kHz stereo, 32.8 minutes in total. Each SMK also carries a data track with subtitle indices per frame, which the engine draws in the bar under the picture.

**Extraction: `scripts/extract_cutscenes.sh`** writes `hd/video_src/<NAME>.mov`: ProRes 422 HQ, 10-bit, native size and rate, PCM audio, converted to Rec.709 and tagged so grading apps read it right. 3.5 GB, about 20 s for all. Checked against a direct decode: identical apart from 4:2:2 chroma on hard edges.

**Playback design.** The SMK still plays as before and stays the master clock, the audio and the subtitle source. If `hdvideo/<NAME>.mov|mp4|m4v` exists in the game folder (run.sh links it to `hd/video`), its picture replaces the SMK's. The HD frame is chosen by time: SMK frame index x 66.66 ms, plus wall-clock time since that frame (capped at one frame), so higher frame rates play smoothly. So:
- resolution, frame rate and codec are free (H.264, HEVC, ProRes; anything AVFoundation reads);
- the HD file must keep the original's length. Interpolate to 23.976 fps, don't conform/retime;
- aspect: always drawn into the original picture area. If the HD file's shape differs (Topaz fits 640x300 into 1920x1080 by adding 90 px bars top and bottom), the centre is cropped back to 2.13:1, so the bars vanish. Verified with a letterboxed 1080p test file: picture lands exactly on the original area;
- audio still comes from the SMK. An HD audio track is ignored for now (could be added if the audio gets remastered);
- `r_hdCutscenes 0` turns it off for A/B.

Decoding is AVFoundation (`src/Platform/macOS/jkCutsceneHD_avf.m`): hardware HEVC/H.264/ProRes, no new dependencies, BGRA frames uploaded to one GL texture (with mips) and drawn with the UI shader in place of the SMK picture in `std3D_DrawMenu`. macOS only; other platforms compile it out and play the originals.

Rejected: FFmpeg libraries (big dependency, licensing, nothing gained on a Mac); replacing the SMK entirely (would lose subtitles and the existing audio sync).

**Test**: the capture tool can now shoot cutscenes (`CAPTURE_VIDEO='./Resource/VIDEO/03-04A.SMK'`, plus `CAPTURE_HDVIDEO=<folder>`); the engine's capture timer now also runs during cutscene frames. A 1920x900 HEVC 23.976 fps test file (black and white with a red box, `hd/video_test`) replaced 03-04A in place, with frame rate unchanged (63 fps menu-capped either way). docs/screenshots/stage5-hd-cutscene-test.png.

Not yet checked: playing a full cutscene with sound end to end in a real session, and pausing (the HD frame holds; resumes with the SMK).

**Importing renders: `python3 tools/import_cutscenes.py [folder]`** (default hd/video_src). Finds renders named `<NAME>_<anything>.mp4|mov|m4v` (Topaz writes e.g. `01-02A_chf3_prob4.mp4` next to its source), skips ones still rendering (Topaz temp names `NAME_<digits>.mp4`, or modified in the last 30 s), checks each opens and matches the original's length within 0.5 s, then hard-links the newest into `hd/video/<NAME>.<ext>`. Re-run it any time; it replaces older imports.

## 2026-11-11 - Stage 4 research: Blender tools and model limits

**Blender add-on: use smlu/blender-sith** (github.com/smlu/blender-sith, GPL-3.0, actively maintained, last commit 2026-11-05). Imports and exports 3DO 2.1-2.3, KEY animations (with a JKDF2 limits check on export), MAT textures incl. colormaps, per-face flags and light modes. Covers JK and MotS. Needs **Blender 5.0+**; Dom has 4.5 LTS, so 5.x has to be installed alongside. No need to write our own.

**How JK models work.** Kyle (ky.3do) is 16 rigid parts on an 18-node hierarchy, with 4 detail levels; full detail is just 202 vertices / 241 faces. Stormtrooper (st.3do) is the same layout, 195 / 208. KEY files animate the nodes (rotate/move whole parts); there is **no skinning**, so a new model has to be built as separate rigid parts (head, upper arm, forearm...) matching the original hierarchy, or the existing animations won't drive it. Joints will show unless the parts overlap or are designed for it, as in the original.

**Engine limits a detailed model will hit** (rdModel3 loader / renderer):

| Limit | Value | What happens |
|---|---|---|
| Vertices per mesh (part) | 512 | Loader rejects the model. Also the size of the shared transform buffer `aView[512]`, so raising one means raising both |
| Faces per mesh | 512 | Loader rejects |
| UVs per mesh | 768 | Loader rejects |
| Vertices per face | 24 (clipper buffers are 32) | Loader rejects; triangles/quads are fine |
| Hierarchy nodes | 64 (rdPuppet) | Kyle uses 18, so room to add nodes |
| Mesh / node names | 32 chars | Same as the add-on's KEY export check |
| Render cache | 1024 faces per flush | Not a limit: flushes and continues, costs draw calls |

So a modern Kyle (say 10-20k triangles over 16 parts, 600-1250 per part) needs the per-mesh limits raised to a few thousand. That's a small change (loader checks plus the `aView` buffer), to do when the first new model exists to test it with. HD textures for models already work through the Stage 3 loader (models use MATs like walls).

## 2026-11-11 - Stage 4: Blender round trip works

- **Add-on build**: blender-sith at commit 01ff4bd (2026-11-05), built with its own `scripts/make_addon.py` to `USEFUL STUFF/blender-sith-01ff4bd/sith.zip` (outside the repo: GPL third-party code). Newer than the Feb release (rc4) and has the KEY export fixes.
- **Extract**: `python3 tools/gob_extract.py hd/models_src ky.3do st.3do 'ky*.key' 'st*.key' --with-mats` pulls models, animations, every MAT they use and dflt.cmp into hd/models_src (gitignored), in the GOB's folder layout so the add-on finds the textures.
- **Round trip, headless** (Blender 5.3 in background mode, throwaway profile): Kyle and the stormtrooper import with all 16 parts, 202/195 vertices, 241/208 faces and their textures; kyrun0.key and strun.key import (192/126 frames, 15 fps) and export.
  - 3DO export matches the original rest pose to float precision. Differences: only the top detail level is exported (1 geoset instead of 4, fine for the engine), meshes are renumbered, and mesh pivots are folded into the vertices (same result on screen).
  - KEY export matches value for value, plus one extra end key; frame numbers are written as decimals, which the engine reads with `%f`.
  - **Export the model in rest pose**: exporting after loading an animation saves the current pose as the rest pose.
- **In game**: loose files in the game folder override the GOBs (`3do/ky.3do` next to `Episode/`), so a test needs no GOB packing. The round-tripped Kyle loaded and rendered identically in a third-person capture (docs/screenshots/stage4-blender-roundtrip-kyle.png). Captures gained `CAPTURE_CAMERA=1` for third person.
- **Not installed into Dom's Blender automatically**: 5.3 had never been launched, and creating its settings folder headless would stop Blender offering to import the 4.5 settings on first launch.

**Frame rate (Dom, after a test batch):** frame interpolation to 23.976 looked janky on this footage, so HD cutscenes keep the original 15 fps and are just upscaled (Topaz, 2x to 1280x600). The engine supports either; the import tool doesn't care.

## 2026-11-11 - Stage 4: skinning in the engine

Dom approved adding skinning so modern rigged characters (bought, or from Jedi Outcast / Jedi Academy) can be used whole instead of chopped into rigid parts.

**Format: `<model>.skn` next to the `.3do`** (e.g. `3do/ky.skn`), text:
```
SKIN 1
MESH <geoset> <mesh> <numVertices>
<vertex>: <count> <node> <weight> [<node> <weight> ...]
```
The .3do stays a normal 3DO 2.1 file (a skinned mesh is just a mesh on a hierarchy node, vertices in that node's space at the rest pose), so old tools and engines still open it as a static mesh. Up to 4 influences per vertex, normalised on load. Meshes not listed stay rigid, so rigid and skinned parts can mix.

**Engine** (rdModel3.c): on load, the .skn is read if present. At draw time a skinned mesh is bent before the normal mesh code runs: for each node j, K_j = inverse(current mesh node) x current node j x inverse(rest node j) x rest mesh node, using the same joint matrices the KEY animations produce and the same accumulate maths (pivots included) for the rest pose. Positions, vertex normals and face normals are swapped for bent copies during the draw and restored afterwards, so lighting, per-pixel shading, reflections, HD textures and material maps all work unchanged. Every existing KEY animation drives skinned meshes with no changes.

**Limits raised** for detailed models: 8192 vertices, 16384 UVs and 8192 faces per mesh (were 512/768/512); the shared transform buffer `aView` grows to match (symbols.syms).

**Test**: `tools/make_skinned_test.py` merges Kyle's 16 rigid parts into one mesh on the root node, each vertex weighted 100% to its old node. In game it is pixel-identical to the original (mean difference 0.02/255); the control (same mesh, no .skn) stands frozen in rest pose (difference 6.5/255), so the match is real skinning. docs/screenshots/stage4-skinning-test.png. `tools/jk3do.py` reads/writes .3do and reproduces the engine's rest-pose maths in Python.

## 2026-11-11 - Stage 4: Jedi Academy Kyle in Jedi Knight

Dom's idea: reuse the Jedi Outcast / Academy characters (same Kyle, skinned, about 2,900 triangles, all humans on one `_humanoid` skeleton) instead of modelling from scratch. Dom will look for better rigged models where these fall short.

- **Data**: Academy's GOG installer extracted to `JEDI ACADEMY/gamedata` (innoextract, GameData/base only); characters are in assets1.pk3 (77 under models/players: kyle, stormtrooper, jan, lando, luke, reborn, rodian, gran, weequay, trandoshan, imperial, ...). mrwonko's Jedi Academy Blender add-on v2.1.0 (GPL-2+, `USEFUL STUFF/blender-jediacademy-2.1.0`) imports .glm with weights and the .gla skeleton; works in Blender 5.3.
- **`tools/blender/ja_to_jk.py`** (headless Blender): imports the character with a skin, drops caps, `*` tags and `_off` surfaces, turns it to face JK's +Y, scales it to the JK model's height (Kyle: 6.405 -> 0.1811, x0.0283), then poses each limb so its joints land exactly on the JK skeleton's joints (thighs, calves, feet, upper arms, forearms, hands, neck, head; error 0 after disconnecting connected bones). The KEY files set joint positions, so the mesh is fitted to JK's proportions, not the other way round. JA's 48 used bones fold onto JK's 18 nodes (fingers into hands, face bones into head, spine into hip/torso, twist bones into their limb), up to 4 weights per vertex. Output: one skinned mesh on the root node + .skn. Texture per surface comes from the .skin file (.tga entries fall back to the .jpg on disk).
- **`tools/make_character_textures.py`**: per material, a 128x128 8-bit MAT (image quantised to dflt.cmp, the fallback with HD off) plus the full image in HD pack `hd/jkgm/materials/characters`, name-matched (the engine's key is `3do/mat/<name>.mat`); converts UVs to texels.
- **Result**: Kyle, 2,599 vertices / 2,761 faces / 7 textures, all 7 HD textures matched by name, 163 fps. Captures can now play an animation on the player (`CAPTURE_KEY=kyrun0.key`): the run cycle bends him exactly like the original (docs/screenshots/stage4-academy-kyle.png).
- **Known**: the Academy textures have painted-in highlights, so he reads shiny; a Texture God pass on his 7 textures (roughness maps, repaint) is the planned fix. Not yet checked: every animation (crouch, saber, deaths) and first-person hands.

**Stormtrooper (same day).** The converter now works for any JK skeleton: JA bones map to roles (hip, torso, neck, head, lthigh, ...), matched to the JK node whose name ends with the role (`k_lthigh`, `stlthigh`); a role the model lacks falls back (the trooper has no neck, so neck -> torso, and that joint isn't snapped). `--keep stgun` keeps the JK model's own rigid meshes on chosen nodes: the trooper's rifle is part of st.3do on node `stgun`, so it stays as a rigid part next to the skin, with its original materials. Skin entries `*off` are honoured (Academy's default trooper skin hides the officer pauldron). Result: 2,543 vertices / 2,729 faces, 3 new textures + the original rifle; in game (09fuelstation) he holds the rifle correctly next to an original officer (docs/screenshots/stage4-academy-stormtrooper.png). Both Kyle and the trooper are installed as loose files in gamedata/jk1/3do for Dom's play sessions (delete that folder to go back).

## 2026-11-11 - Stage 4: the cast from Jedi Academy

**Batch: `tools/convert_cast.py`** converts JK's human/humanoid cast in one go (Blender convert, materials, side-by-side render), table in the script. 18 JK models from 8 Academy characters:

| JK model | who | Academy (skin) |
|---|---|---|
| ky | Kyle | kyle |
| st, s2, s3, s4 | stormtroopers (539 placements) | stormtrooper |
| io | Imperial officer | imperial (default) |
| ic, icrpt | Imperial commando | imperial (commander) |
| ry, rystr, rh, rhstr | **Gran** (three eyes; the names mislead) | gran (default / sp) |
| gr | **Rodian** (green, antennae) | rodian |
| th, thstr, tk, tkstr | Trandoshan | trandoshan (default / sp) |
| ugalt | Ugnaught | ugnaught (loose match: JK's is gold-armoured) |

Not converted: `wm`/`w2` (human women civilians on Nar Shaddaa; no Academy match), creatures and droids (Gamorrean, mynock, probe droid, turrets, sewer creature), and the named villains (to do: JKHub ports or Dom's picks).

**Fitting fixes after review** (Dom spotted a floating trooper head and high shoulders):
- JK rest poses aren't neutral (the trooper is twisted and leaning towards his rifle). Pinning arms and head onto JK joints stretched the neck and hiked the shoulders. Now the hips are turned to JK's hip line and the whole upper body is rotated and shifted as a block (shoulder line, lean, twist) before the limbs are snapped; shoulders land within 0.003 before limb snapping instead of 0.03. The neck and head aren't pinned; the head keeps its rest orientation (upright, facing forward).
- Roles also go by naming aliases (larm/l4arm/lleg, hips, chest) and **by hierarchy for hands and feet**: JK's Rodian has lfoot/rfoot swapped (lfoot hangs off rcalf), which crossed his legs.
- Rigid weapon nodes (`gun`, `weapon`) are kept automatically.

**Side-by-sides for sharing**: `tools/blender/compare_render.py` renders the 1997 model (its level's palette, nearest-filtered) and the remaster (HD textures) under identical Eevee studio lighting and framing, front and three-quarter; `tools/make_side_by_side.py` lays them out with labels. Every character: docs/screenshots/cast/<name>.jpg; all of them: docs/screenshots/stage4-cast-sheet.jpg; in game: docs/screenshots/cast/ingame-narshadda.jpg and ingame-fuelstation.jpg. Note the "original" colours are the textures at full brightness: JK's dim, palette-based lighting is what makes e.g. the officers' khaki read olive in game.

**Install**: `scripts/install_cast.sh [names]` copies converted models into gamedata/jk1/3do as loose overrides; `--remove` restores the 1997 cast; `DATA=gamedata/capture` targets the capture folder.

**Open**: art direction choices for Dom (Academy officers wear grey, JK's khaki; JK commandos wear helmets; the Ugnaught match is loose); animations other than idle/run not yet checked on the new cast; material pass (shine) pending Texture God.

**Animation check (Kyle).** Captured with the 1997 KEY files played on the player at a locked 60 fps (`CAPTURE_KEY`, `r_fpslimit=60`), original vs converted: crouch (kycrchgn), fire (kyfire), jump (kyjump), punch (kypnchr0), saber swing (kysabrf1). Same poses, no tearing at shoulders, elbows, hips or knees (docs/screenshots/stage4-kyle-animations.jpg). Deaths not judged yet (the body falls out of the third-person camera). The converted cast is installed in gamedata/jk1/3do for Dom's play sessions (`scripts/install_cast.sh --remove` to undo).

## 2026-11-11 - Stage 4: weapons in Kyle's hand, and the lightsaber

**Double hands.** In third person JK swaps Kyle's right-hand mesh for the weapon's model (bryg, strg, sabg, ... set by each weap_*.cog as weaponMesh/saberMesh), and those models contain a low-poly 1997 hand (KYHAND*.MAT). With the skinned Kyle the old hand showed as an extra pale block (Dom's screenshot). `tools/strip_weapon_hands.py` writes all 10 without the hand faces (hd/models_ja/weapons); installed with Kyle. fistg becomes empty, which is right: the new Kyle's own fists punch.

**Lightsaber.** The engine draws the blade from the hand mesh's origin along its +Y (jkSaber: jointMat.scale + lvec), and the 1997 hilt runs from y = -0.028 to 0 in sabg (-0.033 in the first-person sabv). `tools/make_hilt.py [hilt]` exports a Jedi Academy hilt (`tools/blender/ja_hilt_export.py`, emitter from its *blade1 tag), scales it to each old hilt's exact length, puts the emitter at the origin pointing +Y in sabg/sabv, and replaces the KYSABER faces in sabg (handless), sabv (first-person hands kept), sab0 and sabp (pickups; emitter towards the blade stub where there is one). Default hilt: `saber`, Kyle's own from Jedi Outcast; the 12 options are in docs/screenshots/stage4-hilt-options.jpg. Verified in game: blade sits on the new emitter in first and third person. Side-by-side: docs/screenshots/cast/saber.jpg.

**Capture options added**: `CAPTURE_CMDS` (cheats, e.g. red5) and `CAPTURE_WEAPON` (10 = saber; switched 2 s in, after the level's startup scripts pick their own weapon). Preview renders merge the original and new MAT folders so kept original materials show; `--prop` stands props upright for framing.

## 2026-11-11 - Glowing plasma lightsaber blades

Dom: "a realistic light emitting glow and plasma animation would make a big difference".

**Before**: every blade is an rdPolyline: three flat textured quads (tip cap, base cap, strip) with the colour baked into the blade texture, and a random UV jitter (jkSaber_PolylineRand) for shimmer.

**Now** (`r_saberGlow 1`, default; `0` = the 1997 blade):
- `rdPolyline_DrawBlade`: when the polyline being drawn is a saber (`jkSaber_bladeDrawActive`, set around the player/NPC third-person draws in jkPlayer.c and the first-person draw in jkSaber.c), one camera-facing capsule quad replaces the three. It's 7x the blade radius wide (`r_saberGlowSize` scales it); UVs are blade space in glow radii (u across, v along from the base); the vertex colour carries the blade colour (the player's custom RGB if set, else the blade texture's saturated colour via sithGlowLights_MaterialColor, so enemy sabers keep their colours) with blade length / radius / 32 in alpha. The 1997 UV jitter is skipped for it.
- rdCache: blade faces (`RD_PROC_FLAG_SABER_BLADE` -> tri flag 0x80000) take the premultiplied translucent path with alpha 0, so they add light; depth-tested, no depth write; raw UVs and the blade colour per vertex.
- Shader (`default_f.glsl`, `saberBlade`): distance to the core segment gives a thin white-hot core, a deep-coloured sheath (colour squared so it doesn't wash to white), and a soft halo that lights the surroundings; two noise layers drift along the blade plus fast sheath ripples and a hum flicker (`u_time`). It also writes the bloom buffer. `r_saberGlowStrength` scales it.
- Gotchas found: reversed `smoothstep` edges are undefined in GLSL (returned 0 on Apple's GPU and zeroed the blade); the saber's per-frame UV jitter shifted the blade-space UVs off the axis.

**Captures** gained `CAPTURE_SEQ=1`: every timed frame is saved and `capture.sh` makes an MP4 (60 fps with `r_fpslimit=60`). Before/after: docs/screenshots/stage4-saber-blade.jpg and .mp4.

**Not yet**: a swing trail (motion smear between the previous and current blade), and a check on enemy sabers in a Dark Jedi fight.

**Fix (Dom: "not lining up to the saber at the bottom")**: the capsule's ends were extended flat in the screen plane, so when the blade runs towards or away from the camera (always, in first person) the quad's centre line missed the emitter and the core started above the hilt. The ends now extend along the blade's real 3D direction (depth part capped for blades pointing at the camera), so the core starts exactly at the emitter; the glow also fades quickly below the emitter instead of washing over the hilt.

**Swing trails** (`r_saberTrails 1`, default): each saber (polyline + the joint matrix it's drawn with) keeps up to 12 world-space blade positions from the last 75 ms; every frame a ribbon is drawn through them with the same blade shader (u = 10 + age marks a trail fragment; v = base to tip), fading with age and towards the hilt, whiter when fresh and coloured as it fades. Each segment's intensity scales with R / sweep (the same light spread over a wider sweep is dimmer), which stopped fast swings near the camera from washing the screen out. Time-based, so the trail is the same length at any frame rate. Ribbon segments are drawn with both windings (culling keeps one). Before/after at half speed: docs/screenshots/stage4-saber-swing.mp4.

## 2026-11-11 - First-person hands

No good free (CC0) first-person arms exist; the decent ones are cheap paid packs of modern tactical arms. Used Jedi Academy Kyle's own forearms and hands instead (brown gloves, jacket sleeves), so first person matches third person.

- JK's first-person weapon models (fistv, bryv, strv, rptv, conv, bowv, rldv, detv, sabv; seqv has no hand) each have a rigid 1997 hand sculpted in a fist-like grip (HD*.MAT), a cuff (HND-WRT) and sometimes an upper arm (KYRARM), on nodes K_?hand / K_?forearm / K_?shouldr.
- `tools/blender/ja_fp_arms.py`: curls Kyle's fingers into a closed fist (finger joints rotated about the palm axis, thumb across) and exports both forearms + hands with per-vertex roles (hand / forearm / upper arm).
- `tools/make_fp_hands.py`: per model and hand, a rough fit from wrist, fingertip and thumb, then ICP onto the old hand's surface (fixed hand size 0.0357, fit error ~6% of hand size); the arm becomes one skinned mesh (.skn) so the wrist bends with the weapon animations; the 1997 hand/cuff/arm faces are removed, the weapon kept. sabv is built on the new-hilt saber model. Installed with Kyle (scripts/install_cast.sh).
- In game the fists now sit where the 1997 ones did (docs/screenshots/stage4-fp-hands.jpg); with the guns and saber the hand is mostly below the screen edge, as in 1997. Not yet judged: punch/fire animations in motion, and whether the fist shape reads well up close (it's a generic grip, not sculpted per weapon).

**Topaz batch in (2026-11-11).** Dom's Topaz render (Proteus, 3x to 1920x900, original 15 fps) for all 25 cutscenes: `tools/import_cutscenes.py` matched every one to the original's length (+0.00 s) and linked them into hd/video. In game they play in place of the originals (checked 03-04A, 12A, 38A: docs/screenshots/stage5-cutscenes-hd.jpg). Not yet: a full playthrough watch with sound for sync.

## 2026-11-11 - Performance pass (GPU idle at last)

Checked first: no Topaz/Blender/ffmpeg/Python jobs, GPU utilisation 0% between runs, memory 94% free. The 33-40 fps measured earlier in Boc's room was Topaz and Texture God competing for the GPU.

Full remaster + HD textures (`remaster=1`, filtering on), standard views, uncapped:
- 1280x960: 127-135 fps (original look 215-220).
- MacBook native 3456x2234 (new `CAPTURE_SIZE=1728x1117`, still off-screen): 156 fps. Fine.
- External ultrawide 7680x3240 (25 megapixels): 52 fps, 28 ms worst frames. Effect costs there (removing one at a time): bloom 5.6 ms, SSAO 4.5 ms, per-pixel lighting 4.2 ms; reflections, haze, shafts and grade within noise (already reduced resolution).

Changes:
- Bloom's first blur at quarter resolution (was half), radius scaled to match: same look (hangar differs by ~1/255), small gain (52 -> 55 fps ultrawide). Most of bloom's cost is the extra buffers and mix, not the blur.
- Tried SSAO at half resolution: big gain but this SSAO's depth/noise sampling bands visibly on large flat surfaces (the hangar shuttle), even with a wider blur; reverted to full resolution.
- **`r_autoRenderScale` (default on)**: above ~14 megapixels the 3D scene renders scaled to that budget and is upscaled (r_ssaaMultiple already supported scales below 1). Ultrawide 52 -> 77 fps; MacBook unaffected (156). At 1:1 on the ultrawide, 75% vs native is indistinguishable: the 1997 textures are magnified far beyond pixel level there. Manual: r_ssaaMultiple 0.6 gives 96 fps.
- Capture fix: screenshots wait longer for big windows (25-megapixel PNGs were cut off).
- Saber trails only on real swings (sweep > 1.2 glow radii per sample): Boc's idle sway left a pale slab beside his blade.

## 2026-11-11 - Texture God on Kyle, new first-person hands

**Texture God on Kyle's 7 textures** (`--look remaster --tiling off --target 1024 --roughness-bias 1.35`, about 2.5 min each, all PASS). `tools/texturegod_characters.py` adds the ORM and normal maps to the character pack entries (`--albedo` also swaps in the repainted colour). In game the change is subtle: less plastic shine, a bit more cloth texture on the jacket. The repainted colour is sharper but shifts the hair and jacket tone, so maps only is the default for now (docs/screenshots/stage4-kyle-texturegod.jpg, -albedo.jpg).
- `make_character_textures.py` now keeps ORM/normal/repainted-albedo fields when it rebuilds an entry (it used to wipe them).
- Captures run from `gamedata/capture`, which has its own `3do/`: install the cast there too (`DATA=gamedata/capture sh scripts/install_cast.sh`), or captures show the 1997 models.

**First-person hands v2** (Dom: keep the sleeves, round them, better sleeve material, use the PSX pack's hands):
- Hands from the free "PSX First Person Arms" pack (596-vertex rig, 512px skin texture with nails and knuckles; ~/Downloads, not in git). `tools/blender/psx_fp_hands.py` curls the fingers into a fist (+X on each finger bone) and exports hand plus forearm. The second pack Dom offered (fps-hands.blend, 4k vertices) is smoother but untextured, so not used.
- `make_fp_hands.py` grafts them onto Academy Kyle's arms: his gloved hand faces are removed, the PSX hand is fitted by wrist/fingertips/thumb (90% size), its forearm is turned onto Kyle's arm axis (the rigs bend at the wrist differently) and slimmed towards the sleeve end so it tucks in; the old gauntlet reached into the sleeve, so without a forearm the wrist showed a hole. `--ja-hands` builds the old version.
- Skin tinted (x0.8) to match Kyle's face texture; the pack's skin read pale pink in game.
- Sleeves rounded: `ja_fp_arms.py --subdiv 1` applies one Catmull-Clark level to the arm and cuff surfaces before posing (weights and UVs interpolate).
- Sleeve material: the fp jacket uses the Texture God torso albedo + ORM + normal.
- Known: a few slivers of skin cross the sleeve edge in the fist view; gun and saber idle views barely show the hands.
- Screenshot: docs/screenshots/stage4-fp-hands-v2.jpg. Undo: `sh scripts/install_cast.sh --remove`.

## 2026-11-11 - Volumetric cloud sky (storm levels first)

Dom: the storm sky (13cnsky2, a 256 px tiling fractal over Maw, Sarris A/B and the ascent) needs proper clouds and light coming through them. Checked Dom's Zeus project first: its clouds and water are stylised Unity assets (Quibli, COZY, Stylized Water 3, flat cloud cards), wrong look and Unity-only, so this is written from scratch.

**How it works** (`r_volumetricSky`, default on; needs per-pixel lighting)
- `src/Engine/sithSky.c`: presets matched by the level's sky material (storm = 13cnsky2; Nar Shaddaa night = 00starry, untested so far). Lightning timing (a few flashes a minute with re-strikes). Tileable 3D noise built at first use (128^3 Perlin-Worley + Worley octaves, histogram-equalised so coverage means "fraction of sky"), 0.7 s once.
- `sky_f.glsl`: raymarches the cloud slab (1.2-3.6 km, 56 steps, 5-step march towards the moon for self-shadowing, 2 samples upward so thick deck goes dark underneath, dual-lobe phase, powder) into a 4096x1024 panorama (azimuth x elevation). Refreshed 1/8 of the columns per frame at frame start (all of it on a new level), so the cost doesn't depend on screen size: ~0.6 ms at 1280x960.
- Sky faces are tagged in sithRender (proc flag 0x10000000 -> tri flag 0x100000) and `default_f.glsl` skyMain samples the panorama by view direction (world axes in camera space as uniforms), over a gradient with a moon disc, stars and instant lightning glow (not through the panorama, which updates in slices).
- Light shafts: the moon is a shaft source when in front of the camera; only sky pixels feed its rays, so walls block them.
- Sky marker in the reflection target (z = -1000): haze only lays a light veil over it.

**Bugs on the way**: the level-change check keyed on the world pointer, which a new level can reuse (fixed: name + surface count); raw noise made 55 % coverage a solid overcast (equalised); 36 km features were too big to read (now 9 km + 2.7 km billows); ambient occlusion read the sky's zero depth as "nearest surface" and blacked it out (sky now writes a far depth, facing the camera); the grimy grade crushes dark skies, so presets have an exposure.

**Tuning live**: `r_skyCoverage` (0-1), `r_skySunAzimuth`, `r_skySunElevation` (degrees; defaults use the preset). Debug: `OPENJKDF2_SKY_DEBUG=1` prints the panorama range, `OPENJKDF2_SKY_DUMP=file.ppm` saves it.

Result: docs/screenshots/stage2-volumetric-sky.jpg (Sarris rooftop), stage2-volumetric-sky-panorama.png (the whole sky). Known: faint stripes just below the horizon line; moon breaks can still clip bright; Maw/ascent start views show no sky, so they're unchecked; other skies (Sulon, Baron's Hed, fuel station, tower) still use their textures until they get presets.

**Sky glow over edges** (Dom: the sky needs bloom where it meets the buildings). The whole sky now feeds the bloom buffer (25 % of its colour, plus more for the bright breaks), so it wraps a soft halo over rooflines and rock edges in front of it, as a bright sky does on camera. Bloom adds that light back onto the sky too (about 10x over a large area), so the sky's own colour is divided down to match and the storm exposure went from 2.2 to 1.45 to keep its contrast (sky region mean 0.33 vs 0.36 before). docs/screenshots/stage2-sky-edge-glow.jpg.

## 2026-11-11 - Light bake step 1 (Blender only, no engine changes)

Tools: `tools/lightbake/jkl_export.py <level> [--density N]` reads the level from the GOBs: geometry, textures in the level's palette, glowing texels (the engine's colormap test), and packs a light map atlas (one planar rectangle per surface; 12escape at 32 texels/unit = 1.8 M texels in 4096x1024). `tools/blender/lightbake.py hd/lightbake/<level>` builds it in Blender (grates see-through, glowing texels emit, sky surfaces emit), bakes direct + bounced light with Cycles on the GPU, denoises with Intel OIDN (Blender 5 compositor), and renders previews from a JK camera (1997 light / baked / light alone).

- Speed: 4096x1024 at 256 samples bakes in ~5 s on the M5 Max (the first run's 2.5 min was Metal shader compilation). Density and samples can go much higher.
- Units: light map 1.0 = texture at full brightness, like the 1997 corner light. Glowing texels need emission ~40 to light rooms at game brightness (6 gave a median of 0.01).
- Hangar (12escape): works. The red door panels throw a red glow on the back wall, strips light the ceiling, corners darken. Fairly even overall because strips line every wall; floor strips are flush so they don't pool on the floor (reflections handle that look).
- **Main finding: many rooms have no glowing textures.** Yun's room (07yun) is lit entirely by the designers' invisible JED lights, which aren't in the shipped levels (only their per-corner result is). The bake has nothing to work with there; with the 1997 light dimmed as fill, the room just goes dark.
- Options: (A) recover the designers' lights by fitting point lights to the 1997 corner light (peaks of intensity), then bake those plus the glowing textures with shadows and bounce; (B) keep the 1997 light as the base and add the bake on top (glow and bounce colour only). Asked Dom.
- Screenshots: docs/screenshots/lightbake-step1-hangar.jpg, lightbake-step1-yun.jpg (the shuttle is a model, not level geometry, so it's absent from the bake scene).

**Approach A (Dom chose it): recover the designers' lights.** `tools/lightbake/fit_lights.py <folder>` models each corner's 1997 brightness as a sum of JED-style lights (intensity fading linearly to zero at a range), with candidates at every sector centre and part way to its corners, 5 ranges each, and a greedy non-negative fit (add the candidate that best explains the remainder, refit all with NNLS). `lightbake.py` places them as Cycles point lights (relative power a * r^2), bakes them alone, calibrates their power against the fitted model at every surface corner, then bakes everything (glow strength 15, since the designers usually put a light at each lamp anyway).
- 07yun: 63 lights, fit R^2 0.89; baked vs 1997 correlation 0.63. The bake gives a real pool of warm light on the back wall behind the arch, with falloff and soft shadows.
- 12escape: 176 lights, R^2 0.72, but baked vs 1997 correlation only 0.24: once walls actually block the light, the recovered lights don't reproduce the hangar (JED's lighting apparently ignored occlusion, so its lights shone through walls).
- docs/screenshots/lightbake-recovered-lights.jpg.

**Dom's notes on the first recovered-light bake**: it flattened the hangar's back wall; the goal is dynamic shadows and realistic falloff. His dream frame for the hangar start view: almost black between lights; wall strips spilling red and white light onto the panels beside them; a raking key light across the back wall with a visible beam in haze; a wet, glossy floor mirroring every strip. The bake can supply the darkness, the strip spill and the key light's shape; the beam, haze and wet floor come from the engine's shafts/haze/reflections and floor material maps.

**Wall-aware fit** (`fit_lights.py --occlusion`): candidates only light corners they can see (ray cast in Blender: `tools/blender/light_visibility.py`, BVH of opaque surfaces, grates excluded; cached in visibility.npz). Yun's room fits better with walls than without (R^2 0.917 vs 0.893), so JED's lighting did respect walls. Hangar: 77 M rays in 96 s, 7 % of pairs in view.
Bake controls added: `--bounces` (default 2), `--soft` (light size, default 0.01), `--floor` (share of the fit's constant floor kept, default 0), `--power`.

## 2026-11-11 - Art direction: lit like a film (Dom)

Every scene should be lit like a cinematic Star Wars shot: key light from the side, rim light on every character, never flat. Applies to everything from here on:
- Levels: the light bake stays dark and contrasty (low fill, real falloff, shadows); pools of light, not wash.
- Characters and props: a lighting rig in the model shader. Key from the strongest nearby real source (the recovered designer lights and glowing surfaces give positions and colours), a rim light that outlines silhouettes against the background (coloured by what's behind or the nearest light), low fill. Dynamic lights (sabers, blasters) add on top.

**Cinematic light on models, first pass** (`r_cinematicLight`, in the remaster preset; `r_cineKey` 1.2, `r_cineFill` 0.35, `r_cineRim` 1.6). Per vertex in rdModel3 (rdModel3_CinematicLight) using the meshes' smooth normals: the flat ambient becomes a fill, a key light comes from the upper right of the shot (fixed relative to the camera, slightly in front of the subject), and a rim lights surfaces turning away from the camera. Model faces then skip the ambient floor so the shadow side can go dark. Model faces carry a marker bit (0x08000000) through rdCache; rdActive and the double-sided check mask it out.
- A shader version came first and was dropped: models only have flat face normals on the GPU (derived from screen derivatives), so key and rim showed every triangle.
- Next: aim the key at the strongest nearby real light (recovered designer lights once the light bake is in the engine) instead of a fixed screen direction, and tint the rim by what's behind.
- docs/screenshots/stage2-cinematic-light-kyle.jpg

**Nar Shaddaa sky tuned** (first look from under the big open sky at 11.4, -0.2): the first preset gave a dense daytime-looking starfield with small white puffs. Now a low, thin smog layer (0.8-1.7 km, coverage 0.62, density 2.5) lit orange from below by the city, a dim low moon, few faint stars, brown smog at the horizon. docs/screenshots/stage2-sky-narshadda.jpg. Captures can look at the sky with CAPTURE_WARP="11.4 -0.2 5.0 30 0 0".

**More sky presets** (matched by sky material): `sulon_overcast` (03sky09k: heavy grey storm cumulus), `day_broken` (04sky01, 10sky2, 14sky), `day_clear` (06sky01/02, 09skyB), `sunset` (12sky3, the hangar's ceiling: towering pink cumulus lit low from the side). Bright skies needed half the sun and ~0.7 exposure: the storm-tuned glow and bloom blow them to white otherwise. Checked from cameras placed under each level's biggest sky surface: fuel station, hangar ceiling and Sulon look right (docs/screenshots/stage2-sky-presets.jpg).
- Some levels paint sky textures on ordinary faces as well as sky faces (a block of the escape house's view). Faces using the active preset's sky material are now drawn as sky too (sithSky_IsSkyMaterial, cached per material). The Baron's Hed camera turned out to be underwater looking at the water surface, not a sky.
- Cargo and tower cameras landed inside walls, so those two are unchecked. (Later checked from the centre of the sector under each level's biggest sky ceiling: both look right, docs/screenshots/stage2-sky-cargo-tower.jpg. The tower needs a short capture delay or Kyle falls before the shot.)

**Light bake, tuning round** (Blender previews only, no engine changes):
- Fixed a bake script bug: a second bake into the same image never reached the saved file after the calibration pixels were read; the final pass now bakes into a fresh image with a forced scene update. (Several earlier "identical" comparisons were also zsh not splitting `$args`.)
- Strips as raised cards (`--glow-offset`, default 0.015): flat strips painted into a wall can't light that wall; raised a little, like real light bars, they spill onto the panels beside them (the look in Dom's hangar reference).
- Calibration now matches the 1997 brightness at surface centres, on the average: corners sit in creases a real bake darkens, and matching medians brightened the dark majority flat again.
- Batch on six levels at 48 texels/unit (wall-aware fit, glow 14, one bounce): hangar gets red pools around the floor strips; Sarris lamps throw pools on the building; the tower gets a warm uplight at the base of the rock; Boc's room goes darker with lit spots; Yun changes least. Cargo's camera landed outside the level. docs/screenshots/lightbake-batch-1.jpg.
- The full look also needs the engine side (reflections, haze, shafts, grade, materials on top), which waits for Dom's go-ahead.

**Cinematic key aimed at real sources**: `sithGlowLights_Strongest` finds the dominant glowing source near a model (intensity over squared distance, among visible sectors); the key turns toward it by up to 80 % of its dominance, keeping some screen-side key so there's always a lit and a shadow side. Applies to every model, so the hangar's shuttle now reads as a solid shape (docs/screenshots/stage2-cinematic-light-hangar.jpg). JK1 model vertex light is greyscale, so the key can't take the source's colour yet; that comes with engine-side coloured lighting.

**Texture God overnight batch on level textures** (241 textures from hd/tg_in/levels_overnight, look `gritty`, ~1 h 55 min): 69 PASS, 148 WARN, 24 FAIL (mostly sources that are largely key colour, i.e. extracted under the wrong palette). The 217 PASS and WARN results load as their own pack, `texturegod_levels`, so the earlier `texturegod` pack stays as it was; it sorts later, so it wins where both cover a texture.
- First import kept only 39: the palette matcher compares the HD image with the original under every level palette, and the gritty look shifts colour (dE 14-20), so most matched nothing. The importer now takes `--source DIR` (the extracted originals the run was made from) and the matcher scores against those instead. All 217 matched, 524 level-palette hashes.
- In game: Yun's walls and the Sarris building panels gain crisper brick and panel detail; the hangar, cargo and tower views use textures this batch didn't cover. At normal play distance the gain over the community upscale is subtle. docs/screenshots/stage3-texturegod-levels.jpg.
- The 24 failures need re-extracting under their own level's palette before another run.

**Texture God, per-level palette variants** (second overnight run). The first batch's inputs came from hd/extracted, all in one palette, so a texture only matched levels sharing it (and 24 failed QC as "mostly key colour", i.e. wrong palette). Now every texture on every level surface is hashed under its own level's colormap; variants no Texture God pack covers are taken from hd/lightbake/<level>/tex/ (jkl_export already writes each level's textures in its palette) and named `<mat>@<level>.cel0.png`. The importer strips the `@level` part.
- 451 uncovered variants across all 25 levels. 68 from the seven test levels ran first (all PASS or WARN, no failures this time), imported as `texturegod_levels2`; 222 from the other levels follow as `texturegod_levels3` if they finish before the 05:50 cutoff.
- Checked in game with OPENJKDF2_JKGM_DEBUG: all 36 Nar Shaddaa variants load. None are in the standard start view, so the comparison is a texture sheet: docs/screenshots/stage3-texturegod-palette-variants.jpg. Big gains on shelves, machinery and panel walls; Boc's floor 20fstfl8 came back as red brick, more of a reinterpretation than the others.
- The 222 from the other levels finished at 04:56 (29 PASS, 193 WARN, no failures; WARN is mostly the gritty look's intended colour shift), imported as `texturegod_levels3` (427 signatures). Barons Hed, the fuel station and Katarn's house load with 52, 33 and 29 of them. Side by side at the level starts the change is barely visible: at 1280x960 and normal distances the community upscale already resolves as much detail as the screen shows (docs/screenshots/stage3-texturegod-all-levels.jpg). The gain is close up (texture sheet) and in the PBR maps, which matter once lighting uses them.
- Texture God now covers every level texture the picker found (68 + 222 + the first batch); 159 smaller variants are left (texturegod_levels3 covers 222 of the 382 that were open) (tools/texturegod_pick_variants.py lists them).

**Light maps in the engine** (light bake step 2, approved by Dom 2026-11-12). Branch `stage2-lightmaps-engine`.
- Sidecar: `tools/blender/lightmap_sidecar.py` turns a bake (level.json + lightmap.exr) into `hd/jkgm/lightmaps/<level>.jklm`: the RGB half-float atlas plus, per world surface, two planes mapping world position to atlas UV and a clamp rectangle. It lives under hd/jkgm so the play and capture folders already see it through their `jkgm` link. The format is documented in the script. The engine checks the vertex and surface counts and falls back to the 1997 light if the level doesn't match.
- Engine: `rdProcEntry.lightmapSurface` (sithRender sets it for level faces, -1 otherwise), rdCache writes it into the vertex's spare `ny`, the shader rebuilds each pixel's world position (from the per-pixel lighting depth plus the camera's world axes) and samples the atlas. No clipping code changed: the surface number is the same for every vertex of a face. Loading is in std3D (std3D_LightmapUpdate, keyed on level name and surface count like the sky). Textures on units 8 (atlas) and 9 (surface table).
- Settings: `r_lightmaps` (in the remaster preset), `r_lightmapFill` (<0 = the level's own, 0.35 by default), `r_lightmapGain`, `r_lightmapMax` (2.5; strips get hundreds of units of light from their own glow cards, and pools may go past 1 into bloom). Needs per-pixel lighting.
- Fill is a floor, not an addition: the game shows max(baked, 0.35 x 1997 light). Adding the 1997 light flattened the look again; with no fill, places the bake missed went black (cargo's girder room, whose designer lights weren't recovered). As a floor it changes nothing where the bake is brighter (the hangar looks identical with or without it).
- Cargo was baked with the night-sky default (0.02) and its day-lit yard went dark; rebaked with `--sky 0.55,0.65,0.85` (51 s). Day levels need a real sky and sun in the bake; that's tuning.
- Cost: 2-4 % frame rate (e.g. hangar 203 -> 201 fps). GPU memory: 6 to 200 MB per level (the tower's atlas is 4096x8192).
- Result: docs/screenshots/stage2-lightmaps-in-game.jpg. Hangar floor strips throw red pools and the ceiling grid is lit; Sarris gets lamp pools on the building; Boc's room darker with a lit corner; the tower rock gets a strong warm uplight (maybe too strong); cargo darker and moodier.
- Not yet: characters and props still use vertex/sector light (light probes next), translucent faces (water, glass) and doors keep the 1997 light, cog light switches don't affect the bake.

**Light probes for characters and props** (light bake step 4, branch `stage2-light-probes`). Models can't use the light map (they move), so they kept the 1997 sector light under the cinematic rig.
- Bake: `tools/blender/probe_bake.py` places probes on a 0.15-unit grid (about 1.5 m) over every floor, in two layers: just above the floor (0.03) and chest height (0.09). Each probe is an ambient cube (light arriving from +X, -X, +Y, -Y, +Z, -Z, in colour), baked in Cycles as a 4 cm cube of six quads in the same scene, lights and calibration as the light map, so the two match. Seconds per level (the hangar: 28,194 probes in about 20 s). Output `hd/jkgm/lightmaps/<level>.jklp` (format in the script). `bake_all.py` now bakes probes after the sidecar; `--probes-only` adds them to levels already baked.
- Engine: `src/Engine/sithLightProbes.c` loads the file at level start (checked against the level's vertex count) and blends the 6 nearest probes of each layer in the model's sector and the sectors it opens into (no jump at doorways). In `rdModel3_CinematicLight`, each vertex mixes the floor and chest probes by its height, then: fill = probe light from the side it faces, key = the probes' brightest direction mixed with the screen-side key, in that direction's colour, rim = light from behind the model as seen from the camera, in its colour, under = what the floor throws up, wrapped onto sideways faces and strongest low (`r_cineUnder`, 2). Dynamic lights still add on top. Model faces take the existing (Mysteries of the Sith) RGB vertex light path via a per-face flag, so level faces are untouched.
- Settings: `r_lightProbes` (in the remaster preset), `r_cineUnder`. Cost: about 1-3 fps at 115.
- Tuning with Dom: the first pass (full probe light as fill) lit Kyle evenly and flat; key and rim on top of a low probe fill read best (Dom: "the third one looks great"). Dom asked for the red floor strips to light Kyle's legs: one probe at chest height barely sees the strips, hence the floor layer plus the under term. docs/screenshots/stage2-light-probes-floor-light.jpg.
- Bug on the way: the probe placer's ceiling check hit the glow cards floating 1.5 mm above lit floor strips and skipped exactly the floors that matter; probes are now placed before the cards exist.
- Kyle's trousers and boots are dark, so the floor red shows most on his shirt.
- Dom's reference for this (a paint-over of the hangar start, third person): hot thin red edges on the legs, arm and shoulder from the floor strips, strips blooming, wet floor. It's the target for model light in coloured rooms.
- To get there: a floor rim (`r_cineFloorRim` 3: the lower silhouette catches the floor light hard, fading over 0.25 units of height so overhead models don't) and overbright glow (`r_cineGlow` 0.6: model light past full brightness is passed to the shader in the vertex's spare nz and added on top in the light's colour, so it shows on dark boots and blooms). `r_cineSat` (1) can pull colour out of the fill and key; Dom preferred full colour ("it feels more realistic").
- Two engine bugs in the RGB model path (Mysteries of the Sith code): it added the grey vertex light on top of the colour (faces went flat white), and clamped colour at 1 (raised to 4; rdCache still clamps the final colour). Kyle is the skinned remaster model; the same path serves rigid models.
- Tried and rejected: hip-height floor effects and a camera-side key made the back of a character in a red room a black silhouette. A stronger back-light rim catches the white lights in front of Kyle on his shoulders and head. Dom picked between the approved look and rim 3: new defaults `r_cineRim` 2.0, `r_cineKey` 1.0, `r_cineFill` 0.45, `r_cineSat` 1 (docs/screenshots/stage2-light-probes-rim.jpg).
- Gotcha: captures save every setting passed on the command line into the capture profile (gamedata/capture/player/ServerDed/openjkdf2_cvars.json), so later captures silently kept old tuning values (the "rim 1.6" frame was really 0.9). The code defaults now match the approved look and the r_cine values were cleared from the capture profile. Dom's own profile had none saved, so the game uses the defaults.
- Not yet: models aren't in the bake, so the bright shuttle in front of Kyle lights nothing. Options: a screen-space rim coloured by what's behind a character (general), or baking parked models into the probes.
- Next (proposal): atmosphere, volumetric fog lit by a baked light volume, height fog, hand-placed fog and smoke volumes (docs/stage2-atmosphere-plan.md).

**Side-by-sides against the real 1997 game** (Dom, 2026-11-12): comparisons for sharing always put the full original on the left: original models, original textures, remaster off. `CAPTURE_ORIGINAL=1 scripts/capture.sh` does it (sets the capture folder's converted models aside for that run, no HD pack, `remaster 0`, no filtering). The homepage hangar image (docs/screenshots/stage2-baked-light-hangar.jpg) is now 1997 vs remaster.

## 2026-11-12 - Atmosphere: light volume and volumetric fog (steps 1-2)

Dom approved docs/stage2-atmosphere-plan.md. Branch `stage2-atmosphere`.

**All 25 levels baked** (light maps, `bake_all.py`): no failures; every level loads its light map in game (103-173 fps at 1280x960 with the remaster preset). Probes for every level are baking in a second pass.

**Light volume** (step 1): `tools/lightbake/volume_points.py` fills each sector with points, a fine grid (0.25 units) inside normal sectors and a coarse one (1 unit, doubled until it fits) everywhere, so huge open sectors (Escape '88 has 24 sectors hundreds of units across) still get light. The inside test uses every face plane of the sector, portals included, read from the JKL: the light bake export leaves portals out (1,195 of the hangar's 4,335 faces), which would have let points leak through doorways into rock. `tools/blender/volume_bake.py` bakes each point as a tiny octahedron to vertex colours (its six corners face the six axes, so one bake gives light from every direction), in the light map's scene with the calibration probe_bake saved. Hangar: 64k fine points in 18 s. Slices: docs/screenshots/stage2-light-volume-hangar-slices.png.

**Volumetric fog** (step 2, `r_volumetricFog`, in the remaster preset; `r_fogDensity` 0.08, `r_fogGain`, `r_fogMaxDist` 30, `r_fogNoise` 0.6): `src/Engine/sithAtmos.c` loads the volume and copies the part around the camera into two dense grids (fine 96x96x48 cells, coarse 64x64x32), refilled when the camera moves a quarter of the way out. The fog shader marches each pixel's view ray (32 steps, jittered) through them: density = base x drifting two-octave noise, light = the baked light in the air there (cells inside walls have no data and are ignored by dividing by the filtered coverage). Replaces the screen-space haze where a level has a volume; haze stays as the fallback.
- Hangar: the far end fills with warm, red-tinged air instead of flat haze; the shuttle sits back in it. 0.08 is subtle; 0.2 fills the hangar with lit smoke; 0.4 is heavy. Cost about 7 fps at 0.08 (114 -> 107). docs/screenshots/stage2-volumetric-fog-densities.jpg.

**Every level baked, start to finish**: probes and light volumes for all 25 levels (`bake_all.py --probes-only`, `--volume-only`; the full pipeline now runs export, fit, bake, sidecar, probes, volume points, volume bake). Escape '88's open floors produced 22.6 million probes and ate a third of memory; floors now get at most 20,000 probes (coarser spacing on huge ones): 162k. Volumes take 0-2 minutes per level. Fog density default 0.1 (Dom's pick).

**Model light under bright skylights**: on Nar Shaddaa the Gran and Kyle came out nearly white: the probe light past full brightness turned into glow over the whole figure. Now the body's own light (fill, key) stops at full brightness, the white back-light rim tops out at 0.6, and only the floor light can go overbright and glow (the hangar's red edges keep it).

**Homepage comparisons are all 1997 vs remaster** (Dom: the light maps image was wrong, "make sure everything on that page shows actual original 97 gfx vs new versions"). `scripts/capture_showcase.sh orig|remaster [views]` captures 11 standard views (Nar Shaddaa first and third person, hangar, Sarris, Boc, Yun, cargo yard, tower, fuel station, Barons Hed, saber). The README's Latest section now only shows those pairs, the cast sheet, Texture God's texture sheet and the cutscenes; feature on/off and tuning images stay here in the log.

**Push window** (Dom, 2026-11-12): no pushing Mon-Fri before 18:00; commits stay local until then.

**Bloom on light fixtures and lens flares** (Dom: "that overhead light needs to bloom and have some flares"). Bloom only read the emissive buffer (glow maps, sabers, sky), so ordinary bright textures like Nar Shaddaa's skylight never bloomed. Now level faces whose texture is near-white (luminance over 0.8) and lit to near full brightness feed bloom (`r_fixtureBloom` 1): skylights, lamps and light panels in every level. Characters are excluded (bright uniforms bloomed in the first try). New lens flare pass (`r_lensFlares`, in the remaster preset; `r_flareStrength` 1) on the bloom source: a cool anamorphic horizontal streak, four tinted ghosts through the screen centre and a faint halo. docs/screenshots/stage2-bloom-flares.jpg. All homepage comparisons recaptured with it.
- Toned down (Dom): flare strength 0.4 (was 1), fixture bloom 0.6 (was 1).
- Back-light rim too strong under white skylights (Dom: "makes it look like he's glowing"): it's now a thinner edge (rim^1.5) capped at 0.35 (was 0.6). The hangar's red floor edges are unchanged (that's the floor rim).

**Atmosphere step 3: height fog and distance** (Dom: "lets move on", character shine is for the materials pass: roughness maps on the converted cast).
- Height fog per level (`sithAtmos_aHeightFog` in sithAtmos.c; `r_heightFog` scales it): density at and below the level's ground height, thinning exponentially upwards. Ground heights come from area-weighted floor heights (the low 10 %): Nar Shaddaa's city depths -11, the fuel station canyon -21, the Maw's pit -31, Barons Hed's water -0.7, the tower's sea 0.2. Outdoor levels only; interiors and space levels get none.
- Far fog: past the 30-unit march the rest of the way to the surface (up to 200 units) is added with the air at the end of the march, lighter (0.3 x) and at most half opaque, so distant terrain fades instead of staying sharp. The first version used full density and turned everything past ~300 m on the Maw solid white.
- Soft knee on the fog's light, L / (1 + 0.6 L): open levels have bright air (the Maw ~1.65 vs the hangar's 0.2-0.4) and the fog went white, brighter than the surfaces behind it. Interiors barely change.
- New showcase views: `maw`, `ascend`, `house`, `narpit`. The Maw is in the homepage gallery. The start views mostly don't look down into low ground, so height fog itself needs better views to judge (next: fog volumes placed in Blender, step 4).

**Atmosphere step 4: fog volumes placed in Blender.**
- `tools/blender/atmos_volumes.py` (Blender add-on, "JK Atmos" tab in the 3D view sidebar): Load Level builds the level from its light bake export, textured, in JK units, and loads `atmos/<level>.json`; Add Fog Box / Add Fog Ellipsoid put a volume at the 3D cursor (an empty you move, rotate about Z and scale); each has density, tint and soft edge; Export writes the JSON. Round trip tested headless (`-- --test 12escape`).
- Volumes live in the repo (`atmos/<level>.json`: placement data, not game assets); the game reads them as `jkgm/atmos/<level>.json` through a link run.sh and capture.sh create (`hd/jkgm/atmos -> atmos`).
- Engine: `stdJSON_ReadObjectArray` (generic: an array of objects of numbers), `sithAtmos_GetVolumes` hands the 16 nearest volumes (within 150 units) to the fog shader, which adds each one's density along the ray with a soft edge, the same drifting noise, and its tint as the fog's colour there (white takes the light's colour; darker reads as smoke). `r_fogVolumes` (on).
- First placement: the hangar, a low floor mist (density 2.5, 0.22 units deep) and a soft haze round the shuttle: red-lit mist with the strips glowing through it (docs/screenshots/stage2-fog-volumes-hangar.jpg). Cost within noise.

**Atmosphere step 5: smoke and steam.** Emitters live in the same `atmos/<level>.json` ("emitters": centre, kind 0 steam / 1 smoke, rate, life, size, grow, rise, spread, drift, tint, opacity) and are placed with the same Blender add-on (Add Steam / Add Smoke; round trip tested).
- No simulation state: `sithAtmos_GetParticles` derives every particle from the time (each emitter cycles rate x life particles, up to 24, through birth to death with a fresh random offset each cycle), only for emitters within 60 units.
- Drawing: one full-screen pass (`smoke_f.glsl`). The CPU projects up to 64 particles with the fog's camera data and sorts them far to near; the shader draws each as a noise puff that turns and billows with age inside a soft round edge, fades in and out over its life, fades where it meets geometry (soft particles, from the depth target) and is lit by the baked light in the air (the light volume, as the fog). Steam takes the light's colour; smoke darkens by its tint. `r_smoke` (on). No textures needed; flipbooks can replace the noise later.
- A projection check that looked wrong wasn't: the third-person camera sits 0.2 units behind and 0.1 above Kyle, so a vent 2 units ahead really is near the horizon. Demo emitters moved next to Kyle.
- Hangar: a steam vent and a smoke column by Kyle (docs/screenshots/stage2-smoke-hangar.jpg). Cost within noise (~106-119 fps).

**Atmosphere step 6: dust and shaft occlusion.**
- Light shafts check occlusion: a glow light sits on its own surface, so where it's on screen the depth target around its position (9 taps) matches its depth; nearer depth means a wall or character in front, and its rays fade by the hidden share. Off-screen sources can't be tested and count as visible. Lights now pass their view depth to the shader (the sky's sun is marked -1).
- Dust motes (`r_dust`, 1; 0 = off): specks fixed in the world in 0.04-unit (40 cm) cells out to 0.5 units (5 m) in the view cone, about 3 % of cells hold one, up to the particle budget (96 shared with smoke and steam). Each drifts and bobs slowly and twinkles; the shader shows them only where the baked air light is bright, coloured by it, as 1.6 cm soft specks (bigger than real dust so they read). Drawn in the smoke pass.
- Scale lesson: 1 JK unit is about 10 m. The first dust grid (3 m cells out to 18 m) put every mote far away and sub-pixel; nothing showed.
- In stills the dust is subtle (a few lit specks in the hangar air); it's meant to be seen moving. Cost within noise.
- Dom: the hangar's test smoke "looks like there is a fire on the floor ... not motivated by anything". Removed both test emitters (the floor mist stays). Rule: smoke and steam only where the level motivates it (vents, grates, wreckage, fires). The homepage keeps the system as text plus the hangar clip until a real placement exists.

**Motivated smoke, steam and gas** (`tools/lightbake/place_atmos_sources.py`, writes "auto: ..." entries into atmos/<level>.json, leaving hand-placed ones alone). Searched every level's things, cogs and materials for real sources:
- Roof vents (`roofvent*` things): Nar Shaddaa 1 (3), Nar Shaddaa 2 (2), Escape '88 (1): steam rising from each.
- Escape '88's `08_vents2.cog` blows air through six vent surfaces in a set direction: steam jets from each, drifting that way.
- Fuel station toxic gas: `09_gasdamage.cog` hurts the player inside 23 sectors (drain channels, about 2 m deep): a sickly green-yellow gas volume fills each, with a little glow of its own (new per-volume `glow`) so it reads in the dark. Density scales down with sector size (one is 44 units across).
- Not used: `00gsmoke.mat` is in every level but is the gun-smoke sprite; Katarn's moisture vaporators (they condense water, they don't vent); the ascent's `18_ventpuzzle.cog` (left for later).
- **Bug fixed on the way: the screen tint.** Standing in the gas, 1997 turns the whole view yellow-green (the sector's TINT 1 1 0 via stdPalEffects). The remaster lost it, so you couldn't see you were in gas. The tint (stdPalEffects_ApplyTint's maths: each channel x 1 + t - half the other two) is now applied in the world shader and to the fog, read from the game's palette-effect state (`u_screenTint`). Debugging: the uniform first sat in a block that only runs when there are dynamic lights, and it was first gated on true-colour texture modes, though most HD-looking surfaces are bound as 8-bit. The 1997 path is unchanged (checked side by side).
- Results are subtle (docs/screenshots/stage2-motivated-sources.jpg): the gas warning is back (strips go yellow) but the channel floor is much darker than 1997's (the bake leaves it near black); the Nar Shaddaa vents puff faint wisps in a dark night shaft. Not on the homepage yet.

**Why the cast reads shiny** (Dom: "once we get some roughness and better material so people aren't so shiny"). Specular isn't it: Kyle with `r_specular` 0 and 1 looks nearly identical (characters without maps already default to roughness 0.75). The shine is painted into the Jedi Academy textures (bright streaks on leather and cloth), plus bright probe light on light-coloured uniforms. Roughness maps alone won't fix that.
- `tools/delight_textures.py PREFIX...` ("de-lighting"): pulls every pixel brighter than its surroundings back towards the local average (luminance only) and lifts the darkest painted shadows a little, so the engine's light does the shading; writes `<texture>_dl.png` and points the pack at it (`--revert` undoes it; the original metadata is kept in metadata.before_delight.json). Applied to Kyle, the Gran and the Imperial officer (26 textures): a small improvement, a little less sheen on the Gran's arms and Kyle's jacket (docs/screenshots/stage4-cast-delight.jpg). Waiting on Dom: the whole cast, or a Texture God run (repainted albedo plus roughness and normal maps, ~3 h of GPU for ~70 unique textures).

**The drunk on the bar table** (Dom: "that block of polygons laying on the table"). It's the "tuskensoused" thing in Nar Shaddaa's spawn bar: despite the name, model `thout.3do` is a Trandoshan baked into a passed-out pose (same skeleton as `th`, no weapon), still the 1997 model under the remaster light. `tools/convert_cast.py` now takes a 4th field to fit onto another JK model than the entry's name, and has `thout` (Jedi Academy Trandoshan) and `thoutw` (Weequay) fitted onto the lying pose (joint error 0). Both installed and checked in game; the Trandoshan is the default (matches the level's other Trandoshans, reads better with the orange suit). docs/screenshots/stage4-bar-drunk.jpg, cast/thout.jpg, cast/thoutw.jpg. The converter needs the Blender profile with the Jedi Academy importer: `BLENDER_USER_RESOURCES=<scratchpad>/bluser` (rebuild it from USEFUL STUFF/blender-jediacademy-2.1.0 if the scratchpad is gone).
- Dom: both drunks were "weirdly skinny with a round thing in the middle". The converter sized the character by the 1997 model's height, and lying down that's only its thickness (0.11 vs 0.18 standing): the character came out at about 0.6 x size and its limbs were stretched thin to reach the joints, so the table's round emblem showed through. `ja_to_jk.py --scale-ref <standing .3do>` (and a 5th field in the cast table) now sizes from the standing Trandoshan `th`; scale 0.018 -> 0.029. Both reconverted; they fill the table like the 1997 one.
- Dom: "what his butt is doing ... a giant drum coming out of him". The converter's posture step lines the hips up using a point straight below them in world space: right for standing models, but for one lying on its back the hips stayed upright and the belt stuck out of the body. Now, when the JK spine is more than about 45 degrees off vertical, "below" is taken along each skeleton's spine (both JA and JK). Standing models are unaffected (the standing Trandoshan converts byte-identical). The Trandoshan is the keeper (Dom); the Weequay variant stays in the cast table.
- Dom: "the original he's laying on his back - you have him laying on his front", and "lay down flatter". Three converter fixes for lying models (only when the JK spine is over ~45 degrees off vertical; standing models convert byte-identical):
  - Facing: a shoulder or hip line plus a base point can't tell chest from back on a flat body. Hips and torso are now turned to face where the JK nodes face (their rest rotation applied to the model's forward, +Y); the Jedi Academy model's rest facing comes from its own hips (up x (right - left)).
  - Head: the converter resets heads to upright and facing forward (right for standing JK models, whose head nodes carry no pose). For a lying model the head now takes the JK head node's facing and tilt, so it lolls back on the table instead of standing up off it.
  - Flatter: the drunk's raised right knee (0.04 above his hips in 1997) is lowered to a quarter (`--flatten 0.25`, joints above hip height only), and since the Jedi Academy Trandoshan is far bulkier than the 1997 slab (chest 0.058 deep vs 0.03), everything above hip height is squashed to 60 % (`--squash 0.6`, a static model, so only the vertices move). He now lies face up, low across the table (docs/screenshots/stage4-bar-drunk.jpg: start view and from above).
- Dom: "can you not see the way his body is contorted?" Copying the crude 1997 pose joint for joint onto a detailed character twisted him at the waist, hooked an arm back and folded the legs. Replaced with `--natural-lying` (ja_to_jk.py): after the usual fit the pose is thrown away and authored in the converter (upper arms flopped out flat, forearms hanging over the table's edge, thighs flat and a little apart, calves dangling off the end, head lolled to one side), then the body is laid on its back, turned to lie the way the 1997 body does (hips to head) and placed with the hips over the 1997 hips and the back on the table (the 1997 torso's lowest point). The flatten/squash options stay in the converter but the drunk no longer uses them. Static prop only: the skin weights don't matter at rest.

**Sun in the light bake** (day levels; the moon on the storm levels). `--sun AZ,EL,STRENGTH,R,G,B` (lightbake.py `add_sun`, also used by the probe and light volume bakes so characters and fog agree) adds a Blender sun from the direction of the level's sky preset (sithSky.c: day_broken 60/40, day_clear 150/55, storm moon 215/24 at 0.35), so baked shadows match the sky. It's left out of the calibration (that fits the recovered designer lights to the 1997 light). `bake_all.py` picks it per sky material (SUNS), strength 8 (`SUN_STRENGTH`).
- First try changed nothing (bake mean 0.3109 -> 0.3108): JK's sky is real geometry closing the level in like a lid, and it blocked the sun. Sky faces now pass shadow rays (Light Path "Is Shadow Ray" -> transparent) and still glow for everything else.
- Strength 3 barely showed on cargo; 8 reads as daylight: the yard's far wall sunlit with a crisp shadow edge on the floor, walls facing the sun in silhouette (docs/screenshots/stage2-sun-cargo.jpg). Rebaking the day and storm levels.

**Texture God textures were never drawn in game (fixed).** The HD loader matched textures by image hash (how every Texture God and palette-variant entry is keyed) but then pointed the texture at `jkgm_cache[file name]`, which created a new, empty entry, so nothing from the matched entry applied: no colour, no ORM or normal maps, no displacement. The engine silently fell back to the community upscale. Earlier checks read the loader's "match hash" log lines, which only say the hash was found. Now a hash match uses its own entry (jkgm.cpp, `jkgm_populate_shortcuts`). Found while adding parallax: a debug shader showed every surface reaching the shader with no displacement.
- Effect: ~500 level textures change. The tower's rock goes from smeared orange to carved rock (docs/screenshots/stage3-texturegod-tower.jpg); cargo and Barons Hed walls crisper, Yun's floor glossy and wet, Sarris wetter.
- Texture God turned water into grey icy rock (its gritty look): water, lava and slime textures are moved to an "excluded" list in the packs, so the community upscale shows (re-importing a run would need the same).

**Parallax from Texture God heights.** `tools/texturegod_heights.py` converts each pack entry's 16-bit height map (from its run folder) to 8-bit and adds `displacement_map` and `displacement_factor`: terrain textures (cliff, rock, ground, stone, sand, by name) 0.08 of a texture width, everything else 0.015. The shader's old screen-space parallax (inherited) is replaced: parallax occlusion through a tangent frame from screen derivatives (like the normal maps), up to 24 steps, fading out by 5 units, and it now shifts every lookup (colour, ORM, normals). Compared 0, 0.06 and 0.15 on the tower: the depth is subtle next to what the textures themselves add.
- Dom: hard straight seams where rock walls meet floors should get scattered rubble, on organic materials only (rock, cliff, dirt, sand, grass), never on metal or architecture. Folded into the terrain skin step (docs/stage3-terrain-plan.md).

**Terrain skin, first version (stage 3, option 2; branch stage3-terrain-skin).** `tools/lightbake/terrain_skin.py LEVEL` takes the organic faces (same name list as the parallax: rock, cliff, dirt, sand, grass; never metal or architecture), splits them into small triangles by longest-edge bisection (neighbours always share the new corners, and T-junctions in the level are split first, so nothing cracks), and moves every corner along the smoothed normal by two octaves of ridged noise (about 10 m and 4.5 m lumps). Writes `hd/lightbake/<level>/skin.npz` for the bake and `hd/jkgm/lightmaps/<level>.jkls` for the engine. The tower: 1,867 faces -> 540,000 triangles of about 2.3 m, 32 MB.
- Engine (std3D.c): the skin is drawn on the GPU from world positions; a new `u_worldSpace` path in default_v.glsl projects exactly as rdCamera/rdCache do (w = depth x far, depth -1/w), so it shares the depth buffer with the level. The fragment shader takes 1/depth from gl_FragCoord.w for it (stays right where GL clips at the near plane). After each render list, every skinned face the game drew gets its skin drawn with that face's texture, light map and averaged 1997 light; the flat face itself is dropped from the draw (degenerate triangle). So portal culling is free. `r_terrainSkin` (default 1, needs the light maps).
- The light bake (lightbake.py `build`) bakes skinned faces as their skin, smooth shaded, into the face's own light-map rectangle (planar projection, clamped), so the lumps get real light and shadow. bake_all.py runs the skin step before each bake.
- First try only bulged outwards (it had to cover the flat face) with 60 cm on walls: invisible. Now, with the flat face hidden, the relief is mostly inwards (walls up to 1 m in, 25 cm out; floors 6 mm in, 2 mm out): collision stays on the flat face, so outward bumps must stay under a player's width or Kyle clips into rock.
- Edges where terrain meets anything else are pinned. Edges against the sky lid are left free but only move outwards (a dip there would open onto the void behind the cliff). Even so the tower's skyline still reads straight: from below, outward movement barely changes the outline. Not solved.
- Result on the tower (docs/screenshots/stage3-terrain-skin-tower.jpg, 1997 / flat / skin): corners and the wall-floor join lose their ruler lines, walls get recesses and bows, but it is subtle next to what the Texture God textures already add. Cost about 15 % (144 -> 120 fps at 1280x960). Only the tower has a skin so far.
- Fixed on the way: the fog shader's uniform table had 16 slots for 21 uniforms (std3D.c, a write past the end since the fog volumes). Capture tool: `CAPTURE_PITCH` (head pitch; warps level the head). bake_all.py no longer treats the `--rebake` list itself as a level name.

**Crease rubble (Dom's idea; organic only).** `terrain_skin.py` also finds every concave crease where an organic floor (normal up) meets an organic wall (never metal or architecture; the tower has 507 units of them, the Maw 169) and scatters rocks along it: clustered with gaps, big ones tucked against the wall, small ones further out, each a random lumpy shape (icosphere with noise, squashed, two flat broken faces), sitting on the skin a quarter buried, textured with the wall's rock (triplanar at the wall texture's scale). `tools/blender/rubble_bake.py` bakes the light at every rock corner in the light-map scene (so each rock has its own shading, shadow and contact darkness) into `<level>.jklr`; the rocks also cast shadows into the light map. The engine draws a wall's rocks right after its skin (`u_worldSpace` 2: baked light from the vertex, no light-map lookup), so they come and go with the wall. Visual only, no collision.
- Sizes: Dom asked for tennis ball to basketball, then "bigger too": now 10 cm to 45 cm across, fewer tiny ones, less flattened, a quarter buried. The tower: about 13,000 rocks, 45 per unit of crease before clustering, 20 triangles for small ones and 80 for big; 93 MB sidecar.
- Bugs on the way: the first rock pass restored a colour attribute pointer while the rock buffer was still bound (the gun turned purple); the start view's only creases are hidden in a pit below the platform, which made it look like nothing was drawn. A debug colour that returns early from the world shader also breaks the fog pass (it reads the position outputs), so it can't be used to check visibility.
- docs/screenshots/stage3-crease-rubble-tower.jpg (1997 / no rubble / rubble).
- Dom: "make them denser". 80 rocks per unit of crease (was 45) with wider clusters and short gaps, capped at 40,000 a level (the tower hits the cap: 40,000 rocks, 1.3M triangles, 126 MB). Only rocks over 30 cm get the 80-triangle shape. No measurable frame cost on the tower (125-133 fps with or without). The small 20-triangle rocks read a little faceted (gem-like) up close.
- Dom: "smooth small rocks". The gem look had two causes: each triangle picked its own texture projection (the texture jumped at every facet edge), and per-pixel lighting used the flat facet normals. Now each rock has one texture projection (facing its open side, between up and out from the wall) and a smooth normal per corner; the rock file is version 2 (adds nx ny nz; 173 MB for the tower) and the normal travels in the depth, glow and light-map vertex slots, which rocks don't use, so the shader lights them smooth (`f_rockN`). Shapes unchanged (20 triangles under 30 cm, 80 above): giving every rock the 80-triangle shape came to 2.3M triangles. docs/screenshots/stage3-rubble-smooth.jpg.

**Skin and rubble on every level with organic terrain.** The material name list (inherited from the parallax step) was wrong for half its matches; checked against the textures: "wex" is metal wall panels (Escape house), "wst"/"wstn"/"waq"/"dtw" are Barons Hed buildings, "stn"/"ston" palace masonry (Yun, Boc, Jerec), "car3" machinery, "03wrck" stone with pipes. Organic list now: cliff, clif, rock, grs, grass, dirt, sand, mud, grnd, cave, plus 03wexrck. The same fix applies to the parallax (`texturegod_heights.py`): metal panels had been getting rock-depth parallax (0.08); now only 18 entries are terrain, the rest 0.015.
- Baked: 03katarn, 04escapehouse (cliffs only), 15maw, 16a/16bescapeship, 17a/17bsarris, 18ascend, 19a, 19b, plus 14tower from before. Barons Hed, Yun and the fuel station drop out (their matches were architecture). Rubble sidecars range 1 to 173 MB (about 800 MB in all, hd/ only).
- Checked at each level's start view (1997 / no skin / skin): no cracks or breakage anywhere; frame rate the same within noise (119-164 fps). The start views are mostly architecture, so terrain-specific views are still to pick for a showcase.
- Seen on the way, not from this change: Katarn's farm grass reads near black in the remaster under the storm sky (same with the skin off).
- Showcase attempt (docs/screenshots/stage3-terrain-showcase.jpg: tower x2, Escape house cliffs, the ascent, level 19; 1997 / flat / skin + rubble). Spots were picked automatically from the brightest rock clusters. Honest result: the flat and skin columns are nearly identical in all five; the jump is 1997 -> remaster (Texture God, lighting), and the wall relief is too gentle to read in a still while the rock-filled creases sit mostly out of frame. The tower crease close-up (stage3-crease-rubble-tower.jpg) is the only shot that clearly shows the new work. The Maw, Sarris and escape-ship spots can't be captured this way: those levels open on a cutscene camera, so the warp doesn't show.

## 2026-11-12 - First-person weapons from JK Enhanced

Looked through the community remasters in USEFUL STUFF before converting Jedi Academy guns: JK Enhanced (JKE.gob; also inside Jedi Knight Ultimate and the Jedi Knight Remastered packs, which credit "higher detail models from JKE") has every first-person weapon rebuilt in JK's own format: 10-35x the polygons (Bryar 76 -> 1,287 faces, rifle 75 -> 2,688), its own 256-1024 px 8-bit textures. Crucially it keeps JK's arm and hand nodes first, in the same order, and hangs the new gun parts under them, so JK's own weapon animations drive it with no conversion. Third-party mod assets: personal use only, never committed.
- `tools/jke_extract.py` pulls its 3do/ and mat/ into hd/models_src/jke. `tools/make_fp_hands.py --jke` builds our first-person arms (Kyle's sleeves, the bare hands) onto the JKE guns instead of the 1997 ones: JKE's hands (HAND_TEX, spread over hand, thumb and finger nodes) are removed, and the hand frame comes from the 1997 model's fingertip/thumb textures carried into JKE's hand joint (about 5 cm away from the 1997 one), then fitted onto JKE's whole hand surface (ICP; error 1-2 mm). Output hd/models_ja/fp_jke; `scripts/install_cast.sh fp_jke` installs it over the 1997 guns.
- Done: Bryar, stormtrooper rifle, bowcaster, repeater, rail detonator, concussion rifle; all load and animate in game (docs/screenshots/stage4-fpv-weapons-jke.jpg: 1997 / remaster with the 1997 gun / remaster with the JKE gun). Installed in gamedata/capture only so far.
- Not yet: the thermal detonator and sequencer (JKE adds extra hand poses, EMPTYHAND/EMPTYFINGERS, that need a look), the third-person guns, and HD textures for the JKE guns (their textures are 8-bit; a Texture God run would suit them). In the resting pose the hands sit mostly below the frame, so the hand fit isn't visible in these shots.
- Thermal detonator and sequencer charge (docs/screenshots/stage4-fpv-thermal-sequencer.jpg). The sequencer's 1997 hand has no fingertip texture, so the hand frame couldn't be found (that's why it kept its 1997 hand last time): with --jke, the hand points farthest from the wrist now stand in for the fingertips and the surface fit does the rest (error 1 mm). The JKE charge is a much nicer model but sits bigger in view than 1997's. The thermal detonator built on JKE came out with a near-black sleeve and the upper arm sticking up as a flap (JKE's shoulder joint is elsewhere), so instead `tools/swap_fp_device.py detv` keeps our finished 1997-based arms and swaps only the detonator for JKE's, moved from JKE's hand joint into ours. All eight JKE first-person weapons are now built (hd/models_ja/fp_jke) and in gamedata/capture.
- Texture God on the JKE gun textures (26, `--look remaster --tiling off --target 1024`: they're unwrapped atlases, not tiles; about 55-130 s each). The first run stopped silently after 12 (at the 1024 px rifle texture); a rerun skipped the finished ones and did the rest (24 PASS, 2 WARN). Imported as hd/jkgm/materials/texturegod_weapons. Two importer additions: `--mats DIR` (jkgm_signatures.py reads loose mod .mat files, not only the GOBs) and `--name-match`. Hash matching didn't apply to these (every level palette gives the same pixels, yet nothing matched in game), so they're matched by name like the character pack, which is safe because the names exist only in JKE. Also `--any-palette` for signing an entry under every level palette. Result (docs/screenshots/stage4-fpv-weapons-texturegod.jpg): a modest gain, crisper metal, a glass scope lens, more detail on the sequencer; the big step is the JKE models themselves.

### Desktop launcher fix (2026-11-13)
The first shell-script launcher flashed and quit: macOS blocks a new app from reading external drives ("Operation not permitted" on scripts/run.sh), and my earlier test ran it from a shell that already had drive access, so it missed this. The launcher now asks macOS to open OpenJKDF2.app directly (`open -a ... --env OPENJKDF2_ROOT=...`), which can read its own drive, so no permission prompt is needed. The log goes to ~/Library/Logs/JediKnightRemaster.log instead of logs/last_run.log. Tested by opening the app through LaunchServices (muted copy): the game started and loaded its GOBs.

### Big-screen frame rate (2026-11-13)
Dom's 7680x3240 ultrawide (25 megapixels) ran at about 11 fps maximized. Timed with scripts/capture.sh at that size (CAPTURE_SIZE=3840x1620, his play settings, vsync off), switching effects off one at a time:
- Light shafts were 70 of the 86 ms: 16 steps per pixel per light, each reading two full-size buffers at scattered places, at full window resolution. Now a quarter-resolution packed source (shaftsrc_f.glsl: glow, scene brightness, open sky), rays marched at half resolution from it, then blended up. About 3 ms, same look.
- The effect passes (scene copy, SSAO mix, reflections, fog volumes, smoke, haze, shafts, five bloom layers) blended into the grade buffer at window size even though the scene renders scaled down. The grade buffer is now the scene's size; the grade pass scales it to the window. Small gain.
- Auto render scale budget 14 -> 10 megapixels: no visible difference at 1:1 on that screen (8 starts to look soft), about 40 % faster.
Result: 86 ms (11.6 fps) -> 13-15 ms (about 70 fps) on the ultrawide; laptop size 24 ms -> 9 ms (41 -> 107 fps).

### Travel app: the whole game on the Mac's own drive (2026-11-28)
`scripts/make_portable.sh` makes `~/Applications/Jedi Knight Remaster Travel.app` (7.2 GB): the engine, gamedata/jk1 with the links run.sh makes followed into real copies (HD textures, light maps and probes, fog volumes, grade LUTs, HD cutscenes), minus the Windows-only GOG files. Nothing points back at the external drive (checked: no /Volumes paths in a test run's log). Saves and settings live in ~/Library/Application Support/Jedi Knight Remaster Travel, seeded once from the current profile, so rebuilding the app never wipes them; travel saves are separate from the drive copy's. Rebuilding copies only what changed (about 30 s from scratch). Jedi Knight only: no Mysteries of the Sith, other games, source assets or tools.

Also (2026-11-28): gamepad sticks were dead on desktop once a profile loaded (profiles never save axis binds and loading one wipes them; iOS/Android already re-added them). sithControl_RestoreAxisBindings() now runs on every platform except the retro homebrew builds. An Xbox Series X controller is detected and works.

### Third-person and pickup weapons from JK Enhanced (2026-11-28)
JKE's held guns (`<w>g.3do`) and pickups (`<w>p.3do`) for all eight weapons: 5-20x the 1997 polygons, one texture each, and no hand in them (the 1997 held guns carried a low-poly hand we strip), so they drop straight onto Kyle's right-hand joint. Sizes are close to the 1997 ones (up to about a third longer). `tools/jke_tp_weapons.py` collects them into hd/models_ja/tp_jke; `scripts/install_cast.sh tp_jke` installs them. Five share textures with the first-person guns (already Texture God'd); the Bryar, E-11, bowcaster and the detonator pickup's belt use third-person-only textures, run through Texture God (4 PASS) into a new pack, `texturegod_weapons_tp`, matched by name.
- Checking it needed a new capture option: the third-person camera sits behind Kyle, so the gun in his hands is never in view. `CAPTURE_CAMOFF="x y z"` (with CAPTURE_CAMERA=1) puts the camera at that offset in Kyle's frame, looking back at him. Very close views exaggerate a gun pointing at the camera (the Bryar looked huge at 15 cm); from 30 cm it reads right.
- docs/screenshots/stage4-tp-weapons-jke.jpg (1997 / remaster, E-11 and Bryar). The pickups on the floor aren't checked in a capture yet.

### Procedural water, first pass (2026-11-28)
Dom chose water first of the procedural surfaces (docs/stage3-grass-plan.md). Water textures in the game: `00fwater`, `00fgwat01`, `00fgwat03`, `13fwater`, on Katarn's farm, the escape house (the most, 313 faces), Barons Hed (canals), the tower and Sarris.
- Engine: a small name table in std3D.c (`std3D_SurfaceFxForName`, prefix match) tags textures with an effect; the tag rides on the texture (`surf_fx`) and goes to the world shader as `u_surfFx` per draw. HD textures are preloaded at level load by jkgm.cpp, which never passes the material, so textures start "unknown" (-1) and rdMaterial_AddToTextureCache looks the name up on first use.
- Shader: ripple slopes from seven travelling waves in world space (31 cm to 1.7 m wavelengths, deep-water speed, slightly slowed, coordinates wobbled so the sines don't read as a grid), each faded out before it gets finer than a pixel. Smooth and non-metal, so per-pixel highlights and the screen-space reflections pick up the ripples. Body colour from a heavily blurred version of the 1997 texture (its printed foam fought the ripples) with 18 % of the detail, darkened by fresnel. On sky levels it mirrors the volumetric sky (sky colour pulled into `skyColor()`), and the reflection pass adds walls, people and lights on top. New uniforms: `u_camWorld` (camera position, for world-anchored ripples) and `u_skyOn`.
- No measurable frame cost on Barons Hed (85-87 fps at the capture size, same as before).
- Clip: logs/captures/water-clip.mp4 (not in git). Next: Dom's verdict, then the indoor water (escape house, tower) which has no sky to reflect.
- v2 (Dom: "more modern and less like a texture, with 3D displacement"): the 1997 texture now only gives the water its average colour (lowest mip), and the water moves in 3D. `tools/lightbake/water_mesh.py` cuts every water face into a fine watertight mesh (the terrain skin's subdivision; 30 cm triangles, coarser on big lakes to stay near 400,000-700,000 a level) into `hd/jkgm/lightmaps/<level>.jklw`; the engine draws it in place of the flat faces, the same way as the terrain skin (loaded and drawn even on levels with no skin). The vertex shader lifts it with a swell of three long waves (2.3-6 m, 2.5-6 cm high) and the fragment shader adds the same waves' slopes to the ripple normals, so light and geometry agree. The swell is calmed to nothing within 1.2 m of the water's edge (a per-corner weight stored in the mesh's u), or it dipped below the banks and opened a dark seam. The finest chop is softer (it read as a texture), and texture parallax is off on water. Collision stays on the original flat faces. No measurable frame cost (Barons Hed 84 fps at the capture size, with 685,000 water triangles in the level).
- Indoor water: the tower has a sky preset, so its covered pool mirrored the storm sky and read as flat blue. `water_mesh.py` now casts 32 rays upward (within 70 degrees of vertical) from each water face through the level and stores the share that reach a sky face or nothing (the mesh's v): the tower's pools see 0-9 % sky, Barons Hed's canals 0-100 %. The shader blends between the open look (body plus mirrored sky) and the covered look (darker, less saturated body plus a sheen of the room's baked light at grazing angles; the reflection pass adds walls and lights) by that value. Flat water faces without a mesh use all or nothing by whether the level has a sky.
- Dom: outdoor water "nailed"; indoors "needs a bit more light sparkling". Covered water now ripples 1.7x harder (the chop, not the swell) and catches the room's baked light as glints, as if from the lights overhead: a broad sheen plus sharp points that dance with the ripples (reflection vector against up, powers 24 and 220). Homepage: docs/screenshots/stage3-water-barons.jpg and .mp4 (Barons Hed, 1997 vs remaster), README and milestones put straight onto main (docs only; the code stays on the `water` branch).

### Metal, stages 1 and 2: measuring, and MetalFX upscaling (2026-11-28)
Dom: "let's move to Metal" / "whatever makes sense": stages 1 and 2 of docs/metal-plan.md first.
- Stage 1, per-pass GPU timers: tried in the engine with OpenGL queries. Apple's OpenGL on Apple Silicon returns garbage for GL_TIMESTAMP and zero for GL_TIME_ELAPSED, so per-pass GPU timing has to wait for the Metal renderer (Metal has real GPU timestamps). Reverted. Costs are measured the way that works: frame time with each effect switched off in turn (a sweep at laptop and ultrawide sizes, two levels).
- Finding on the way: with Dom's own saved settings the ultrawide runs at 105 fps and the frame time doesn't move even when the 3D scene renders at 1/16 of the pixels (laptop size: 4.4 ms). Everything left there scales with the window (clearing, grading onto and presenting a 25-megapixel window, the HUD), not with the scene. The full remaster look (`remaster 1`) is GPU-bound: 37 fps on the ultrawide.
- Stage 2, MetalFX (`src/Platform/macOS/std3D_metalfx.m`, `r_upscaler`, on by default): the grade pass draws the finished frame at the render size into an IOSurface that Metal shares; MetalFX's spatial upscaler writes a window-sized IOSurface; OpenGL blits it onto the window and the HUD is drawn on top at full resolution. With the upscaler on, the scene renders at most two-thirds of the window's width and height and at most 6.25 megapixels, never below half (the ultrawide renders 3849x1623). Quality: at 1:1 on the ultrawide practically identical to the 10-megapixel render, edges a little crisper.
- First version waited for Metal every frame (glFlush, then waitUntilCompleted): 37 -> 43.5 fps on the ultrawide, 53 -> 70 at laptop size. Now double-buffered: frame N's upscale runs on the GPU while frame N-1's finished one is shown, one frame of extra latency instead of a stall: 37 -> 53 fps (+43 %) on the ultrawide and 53 -> 101 fps (+92 %) at laptop size, full remaster look. Needs the grade pass on (the upscaler sits between it and the window). Spatial only; the temporal mode needs motion vectors (stage 3).

### Metal stage 3, step 1 begins: the graphics layer (2026-11-28)
- Effect costs with the full remaster look and MetalFX on (frame time with each effect off; laptop 1728x1000 and ultrawide 3840x1620 points, Nar Shaddaa and Barons Hed): all on 8.7-9.9 ms laptop, 17.4-18.9 ms ultrawide. Per-pixel lighting is about half the frame (off: 4.3-4.8 / 8.4-8.7 ms; it also switches off haze, shafts and fog, which depend on it). Haze is the costliest single effect (2.0-2.8 ms laptop, 5.8-5.9 ms ultrawide), then bloom (1.0-2.3 ms), the volumetric sky (0.7-1.3 ms), reflections (up to 0.8 ms); SSAO, fog volumes, smoke, light maps and the terrain skin are within noise. (Grade off looks "slower" only because MetalFX needs the grade pass.) So the targets for the Metal rebuild are the world shader and the haze chain.
- `src/Platform/gfx.h` with `gfx_gl.c`: textures first. Converted: the scene's six render targets, the effect buffers, the fixed textures (blank, palettes, light table, noise), light maps, the grading LUT. Each with exactly its old settings (including the ones never set, e.g. the light map table's default repeat wrap); the layer uploads tightly packed rows. Checked by pixel comparison: old vs new differs no more than two runs of the same build do (mean 0.9-1.3 vs 0.5-1.4 out of 255 at the Nar Shaddaa start; the animated water view is too noisy to use). Katarn's light maps load the same (frame brightness 65.3 vs 65.0).
- Slices 1c-1e: sky noise, software-world, cutscene and fog-volume textures; the world texture cache (palette and true-colour); the UI bitmap cache; the HD loader (jkgm.cpp: albedo, emissive, displacement and material maps). True-colour textures are now created in one call with their final settings (`std3D_TrueColorTexDesc`: repeat, full mip chain, filtered and anisotropic when filtering is on) instead of upload-then-adjust. Kept on purpose: palette textures still take their filter from the slot's previous true-colour flag, as before. Layer additions: 3D mip generation, BGR uploads, updates with a row stride. Checks: the 1997 look matches an old-build run exactly (runs land in one of two animation phases; same phase = mean difference 0.000); remaster and Katarn within run-to-run noise.
- Left in raw OpenGL for the next slices: changing the filtering of existing textures when the setting changes, the menu and overlay textures in stdDisplay.c, all texture binding, then buffers, shaders, framebuffers and draw state.
- Slice 1f: filtering changes on existing textures (`gfx_TexSetSampling`; anisotropy 0 now means "leave", 1 an explicit reset, sent only where supported, as before) and `std3D_SetTrueColorFiltering` removed; the menu and overlay textures (stdDisplay.c), created empty and uploaded with SDL's row pitch (the old upload relied on OpenGL's default 4-byte row alignment matching it); the per-frame menu upload; and every "select unit, then bind" pair (38) as `gfx_TexBind`/`gfx_TexBind3D`. 36 bare binds (onto whatever unit is active) wait for a slice of their own. Check: 1997-look captures from the new build land exactly on old-build frames (mean difference 0.000 against the same animation phase); remaster and Katarn within run-to-run noise.
- Slice 1g: every remaining texture bind and unit select (OpenGL's "selected unit" model is kept in the layer, `gfx_TexUnit` / `gfx_TexBindActive`, so std3D's binding order carries over exactly; a Metal backend tracks the unit), the HD loader's binds, and all 26 texture deletions (`gfx_TexDelete`, which leaves the caller's handle as it was). std3D.c and jkgm.cpp now make no texture calls of their own. Check: 1997 look matches old-build frames exactly; remaster and Katarn within noise.
- Slice 1h: the last live texture calls: per-frame palette and light-table uploads, the software-world and overlay frames (uploaded with SDL's row pitch), and the sky panorama's sampling (new wrap mode 2: horizontal only, for the 360-degree panorama). Every texture operation in the renderer now goes through the layer; the only raw ones left are in disabled (#if 0) blocks. Checks as before: exact on the 1997 look, noise-level on the remaster and Katarn's sky.
- Slice 2: buffers, vertex attributes and draws (171 calls: buffer create/bind/fill/delete, 41 attribute layouts, attribute enables and constants, indexed and array draws, the vertex array object). OpenGL's bound-state model kept in the layer as for textures. Converted by a small parser (the multi-line attribute calls carry comments). Checks: 1997 look exact against an old-build frame; remaster within old-to-old noise; Barons Hed's water mesh and the tower's skin draw correctly. (Note for future checks: macOS file names ignore case, so capture tags `A` and `a` are the same file.)
- Slice 3: shader programs and parameters (210 calls): `gfx_ProgramLoad(pathBase)` builds a program from <base>_v.glsl + _f.glsl (a Metal backend will load its own shader of the same name), program use and delete, parameter and attribute lookups by name, and every uniform setter (OpenGL signatures kept). Checks: 1997 look exact against old-build frames; remaster and Katarn within noise; the MetalFX path still renders.
- Slice 4: draw state (103 calls): blend factors and equation, depth test and depth writes, culling, the blend/cull/depth/scissor switches, the sky's scissor rectangle, clear colour and clears. Only the values the renderer uses exist in the layer (4 blend factors, 2 depth tests); anything else would stop the conversion script rather than be guessed. Checks: 1997 look exact against old-build frames; remaster and Katarn within noise; Barons Hed with MetalFX renders correctly.
- Slice 5: render targets (framebuffers, colour attachments, depth buffers, completeness, how many outputs a pass writes, binds, viewports, readback, mip generation on the bound texture, the anisotropy query). **Step 1 is done**: std3D.c and jkgm.cpp have no live OpenGL calls left (a scan that skips comments and disabled blocks finds none); every texture, buffer, attribute, draw, program, uniform, state and target operation goes through `src/Platform/gfx.h` (gfx_gl.c is the OpenGL side). Still OpenGL by nature: window and context creation (Window.c), shader compiling (shader_utils.c, used by gfx_gl.c) and the MetalFX bridge. Checks: 1997 look exact against old-build frames; remaster and Katarn within noise; a 1366-wide MetalFX capture reads back correctly (the second screenshot path now also reads tight rows).

### Metal stage 3, step 2a: the Metal app runs (2026-11-28)
- `scripts/build.sh metal` builds `OpenJKDF2-Metal.app` from `build_metal/` (CMake option OPENJKDF2_METAL: `src/Platform/Metal/gfx_metal.m` replaces `gfx_gl.c`; both gitignored outputs). `scripts/capture.sh` runs it with `CAPTURE_BIN=metal`. The OpenGL app stays the one the launcher opens.
- Window.c in the Metal build: a small macro block (like the iPhone build's) turns the OpenGL context and swap calls into layer calls (`gfx_WindowAttach`, `gfx_Present`, `gfx_SetVsync`) and the window flag into SDL_WINDOW_METAL; GLEW isn't initialised; the HD loader's pixel-unpack helper compiles to nothing; the MetalFX bridge is off (it shares OpenGL images).
- gfx_metal.m, first version: Metal attached to SDL's window (CAMetalLayer), the window target is our own texture the size of the drawable (so the HUD and captures can use it), clears, present (copy to the drawable), and readback in OpenGL's row order. Everything else keeps the state the renderer reads back and hands out handles, but doesn't draw yet.
- Bugs on the way: GLEW crashed with no OpenGL context; the pixel-unpack helper called OpenGL directly; and the window target came out as an old framebuffer after the window was rebuilt, because OpenGL silently re-binds the window when the bound framebuffer is deleted and the Metal layer didn't. The Metal layer now mirrors that rule.
- Check: the Metal app loads Nar Shaddaa, runs the capture at 120 fps (vsync) and quits cleanly; with `CAPTURE_METAL_TESTCLEAR=1` the captured frame is exactly the test colour (26, 77, 204 = 0.1, 0.3, 0.8), so clear -> present -> readback works end to end. Metal code (the new layer and the MetalFX bridge) is now built with ARC; the bridge was keeping command buffers across frames without owning them. The OpenGL app still matches old-build frames exactly and MetalFX runs as before.
- Next (2b): textures, buffers, shaders and draws on Metal, starting with the 2D path (menus, HUD), shaders hand-written in Metal Shading Language next to the GLSL.
- Step 2b: the Metal layer draws. gfx_metal.m now mirrors OpenGL's model in full: textures and samplers (formats Metal lacks are converted on upload: 3-byte RGB and the packed 16-bit formats to RGBA8, RGB float to RGBA, with OpenGL's 5/6-bit expansion), mip generation, buffers (a new buffer per upload, like OpenGL's orphaning), per-attribute vertex layouts with constant values for disabled attributes, programs from hand-written Metal shaders (resource/shaders_metal/<name>.metal, read from the bundle; vmain/fmain, one parameter struct at buffer 1 whose members are found by reflection, so the renderer's existing name lookups work), cached pipeline and depth states, render targets with clear-on-load, viewport and scissor (OpenGL's bottom-up y converted), cull mode with OpenGL's counter-clockwise front face, indexed and array draws. Ported so far: menu.metal and ui.metal; every other program loads as "not drawn". OpenGL depth (-w..w) is converted to Metal's (0..w) at the end of each vertex shader.
- Check: in a level capture the HUD (health/shield gauge, ammo counter) is pixel-identical to OpenGL's (0 difference over 32,000 HUD pixels); the world is still black on Metal. The menu shader is ported but not yet checked (captures go straight into a level).
- Known, for step 3: Metal stores offscreen render targets top-down, OpenGL bottom-up; the window is handled, offscreen targets get flipped when the world and effect chain move over.

### Metal stage 3, step 3: the world and every effect on Metal (2026-11-28)
- `tools/glsl2metal.py NAME` translates a GLSL pair to resource/shaders_metal/NAME.metal. GLSL lets helpers use uniforms, textures and inputs as globals; Metal doesn't, so each stage becomes a context struct whose members are those globals and whose member functions are the GLSL functions (uniforms read through macros from the parameter struct). It also converts types, texture calls (sample, level, gradient, gather, size, texel fetch), out/inout parameters, functions taking samplers, array constructors, top-level constants (to program scope), drops forward declarations, and adds GLSL's radians and vector comparisons. glslang/SPIRV-Cross weren't installed (installing them is a download), so this was the route that needed nothing new; a small runtime compile checker (Swift, makeLibrary) gives the compiler's errors without launching the game (the offline Metal compiler isn't installed either).
- Render-target orientation: offscreen targets are drawn Y-flipped (`gfx_yflip`, set by the layer per draw) so they're stored bottom-up like OpenGL's and every effect samples them the OpenGL way; gl_FragCoord.y and dFdy are corrected to match, the viewport and scissor use OpenGL's y there, and the front face becomes clockwise. The window isn't flipped.
- All 14 programs translate and compile. The 1997 look on Metal is within 0.13/255 of OpenGL's (the rest is single-texel rounding where a nearest-filtered texture lands on a texel edge). The full remaster look (light maps, per-pixel lights, reflections, haze, bloom, grade, sky) matches OpenGL by eye.
- Speed, full look on the ultrawide (3840x1620 points, upscaler off): Metal 41.8 fps, OpenGL 39.1 fps, before any Metal-specific work (tile memory, merged passes, MetalFX on Metal).

### Metal stage 3: native MetalFX and the menus on Metal (2026-11-28)
- MetalFX now runs natively in the Metal build. gfx_metal.m implements the same three functions the OpenGL bridge does (`std3D_MfxAvailable`, `std3D_MfxPrepare`, `std3D_MfxUpscaleTo`), so std3D.c is unchanged apart from no longer switching the upscaler off for Metal. The grade pass draws into a render-size target stored top-down like the window (a `noFlip` target), and MetalFX's spatial scaler writes straight into the window target; the HUD is drawn on top as before. No shared IOSurface, no cross-API wait, no frame of latency. The bridge (std3D_metalfx.m) is left out of the Metal build.
- Speed, full remaster look, Nar Shaddaa start: ultrawide (3840x1620 points) Metal + MetalFX 59.6 fps vs OpenGL + bridge 53.4 vs Metal without the upscaler 38.9; laptop (1728x1000) 107.8 vs 105.8 vs 58.8. Image matches the OpenGL + bridge one by eye (same orientation and sharpness).
- Menus on Metal were black. OpenGL's texture calls (create, upload, sampling change, mip generation) also bind the texture to the active unit, and std3D relies on that: the menu buffer is uploaded each frame and drawn without a separate bind. The Metal layer now has the same side effect (`gm_BindSideEffect`). Level captures are unchanged.
- `scripts/capture.sh` gets `CAPTURE_MENU=1`: launches without a level, skips the intro as Escape would, and shoots the menu (`CAPTURE_DELAY` s later). The OpenGL app stalls in menu captures (it hides its window in capture mode, and the GL menu loop seems to stop presenting); not chased, since the menu is a Metal check.

### The launcher opens the Metal app (2026-11-28)
- With native MetalFX the Metal app is the fastest build (59.6 vs 53.4 fps on the ultrawide) and draws menus, HUD, world and effects, so `scripts/make_launcher.sh` now makes the Desktop launcher open `OpenJKDF2-Metal.app` (falling back to the OpenGL app if the Metal one isn't built). `RENDERER=gl scripts/make_launcher.sh` makes a fallback, "Jedi Knight Remaster (OpenGL).app", in ~/Applications. `scripts/make_portable.sh` copies the Metal engine into the Travel app when it's built (else OpenGL); the Travel app was rebuilt and its Metal engine starts and plays the intro.
- `GAME=mots scripts/make_launcher.sh` makes "Mysteries of the Sith Remaster.app" on the Desktop (MotS GOG icon, data in gamedata/mots, `-motsCompat`). It also makes the links `run.sh mots` would (grading, HD packs and light maps, HD cutscenes), since the launcher can't write to the drive. It sets OPENJKDF2_ROOT as well as OPENJKMOTS_ROOT: the engine picks its data folder before it reads `-motsCompat`, so at that point it reads the Jedi Knight variable. After a rebuild macOS may hold either launcher at startup (stuck opening the data folder, no window) until its access prompt for the drive is answered.
- Found while checking: an app opened through macOS (as the launcher does) waits at startup for the "access files on a removable volume" permission whenever it's a freshly built binary, for both the OpenGL and the Metal apps. Builds are signed ad hoc, so macOS treats every rebuild as a new app. Captures don't hit this because they start from a shell that already has access. Fix options: click Allow once per new build, or sign builds with a stable development identity so one Allow lasts (not done: needs Dom's OK to use his signing identity).

### Bake gain for the ascent; the cargo ship needs something else (2026-11-28)
- 18ascend: light maps made the start view darker than the 1997 light (frame brightness 36.7 vs 47.2). `bakeGain` 1.6 in atmos/18ascend.json brings it to 46.6 and keeps the baked shading (docs/screenshots/stage2-bakegain-ascend.jpg: no light map, gain 1.0, gain 1.6). 1.8 overshoots (51.3).
- 10cargo: gains 1.0, 1.8 and 2.5 give the same frame (10.4-10.7 vs 24.5 without light maps), so the dark part of the start view isn't coming from the light map (the girder room whose designer lights weren't recovered, lit only by the 0.35 x 1997 fill floor). Left as is; it needs a rebake with lights placed by hand or a higher fill for that level.

### Broken textures after loading a save: saves store materials by slot number (2026-11-28)
- Dom's "textures broken again" (Metal launcher, earlier once on OpenGL): his game continued from `_JKAUTO_01narshadda.jks`, written at 08:19 by an earlier setup. Reproduced with a new capture option, `CAPTURE_SAVE=/path/file.jks` (restore that save once the level is up; `CAPTURE_SAVE=@roundtrip` saves and restores within the run): the same wrong textures and white blow-out on OpenGL and Metal, and even in the 1997 look. Not the renderer, not settings, not HD files.
- Cause: a save records each surface's material as its slot number in the level's material list (sithDSS: `material->id`, restored with `sithMaterial_GetMaterialByIndex`). The level's list skips materials already loaded by the shared static world (weapons and models) and only appends the rest, so when installed content changes (today's third-person guns, or the 1997 vs remaster setup), slot numbers shift and older saves put the wrong material on surfaces.
- Checks: a save made and restored by the current setup is exact (mean difference 0.77, i.e. noise; 0.11 in a new session). Dom's older autosave: 30.5. A save made with the 1997 look and restored with the remaster look: broken the same way Dom saw.
- Fixed (Dom's OK, it extends the save format): every save now starts with a material-name table (message 0x4D41, only written to save files: per chunk a count, then slot id and file name for each material of the level and the static world). On restore the table fills a saved-slot -> current-slot map by name (`sithMaterial_RemapAdd`), which `sithMaterial_GetMaterialByIndex` uses while the save's messages are processed; materials that moved between the level and static lists are found too. Saves without the table (all older ones) load exactly as before.
- Checks: a 1997-setup save restored with the remaster look now matches a fresh start (mean difference 1.48 on OpenGL and Metal, i.e. noise; 62.3 before the fix); a same-setup round trip is still exact (0.77); an old-format save still restores as before (0.09).
- Old saves can't be repaired (they don't say which material was in which slot). Dom's 08:19 autosave stays wrong: start the level once to replace it. Every save from now on survives content changes.
- Also: Dom's controller jump moved from Y to A (A was "use last item", now on Y). That's in his player profile (Dom.plr, not in git), main and Travel copies.

### Aim zoom on the left trigger (2026-11-28)
- Dom: left trigger to zoom in slightly like GTA, right trigger to shoot (both triggers fired before: right = fire, left = alt-fire). Holding the left trigger now eases the first-person view in to `g_aimZoom` x the FOV (default 0.7; 1 turns it off) over about 0.18 s with a smoothstep, and back out on release (`sithCamera_AimZoom`, run with the first-person camera each frame). The engine's own zoom (sithCamera_SetZoom/UpdateZoom) is the Mysteries of the Sith scope and binocular system, so this is separate and steps aside while that one is active. The held weapon scales with the view, which reads like raising it to aim. docs/screenshots/aim-zoom.jpg.
- Alt-fire moved to the left bumper (it was "previous weapon"; the right bumper still cycles weapons), in the controller defaults (SDL2/stdControl.c) and in Dom's profile (main and Travel copies, backed up). `CAPTURE_AIMZOOM=1` makes captures act as if the trigger is held.
- Look speed while zoomed (Dom: yes): turning and looking up/down are scaled by the current view fraction (`sithCamera_aimZoomLook`, 0.7 fully zoomed, 1 otherwise), so the world moves across the screen at the usual speed and aiming is finer. Done in sithControl's three axis readers (GetAxis, GetKeyAsAxis, GetKeyAsAxisNormalized), which every turn and pitch path goes through (sticks, mouse, keys); outside the zoom the scale is exactly 1.

### Procedural screens (2026-11-28)
- From the procedural surfaces plan (docs/stage3-grass-plan.md), the shader-only item after water. Of the 12 "screen" textures only five are real displays (09wcomp2, 16wscrn1-3, 18wscrn1); four are computer banks covered in indicator lights (00wcomp1-4) plus 09wcomp1; 00wcomp5 (plain panel) and 01wcomp1 (a girder) are left alone.
- Effect 2, displays: self-lit (mostly the texture's own colour, not the room's light), CRT scanlines at two per 1997 texel row (faded out by their screen-space width before they'd shimmer; the derivative is taken outside the branch), a slow rolling refresh band, a faint flicker, and a little glow into bloom. Effect 3, computer banks: the bright or saturated texels (the indicator lights) blink on and off, each cell on its own random rate (0.4-2.6 per second), glowing when on. Both work from the texture's colour and coordinates, so 1997 and HD textures behave the same; remaster look only. Material table in std3D.c (`std3D_aSurfaceFx`), shader in default_f.glsl (and the Metal translation). `r_screens 0` turns them off.
- docs/screenshots/stage3-procedural-screens.jpg: the cargo ship's computer wall and the escape ship's display, 1997 vs remaster. Cost: within noise (119-121 fps either way at 1280x960).
- Captures: `CAPTURE_CMDS=eriamjh` (fly mode) keeps a warped camera from falling during clips.
- Next from the plan: grass (needs a new sidecar file and a draw pass, so its own go-ahead), rain.

### Grass blades on Katarn's farm (2026-11-28)
- Dom: go ahead (plan: docs/stage3-grass-plan.md). Grass textures by eye: only `03fgrs02` (77 faces) is grass on the farm; `03fgrss` (3) and `03fgrdn` (5) are included by name. Their floor area is about 5,600 m2.
- Generator `tools/lightbake/grass.py <level>` writes `hd/jkgm/lightmaps/<level>.jklg` (gitignored, skin sidecar layout, 10 floats per vertex: root, ground UV at the root, corner offset from the root, rank, height along the blade). Roots sit on the terrain skin's triangles where the face is skinned (80 of 85 grass faces), else on the flat face. Density follows the green in the HD albedo (so tufts grow in the green patches, not on bare earth) with a little clumping; tufts of 3 tapered blades (3 triangles each), 8-20 cm tall, leaning a little. Katarn: 188k tufts, 565k blades, 203 MB.
- Engine: one more pass in the terrain skin's per-surface machinery (`u_worldSpace 3`), so it gets portal culling, the face's texture, vertex light and light-map lookup for free; unlike the skin, the grass face itself stays. Distance: blades are stored in random-rank order per face; the engine draws the first share of a face's blades by its nearest distance (all within 6 m, none past 35 m) and the vertex shader shrinks each blade near its own cut-off, so the field thins evenly with no popping. Wind in the vertex shader: slow gusts rolling across the field plus a small flutter per blade, bending from the root (tip most); `r_grassWind` scales it, `r_grass 0` turns grass off.
- Shading: each blade gets its own green (random between a dark and a yellowish green) with 30% of the ground colour under it, darker at the root, lit with the ground's up normal (like the ground), matte (no wet glints, which sparkled on distant blades).
- Bugs on the way: (1) thin, edge-on blades give NaN from screen-derivative maths (face normal, the HD normal map's tangent frame), which the fog and reflection passes smeared into black blocks; grass now skips the normal map and its G-buffer outputs are cleaned with explicit isnan/isinf (a "not greater than" guard was folded away by the compiler's fast maths). (2) The rubble pass leaves its per-vertex glow input on, so grass read blade data as glow and came out white; the grass pass now turns it off.
- Also changed: the terrain skin, water meshes, rubble and grass now load with every level whether or not light maps are on (they used to come only with the light map file; Dom's profile has light maps off, so he wasn't getting the water swell or skin).
- Cost: within run-to-run noise at 3840x1620 (25.5-26.8 ms on and off). docs/screenshots/stage3-grass-katarn.jpg (1997 vs remaster). Capture sequences now wait for their frame writers (clips were cut short).

### Lush grass: grown around the camera from a grass map (2026-11-28)
- Dom: "more realistic looking lush grass rather than weird random strands". The first version stored every blade per face: 565k blades already took 203 MB, and over 5,600 m2 that is only about 100 per m2, in patches. Lush lawn needs several hundred per m2 everywhere, which can't be stored. Replaced with the usual modern approach:
- `tools/lightbake/grass.py` now bakes a grass map (`.jklg` version 2): a top-down float texture over the grass area at 8 cm (Katarn: 1401x1160, 112 x 93 m, 26 MB) with the ground height (from the terrain skin's triangles, so blades root on the lumpy ground), grassiness (0.7-1 on grass, fullest on the texture's green, soft edges), the face it belongs to (+1, for light-map lighting) and the 1997 light; plus the list of grass faces.
- Engine: a blade field built once (`std3D_GrassField`): two square tiles of 26,000 tufts of 3 blades each, a dense 10 m tile (about 780 blades per m2) and a 32 m one (about 75 per m2, wider blades). Drawn in one call per frame when a grass face is in view (`u_worldSpace 4`). The vertex shader moves each tuft to its tile copy nearest the camera (blades stay put in the world as the camera moves), drops it on the map (linear sampling, so heights follow the skin), and keeps or shrinks it by rank: fewer where the map is less grassy and with distance (the near tile hands over to the far one at 3-4.5 m, which fades out by 15 m). Heights 6-15 cm, scaled by grassiness and a slow patch noise; wind as before. Blade colour: per blade between a dark and a yellowish green, drier patches from the same noise, 15% of the ground texture.
- Grass ground (`u_surfFx 4`, the grass materials, only where the level has a grass map and `r_grass` is on) is darkened to turf, so no bare floor shows between blades.
- Graphics layer: the vertex shader now reads a texture (the grass map), a first. tools/glsl2metal.py passes vertex-stage textures into the Metal vertex function at the same slots as the fragment stage, and gfx_metal.m binds textures the vertex function reads on the vertex side too (from pipeline reflection).
- Cost: about 1 ms at 3840x1620 on Metal (17.8 vs 18.0-19.6 ms, noisy), 0.3 ms at 1728x1000 on OpenGL. docs/screenshots/stage3-grass-katarn.jpg updated (1997 vs remaster).

### Rain on the storm levels (2026-11-28)
- From the procedural surfaces plan. Levels: Maw, both Sarris levels and the ascent (the storm sky) at full rain, Katarn's farm (overcast) at 0.45; per level as `"rain"` in atmos/<level>.json, `r_rain` and `r_rainAmount` in game.
- `tools/lightbake/rain.py` bakes a shelter map (`.jkrn`): top-down at 30 cm, the highest solid surface at each spot (not sky ceilings or see-through faces), grown by a cell at roof edges. A drop shows only above it: rain in the open, none under roofs, bridges or indoors, and drops end where they land. 0.3-15 MB per level.
- Engine: a rain field built once (`std3D_RainField`): 44k streaks in a 12 m tile (falling through a 14 m column around the camera) and 36k in a 40 m far layer (25 m column, wider, dimmer), handing over at 3.5-5.5 m, each fading at its tile edges and column top and bottom so the rain has no boundary. New shader pair `rain_v/f.glsl` (and its Metal translation): streaks repeat around the camera (fixed in the world), fall at about 8.5 m/s with a little wind slant, face the camera and stay at least a pixel wide.
- Depth: tested in the shader against the camera-space depth the scene writes into the reflection buffer, not the depth buffer: the sky is a real ceiling face a few metres up, which hid every drop above it (a hard line across Sarris's rock). And drawn after the haze, straight into the composited image: drawn into the scene before it, haze treated drops over the sky as being as far as the sky and fogged them out. Streaks stop a few cm above the surface they land on (on it, a roof slab seen from below has the same depth as the drop ends). Without the G-buffer it draws into the scene with the depth buffer instead.
- Bugs on the way: the viewport was the canvas size, not the scene buffer's (render scaling), which squeezed the rain into the lower left. And the per-level atmosphere settings (rain, and Katarn's light map `bakeGain`) were only read when haze, fog or light shafts were on: they now load with every level (`sithAtmos_LoadLevelSettings`).
- Checked: no rain at two indoor spots on Katarn's farm (a third, a room open to the outside, correctly shows rain beyond its opening). Cost about 1.2 ms at 3840x1620 on Metal. docs/screenshots/stage3-rain-sarris.jpg.
- Then (Dom: go for it) splashes and soaked ground. Soaked ground in the world shader (`u_rainWet`, the shelter map bound to the world program on unit 12): floors that are the top surface at their spot and face up get much smoother (so the reflection pass reflects them), 30% darker, and rippled: rings spreading from a random point in each 11 cm cell, one after another, bending the normal (faded out with distance before they'd shimmer). Indoors and under roofs nothing changes (checked: two indoor floors on Katarn's farm unchanged within flicker). Splashes: the near rain layer drawn a second time in splash mode, each drop making a small burst facing the camera where it lands, widening and fading over 0.15 s (it keeps falling unseen below the ground until it wraps round), within 4 m. Rain with all of it: about 0.9 ms at 3840x1620 on Metal. The side-by-side now shows the soaked version.

### Cargo ship: a per-level light map fill (2026-11-28)
- The cargo ship's start (the girder room) came out far darker with light maps (frame brightness 10.3 vs 24.9 with the 1997 light) and a gain doesn't help: the bake has no light there (its designer lights weren't recovered), so the game shows only the fill floor, 0.35 x the 1997 light. New per-level `"lightmapFill"` in atmos/<level>.json (read with every level, `sithAtmos_LoadLevelSettings`; `r_lightmapFill` still overrides): the cargo ship gets 0.8, brightness 21.2, readable and still moodier than the flat 1997 light. A floor only lifts what the bake left darker. docs/screenshots/stage2-lightmapfill-cargo.jpg.

### Temporal MetalFX (2026-11-28)
- Metal stage 3 step 6. The scene (default_v.glsl) and the rain (rain_v.glsl) are jittered by a sub-pixel amount each frame (Halton 2, 3 over 8 frames, `u_jitter`, 0 unless temporal is on; the full-screen effect passes aren't jittered). In the Metal layer a small motion pass (Metal shader source in gfx_metal.m) rebuilds each pixel's world position from the scene's depth and this frame's camera and projects it with last frame's camera (motion in render pixels, current to previous; the held weapon, nearer than 30 cm, gets none), and writes a top-down copy of the depth. MetalFX's temporal scaler takes the graded frame, depth and motion and writes the window. History resets on camera jumps over 3 m. The scene depth buffer is now readable (`ShaderRead`). The OpenGL bridge stays spatial (stubs).
- Measured against native rendering, laptop size (1728x1000): temporal 8.4 ms vs spatial 9.3 vs native 17.2, and closer to native (mean difference 6.8 vs 8.1 out of 255); spatial over-sharpens (edge energy 11.6 vs native 8.1, temporal 7.0). Ultrawide (3840x1620, 25 MP output): temporal is nearest native (3.0 vs spatial 6.4) but costs about 5 ms more (22.6 vs 17.6; MetalFX's own work grows with the output size), and the render scale makes no difference there. Turning at 40 deg/s temporal is softer than native but shows no ghosting; motion vector sign and units checked by flipping and scaling them (all worse), jitter sign the same way.
- (Changed 2026-11-28 after a crash in play: MetalFX's temporal scaler aborted inside Apple's code while encoding its Neural Engine part, `-[__NSArrayM insertObject:atIndex:]: object cannot be nil` on the MetalFX queue. Automatic now always means spatial; temporal is `r_upscaler 3` only.)
- So `r_upscaler 1` (default) = automatic: temporal for windows up to 12 MP, spatial above; 2 = spatial, 3 = temporal anywhere; temporal renders at `r_temporalScale` (0.5) of the window. docs/screenshots/metal-temporal-mfx.jpg (close-ups, still camera). Captures gained `CAPTURE_TURN=deg/s` (a fixed turn per frame, so runs end on the same view).

### Volumetric fog at half resolution (2026-11-28)
- Timing each effect off on the ultrawide (3840x1620, Metal, spatial MetalFX): the cost earlier put on haze (about 5.8 ms) is really the volumetric fog, which only runs with haze on: 16.8 ms with it, 9.9 without; haze alone and the fog volumes are within noise. (Dom's own profile has `r_volumetricFog` off; the remaster preset turns it on.)
- The fog's ray march (32 steps, two noise lookups and the light volume per step, per pixel) now runs at half width and height into `fogHalf` (a quarter of the pixels), and a new pass (`fogup_f.glsl`) scales it up weighting the four nearest half-resolution samples by how close their depth is to each pixel's, so it doesn't bleed across edges. 16.8 -> 13.2 ms on the ultrawide (3.6 ms saved). Same picture: the upper wall at the Nar Shaddaa start differs from the full-resolution fog by 1.25/255 against 0.96 between two runs of the same build (the rest of that view differs only by the Rodian's animation and the flickering sign); the hangar shows no halo where the railing meets the hazy hall.

### Where the rest of the frame goes, and what didn't pay (2026-11-28)
- After the fog fix, each effect off at the Nar Shaddaa start on the ultrawide (3840x1620, Metal, spatial MetalFX, 13.25 ms): per-pixel lighting is at least 5 ms (off, the frame hits the 120 fps cap), bloom 2.0, reflections 1.9, volumetric sky 1.8, light maps 1.1, SSAO 0.8; glow lights, specular, terrain skin and anisotropic filtering within noise.
- Bloom's composite was five full-screen blended passes (the glow buffer, then each blur level, `d = c*a + d*a`). Now one pass (`bloommix_f.glsl`) with the chained result in closed form (sum of each layer times the alphas after it, blended with ONE, SRC_ALPHA): the same picture (difference from the five passes = run-to-run noise) but only 0.1 ms faster: Apple's GPUs blend in tile memory, so the extra passes were cheap. Nor is it the per-frame mip generation of the glow buffer (no change without it). Bloom's 2 ms is spread over the glow work it switches on (e.g. the fixtures' bloom in the world shader).
- Tried and dropped: reflections at half resolution with the fog's depth-aware upscale. 0.4 ms saved (most of their cost is writing the extra scene buffers they need, which the fog and haze also use), but the canal water at Barons Hed went visibly blocky.
- The volumetric sky already redraws one slice of its panorama per frame; its cost is in shading the sky pixels.
- So the remaining big win is structural (Metal stage 3 step 5: keeping the six scene buffers in tile memory and merging the effect passes), not another single-effect trick.

### Material maps for the textures Texture God hasn't done (2026-11-28)
- Stage 3's "roughness and normal maps for the wet, grimy look": the engine already uses them, but only Texture God's packs have them (about 530 textures). The community upscale pack has 950 colour-only entries, 693 of them not replaced by Texture God (level textures like 00rock1 and 00t3way, crates, many model textures), so wherever they show, surfaces fall back to flat defaults (fairly rough, no bumps).
- `tools/material_maps.py` learns Texture God's materials from its own level textures (505 with colour, ORM, height and normal maps): small gradient-boosted per-pixel models on colour, local detail at three scales and each texture's overall brightness and colour. Held out on 10% of textures, against a flat guess: roughness 0.027 vs 0.067, AO 0.060 vs 0.111, height detail 0.055 vs 0.133, metalness 0.18 vs 0.30 (the hardest from colour alone). Normals come from the predicted height in Texture God's own convention, measured from its height/normal pairs (correlation 0.69). It wrote `.orm.png` and `.normal.png` for all 693 into the community pack and added them to its metadata.json (original kept as metadata.before_materials.json). Texture God's packs load after it, so any texture Dom later runs through Texture God replaces these. About 2 minutes.
- Look: rock comes out rough and non-metal, door panels and crates smooth painted metal; the normal maps emboss panel frames, bolts and cracks. In game the change is subtle at most level starts (they're mostly Texture God surfaces already) and shows where dynamic light and reflections hit: highlights along Boc's carved floor panels, Yun's gold glass.
- Characters too (`tools/material_maps.py --characters`): the character pack's 134 textures without maps (all but Kyle's 8) got AO and normal maps from the same models, with Texture God's choices for Kyle as the rule for the rest: no metal, roughness around 0.45 for cloth and skin and 0.3 for armour and helmets, normals at 70% strength. In game it is subtle: characters are mostly lit by the soft light probes, and normal maps show mainly under direct light (at the Nar Shaddaa start, 3% of pixels change by more than 8/255).

### Film grain and a little more contrast (2026-11-28)
- Dom: "upped the contrast a bit in general and added some simple but realistic film grain", a Star Wars touch. Both are settings with defaults on: `r_contrast` 0.25 (a gentle S-curve after the grade, `mix(c, smoothstep(c), k)`: deeper shadows, brighter highlights, black and white stay put) and `r_filmGrain` 0.35.
- Grain: soft value noise in clumps about one screen pixel per 900 lines of the window across (so it looks the same on any screen: 3.6 px on the 3240-line ultrawide), a new pattern 24 times a second like film frames, strongest in the midtones (`4 l (1 - l)`, at least 35%). It goes on the final image: after MetalFX upscaling on Metal (a full-screen draw that reads the pixel under it, which Apple GPUs allow), because grain added before the upscaler would be blown up into blobs, and temporal MetalFX would average it away as noise. Without upscaling, and on the OpenGL bridge, the grade pass adds it (`filmGrain` in grade_f.glsl, with a light colour tint).
- Cost: 0.33 ms on the ultrawide (25 megapixels; it was 1.1 ms with sine hashes, now an integer hash and no tint there), nothing measurable at laptop size. docs/screenshots/film-grain-contrast.jpg (whole frame, and a 1:1 crop).

### Anamorphic lens streaks (2026-11-28)
- Dom: "Anamorphic flares?" The horizontal blue streaks an anamorphic lens draws across bright lights. A setting with the default on: `r_anamorphic` 0.5 (0 = off; around 2 for a heavy, J.J. Abrams look).
- How: after the bloom composite, the bright parts of the glow buffer (lights, glowing panels, saber cores; `smoothstep` on the brightest channel) go into a quarter-size buffer and are blurred along x only, four times with growing steps (1, 1, 4, 16 texels, a 9-tap Gaussian each), so a streak runs about a third of the screen. The result is tinted towards anamorphic blue (keeping a quarter of the light's own colour) and added on top (`streak_f.glsl`, one shader with three modes; `streakA`/`streakB` buffers made with the blur levels). Only runs with bloom on.
- Look: clear streaks through the hangar's light columns and the window light at the Nar Shaddaa start; on sabers only a faint one, since the saber's glow is mostly colour rather than over-bright. Raised the strength tenfold after the first try, where 0.5 showed nothing (the glow buffer's values are low).
- Cost: about 0.2 ms on the ultrawide (3840x1620, Metal: 17.43 vs 17.23 and 17.79 vs 17.62 ms in two alternating runs).
- Playtest (Dom): "needs to come down about 80%". The composite strength is now a fifth of the first cut (shader x2 instead of x10), so saved profiles keep `r_anamorphic` 0.5 and get the softer look; 2.5 gives the old one. Second playtest: still too bright, so down to a quarter of that again (shader x0.5): `r_anamorphic` 0.5 is now 5% of the first cut, 10 gives the first cut back. docs/screenshots/anamorphic-streaks.jpg (off vs on) and anamorphic-1997.jpg (1997 vs remaster).

### Lightsaber dismemberment (2026-11-28)
- Dom: "make it so you can chop people up with lightsabers", "not bosses just stormtroopers etc". `g_dismember` (default 1): a killing blow from the player's saber cuts off the head, an arm, a leg or the upper body (at the waist), whichever is nearest the hit; torso hits go to the waist about a third of the time, otherwise to the nearest limb. Only ordinary enemies: not bosses (the `_darkjedi` templates carry the boss flag 0x200; anything over 300 health, like 8t88 or the kell dragon, is also left alone), not droids, not in multiplayer, one cut per body.
- The engine already had joint amputation (Mysteries of the Sith's `amputatejoint`): a flag per hierarchy node, kept in saves, that stops a node and everything under it drawing. That works as-is for the 1997 rigid models. Our HD characters are one skinned mesh on the root node, so in `rdModel3.c` each skinned face now records the node most of its vertices follow, and faces whose node is amputated (or under one) are skipped. Body parts come from the node types in the .3do (head 0x8, arms 0x2/0x4, legs 0x20/0x40, torso 0x1), which our converted models keep. One engine change: amputated nodes still get their joint matrices built (`rdThing_AccumulateMatrices`), because skinned vertices near the cut partly follow them; without that those vertices stretched across the room.
- The severed part (`src/Gameplay/jkDismember.c`): a debris thing with the same model, showing only the cut subtree, pose frozen as it was at the cut (each node's matrix stored relative to the part), thrown away from the player and up (JK gravity is about 4 units/s^2, so it needs 0.6-0.8 units/s to rise half a metre), tumbling until it lands, gone after 30 s. Nodes the game had already removed from the body (dying enemies drop their gun by amputating its node) stay hidden on the part, so there's no second gun. It starts in the room found by tracing from the body (a short-lived thing outside its sector's walls is deleted by the collision code on its first frame), never below the body's floor. Extra blood sparks at the cut. Parts aren't saved (debris with a lifetime never is); the body keeps its missing part after a reload.
- Tested with a new cheat, `cutlimb head|larm|rarm|lleg|rleg|torso` (puts the nearest ordinary enemy in front of the player and kills it with a cut there, the same code path as the saber). Checked on the HD Gran and Rodian in the Nar Shaddaa hangar, and on a 1997 Gran. Not yet checked by actually swinging the saber in play. The cut is an open edge (no capped stump yet). docs/screenshots/dismemberment.jpg.

## 2026-11-28 - Mysteries of the Sith: support check (stage 6 starts)

Dom: Jedi Knight is done for now, on to the expansion. Per the brief, support first.

**What works on our build, untouched:**
- Data: extracted from the GOG installer in USEFUL STUFF (`setup_star_wars_jedi_knight_-_mysteries_of_the_sith_1.0_(17966).exe`, innoextract) into `gamedata/mots` (gitignored, 478 MB). Archives are `.goo` (same format as `.gob`; `tools/gob_extract.py` now reads them).
- All 14 single-player levels load and run (`s1l1_rebelbase` to `s5l4_lowersith`, 4 scenarios; `episode.jk` lists 13 entries, s2l2 has a/b halves), at the 120 fps cap in a laptop-size window on Metal with the remaster preset. No crashes. One missing keyframe (`ysfall.key`) logged on s1l1, as in the original data.
- MotS features through upstream's `-motsCompat` path: coloured lighting (the RGB light path our cinematic model lighting already uses), Mara's saber, the new weapons. Music plays (the engine tries `MUSIC/1/` first, logs a miss, then finds the GOG layout's flat `MUSIC/TrackNN.ogg`).
- Remaster effects apply (filtering, per-pixel light, reflections, grade, grain, streaks, bloom). Jedi Knight's HD packs already cover some surfaces (the palace arch, the Kaerobani hangar floor): the two games share textures, and the packs only replace textures whose palette-aware signature matches, so nothing wrong shows up.
- Cutscenes are `.san` (LucasArts SMUSH) videos of pre-rendered in-engine footage, not real-time scenes, so they're a video upscaling job (Dom's department) like Jedi Knight's, and the HD video replacement path applies. Levels open with one.

**Tooling:** captures take `CAPTURE_GAME=mots` (own capture profile `gamedata/capture_mots`; `CAPTURE_MAP` defaults to s1l1), and `CAPTURE_SKIPCUT=1` (default for MotS) skips cutscenes as Escape would; without it the shots were the intro video (pixel-identical with and without the remaster, which is how that showed up). `scripts/run.sh mots` now links the grade LUTs, the HD packs and `hd/video_mots` into `gamedata/mots` like Jedi Knight's.

**Gaps, roughly in order of payoff:**
1. Light bake. Without light maps the remaster preset (tuned for baked light) leaves many levels very dark (Stronghold, Katraasii, the Sith temple). Run the existing pipeline (Blender export, bake, light probes, light volumes) on the 14 levels; the exporter needs checking against MotS's coloured static lights (bake them in colour, not grey). Probably half a day of fixes, then bake time.
2. HD textures. Two community packs in USEFUL STUFF: JKM Remastered 3.0 (OpenJKDF2/jkgm-based, so `tools/jkgm_rebuild.py` should mostly work) and JKGFXMOD 5.11 (different format). Then Texture God for the rest and the material maps tool for roughness/normals.
3. Atmosphere: per-level atmos JSON (haze, fog volumes, rain for the swamp?), as for Jedi Knight.
4. Characters: Mara has no HD model yet (the Jedi Academy cast has no Mara Jade); MotS's Kyle can use our skinned Kyle. Dismemberment already works on whatever models load.
5. Cutscenes: Dom upscales the `.san` videos; check the HD replacement finds them by name.
docs/screenshots/mots-first-run.jpg (1998 vs our build, three levels).

### Mysteries of the Sith: light bake (2026-11-28)
- The same pipeline as Jedi Knight's 25 levels (export, recover the designers' lights, Cycles bake, probes, light volume), with three MotS differences found on the first level (`s1l1_rebelbase`):
  - **Colour.** MotS stores four values per surface corner: a grey intensity, then red, green, blue. The renderer lights coloured surfaces with the red, green and blue alone (`sithRender.c`), so the exporter takes their mean as the brightness to match and keeps the colour; `fit_lights.py` finds the lights from brightness as before, then solves each light's red, green and blue on the same lights (non-negative least squares per channel). On the first level 73 of 161 lights come out clearly tinted. Blender gets the colour; Jedi Knight's grey levels bake exactly as before.
  - **Ambient floor.** The original draws a corner at its light plus the surface's extra light, but never below its sector's ambient light (`rdCache.c` clamps to it). In MotS the ambient (0.3 to 0.56) is often above the corner light (0.3 average), so what you see is mostly ambient. Folding it into the fit's target didn't work (the fit spent its lights on a flat floor, which can't be baked, and walls between light pools went black). What works: fit and bake the corner light, then floor each surface's baked light, and each light probe, at its sector's ambient when writing the game's files (`lightmap_sidecar.py`, `probe_bake.py`), which is how the original behaves. Only for MotS levels (they're the ones with stored ambient per surface).
  - **Gain 1.5** in MotS light map files (the header's gain field): at 1.0 the remaster look of the first level was a bit darker than the 1998 game (13.8 vs 20.3 mean brightness); 1.5 matches it (21.3). Jedi Knight's HD textures, which cover some MotS surfaces, are delit and expect a bake, which is why unbaked MotS levels looked so dark. `bakeGain` in `atmos/<level>.json` still multiplies on top.
- Sky light for the new skies: `06sky03` day (rebel base, palace), `04sky03` grey-green overcast (stronghold), `4309sky01` amber dusk (Kaerobani base), `00stars2`/`00stars2a` as night; the swamp and upper Sith temple use Jedi Knight's storm sky.
- First-level numbers, full remaster look, 1200x700, Metal: 1998 original 20.3, remaster without the bake 7.8, baked 13.8 at gain 1, 21.3 at 1.5.
- Found on the way: MotS keeps its own player profile, whose saved settings load with each level, so the remaster preset has to be switched on there once (`remaster 1`); captures now re-apply their settings once a MotS level is up. The per-pixel lighting the light maps ride on had been off in every earlier MotS capture.
- `bake_all.py --game mots` bakes the 14 single-player levels (about 10 min each).
- After the first levels baked: (1) the asteroid levels showed Jedi Knight's pink Nar Shaddaa smog in the sky, because the volumetric sky picks its preset by sky texture and MotS uses `00starry` for open space; in MotS that preset is now skipped (`sithSky.c`), the storm sky (swamp, Sith temple) stays. (2) About 2% of surfaces bake near black where 1998 lit them (MotS's light fit is weaker, R^2 about 0.6 against Jedi Knight's 0.7-0.9), so MotS light maps keep 60% of the 1998 light as their floor instead of 35% (`lightmap_sidecar.py`). Known: one dim wall in the asteroid core still goes near black under the grade's contrast; it's dim in 1998 too.

- All 14 levels baked overnight (about 6-15 min each; R^2 of the light fit 0.58-0.83, correlation of the bake with the 1998 light 0.06-0.27, the same range as Jedi Knight's levels). Checked each against the 1998 game from its start position (1998 vs remaster mean brightness): rebel base 20/20, asteroid crust 18/17, core 26/28, destruct 19/31, palace 49/82, Katraasii A 26/13, B 26/23, stronghold 14/19, escort ship 53/80, shipyards 30/48, Kaerobani base 52/44, swamp 43/61, upper Sith 23/33, lower Sith 12/50. Brighter is mostly intended (the remaster look lights rooms that were near black). docs/screenshots/mots-light-bake.jpg (six levels).
- **Cap.** Some faces sit right against a recovered light and its near field baked them 20-60x their 1998 light; the lower Sith temple's glyph doorway (a light fixture at 1.0 in 1998) came out at 12 and bloomed into a white-out. MotS light maps now cap each surface at 1.2x its brightest 1998 corner (about 1.8x in game after the 1.5 gain), at least 0.4 (`lightmap_sidecar.py`, MotS only). 600-3,000 surfaces per level are capped; level means drop a little (destruct 42 to 31, lower Sith 60 to 50).
- **Stars.** Open-space levels lost their stars, for two reasons. (1) Fog and haze treated an ordinary sky like a wall a few metres off (30 units of default fog is about 95% opaque), so a starfield went flat black. Ordinary sky faces are now flagged (`RD_PROC_FLAG_PLAINSKY`, `u_sky` 2) and write the sky marker with their distance; the fog marches only up to the sky and keeps a third of that over it, the haze leaves it a light veil (`fog_f.glsl`, `haze_f.glsl`, `default_f.glsl`). This applies to Jedi Knight's non-volumetric skies too. (2) The upscale pack's starfields keep one-texel stars at 4x the size, so the stars average away (75 star pixels with the 1998 texture, 10 with the HD one, same view). `tools/jkgm_fix_stars.py` drops starfield entries (nearly black, a few bright texels) so the 1998 texture is used; 3 in the MotS pack. The pack build runs it.
- **Open (for Dom):**
  - Katraasii A (the big courtyard): the volumetric fog lays a bright, grainy veil over the floor grid (turning the fog off brings the grid back; the light map is fine). It's the same fog Jedi Knight uses (default density 0.1 per unit), so changing it is a look decision. The courtyard doors are 3D models lit by the probes and come out darker than 1998's orange.
  - Lower Sith: the glyph doorway still glows hard. It's at full light in 1998, so the fixture bloom (`r_fixtureBloom` 0.6) and light shafts treat it as a lamp. `r_fixtureBloom 0` halves it. Shared with Jedi Knight, so not changed.
  - Escort ship: walls near the lights run bright (80 vs 53).
- Tooling: `CAPTURE_HD=bake` captures with the baked light but the original textures (tells a texture problem from a lighting one).

### Mysteries of the Sith: HD textures (2026-11-28)
- JKM Remastered 3.0's texture installer (`JKMTexturepack3.0.exe`) is the same kind as Jedi Knight Remastered's: 7-Zip splits it into bzip2/zlib chunks, 2,575 unnamed PNGs plus seven pack metadata files (the MotS Neural Upscale pack with 1,981 entries, a copy of the Jedi Knight pack, extras, sabers, projectiles).
- `tools/mat_extract.py` and `tools/jkgm_signatures.py` now read MotS's `.goo` archives (`game_gobs`): 3,499 original MotS textures in `hd/extracted_mots`. `tools/jkgm_rebuild.py` placed 1,158 images in the MotS pack (most errors under 0.02, the reliable range); the signature pass kept 1,105 entries with 1,842 engine hashes under MotS's palettes and dropped 14. Installed as `hd/jkgm/materials/motsnup` (553 MB) next to Jedi Knight's packs; hashes keep each pack to its own game's textures. The installer's copy of the Jedi Knight pack and its sabers/projectiles packs placed nothing new and are left out. `scripts/build_hd_pack_mots.sh` redoes it.
- Coverage check (`OPENJKDF2_JKGM_DEBUG=1`, the palace): 205 texture uses replaced; 36 level textures without HD, 11 of them listed in the pack but not in this installer (or not confidently matched), 25 in no pack (the palace's canyon walls among them). Those are for Texture God.
- Look: hangar walls and floors, the palace arch and doors get real detail. The shuttle's hull came out blown white: in the rebuilt Jedi Knight pack its glow map is the colour image again (correlation 1.0, bright over 87% of it), so the whole hull glowed. `tools/jkgm_fix_glow.py` drops such glow maps on model textures (8 in the Jedi Knight pack: the shuttle, R5's body, the medical droid, crates, the detonator; level signs that glow all over are left alone) and both pack builds run it. This fixes the same models in Jedi Knight. docs/screenshots/mots-hd-textures.jpg (lighting as 1998, so only the textures differ).

### Mysteries of the Sith: the Jedi Knight cast (2026-11-29)
- Every character model MotS shares with Jedi Knight is the same model: compared parsed (tools/jk3do.py), the hierarchy, rest pose, vertices and material lists match exactly for all 17 converted characters and the weapon models; only the files' number formatting differs. So the Jedi Academy conversions install as loose files with no reconversion. They load skinned (`3do\s2.skn: 1 skinned mesh`).
- `GAME=mots scripts/install_cast.sh` installs into gamedata/mots: the characters plus the weapon and saber pickups. Not the third-person weapons: MotS's player is Mara, still the 1998 model, whose right hand is part of those weapon meshes (bryg, sabg ...); the handless ones are for our new Kyle and would take her hand away. Not Kyle's first-person arms either: Mara has her own view models (bryv_m.3do ...). Kyle's MotS scripts don't set a weapon mesh, so he only uses his own model. No converted texture name clashes with a MotS texture.
- Coverage: 376 of the 1,243 characters placed in the 14 levels (every stormtrooper; the officers and commandos; the Grans, Rodians, Trandoshans and Ugnaughts of the palace and Katraasii). Not covered, by count: Mara (mj, 112), Kaerobani's pirates (p1-p4, 200), Weequays (wq, 58, Jedi Academy has one), my (53), Gamorreans (gm, 52), kk (33), Noghri (ng, 23) and a long tail.
- In game: docs/screenshots/mots-cast.jpg (s1l1 trooper, s2l1 palace bar). The Academy Gran wears dark green-grey where the 1997 one is bright orange, so he reads almost black in a dim corner; it's the same art choice as in Jedi Knight, not a MotS problem.
- Captures: `CAPTURE_WARP` yaw 0 looks along +Y and yaw 90 along -X; a character is about 0.18 units tall, so frame a few tenths of a unit away. Placed positions are a starting point: some characters walk off before the AI freezes.
