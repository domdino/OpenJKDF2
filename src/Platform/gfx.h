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

// Slice 2: buffers, vertex attributes and draws. Like textures, OpenGL's bound-state model is
// kept (bind a buffer, then fill it; set attribute layouts on the bound vertex buffer), so the
// renderer's order carries over exactly; a Metal backend tracks the bound state.
#include <stddef.h>
typedef uint32_t gfxBuf;
typedef enum { GFX_BUF_VERTEX, GFX_BUF_INDEX } gfxBufKind;
typedef enum { GFX_STATIC, GFX_STREAM } gfxBufUsage;
typedef enum { GFX_ATTR_FLOAT, GFX_ATTR_UBYTE } gfxAttrType;
typedef enum { GFX_TRIANGLES, GFX_LINES } gfxPrim;

void gfx_VertexArrayInit(void);                      // once, at startup
gfxBuf gfx_BufCreate(void);
void gfx_BufBind(gfxBufKind k, gfxBuf b);
void gfx_BufData(gfxBufKind k, size_t bytes, const void* data, gfxBufUsage u);   // the bound buffer
void gfx_BufDelete(gfxBuf b);                        // leaves the caller's handle as it was
// Attribute loc reads comps values of type t (normalised to 0..1 if norm) every stride bytes,
// from byte offset in the bound vertex buffer.
void gfx_VertexAttrib(int loc, int comps, gfxAttrType t, int norm, int stride, size_t offset);
void gfx_AttribEnable(int loc, int on);
void gfx_AttribConst1f(int loc, float x);            // value for a disabled attribute
void gfx_AttribConst4f(int loc, float x, float y, float z, float w);
void gfx_DrawIndexed16(gfxPrim p, int count, size_t byteOffset);   // 16-bit indices, bound index buffer
void gfx_DrawArrays(gfxPrim p, int first, int count);

// Slice 3: shader programs and their parameters. A program is loaded by base name
// ("shaders/default" -> shaders/default_v.glsl + _f.glsl on OpenGL; a Metal backend loads its
// own shader of the same name). Parameter locations are looked up by name once, then set with
// OpenGL-style calls on the program in use.
typedef uint32_t gfxProgram;
gfxProgram gfx_ProgramLoad(const char* pathBase);   // 0 on failure (the log says why)
void gfx_ProgramUse(gfxProgram p);
void gfx_ProgramDelete(gfxProgram p);
int gfx_UniformLocation(gfxProgram p, const char* name);   // -1 if the shader has no such parameter
int gfx_AttribLocation(gfxProgram p, const char* name);
void gfx_Uniform1i(int loc, int x);
void gfx_Uniform1f(int loc, float x);
void gfx_Uniform2f(int loc, float x, float y);
void gfx_Uniform3f(int loc, float x, float y, float z);
void gfx_Uniform4f(int loc, float x, float y, float z, float w);
void gfx_Uniform3fv(int loc, int count, const float* v);
void gfx_Uniform4fv(int loc, int count, const float* v);
void gfx_UniformMatrix4fv(int loc, int count, int transpose, const float* m);

// Slice 4: draw state (blending, depth, culling, on/off switches, clears), OpenGL-style.
typedef enum { GFX_BF_ZERO, GFX_BF_ONE, GFX_BF_SRC_ALPHA, GFX_BF_ONE_MINUS_SRC_ALPHA } gfxBlendFactor;
typedef enum { GFX_DEPTH_LESS, GFX_DEPTH_ALWAYS } gfxDepthTest;
typedef enum { GFX_CULL_FRONT, GFX_CULL_BACK } gfxCull;
typedef enum { GFX_STATE_BLEND, GFX_STATE_CULL, GFX_STATE_DEPTH_TEST, GFX_STATE_SCISSOR } gfxState;
void gfx_BlendFunc(gfxBlendFactor src, gfxBlendFactor dst);
void gfx_BlendEquationAdd(void);
void gfx_DepthTest(gfxDepthTest f);
void gfx_DepthWrite(int on);
void gfx_CullFace(gfxCull c);
void gfx_Enable(gfxState s, int on);
int gfx_IsEnabled(gfxState s);
void gfx_Scissor(int x, int y, int w, int h);
void gfx_ClearColor(float r, float g, float b, float a);
void gfx_Clear(int color, int depth);   // the bound target's colour and/or depth

// Slice 5: render targets. A target is a set of colour textures plus an optional depth
// buffer; 0 is the window. OpenGL-style: bind a target, then attach to it / draw into it.
typedef uint32_t gfxTarget;
typedef uint32_t gfxDepthBuf;
gfxTarget gfx_TargetCreate(void);                    // creates and binds it
void gfx_TargetBind(gfxTarget t);
void gfx_TargetDelete(gfxTarget t);
void gfx_TargetAttachColor(int index, gfxTex t);     // on the bound target
void gfx_TargetAttachDepth(gfxDepthBuf d);           // on the bound target
int gfx_TargetComplete(void);                        // 1 if the bound target can be drawn into
void gfx_TargetDrawCount(int n);                     // the bound target's first n colour outputs
gfxDepthBuf gfx_DepthBufCreate(int w, int h);        // depth + stencil
void gfx_DepthBufDelete(gfxDepthBuf d);
gfxTarget gfx_TargetCurrent(void);                   // the bound target (at startup: the window's)
void gfx_Viewport(int x, int y, int w, int h);
void gfx_ReadWindowBack(void);                       // read from the window's back buffer
void gfx_ReadPixelsRGBAf(int x, int y, int w, int h, float* out);   // bound target
void gfx_ReadPixelsRGB8(int x, int y, int w, int h, void* out);     // rows tight
void gfx_TexGenMipsActive(void);                     // the 2D texture on the selected unit
float gfx_MaxAnisotropy(void);                       // device maximum; 1 if none

// Slice 6 (Metal build only): the window. On OpenGL, SDL's GL context does this instead.
void* gfx_WindowAttach(void* sdlWindow);             // non-NULL on success
void gfx_WindowDetach(void);
void gfx_Present(void);                              // show the window target, start the next frame
void gfx_SetVsync(int on);

#ifdef __cplusplus
}
#endif

#endif // _GFX_H
