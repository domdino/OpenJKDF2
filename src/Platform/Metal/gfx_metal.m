// Added (remaster): the graphics layer (src/Platform/gfx.h) on Metal. Built only with
// OPENJKDF2_METAL (scripts/build.sh metal -> OpenJKDF2-Metal.app); see
// docs/metal-stage3-design.md.
//
// Step 2a: the window. Metal is attached to SDL's window (a CAMetalLayer), the window target
// (target 0) is our own texture the size of the drawable, clears and presents work, and pixels
// can be read back (so scripts/capture.sh works on Metal). Everything else keeps the state the
// renderer sets and hands out handles, but doesn't draw yet: the steps after this fill it in
// (2D/HUD first, then the world, then the effects).

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#include <SDL.h>
#include <SDL_metal.h>
#include <string.h>
#include <stdlib.h>
#include "Platform/gfx.h"

static id<MTLDevice> gm_dev = nil;
static id<MTLCommandQueue> gm_queue = nil;
static SDL_MetalView gm_view = NULL;
static CAMetalLayer* gm_layer = nil;
static SDL_Window* gm_window = NULL;

// The window target: our own texture, copied to the drawable at present.
static id<MTLTexture> gm_winTex = nil;
static int gm_winW = 0, gm_winH = 0;
static id<MTLCommandBuffer> gm_cb = nil;      // this frame's work
static gfxTarget gm_boundTarget = 0;
static float gm_clear[4] = {0, 0, 0, 1};

static uint32_t gm_nextHandle = 1;            // textures, buffers, targets, depth buffers, programs
static uint32_t gm_NewHandle(void) { return gm_nextHandle++; }

static void gm_EnsureWindowTex(void)
{
    if (!gm_window || !gm_layer) return;
    int w = 0, h = 0;
    SDL_GetWindowSizeInPixels(gm_window, &w, &h);
    if (w <= 0 || h <= 0) return;
    if (gm_winTex && w == gm_winW && h == gm_winH) return;
    gm_layer.drawableSize = CGSizeMake(w, h);
    MTLTextureDescriptor* d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                 width:w height:h mipmapped:NO];
    d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    d.storageMode = MTLStorageModePrivate;
    gm_winTex = [gm_dev newTextureWithDescriptor:d];
    gm_winW = w;
    gm_winH = h;
}

static id<MTLCommandBuffer> gm_CommandBuffer(void)
{
    if (!gm_cb) gm_cb = [gm_queue commandBuffer];
    return gm_cb;
}

// ---- window --------------------------------------------------------------------------------

void* gfx_WindowAttach(void* sdlWindow)
{
    gm_window = (SDL_Window*)sdlWindow;
    if (!gm_dev) {
        gm_dev = MTLCreateSystemDefaultDevice();
        gm_queue = [gm_dev newCommandQueue];
    }
    if (!gm_view) gm_view = SDL_Metal_CreateView(gm_window);
    if (!gm_dev || !gm_view) {
        printf("gfx_metal: could not attach Metal to the window\n");
        return NULL;
    }
    gm_layer = (__bridge CAMetalLayer*)SDL_Metal_GetLayer(gm_view);
    gm_layer.device = gm_dev;
    gm_layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
    gm_layer.framebufferOnly = NO;
    gm_EnsureWindowTex();
    printf("gfx_metal: attached (%s), %dx%d\n", [[gm_dev name] UTF8String], gm_winW, gm_winH);
    return (__bridge void*)gm_layer;
}

void gfx_WindowDetach(void)
{
    if (gm_cb) { [gm_cb commit]; [gm_cb waitUntilCompleted]; gm_cb = nil; }
    if (gm_view) SDL_Metal_DestroyView(gm_view);
    gm_view = NULL;
    gm_layer = nil;
    gm_winTex = nil;
    gm_winW = gm_winH = 0;
}

void gfx_SetVsync(int on) { if (gm_layer) gm_layer.displaySyncEnabled = on ? YES : NO; }

void gfx_Present(void)
{
    if (!gm_layer) return;
    gm_EnsureWindowTex();
    id<MTLCommandBuffer> cb = gm_CommandBuffer();
    id<CAMetalDrawable> drawable = [gm_layer nextDrawable];
    if (drawable && gm_winTex && drawable.texture.width == (NSUInteger)gm_winW && drawable.texture.height == (NSUInteger)gm_winH) {
        id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder];
        [b copyFromTexture:gm_winTex toTexture:drawable.texture];
        [b endEncoding];
        [cb presentDrawable:drawable];
    }
    [cb commit];
    gm_cb = nil;
}

// ---- clears, targets, readback ---------------------------------------------------------------

void gfx_ClearColor(float r, float g, float b, float a) { gm_clear[0] = r; gm_clear[1] = g; gm_clear[2] = b; gm_clear[3] = a; }

void gfx_Clear(int color, int depth)
{
    (void)depth;   // depth buffers arrive with the world (step 3)
    if (!color || gm_boundTarget != 0) return;
    gm_EnsureWindowTex();
    if (!gm_winTex) return;
    MTLRenderPassDescriptor* rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = gm_winTex;
    rp.colorAttachments[0].loadAction = MTLLoadActionClear;
    rp.colorAttachments[0].storeAction = MTLStoreActionStore;
    // OPENJKDF2_METAL_TESTCLEAR=1: clear the window to a known colour (checks clear -> present -> readback).
    static int test = -1;
    if (test < 0) { const char* e = getenv("OPENJKDF2_METAL_TESTCLEAR"); test = (e && e[0] == '1'); }
    rp.colorAttachments[0].clearColor = test ? MTLClearColorMake(0.1, 0.3, 0.8, 1.0)
                                             : MTLClearColorMake(gm_clear[0], gm_clear[1], gm_clear[2], gm_clear[3]);
    id<MTLRenderCommandEncoder> e = [gm_CommandBuffer() renderCommandEncoderWithDescriptor:rp];
    [e endEncoding];
}

gfxTarget gfx_TargetCreate(void) { gfxTarget t = gm_NewHandle(); gm_boundTarget = t; return t; }
void gfx_TargetBind(gfxTarget t) { gm_boundTarget = t; }
// As in OpenGL, deleting the bound target falls back to the window (0).
void gfx_TargetDelete(gfxTarget t) { if (t && t == gm_boundTarget) gm_boundTarget = 0; }
void gfx_TargetAttachColor(int index, gfxTex t) { (void)index; (void)t; }
void gfx_TargetAttachDepth(gfxDepthBuf d) { (void)d; }
int gfx_TargetComplete(void) { return 1; }
void gfx_TargetDrawCount(int n) { (void)n; }
gfxDepthBuf gfx_DepthBufCreate(int w, int h) { (void)w; (void)h; return gm_NewHandle(); }
void gfx_DepthBufDelete(gfxDepthBuf d) { (void)d; }
gfxTarget gfx_TargetCurrent(void) { return gm_boundTarget; }
void gfx_Viewport(int x, int y, int w, int h) { (void)x; (void)y; (void)w; (void)h; }
void gfx_ReadWindowBack(void) {}

// Read the window target (OpenGL convention: rows bottom-up, RGB, tight).
void gfx_ReadPixelsRGB8(int x, int y, int w, int h, void* out)
{
    if (!gm_winTex || w <= 0 || h <= 0) { memset(out, 0, (size_t)w * h * 3); return; }
    if (x + w > gm_winW) w = gm_winW - x;
    if (y + h > gm_winH) h = gm_winH - y;
    NSUInteger rowBytes = (NSUInteger)w * 4;
    id<MTLBuffer> buf = [gm_dev newBufferWithLength:rowBytes * h options:MTLResourceStorageModeShared];
    id<MTLCommandBuffer> cb = gm_CommandBuffer();
    id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder];
    // OpenGL's y counts from the bottom; Metal's from the top.
    [b copyFromTexture:gm_winTex sourceSlice:0 sourceLevel:0
          sourceOrigin:MTLOriginMake(x, gm_winH - (y + h), 0) sourceSize:MTLSizeMake(w, h, 1)
              toBuffer:buf destinationOffset:0 destinationBytesPerRow:rowBytes destinationBytesPerImage:rowBytes * h];
    [b endEncoding];
    [cb commit];
    [cb waitUntilCompleted];
    gm_cb = nil;
    const uint8_t* src = (const uint8_t*)buf.contents;
    uint8_t* dst = (uint8_t*)out;
    for (int row = 0; row < h; row++) {
        const uint8_t* s = src + (size_t)(h - 1 - row) * rowBytes;   // flip to bottom-up
        uint8_t* d = dst + (size_t)row * w * 3;
        for (int i = 0; i < w; i++) { d[i * 3 + 0] = s[i * 4 + 2]; d[i * 3 + 1] = s[i * 4 + 1]; d[i * 3 + 2] = s[i * 4 + 0]; }
    }
}

void gfx_ReadPixelsRGBAf(int x, int y, int w, int h, float* out) { (void)x; (void)y; memset(out, 0, (size_t)w * h * 4 * sizeof(float)); }
float gfx_MaxAnisotropy(void) { return 16.0f; }

// ---- not drawn yet (step 2b onwards): state is kept where the renderer reads it back -------

gfxTex gfx_TexCreate2D(int w, int h, gfxFormat fmt, const gfxTexDesc* d, const void* data) { (void)w; (void)h; (void)fmt; (void)d; (void)data; return gm_NewHandle(); }
gfxTex gfx_TexCreate3D(int w, int h, int depth, gfxFormat fmt, const gfxTexDesc* d, const void* data) { (void)w; (void)h; (void)depth; (void)fmt; (void)d; (void)data; return gm_NewHandle(); }
void gfx_TexSetSampling(gfxTex t, const gfxTexDesc* d) { (void)t; (void)d; }
void gfx_TexUpdate2D(gfxTex t, int x, int y, int w, int h, gfxFormat fmt, const void* data) { (void)t; (void)x; (void)y; (void)w; (void)h; (void)fmt; (void)data; }
void gfx_TexUpdate2DRows(gfxTex t, int x, int y, int w, int h, gfxFormat fmt, int rowPixels, const void* data) { (void)t; (void)x; (void)y; (void)w; (void)h; (void)fmt; (void)rowPixels; (void)data; }
void gfx_TexGenMips(gfxTex t) { (void)t; }
void gfx_TexBind(int unit, gfxTex t) { (void)unit; (void)t; }
void gfx_TexBind3D(int unit, gfxTex t) { (void)unit; (void)t; }
void gfx_TexUnit(int unit) { (void)unit; }
void gfx_TexBindActive(gfxTex t) { (void)t; }
void gfx_TexBindActive3D(gfxTex t) { (void)t; }
void gfx_TexFree(gfxTex* t) { if (t) *t = 0; }
void gfx_TexDelete(gfxTex t) { (void)t; }
void gfx_TexGenMipsActive(void) {}

void gfx_VertexArrayInit(void) {}
gfxBuf gfx_BufCreate(void) { return gm_NewHandle(); }
void gfx_BufBind(gfxBufKind k, gfxBuf b) { (void)k; (void)b; }
void gfx_BufData(gfxBufKind k, size_t bytes, const void* data, gfxBufUsage u) { (void)k; (void)bytes; (void)data; (void)u; }
void gfx_BufDelete(gfxBuf b) { (void)b; }
void gfx_VertexAttrib(int loc, int comps, gfxAttrType t, int norm, int stride, size_t offset) { (void)loc; (void)comps; (void)t; (void)norm; (void)stride; (void)offset; }
void gfx_AttribEnable(int loc, int on) { (void)loc; (void)on; }
void gfx_AttribConst1f(int loc, float x) { (void)loc; (void)x; }
void gfx_AttribConst4f(int loc, float x, float y, float z, float w) { (void)loc; (void)x; (void)y; (void)z; (void)w; }
void gfx_DrawIndexed16(gfxPrim p, int count, size_t byteOffset) { (void)p; (void)count; (void)byteOffset; }
void gfx_DrawArrays(gfxPrim p, int first, int count) { (void)p; (void)first; (void)count; }

gfxProgram gfx_ProgramLoad(const char* pathBase) { (void)pathBase; return gm_NewHandle(); }
void gfx_ProgramUse(gfxProgram p) { (void)p; }
void gfx_ProgramDelete(gfxProgram p) { (void)p; }
static int gm_nextLoc = 0;
int gfx_UniformLocation(gfxProgram p, const char* name) { (void)p; (void)name; return gm_nextLoc++; }
int gfx_AttribLocation(gfxProgram p, const char* name) { (void)p; (void)name; return gm_nextLoc++ % 16; }
void gfx_Uniform1i(int loc, int x) { (void)loc; (void)x; }
void gfx_Uniform1f(int loc, float x) { (void)loc; (void)x; }
void gfx_Uniform2f(int loc, float x, float y) { (void)loc; (void)x; (void)y; }
void gfx_Uniform3f(int loc, float x, float y, float z) { (void)loc; (void)x; (void)y; (void)z; }
void gfx_Uniform4f(int loc, float x, float y, float z, float w) { (void)loc; (void)x; (void)y; (void)z; (void)w; }
void gfx_Uniform3fv(int loc, int count, const float* v) { (void)loc; (void)count; (void)v; }
void gfx_Uniform4fv(int loc, int count, const float* v) { (void)loc; (void)count; (void)v; }
void gfx_UniformMatrix4fv(int loc, int count, int transpose, const float* m) { (void)loc; (void)count; (void)transpose; (void)m; }

void gfx_BlendFunc(gfxBlendFactor src, gfxBlendFactor dst) { (void)src; (void)dst; }
void gfx_BlendEquationAdd(void) {}
void gfx_DepthTest(gfxDepthTest f) { (void)f; }
void gfx_DepthWrite(int on) { (void)on; }
void gfx_CullFace(gfxCull c) { (void)c; }
static int gm_states[4] = {0, 0, 0, 0};
void gfx_Enable(gfxState s, int on) { if ((int)s >= 0 && (int)s < 4) gm_states[s] = on; }
int gfx_IsEnabled(gfxState s) { return ((int)s >= 0 && (int)s < 4) ? gm_states[s] : 0; }
void gfx_Scissor(int x, int y, int w, int h) { (void)x; (void)y; (void)w; (void)h; }
