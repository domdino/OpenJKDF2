// Added (remaster): a thin graphics layer under std3D (docs/metal-stage3-design.md).
//
// std3D.c calls these instead of OpenGL directly, so the same renderer logic can run on
// OpenGL (gfx_gl.c) and, later, Metal (gfx_metal.m). It covers what the renderer actually
// uses and nothing more. Handles are plain numbers (0 = none), so the renderer's structs
// keep their GLuint-sized fields.
//
// Slice 1: textures.
#ifndef _GFX_H
#define _GFX_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef uint32_t gfxTex;

// Pixel formats: what the texture stores, and (for uploads) how the data is laid out.
typedef enum {
    GFX_R8,              // 1 byte
    GFX_RGB8,            // 3 bytes R G B
    GFX_RGBA8,           // 4 bytes R G B A
    GFX_RGBA8_FROM_BGRA, // stored RGBA, uploaded as 4 bytes B G R A
    GFX_RGB8_FROM_BGR,   // stored RGB, uploaded as 3 bytes B G R
    GFX_RGB16F,          // 3 halves (uploaded as floats unless GFX_UPLOAD_HALF)
    GFX_RGBA16F,         // 4 halves (uploaded as floats)
    GFX_RGB32F,          // 3 floats
    GFX_RGBA32F,         // 4 floats
    GFX_RGB565,          // packed 16-bit, R in the high bits
    GFX_RGB565_REV,      // packed 16-bit, R in the low bits
    GFX_RGBA5551,        // packed 16-bit, A in the low bit
    GFX_RGBA1555_REV,    // packed 16-bit, A in the high bit
} gfxFormat;

// How a texture is sampled and how many mip levels it has. Zero-initialise and set what
// differs: the defaults are nearest filtering, clamp to edge, no mips.
typedef enum { GFX_NEAREST = 0, GFX_LINEAR, GFX_NEAREST_MIP_NEAREST, GFX_LINEAR_MIP_NEAREST,
               GFX_NEAREST_MIP_LINEAR, GFX_LINEAR_MIP_LINEAR } gfxFilter;
typedef struct {
    gfxFilter minFilter, magFilter;
    int repeat;          // 1 = wrap, 0 = clamp to edge, 2 = wrap horizontally only (panoramas)
    int maxLevel;        // highest mip level allowed; 0 = leave the API's default, -1 = level 0 only
    int genMips;         // 1 = build mips from the data right after creating
    float anisotropy;    // anisotropic filtering amount; 0 = leave as is, 1 = off
    int uploadHalf;      // 16F formats: the data is already half floats
} gfxTexDesc;

// 2D texture, w x h, optional initial data (NULL = uninitialised). Returns 0 on failure.
gfxTex gfx_TexCreate2D(int w, int h, gfxFormat fmt, const gfxTexDesc* d, const void* data);
// 3D texture (colour grading LUTs, light volumes).
gfxTex gfx_TexCreate3D(int w, int h, int depth, gfxFormat fmt, const gfxTexDesc* d, const void* data);
// Change sampling on an existing texture (e.g. when the filtering setting changes).
void gfx_TexSetSampling(gfxTex t, const gfxTexDesc* d);
// Replace a rectangle of level 0 (rows packed tightly, no padding).
void gfx_TexUpdate2D(gfxTex t, int x, int y, int w, int h, gfxFormat fmt, const void* data);
// The same with rows rowPixels apart in the data (e.g. a video frame's stride / 4).
void gfx_TexUpdate2DRows(gfxTex t, int x, int y, int w, int h, gfxFormat fmt, int rowPixels, const void* data);
// Rebuild the mip chain from level 0.
void gfx_TexGenMips(gfxTex t);
// Bind for sampling on a texture unit (0 unbinds). Leaves that unit selected.
void gfx_TexBind(int unit, gfxTex t);
void gfx_TexBind3D(int unit, gfxTex t);
// OpenGL-style selected unit: gfx_TexUnit selects one, gfx_TexBindActive(3D) binds to it.
// (Kept so std3D's existing binding order carries over exactly; a backend tracks the unit.)
void gfx_TexUnit(int unit);
void gfx_TexBindActive(gfxTex t);
void gfx_TexBindActive3D(gfxTex t);
// Free; sets *t to 0.
void gfx_TexFree(gfxTex* t);
// Free without touching the caller's handle (where the old code kept the stale number).
void gfx_TexDelete(gfxTex t);

#ifdef __cplusplus
}
#endif

#endif // _GFX_H
