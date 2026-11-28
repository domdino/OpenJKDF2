# Metal stage 3: the native Metal renderer, design

Status (2026-11-28): steps 1-4 done. The renderer runs entirely through the graphics layer (src/Platform/gfx.h: gfx_gl.c and gfx_metal.m); the Metal app draws menus, HUD, the world and every remaster effect, with MetalFX running natively (59.6 fps vs OpenGL's 53.4 on the ultrawide). Next: step 5, the effect chain in tile memory, then temporal MetalFX. Follows docs/metal-plan.md (stages 1 and 2 done: MetalFX upscaling on top of OpenGL).

## What has to move

- `src/Platform/GL/std3D.c`: 5,500 lines, about 990 OpenGL calls. Roughly half of it isn't really OpenGL: it's the remaster's engine-side logic (loading light maps, terrain skin, water meshes and rubble; gathering glow lights; the sky panorama; per-level atmosphere; render scaling; which passes run and with what settings). That half should be shared, not duplicated.
- `src/Platform/GL/jkgm.cpp`: HD texture packs; decodes PNGs and uploads them with 43 OpenGL calls.
- `src/Platform/GL/shader_utils.c` and 16 shader programs (`resource/shaders/*.glsl`, desktop GLSL 3.30) -> Metal Shading Language.
- Window and context: `src/Win95/Window.c` creates the window with `SDL_WINDOW_OPENGL` and a GL context; `stdDisplay.c` keeps two textures for the menu and overlay.
- About 30 engine files call the renderer through `src/Platform/std3D.h`; that interface stays as it is, so none of them change.

## Shape: a thin graphics layer under std3D

Rather than writing a second 5,500-line `std3D` for Metal (two copies of every remaster feature, forever out of step), `std3D.c` stops calling OpenGL directly and calls a small graphics layer, `src/Platform/gfx.h`, with two implementations:

- `gfx_gl.c`: today's OpenGL calls, moved behind the layer (behaviour identical, checked by pixel-comparing captures before and after).
- `gfx_metal.m`: Metal.

The layer is what the renderer actually uses, nothing more: textures (2D, 3D for the grade LUT, render targets), buffers (vertices, sidecar meshes), pipelines (a shader pair plus blend and depth state), render passes (targets, clear, load and store; on Metal, buffers that never leave the GPU's tile memory are marked memoryless), draws, uniforms (one per-draw block and one per-frame block instead of ~150 individual `glUniform` calls), and present. HD textures (`jkgm.cpp`) keep their decoding and call the layer to upload.

Shaders: written once more in Metal Shading Language, kept side by side with the GLSL (`resource/shaders/metal/*.metal`), same names and inputs, compiled into a `.metallib` at build time. The world shader (`default_f.glsl`, about 1,000 lines) is most of the work; the effect shaders are short.

## Build and switch

A build option, not a runtime switch at first: `scripts/build.sh` builds `OpenJKDF2.app` (OpenGL) as now, and `scripts/build.sh metal` builds `OpenJKDF2-Metal.app` from a separate build folder. `scripts/capture.sh` gets `CAPTURE_BIN=metal`, so every capture can be taken from both and compared pixel by pixel. The launcher keeps opening the OpenGL app until the Metal one matches it; then they swap, and OpenGL stays as the fallback.

## Order (each step ends with a capture comparison, and the OpenGL app stays the one you play)

1. The graphics layer over OpenGL, no visible change (pixel-identical captures). The big refactor, done in slices: textures and buffers, then pipelines and uniforms, then passes.
2. Metal window and present: `SDL_WINDOW_METAL`, a `CAMetalLayer`, menus and HUD drawn (the 2D path is small).
3. The world and models with the 1997 look (no remaster effects): the game playable on Metal.
4. The remaster's world shading: light maps, per-pixel lights, materials, parallax, skin, rubble, water, sky.
5. The effect chain, rebuilt for tile memory: the six-buffer G-buffer kept on chip where only this frame needs it; SSAO, reflections, fog, haze, shafts, bloom and grade merged into fewer passes.
6. MetalFX temporal upscaling (motion vectors from depth and camera for the level, per-object for characters), replacing the spatial upscaler.
7. Real per-pass GPU timings (Metal's GPU timestamps), which OpenGL on Apple Silicon can't give.

## Effort

Weeks of sessions. Step 1 is the riskiest (it touches every line of the renderer while it must keep working). After step 3 the game runs on Metal; steps 4-5 are where the speed comes from.
