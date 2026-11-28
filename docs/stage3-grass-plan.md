# Procedural surfaces plan: grass first, then water and screens

Status: grass done on Katarn's farm (2026-11-28), water and computer screens done too; rain next. See docs/DECISIONS.md.

## Where it goes

Only on grass floors: the organic floor textures whose name says grass (`grs`, `grass`, Katarn's farm `03fgrs*`, `03f02*`), checked by eye per level. Katarn's farm is the main one; the sweep of other levels will show any more. Never on rock, dirt paths, metal or architecture.

## How it looks

Short tapered blades (3 to 5 triangles each, no textures, no alpha), standing in clumps, coloured from the grass texture under them (sampled at the root, so they match the ground) and darker at the root than the tip, like the reference image. Lit by the baked light map at their root, so they sit in the same shadows as the ground, plus the per-pixel lights. They thin out with distance and stop at about 15-20 m, where the ground texture takes over; the fade is by blade height, so there is no visible edge.

## How it moves

In the vertex shader: each blade bends from the root by a little wind noise that rolls across the field in slow gusts (two octaves of moving noise, the tip moves most), so it ripples in waves rather than every blade twitching on its own. Subtle by default (`r_grassWind`), off with `r_grass 0`.

## How it's built

- Generator (Python, like the crease rubble): scatter blade roots over the grass faces of each level (density per square metre, clumped), store root position, height, lean, colour and a random phase. A per-level sidecar next to the light maps (`jkgm/lightmaps/<level>.jklg`).
- Engine: one new draw pass after the world, instanced (one blade shape drawn many thousands of times with GL instancing), culled per sector so only what the portal system already says is visible is drawn. A new file format and about 3 engine files: a "big change" by our rules, hence this plan.

## Cost

Target: under 1 ms at the laptop's resolution with grass in view, no cost elsewhere. Roughly 100,000-200,000 blades near the camera (a few hundred thousand triangles, small next to the crease rubble's 1.3 million on the tower). If it costs more, density drops first.

## The wider idea: procedural surfaces (Dom, 2026-11-28)

Many flat 1997 textures stand in for something that moves or has depth. One small table in the repo maps material names to an effect, and the world shader (or, for grass, the blade pass) picks the effect up by material, so each new effect is a table entry plus its shader code. What the game has, from a scan of every level's textures:

| Effect | Textures | Work | Notes |
|---|---|---|---|
| Grass blades | 2 (`03fgrs02`, `03fgrss`, Katarn's farm) | New geometry pass (this plan) | Biggest visual change on that level |
| Water | 4 (`00fwater`, `00fgwat01`, `00fgwat03`, `13fwater`), shared across several levels | Shader only | Rolling ripples in the normal, the existing reflections, depth tint, soft edges; cheap |
| Computer screens | 12 (`00wcomp1-5`, `01wcomp1`, `09wcomp1-2`, `16wscrn1-3`, `18wscrn1`) | Shader only | Scrolling readouts, scanlines, flicker, glow; cheap |
| Rain on the storm levels | Not a texture | Particles + wet floors | Uses the existing wetness and the smoke emitter code |

Already done the same way: volumetric skies (instead of the sky textures), smoke and steam, dust, the rock skin and crease rubble.

## Questions for Dom

- Go ahead?
- Katarn's farm only first? (The scan found grass textures only there.)
- Then water and screens (shader-only, cheap), in that order?
