# Metal plan: the renderer on Apple's own graphics, with MetalFX upscaling

Status: stages 1 and 2 done (2026-11-28, see DECISIONS): MetalFX spatial upscaling is in (`r_upscaler`), +43 % on the ultrawide and +92 % at laptop size with the full remaster look. Per-pass GPU timing isn't possible on Apple's OpenGL (its timer queries return zero), so it moves to stage 3. Stage 3 next. Dom: "let's move to Metal". This is the biggest change so far (it replaces the renderer the whole remaster is built on, and CLAUDE.md says "the OpenGL path is what we build on"), so this plan needs a yes before any of it starts.

## Why

The game draws with OpenGL 3.3. Apple stopped developing OpenGL years ago; on Apple Silicon it runs through a translation layer on top of Metal. That works, but it can't use what makes Apple's GPUs fast:

- **Tile memory.** Apple GPUs finish each small tile of the screen in on-chip memory. They're fast when images stay there and slow when whole images go out to main memory and back. Our frame writes six full-screen buffers at once (two 8-bit, four half-float: 40 bytes a pixel, about 400 MB a frame at 10 megapixels), then runs about 37 full-screen passes, each reading and writing whole images. Metal can keep most of that on chip ("memoryless" buffers and tile shaders); OpenGL can't.
- **MetalFX.** Apple's upscaler (their DLSS): render at a fraction of the pixels and upscale with a high-quality spatial or temporal (AI-assisted) filter. On the 7680x3240 ultrawide that's the single biggest possible win: render around 5 megapixels instead of 10-25.

## What we have

- Renderer: `src/Platform/GL/std3D.c` (5,500 lines, about 990 OpenGL calls, 70 different GL functions), `jkgm.cpp` (HD textures, 1,100 lines), 16 shader programs in `resource/shaders/` (desktop GLSL 3.30).
- Upstream OpenJKDF2 already runs on iPhone through ANGLE's Metal backend (Google's layer that runs OpenGL ES on Metal; `cmake_modules/build_angle.cmake`), with the same shaders as `#version 300 es`. Our remaster shaders have only been run as desktop GLSL.

## Plan, in stages (each leaves the game playable, OpenGL stays as the fallback)

### 1. Measure (about a day)
GPU time per pass with Xcode Instruments (Metal System Trace works on OpenGL apps on Apple Silicon, since GL runs on Metal underneath). A baseline per effect at laptop and ultrawide sizes, so every later step is judged by numbers.

### 2. MetalFX upscaling on top of the current renderer (days, not weeks)
The scene is rendered by OpenGL into an IOSurface (a GPU image macOS lets OpenGL and Metal share without copying); Metal runs MetalFX's spatial upscaler on it into a second shared image, which the game shows. No renderer rewrite. `r_upscaler` (off / MetalFX), and the automatic render scale gets a lower budget when it's on. Expected: the ultrawide renders about 5 megapixels and still looks sharp; a big frame-rate jump there, smaller on the laptop. Temporal MetalFX (better quality) needs motion vectors per pixel, which can come later (camera motion from depth for the level, plus per-object motion for characters).

### 3. Native Metal renderer (weeks, over many sessions)
Port `std3D.c`'s drawing to Metal (Objective-C, behind the same std3D functions the engine calls) and the 16 shader programs to Metal Shading Language, pass by pass, with `r_renderer gl|metal` to switch and compare screenshots pixel by pixel against OpenGL:
- World, models, sky, sprites, HUD first (the game playable on Metal).
- Then the remaster's effects, rebuilt for tile memory: the G-buffer kept on chip, the many full-screen effect passes merged into far fewer, bloom and haze chains at low resolution.
- Then temporal MetalFX with real motion vectors.
- Mysteries of the Sith uses the same renderer, so it comes along.

ANGLE's Metal backend was considered as a shortcut (no shader rewrite) but isn't worth it on its own: it's another translation layer, it doesn't give us tile memory, and the gain over Apple's own OpenGL layer is uncertain. Stage 2 gets MetalFX without it.

## Risks

- Stage 3 is a lot of code to keep in step with everything else we're still adding (grass, screens, rain all touch the shaders). Doing stage 2 first gets most of the frame rate soon, and the grass/screens work can land on OpenGL and be ported with the rest.
- Pixel-matching two renderers takes care; the side-by-side capture tooling we have makes it checkable.

## Questions for Dom

- Go ahead with stage 1 and 2 now, and stage 3 after?
- Or straight into stage 3?
