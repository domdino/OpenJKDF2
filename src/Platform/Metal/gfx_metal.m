// Added (remaster): the graphics layer (src/Platform/gfx.h) on Metal. Built only with
// OPENJKDF2_METAL (scripts/build.sh metal -> OpenJKDF2-Metal.app); see
// docs/metal-stage3-design.md. Compiled with ARC.
//
// It mirrors OpenGL's model, so std3D.c runs unchanged: bound texture units, bound buffers,
// per-attribute vertex layouts, a current program whose parameters are set by location, draw
// state switches, a bound render target. At each draw that state becomes a Metal render
// pipeline (cached), a depth state (cached) and buffer/texture bindings in the target's
// render encoder.
//
// Shaders are hand-written Metal Shading Language next to the GLSL
// (resource/shaders_metal/<name>.metal for shaders/<name>_v/_f.glsl), with:
//   vertex function `vmain`, fragment function `fmain`,
//   vertex inputs [[attribute(N)]] with N from gm_kAttribs below (by name),
//   one parameter struct at [[buffer(1)]] in both stages; its member names are the GLSL
//   uniform names, found by reflection,
//   textures with the GLSL sampler names, each with a sampler at the same index.
// Programs without a Metal shader yet load as "not drawn" (their draws are skipped).
//
// Known difference left for step 3: Metal stores offscreen render targets top-down where
// OpenGL stores them bottom-up; the window target is handled (present and readback), and
// offscreen targets will be flipped when the world and the effect chain move over.

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <MetalFX/MetalFX.h>
#include <SDL.h>
#include <SDL_metal.h>
#include <string.h>
#include <stdlib.h>
#include <math.h>
#include "Platform/gfx.h"

char* stdEmbeddedRes_Load(const char* filepath, size_t* pOutSz);

// ---- objects -------------------------------------------------------------------------------

@interface GMTex : NSObject
@property (strong) id<MTLTexture> tex;
@property (strong) id<MTLSamplerState> samp;
@property gfxTexDesc desc;
@property int is3D;
@end
@implementation GMTex
@end

@interface GMBuf : NSObject
@property (strong) id<MTLBuffer> buf;
@end
@implementation GMBuf
@end

@interface GMTarget : NSObject
@property int noFlip;                          // stored top-down like the window (the MetalFX input)
@property NSMutableArray<NSNumber*>* colors;   // texture handles per attachment (0 = none)
@property gfxDepthBuf depth;
@property int drawCount;
@end
@implementation GMTarget
@end

@interface GMDepth : NSObject
@property (strong) id<MTLTexture> tex;
@end
@implementation GMDepth
@end

typedef struct { int offset, size, type, arrayLen; } GMMember;   // type: MTLDataType

@interface GMProgram : NSObject
@property int index;
@property NSString* name;
@property (strong) id<MTLFunction> vfn, ffn;
@property NSMutableData* ublob;                        // the [[buffer(1)]] parameter struct
@property NSMutableArray<NSString*>* slotNames;        // location -> parameter name
@property NSMutableDictionary<NSString*, NSValue*>* members;   // name -> GMMember
@property NSMutableDictionary<NSString*, NSNumber*>* texIndex;  // sampler name -> texture index
@property NSMutableDictionary<NSNumber*, NSNumber*>* texIs3D;   // texture index -> 1 if 3D
@property NSMutableDictionary<NSNumber*, NSNumber*>* texUnit;   // texture index -> unit (set via Uniform1i)
@property NSMutableSet<NSNumber*>* texInVertex;               // texture indices the vertex function reads too
@property NSMutableArray<NSNumber*>* attribs;          // vertex attribute indices the shader reads
@end
@implementation GMProgram
@end

// ---- state ---------------------------------------------------------------------------------

static id<MTLDevice> gm_dev = nil;
static id<MTLCommandQueue> gm_queue = nil;
static SDL_MetalView gm_view = NULL;
static CAMetalLayer* gm_layer = nil;
static SDL_Window* gm_window = NULL;

static id<MTLTexture> gm_winTex = nil;           // the window target (target 0)
static int gm_winW = 0, gm_winH = 0;
static id<MTLCommandBuffer> gm_cb = nil;         // this frame's work so far
static id<MTLRenderCommandEncoder> gm_enc = nil; // open encoder, for gm_encTarget
static gfxTarget gm_encTarget = 0xffffffff;

static NSMutableDictionary<NSNumber*, id>* gm_objs = nil;   // handle -> GMTex/GMBuf/GMTarget/GMDepth/GMProgram
static uint32_t gm_nextHandle = 1;
static NSMutableArray<GMProgram*>* gm_programs = nil;
static NSMutableDictionary<NSString*, id<MTLRenderPipelineState>>* gm_pipelines = nil;
static NSMutableDictionary<NSNumber*, id<MTLDepthStencilState>>* gm_depthStates = nil;
static id<MTLTexture> gm_dummy2D = nil, gm_dummy3D = nil;
static id<MTLSamplerState> gm_dummySamp = nil;

// OpenGL-style state
static gfxTex gm_unit2D[16], gm_unit3D[16];
static int gm_activeUnit = 0;
static gfxBuf gm_boundVB = 0, gm_boundIB = 0;
typedef struct { int enabled, comps, type, norm, stride; size_t offset; gfxBuf buf; float c[4]; } GMAttrib;
static GMAttrib gm_attr[16];
static GMProgram* gm_prog = nil;
static gfxTarget gm_boundTarget = 0;
static int gm_blendOn = 0, gm_cullOn = 0, gm_depthOn = 0, gm_scissorOn = 0;
static gfxBlendFactor gm_bsrc = GFX_BF_ONE, gm_bdst = GFX_BF_ZERO;
static gfxDepthTest gm_depthFunc = GFX_DEPTH_LESS;
static int gm_depthWrite = 1;
static gfxCull gm_cull = GFX_CULL_BACK;
static int gm_vp[4] = {0, 0, 0, 0}, gm_sc[4] = {0, 0, 0, 0};
static float gm_clear[4] = {0, 0, 0, 1};

// Vertex attribute indices by name (the [[attribute(N)]] the Metal shaders use).
static const char* gm_kAttribs[] = {"coord3d", "v_color", "v_uv", "v_light", "v_normal", "v_invz", "v_glow", "v_lmSurf", NULL};
#define GM_VB_BASE 4   // vertex buffer index for attribute N is GM_VB_BASE + N (0-3 reserved, 1 = parameters)

static uint32_t gm_NewHandle(id obj)
{
    uint32_t h = gm_nextHandle++;
    if (obj) gm_objs[@(h)] = obj;
    return h;
}
static id gm_Obj(uint32_t h) { return h ? gm_objs[@(h)] : nil; }

static void gm_Init(void)
{
    if (gm_objs) return;
    gm_objs = [NSMutableDictionary new];
    gm_programs = [NSMutableArray new];
    gm_pipelines = [NSMutableDictionary new];
    gm_depthStates = [NSMutableDictionary new];
}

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
    d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;   // MetalFX writes it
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

static void gm_EndEncoder(void)
{
    if (gm_enc) { [gm_enc endEncoding]; gm_enc = nil; }
    gm_encTarget = 0xffffffff;
}

// ---- window ----------------------------------------------------------------------------------

void* gfx_WindowAttach(void* sdlWindow)
{
    gm_Init();
    gm_window = (SDL_Window*)sdlWindow;
    if (!gm_dev) {
        gm_dev = MTLCreateSystemDefaultDevice();
        gm_queue = [gm_dev newCommandQueue];
        MTLTextureDescriptor* d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:1 height:1 mipmapped:NO];
        gm_dummy2D = [gm_dev newTextureWithDescriptor:d];
        uint32_t black = 0;
        [gm_dummy2D replaceRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:0 withBytes:&black bytesPerRow:4];
        d.textureType = MTLTextureType3D;
        d.depth = 1;
        gm_dummy3D = [gm_dev newTextureWithDescriptor:d];
        [gm_dummy3D replaceRegion:MTLRegionMake3D(0, 0, 0, 1, 1, 1) mipmapLevel:0 slice:0 withBytes:&black bytesPerRow:4 bytesPerImage:4];
        gm_dummySamp = [gm_dev newSamplerStateWithDescriptor:[MTLSamplerDescriptor new]];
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
    gm_EndEncoder();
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
    gm_EndEncoder();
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

// ---- textures --------------------------------------------------------------------------------

static MTLPixelFormat gm_Format(gfxFormat f, int* pBpp)
{
    switch (f) {
    case GFX_R8:              *pBpp = 1;  return MTLPixelFormatR8Unorm;
    case GFX_RGBA8_FROM_BGRA:
    case GFX_RGB8_FROM_BGR:   *pBpp = 4;  return MTLPixelFormatBGRA8Unorm;
    case GFX_RGB16F:
    case GFX_RGBA16F:         *pBpp = 8;  return MTLPixelFormatRGBA16Float;
    case GFX_RGB32F:
    case GFX_RGBA32F:         *pBpp = 16; return MTLPixelFormatRGBA32Float;
    default:                  *pBpp = 4;  return MTLPixelFormatRGBA8Unorm;   // RGB8, RGBA8, packed 16-bit
    }
}

static uint8_t gm_c5(unsigned v) { return (uint8_t)((v * 255 + 15) / 31); }
static uint8_t gm_c6(unsigned v) { return (uint8_t)((v * 255 + 31) / 63); }

// Convert n pixels of OpenGL-layout data into the Metal format's layout.
static void gm_ConvertRow(gfxFormat f, int uploadHalf, const uint8_t* src, uint8_t* dst, int n)
{
    switch (f) {
    case GFX_R8: memcpy(dst, src, n); return;
    case GFX_RGBA8: case GFX_RGBA8_FROM_BGRA: memcpy(dst, src, (size_t)n * 4); return;
    case GFX_RGB8:
    case GFX_RGB8_FROM_BGR:   // same byte order in, alpha 255 added
        for (int i = 0; i < n; i++) { dst[i*4] = src[i*3]; dst[i*4+1] = src[i*3+1]; dst[i*4+2] = src[i*3+2]; dst[i*4+3] = 255; }
        return;
    case GFX_RGB565: case GFX_RGB565_REV: case GFX_RGBA5551: case GFX_RGBA1555_REV: {
        const uint16_t* s = (const uint16_t*)src;
        for (int i = 0; i < n; i++) {
            unsigned v = s[i], r, g, b, a = 255;
            if (f == GFX_RGB565)          { r = gm_c5((v >> 11) & 31); g = gm_c6((v >> 5) & 63); b = gm_c5(v & 31); }
            else if (f == GFX_RGB565_REV) { r = gm_c5(v & 31); g = gm_c6((v >> 5) & 63); b = gm_c5((v >> 11) & 31); }
            else if (f == GFX_RGBA5551)   { r = gm_c5((v >> 11) & 31); g = gm_c5((v >> 6) & 31); b = gm_c5((v >> 1) & 31); a = (v & 1) ? 255 : 0; }
            else                          { r = gm_c5(v & 31); g = gm_c5((v >> 5) & 31); b = gm_c5((v >> 10) & 31); a = (v >> 15) ? 255 : 0; }
            dst[i*4] = r; dst[i*4+1] = g; dst[i*4+2] = b; dst[i*4+3] = a;
        }
        return; }
    case GFX_RGB16F: case GFX_RGBA16F: {
        int nc = f == GFX_RGB16F ? 3 : 4;
        __fp16* d = (__fp16*)dst;
        for (int i = 0; i < n; i++)
            for (int c = 0; c < 4; c++) {
                if (c >= nc) { d[i*4+c] = (__fp16)1.0f; continue; }
                d[i*4+c] = uploadHalf ? ((const __fp16*)src)[i*nc+c] : (__fp16)((const float*)src)[i*nc+c];
            }
        return; }
    case GFX_RGB32F: case GFX_RGBA32F: {
        int nc = f == GFX_RGB32F ? 3 : 4;
        float* d = (float*)dst;
        const float* s = (const float*)src;
        for (int i = 0; i < n; i++) for (int c = 0; c < 4; c++) d[i*4+c] = c < nc ? s[i*nc+c] : 1.0f;
        return; }
    default: memcpy(dst, src, (size_t)n * 4); return;
    }
}

static int gm_SrcBpp(gfxFormat f, int uploadHalf)
{
    switch (f) {
    case GFX_R8: return 1;
    case GFX_RGB8: case GFX_RGB8_FROM_BGR: return 3;
    case GFX_RGB565: case GFX_RGB565_REV: case GFX_RGBA5551: case GFX_RGBA1555_REV: return 2;
    case GFX_RGB16F: return uploadHalf ? 6 : 12;
    case GFX_RGBA16F: return uploadHalf ? 8 : 16;
    case GFX_RGB32F: return 12;
    case GFX_RGBA32F: return 16;
    default: return 4;
    }
}

static MTLSamplerMinMagFilter gm_MinMag(gfxFilter f)
{
    return (f == GFX_LINEAR || f == GFX_LINEAR_MIP_NEAREST || f == GFX_LINEAR_MIP_LINEAR) ? MTLSamplerMinMagFilterLinear : MTLSamplerMinMagFilterNearest;
}

static void gm_MakeSampler(GMTex* t)
{
    gfxTexDesc d = t.desc;
    MTLSamplerDescriptor* s = [MTLSamplerDescriptor new];
    s.minFilter = gm_MinMag(d.minFilter);
    s.magFilter = gm_MinMag(d.magFilter);
    if (d.minFilter == GFX_NEAREST_MIP_NEAREST || d.minFilter == GFX_LINEAR_MIP_NEAREST) s.mipFilter = MTLSamplerMipFilterNearest;
    else if (d.minFilter == GFX_NEAREST_MIP_LINEAR || d.minFilter == GFX_LINEAR_MIP_LINEAR) s.mipFilter = MTLSamplerMipFilterLinear;
    else s.mipFilter = MTLSamplerMipFilterNotMipmapped;
    MTLSamplerAddressMode wrapS = d.repeat ? MTLSamplerAddressModeRepeat : MTLSamplerAddressModeClampToEdge;
    MTLSamplerAddressMode wrapT = d.repeat == 1 ? MTLSamplerAddressModeRepeat : MTLSamplerAddressModeClampToEdge;
    s.sAddressMode = wrapS;
    s.tAddressMode = wrapT;
    s.rAddressMode = wrapT;
    if (d.maxLevel < 0) s.lodMaxClamp = 0.0f;
    else if (d.maxLevel > 0) s.lodMaxClamp = (float)d.maxLevel;
    s.maxAnisotropy = d.anisotropy > 1.0f ? (NSUInteger)d.anisotropy : 1;
    t.samp = [gm_dev newSamplerStateWithDescriptor:s];
}

static int gm_MipCount(int w, int h, int dd, const gfxTexDesc* d)
{
    if (!d->genMips && d->maxLevel <= 0) return 1;
    int m = w > h ? w : h;
    if (dd > m) m = dd;
    int n = 1;
    while (m > 1) { m >>= 1; n++; }
    if (d->maxLevel > 0 && d->maxLevel + 1 < n) n = d->maxLevel + 1;
    return n;
}

static void gm_Upload(GMTex* t, int x, int y, int z, int w, int h, int dd, gfxFormat fmt, int uploadHalf, int rowPixels, const void* data)
{
    if (!data) return;
    int bpp; gm_Format(fmt, &bpp);
    int sbpp = gm_SrcBpp(fmt, uploadHalf);
    size_t srcRow = (size_t)(rowPixels > 0 ? rowPixels : w) * sbpp;
    size_t dstRow = (size_t)w * bpp;
    uint8_t* tmp = (uint8_t*)malloc(dstRow * h * dd);
    for (int k = 0; k < dd; k++)
        for (int r = 0; r < h; r++)
            gm_ConvertRow(fmt, uploadHalf, (const uint8_t*)data + (k * (size_t)h + r) * srcRow, tmp + (k * (size_t)h + r) * dstRow, w);
    if (t.is3D)
        [t.tex replaceRegion:MTLRegionMake3D(x, y, z, w, h, dd) mipmapLevel:0 slice:0 withBytes:tmp bytesPerRow:dstRow bytesPerImage:dstRow * h];
    else
        [t.tex replaceRegion:MTLRegionMake2D(x, y, w, h) mipmapLevel:0 withBytes:tmp bytesPerRow:dstRow];
    free(tmp);
}

static void gm_GenMips(GMTex* t)
{
    if (!t || !t.tex || t.tex.mipmapLevelCount < 2) return;
    gm_EndEncoder();
    id<MTLBlitCommandEncoder> b = [gm_CommandBuffer() blitCommandEncoder];
    [b generateMipmapsForTexture:t.tex];
    [b endEncoding];
}

static gfxTex gm_TexCreate(int w, int h, int dd, int is3D, gfxFormat fmt, const gfxTexDesc* d, const void* data)
{
    static const gfxTexDesc def = {0};
    if (!d) d = &def;
    if (w <= 0) w = 1;
    if (h <= 0) h = 1;
    if (dd <= 0) dd = 1;
    int bpp;
    MTLTextureDescriptor* td = [MTLTextureDescriptor new];
    td.textureType = is3D ? MTLTextureType3D : MTLTextureType2D;
    td.pixelFormat = gm_Format(fmt, &bpp);
    td.width = w;
    td.height = h;
    td.depth = dd;
    td.mipmapLevelCount = gm_MipCount(w, h, dd, d);
    td.usage = MTLTextureUsageShaderRead | (is3D ? 0 : MTLTextureUsageRenderTarget);
    td.storageMode = MTLStorageModeShared;
    GMTex* t = [GMTex new];
    t.tex = [gm_dev newTextureWithDescriptor:td];
    t.desc = *d;
    t.is3D = is3D;
    gm_MakeSampler(t);
    gm_Upload(t, 0, 0, 0, w, h, dd, fmt, d->uploadHalf, 0, data);
    if (d->genMips && data) gm_GenMips(t);
    return gm_NewHandle(t);
}

// Like OpenGL (gfx_gl.c), creating, uploading to, re-sampling or mipmapping a texture also binds it
// to the active unit; std3D relies on that (the menu buffer is uploaded and drawn without a rebind).
static void gm_BindSideEffect(gfxTex t)
{
    GMTex* o = gm_Obj(t);
    if (![o isKindOfClass:[GMTex class]]) return;
    if (o.is3D) gm_unit3D[gm_activeUnit] = t; else gm_unit2D[gm_activeUnit] = t;
}
gfxTex gfx_TexCreate2D(int w, int h, gfxFormat fmt, const gfxTexDesc* d, const void* data) { gfxTex t = gm_TexCreate(w, h, 1, 0, fmt, d, data); gm_BindSideEffect(t); return t; }
gfxTex gfx_TexCreate3D(int w, int h, int depth, gfxFormat fmt, const gfxTexDesc* d, const void* data) { gfxTex t = gm_TexCreate(w, h, depth, 1, fmt, d, data); gm_BindSideEffect(t); return t; }

void gfx_TexSetSampling(gfxTex t, const gfxTexDesc* d)
{
    GMTex* o = gm_Obj(t);
    if (!o || ![o isKindOfClass:[GMTex class]]) return;
    gfxTexDesc nd = *d;
    if (nd.maxLevel == 0) nd.maxLevel = o.desc.maxLevel;          // 0 = leave as is
    if (nd.anisotropy == 0.0f) nd.anisotropy = o.desc.anisotropy;
    o.desc = nd;
    gm_MakeSampler(o);
    gm_BindSideEffect(t);
}

void gfx_TexUpdate2D(gfxTex t, int x, int y, int w, int h, gfxFormat fmt, const void* data)
{
    GMTex* o = gm_Obj(t);
    if ([o isKindOfClass:[GMTex class]]) gm_Upload(o, x, y, 0, w, h, 1, fmt, 0, 0, data);
    gm_BindSideEffect(t);
}
void gfx_TexUpdate2DRows(gfxTex t, int x, int y, int w, int h, gfxFormat fmt, int rowPixels, const void* data)
{
    GMTex* o = gm_Obj(t);
    if ([o isKindOfClass:[GMTex class]]) gm_Upload(o, x, y, 0, w, h, 1, fmt, 0, rowPixels, data);
    gm_BindSideEffect(t);
}
void gfx_TexGenMips(gfxTex t) { GMTex* o = gm_Obj(t); if ([o isKindOfClass:[GMTex class]]) gm_GenMips(o); gm_BindSideEffect(t); }
void gfx_TexGenMipsActive(void) { gfx_TexGenMips(gm_unit2D[gm_activeUnit]); }
void gfx_TexBind(int unit, gfxTex t) { gm_activeUnit = unit & 15; gm_unit2D[gm_activeUnit] = t; }
void gfx_TexBind3D(int unit, gfxTex t) { gm_activeUnit = unit & 15; gm_unit3D[gm_activeUnit] = t; }
void gfx_TexUnit(int unit) { gm_activeUnit = unit & 15; }
void gfx_TexBindActive(gfxTex t) { gm_unit2D[gm_activeUnit] = t; }
void gfx_TexBindActive3D(gfxTex t) { gm_unit3D[gm_activeUnit] = t; }
void gfx_TexDelete(gfxTex t)
{
    if (!t) return;
    [gm_objs removeObjectForKey:@(t)];
    for (int i = 0; i < 16; i++) { if (gm_unit2D[i] == t) gm_unit2D[i] = 0; if (gm_unit3D[i] == t) gm_unit3D[i] = 0; }
}
void gfx_TexFree(gfxTex* t) { if (t) { gfx_TexDelete(*t); *t = 0; } }

// ---- buffers and attributes ------------------------------------------------------------------

void gfx_VertexArrayInit(void) {}
gfxBuf gfx_BufCreate(void) { gm_Init(); return gm_NewHandle([GMBuf new]); }
void gfx_BufBind(gfxBufKind k, gfxBuf b) { if (k == GFX_BUF_INDEX) gm_boundIB = b; else gm_boundVB = b; }
void gfx_BufData(gfxBufKind k, size_t bytes, const void* data, gfxBufUsage u)
{
    (void)u;
    GMBuf* o = gm_Obj(k == GFX_BUF_INDEX ? gm_boundIB : gm_boundVB);
    if (![o isKindOfClass:[GMBuf class]] || !bytes) return;
    // A new buffer each time: draws already encoded keep the old one (OpenGL's orphaning).
    o.buf = data ? [gm_dev newBufferWithBytes:data length:bytes options:MTLResourceStorageModeShared]
                 : [gm_dev newBufferWithLength:bytes options:MTLResourceStorageModeShared];
}
void gfx_BufDelete(gfxBuf b)
{
    if (!b) return;
    [gm_objs removeObjectForKey:@(b)];
    if (gm_boundVB == b) gm_boundVB = 0;
    if (gm_boundIB == b) gm_boundIB = 0;
}
void gfx_VertexAttrib(int loc, int comps, gfxAttrType t, int norm, int stride, size_t offset)
{
    if (loc < 0 || loc >= 16) return;
    GMAttrib* a = &gm_attr[loc];
    a->comps = comps; a->type = t; a->norm = norm; a->stride = stride; a->offset = offset; a->buf = gm_boundVB;
}
void gfx_AttribEnable(int loc, int on) { if (loc >= 0 && loc < 16) gm_attr[loc].enabled = on; }
void gfx_AttribConst1f(int loc, float x) { if (loc >= 0 && loc < 16) { gm_attr[loc].c[0] = x; gm_attr[loc].c[1] = 0; gm_attr[loc].c[2] = 0; gm_attr[loc].c[3] = 1; } }
void gfx_AttribConst4f(int loc, float x, float y, float z, float w) { if (loc >= 0 && loc < 16) { gm_attr[loc].c[0] = x; gm_attr[loc].c[1] = y; gm_attr[loc].c[2] = z; gm_attr[loc].c[3] = w; } }

// ---- programs and parameters -----------------------------------------------------------------

static int gm_AttribIndex(const char* name)
{
    for (int i = 0; gm_kAttribs[i]; i++) if (!strcmp(gm_kAttribs[i], name)) return i;
    return -1;
}

static MTLVertexFormat gm_FormatFor(MTLDataType t)
{
    switch (t) {
    case MTLDataTypeFloat: return MTLVertexFormatFloat;
    case MTLDataTypeFloat2: return MTLVertexFormatFloat2;
    case MTLDataTypeFloat3: return MTLVertexFormatFloat3;
    default: return MTLVertexFormatFloat4;
    }
}

static void gm_ReflectStruct(GMProgram* p, NSArray<id<MTLBinding>>* bindings, int bVertex)
{
    for (id<MTLBinding> b in bindings) {
        if (b.type == MTLBindingTypeBuffer && b.index == 1) {
            id<MTLBufferBinding> bb = (id<MTLBufferBinding>)b;
            MTLStructType* st = bb.bufferStructType;
            NSUInteger maxEnd = bb.bufferDataSize;
            for (MTLStructMember* m in st.members) {
                if (p.members[m.name]) continue;
                GMMember mm = {(int)m.offset, 0, (int)m.dataType, 0};
                if (m.dataType == MTLDataTypeArray) { mm.type = (int)m.arrayType.elementType; mm.arrayLen = (int)m.arrayType.arrayLength; }
                p.members[m.name] = [NSValue valueWithBytes:&mm objCType:@encode(GMMember)];
                [p.slotNames addObject:m.name];
            }
            if (p.ublob.length < maxEnd) [p.ublob setLength:maxEnd];
        }
        else if (b.type == MTLBindingTypeTexture) {
            id<MTLTextureBinding> tb = (id<MTLTextureBinding>)b;
            p.texIndex[b.name] = @(b.index);
            p.texIs3D[@(b.index)] = @(tb.textureType == MTLTextureType3D ? 1 : 0);
            if (bVertex) [p.texInVertex addObject:@(b.index)];
            if (![p.slotNames containsObject:b.name]) [p.slotNames addObject:b.name];
        }
    }
}

gfxProgram gfx_ProgramLoad(const char* pathBase)
{
    gm_Init();
    const char* base = strrchr(pathBase, '/');
    base = base ? base + 1 : pathBase;
    char path[256];
    // Not embedded like the GLSL: read from the app bundle (Contents/Resources/resource/...).
    snprintf(path, sizeof(path), "resource/shaders_metal/%s.metal", base);
    GMProgram* p = [GMProgram new];
    p.index = (int)gm_programs.count;
    p.name = [NSString stringWithUTF8String:base];
    p.ublob = [NSMutableData dataWithLength:16];
    p.slotNames = [NSMutableArray new];
    p.members = [NSMutableDictionary new];
    p.texIndex = [NSMutableDictionary new];
    p.texIs3D = [NSMutableDictionary new];
    p.texUnit = [NSMutableDictionary new];
    p.texInVertex = [NSMutableSet new];
    p.attribs = [NSMutableArray new];
    [gm_programs addObject:p];

    char* src = stdEmbeddedRes_Load(path, NULL);
    if (!src) {
        printf("gfx_metal: no Metal shader for `%s` yet (not drawn)\n", base);
        return gm_NewHandle(p);
    }
    NSError* err = nil;
    id<MTLLibrary> lib = [gm_dev newLibraryWithSource:[NSString stringWithUTF8String:src] options:nil error:&err];
    free(src);
    if (!lib) {
        printf("gfx_metal: `%s` failed to compile:\n%s\n", path, [[err localizedDescription] UTF8String]);
        return gm_NewHandle(p);
    }
    p.vfn = [lib newFunctionWithName:@"vmain"];
    p.ffn = [lib newFunctionWithName:@"fmain"];
    if (!p.vfn || !p.ffn) { printf("gfx_metal: `%s` lacks vmain/fmain\n", path); p.vfn = p.ffn = nil; return gm_NewHandle(p); }

    // Reflection: a throwaway pipeline tells us the parameter struct layout and the textures.
    MTLVertexDescriptor* vd = [MTLVertexDescriptor vertexDescriptor];
    for (MTLVertexAttribute* a in p.vfn.vertexAttributes) {
        if (!a.active) continue;
        NSUInteger i = a.attributeIndex;
        [p.attribs addObject:@(i)];
        vd.attributes[i].format = gm_FormatFor(a.attributeType);
        vd.attributes[i].bufferIndex = GM_VB_BASE + i;
        vd.layouts[GM_VB_BASE + i].stride = 16;
    }
    MTLRenderPipelineDescriptor* pd = [MTLRenderPipelineDescriptor new];
    pd.vertexFunction = p.vfn;
    pd.fragmentFunction = p.ffn;
    pd.vertexDescriptor = vd;
    for (int i = 0; i < 6; i++) pd.colorAttachments[i].pixelFormat = MTLPixelFormatRGBA16Float;
    pd.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float_Stencil8;
    pd.stencilAttachmentPixelFormat = MTLPixelFormatDepth32Float_Stencil8;
    MTLAutoreleasedRenderPipelineReflection refl = nil;
    id<MTLRenderPipelineState> ps = [gm_dev newRenderPipelineStateWithDescriptor:pd options:MTLPipelineOptionBindingInfo reflection:&refl error:&err];
    if (!ps) {
        printf("gfx_metal: `%s` reflection failed: %s\n", path, [[err localizedDescription] UTF8String]);
        p.vfn = p.ffn = nil;
        return gm_NewHandle(p);
    }
    gm_ReflectStruct(p, refl.vertexBindings, 1);
    gm_ReflectStruct(p, refl.fragmentBindings, 0);
    printf("gfx_metal: loaded `%s` (%lu parameters, %lu textures)\n", path, (unsigned long)p.members.count, (unsigned long)p.texIndex.count);
    return gm_NewHandle(p);
}

void gfx_ProgramUse(gfxProgram h) { id o = gm_Obj(h); gm_prog = [o isKindOfClass:[GMProgram class]] ? o : nil; }
void gfx_ProgramDelete(gfxProgram h) { if (h) [gm_objs removeObjectForKey:@(h)]; }

int gfx_UniformLocation(gfxProgram h, const char* name)
{
    GMProgram* p = gm_Obj(h);
    if (![p isKindOfClass:[GMProgram class]]) return -1;
    NSUInteger i = [p.slotNames indexOfObject:[NSString stringWithUTF8String:name]];
    if (i == NSNotFound) return -1;
    return p.index * 1024 + (int)i;
}

int gfx_AttribLocation(gfxProgram h, const char* name) { (void)h; return gm_AttribIndex(name); }

static GMProgram* gm_LocProgram(int loc) { if (loc < 0) return nil; int i = loc / 1024; return i < (int)gm_programs.count ? gm_programs[i] : nil; }

static void gm_SetMember(int loc, const void* v, int floats, int count)
{
    GMProgram* p = gm_LocProgram(loc);
    if (!p) return;
    int slot = loc % 1024;
    if (slot >= (int)p.slotNames.count) return;
    NSValue* mv = p.members[p.slotNames[slot]];
    if (!mv) return;
    GMMember m; [mv getValue:&m];
    // Element stride in the struct: float3/float4 and matrices are 16-byte aligned per element.
    int elemBytes = floats * 4, stride;
    switch ((MTLDataType)m.type) {
    case MTLDataTypeFloat3: case MTLDataTypeFloat4: case MTLDataTypeInt4: stride = 16; break;
    case MTLDataTypeFloat2: stride = 8; break;
    case MTLDataTypeFloat4x4: stride = 64; elemBytes = 64; break;
    default: stride = 4; break;
    }
    if (m.arrayLen && count > m.arrayLen) count = m.arrayLen;
    if (count < 1) count = 1;
    uint8_t* dst = (uint8_t*)p.ublob.mutableBytes + m.offset;
    size_t end = (size_t)m.offset + (size_t)stride * (count - 1) + elemBytes;
    if (end > p.ublob.length) return;
    for (int i = 0; i < count; i++) memcpy(dst + (size_t)i * stride, (const uint8_t*)v + (size_t)i * floats * 4, elemBytes);
}

void gfx_Uniform1i(int loc, int x)
{
    GMProgram* p = gm_LocProgram(loc);
    if (!p) return;
    int slot = loc % 1024;
    if (slot < (int)p.slotNames.count) {
        NSNumber* ti = p.texIndex[p.slotNames[slot]];
        if (ti) { p.texUnit[ti] = @(x); return; }   // a sampler: which texture unit it reads
    }
    NSValue* mv = slot < (int)p.slotNames.count ? p.members[p.slotNames[slot]] : nil;
    if (!mv) return;
    GMMember m; [mv getValue:&m];
    if ((MTLDataType)m.type == MTLDataTypeFloat) { float f = (float)x; gm_SetMember(loc, &f, 1, 1); }
    else gm_SetMember(loc, &x, 1, 1);
}
void gfx_Uniform1f(int loc, float x) { gm_SetMember(loc, &x, 1, 1); }
void gfx_Uniform2f(int loc, float x, float y) { float v[2] = {x, y}; gm_SetMember(loc, v, 2, 1); }
void gfx_Uniform3f(int loc, float x, float y, float z) { float v[3] = {x, y, z}; gm_SetMember(loc, v, 3, 1); }
void gfx_Uniform4f(int loc, float x, float y, float z, float w) { float v[4] = {x, y, z, w}; gm_SetMember(loc, v, 4, 1); }
void gfx_Uniform3fv(int loc, int count, const float* v) { gm_SetMember(loc, v, 3, count); }
void gfx_Uniform4fv(int loc, int count, const float* v) { gm_SetMember(loc, v, 4, count); }
void gfx_UniformMatrix4fv(int loc, int count, int transpose, const float* m)
{
    if (!transpose) { gm_SetMember(loc, m, 16, count); return; }
    float t[16];
    for (int r = 0; r < 4; r++) for (int c = 0; c < 4; c++) t[c * 4 + r] = m[r * 4 + c];
    gm_SetMember(loc, t, 16, 1);
}

// ---- draw state ------------------------------------------------------------------------------

void gfx_BlendFunc(gfxBlendFactor src, gfxBlendFactor dst) { gm_bsrc = src; gm_bdst = dst; }
void gfx_BlendEquationAdd(void) {}
void gfx_DepthTest(gfxDepthTest f) { gm_depthFunc = f; }
void gfx_DepthWrite(int on) { gm_depthWrite = on; }
void gfx_CullFace(gfxCull c) { gm_cull = c; }
void gfx_Enable(gfxState s, int on)
{
    switch (s) {
    case GFX_STATE_BLEND: gm_blendOn = on; break;
    case GFX_STATE_CULL: gm_cullOn = on; break;
    case GFX_STATE_DEPTH_TEST: gm_depthOn = on; break;
    default: gm_scissorOn = on; break;
    }
}
int gfx_IsEnabled(gfxState s)
{
    switch (s) {
    case GFX_STATE_BLEND: return gm_blendOn;
    case GFX_STATE_CULL: return gm_cullOn;
    case GFX_STATE_DEPTH_TEST: return gm_depthOn;
    default: return gm_scissorOn;
    }
}
void gfx_Scissor(int x, int y, int w, int h) { gm_sc[0] = x; gm_sc[1] = y; gm_sc[2] = w; gm_sc[3] = h; }
void gfx_Viewport(int x, int y, int w, int h) { gm_vp[0] = x; gm_vp[1] = y; gm_vp[2] = w; gm_vp[3] = h; }
void gfx_ClearColor(float r, float g, float b, float a) { gm_clear[0] = r; gm_clear[1] = g; gm_clear[2] = b; gm_clear[3] = a; }

// ---- render targets ------------------------------------------------------------------------

gfxTarget gfx_TargetCreate(void)
{
    gm_Init();
    GMTarget* t = [GMTarget new];
    t.colors = [NSMutableArray arrayWithArray:@[@0, @0, @0, @0, @0, @0, @0, @0]];
    t.drawCount = 1;
    gfxTarget h = gm_NewHandle(t);
    gm_boundTarget = h;
    return h;
}
void gfx_TargetBind(gfxTarget t) { gm_boundTarget = t; }
// As in OpenGL, deleting the bound target falls back to the window (0).
void gfx_TargetDelete(gfxTarget t)
{
    if (!t) return;
    if (t == gm_encTarget) gm_EndEncoder();
    [gm_objs removeObjectForKey:@(t)];
    if (t == gm_boundTarget) gm_boundTarget = 0;
}
void gfx_TargetAttachColor(int index, gfxTex t) { GMTarget* g = gm_Obj(gm_boundTarget); if ([g isKindOfClass:[GMTarget class]] && index >= 0 && index < 8) g.colors[index] = @(t); }
void gfx_TargetAttachDepth(gfxDepthBuf d) { GMTarget* g = gm_Obj(gm_boundTarget); if ([g isKindOfClass:[GMTarget class]]) g.depth = d; }
int gfx_TargetComplete(void) { return 1; }
void gfx_TargetDrawCount(int n) { GMTarget* g = gm_Obj(gm_boundTarget); if ([g isKindOfClass:[GMTarget class]]) g.drawCount = n; }
gfxDepthBuf gfx_DepthBufCreate(int w, int h)
{
    gm_Init();
    MTLTextureDescriptor* d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float_Stencil8
                                                                                 width:(w > 0 ? w : 1) height:(h > 0 ? h : 1) mipmapped:NO];
    d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;   // read by the MetalFX motion pass
    d.storageMode = MTLStorageModePrivate;
    GMDepth* o = [GMDepth new];
    o.tex = [gm_dev newTextureWithDescriptor:d];
    return gm_NewHandle(o);
}
void gfx_DepthBufDelete(gfxDepthBuf d) { if (d) [gm_objs removeObjectForKey:@(d)]; }
gfxTarget gfx_TargetCurrent(void) { return gm_boundTarget; }
void gfx_ReadWindowBack(void) {}

// The bound target's attachments: colour textures (n of them) and depth.
static int gm_TargetTextures(gfxTarget t, __strong id<MTLTexture>* colors, __strong id<MTLTexture>* depth)
{
    *depth = nil;
    if (t == 0) { gm_EnsureWindowTex(); colors[0] = gm_winTex; return gm_winTex ? 1 : 0; }
    GMTarget* g = gm_Obj(t);
    if (![g isKindOfClass:[GMTarget class]]) return 0;
    int n = 0;
    for (int i = 0; i < g.drawCount && i < 8; i++) {
        GMTex* tx = gm_Obj(g.colors[i].unsignedIntValue);
        colors[i] = [tx isKindOfClass:[GMTex class]] ? tx.tex : nil;
        if (colors[i]) n = i + 1;
    }
    GMDepth* dp = gm_Obj(g.depth);
    if ([dp isKindOfClass:[GMDepth class]]) *depth = dp.tex;
    return n;
}

static void gm_BeginEncoder(int clearColor, int clearDepth)
{
    if (gm_enc && gm_encTarget == gm_boundTarget && !clearColor && !clearDepth) return;
    gm_EndEncoder();
    id<MTLTexture> colors[8] = {nil}; id<MTLTexture> depth = nil;
    int n = gm_TargetTextures(gm_boundTarget, colors, &depth);
    if (!n && !depth) return;
    MTLRenderPassDescriptor* rp = [MTLRenderPassDescriptor renderPassDescriptor];
    for (int i = 0; i < n; i++) {
        if (!colors[i]) continue;
        rp.colorAttachments[i].texture = colors[i];
        rp.colorAttachments[i].loadAction = clearColor ? MTLLoadActionClear : MTLLoadActionLoad;
        rp.colorAttachments[i].storeAction = MTLStoreActionStore;
        rp.colorAttachments[i].clearColor = MTLClearColorMake(gm_clear[0], gm_clear[1], gm_clear[2], gm_clear[3]);
    }
    if (depth) {
        rp.depthAttachment.texture = depth;
        rp.depthAttachment.loadAction = clearDepth ? MTLLoadActionClear : MTLLoadActionLoad;
        rp.depthAttachment.storeAction = MTLStoreActionStore;
        rp.depthAttachment.clearDepth = 1.0;
        rp.stencilAttachment.texture = depth;
        rp.stencilAttachment.loadAction = clearDepth ? MTLLoadActionClear : MTLLoadActionLoad;
        rp.stencilAttachment.storeAction = MTLStoreActionStore;
    }
    gm_enc = [gm_CommandBuffer() renderCommandEncoderWithDescriptor:rp];
    gm_encTarget = gm_boundTarget;
}

void gfx_Clear(int color, int depth)
{
    // OPENJKDF2_METAL_TESTCLEAR=1: clear the window to a known colour (checks clear -> present -> readback).
    static int test = -1;
    if (test < 0) { const char* e = getenv("OPENJKDF2_METAL_TESTCLEAR"); test = (e && e[0] == '1'); }
    float keep[4] = {gm_clear[0], gm_clear[1], gm_clear[2], gm_clear[3]};
    if (test && gm_boundTarget == 0) { gm_clear[0] = 0.1f; gm_clear[1] = 0.3f; gm_clear[2] = 0.8f; gm_clear[3] = 1.0f; }
    gm_BeginEncoder(color, depth);
    memcpy(gm_clear, keep, sizeof(keep));
}

// ---- draws ---------------------------------------------------------------------------------

static MTLBlendFactor gm_Blend(gfxBlendFactor f)
{
    switch (f) {
    case GFX_BF_ZERO: return MTLBlendFactorZero;
    case GFX_BF_ONE: return MTLBlendFactorOne;
    case GFX_BF_SRC_ALPHA: return MTLBlendFactorSourceAlpha;
    default: return MTLBlendFactorOneMinusSourceAlpha;
    }
}

static MTLVertexFormat gm_AttrFormat(const GMAttrib* a)
{
    if (a->type == GFX_ATTR_UBYTE) {
        static const MTLVertexFormat un[] = {MTLVertexFormatUCharNormalized, MTLVertexFormatUChar2Normalized, MTLVertexFormatUChar3Normalized, MTLVertexFormatUChar4Normalized};
        static const MTLVertexFormat uu[] = {MTLVertexFormatUChar, MTLVertexFormatUChar2, MTLVertexFormatUChar3, MTLVertexFormatUChar4};
        return (a->norm ? un : uu)[(a->comps - 1) & 3];
    }
    static const MTLVertexFormat ff[] = {MTLVertexFormatFloat, MTLVertexFormatFloat2, MTLVertexFormatFloat3, MTLVertexFormatFloat4};
    return ff[(a->comps - 1) & 3];
}

static id<MTLRenderPipelineState> gm_Pipeline(GMProgram* p, __strong id<MTLTexture>* colors, int n, id<MTLTexture> depth)
{
    NSMutableString* key = [NSMutableString stringWithFormat:@"%d|", p.index];
    for (NSNumber* ai in p.attribs) {
        const GMAttrib* a = &gm_attr[ai.intValue];
        [key appendFormat:@"%d:%d%d%d%d,", ai.intValue, a->enabled, a->comps, a->type, a->norm];
    }
    for (int i = 0; i < n; i++) [key appendFormat:@"c%lu", colors[i] ? (unsigned long)colors[i].pixelFormat : 0ul];
    [key appendFormat:@"d%d b%d%d%d", depth ? 1 : 0, gm_blendOn, gm_bsrc, gm_bdst];
    id<MTLRenderPipelineState> ps = gm_pipelines[key];
    if (ps) return ps;

    MTLVertexDescriptor* vd = [MTLVertexDescriptor vertexDescriptor];
    for (NSNumber* ai in p.attribs) {
        int i = ai.intValue;
        const GMAttrib* a = &gm_attr[i];
        if (a->enabled) {
            vd.attributes[i].format = gm_AttrFormat(a);
            vd.attributes[i].offset = 0;
            vd.attributes[i].bufferIndex = GM_VB_BASE + i;
            vd.layouts[GM_VB_BASE + i].stride = a->stride ? a->stride : 16;
            vd.layouts[GM_VB_BASE + i].stepFunction = MTLVertexStepFunctionPerVertex;
        } else {   // a disabled attribute reads its constant value (OpenGL's glVertexAttrib*)
            vd.attributes[i].format = MTLVertexFormatFloat4;
            vd.attributes[i].offset = 0;
            vd.attributes[i].bufferIndex = GM_VB_BASE + i;
            vd.layouts[GM_VB_BASE + i].stride = 16;
            vd.layouts[GM_VB_BASE + i].stepFunction = MTLVertexStepFunctionConstant;
            vd.layouts[GM_VB_BASE + i].stepRate = 0;
        }
    }
    MTLRenderPipelineDescriptor* pd = [MTLRenderPipelineDescriptor new];
    pd.vertexFunction = p.vfn;
    pd.fragmentFunction = p.ffn;
    pd.vertexDescriptor = vd;
    for (int i = 0; i < n; i++) {
        if (!colors[i]) continue;
        pd.colorAttachments[i].pixelFormat = colors[i].pixelFormat;
        pd.colorAttachments[i].blendingEnabled = gm_blendOn ? YES : NO;
        pd.colorAttachments[i].sourceRGBBlendFactor = pd.colorAttachments[i].sourceAlphaBlendFactor = gm_Blend(gm_bsrc);
        pd.colorAttachments[i].destinationRGBBlendFactor = pd.colorAttachments[i].destinationAlphaBlendFactor = gm_Blend(gm_bdst);
    }
    if (depth) {
        pd.depthAttachmentPixelFormat = depth.pixelFormat;
        pd.stencilAttachmentPixelFormat = depth.pixelFormat;
    }
    NSError* err = nil;
    ps = [gm_dev newRenderPipelineStateWithDescriptor:pd error:&err];
    if (!ps) { printf("gfx_metal: pipeline for `%s` failed: %s\n", [p.name UTF8String], [[err localizedDescription] UTF8String]); return nil; }
    gm_pipelines[key] = ps;
    return ps;
}

static id<MTLDepthStencilState> gm_DepthState(void)
{
    int key = (gm_depthOn ? 1 : 0) | (gm_depthWrite ? 2 : 0) | (gm_depthFunc == GFX_DEPTH_ALWAYS ? 4 : 0);
    id<MTLDepthStencilState> s = gm_depthStates[@(key)];
    if (s) return s;
    MTLDepthStencilDescriptor* d = [MTLDepthStencilDescriptor new];
    // OpenGL: depth test off means no test and no writes.
    d.depthCompareFunction = !gm_depthOn ? MTLCompareFunctionAlways : (gm_depthFunc == GFX_DEPTH_ALWAYS ? MTLCompareFunctionAlways : MTLCompareFunctionLess);
    d.depthWriteEnabled = (gm_depthOn && gm_depthWrite) ? YES : NO;
    s = [gm_dev newDepthStencilStateWithDescriptor:d];
    gm_depthStates[@(key)] = s;
    return s;
}

// Everything a draw needs: encoder, pipeline, state, buffers, textures. 0 if it can't draw.
static int gm_PrepareDraw(void)
{
    GMProgram* p = gm_prog;
    if (!p || !p.vfn) return 0;
    gm_BeginEncoder(0, 0);
    if (!gm_enc) return 0;
    id<MTLTexture> colors[8] = {nil}; id<MTLTexture> depth = nil;
    int n = gm_TargetTextures(gm_boundTarget, colors, &depth);
    id<MTLRenderPipelineState> ps = gm_Pipeline(p, colors, n, depth);
    if (!ps) return 0;
    [gm_enc setRenderPipelineState:ps];
    if (depth) [gm_enc setDepthStencilState:gm_DepthState()];
    // Offscreen targets are drawn Y-flipped (shaders negate clip y when gfx_yflip is set), so
    // they're stored bottom-up like OpenGL's: textures sampled from them read the OpenGL way.
    // The window isn't flipped (it's shown and read back top-down). Flipping mirrors the
    // winding, so OpenGL's counter-clockwise front face becomes clockwise there.
    GMTarget* tgObj = gm_Obj(gm_boundTarget);
    int flipped = gm_boundTarget != 0 && !([tgObj isKindOfClass:[GMTarget class]] && tgObj.noFlip);
    [gm_enc setCullMode:gm_cullOn ? (gm_cull == GFX_CULL_FRONT ? MTLCullModeFront : MTLCullModeBack) : MTLCullModeNone];
    [gm_enc setFrontFacingWinding:flipped ? MTLWindingClockwise : MTLWindingCounterClockwise];

    // Viewport and scissor: OpenGL's y counts from the bottom (already so in flipped targets).
    int tw = colors[0] ? (int)colors[0].width : gm_winW, th = colors[0] ? (int)colors[0].height : gm_winH;
    int vw = gm_vp[2] ? gm_vp[2] : tw, vh = gm_vp[3] ? gm_vp[3] : th;
    [gm_enc setViewport:(MTLViewport){gm_vp[0], flipped ? gm_vp[1] : th - (gm_vp[1] + vh), vw, vh, 0.0, 1.0}];
    {   // the flip parameters every translated shader reads (tools/glsl2metal.py)
        NSValue* mv = p.members[@"gfx_yflip"];
        if (mv) { GMMember m; [mv getValue:&m]; *(float*)((uint8_t*)p.ublob.mutableBytes + m.offset) = flipped ? 1.0f : 0.0f; }
        mv = p.members[@"gfx_targetH"];
        if (mv) { GMMember m; [mv getValue:&m]; *(float*)((uint8_t*)p.ublob.mutableBytes + m.offset) = (float)th; }
    }
    if (gm_scissorOn) {
        int x = gm_sc[0] < 0 ? 0 : gm_sc[0], y = flipped ? gm_sc[1] : th - (gm_sc[1] + gm_sc[3]), w = gm_sc[2], h = gm_sc[3];
        if (y < 0) { h += y; y = 0; }
        if (x + w > tw) w = tw - x;
        if (y + h > th) h = th - y;
        [gm_enc setScissorRect:(MTLScissorRect){(NSUInteger)x, (NSUInteger)y, (NSUInteger)(w > 0 ? w : 0), (NSUInteger)(h > 0 ? h : 0)}];
    } else {
        [gm_enc setScissorRect:(MTLScissorRect){0, 0, (NSUInteger)tw, (NSUInteger)th}];
    }

    for (NSNumber* ai in p.attribs) {
        int i = ai.intValue;
        const GMAttrib* a = &gm_attr[i];
        GMBuf* b = gm_Obj(a->buf);
        if (a->enabled && [b isKindOfClass:[GMBuf class]] && b.buf)
            [gm_enc setVertexBuffer:b.buf offset:a->offset atIndex:GM_VB_BASE + i];
        else
            [gm_enc setVertexBytes:a->c length:16 atIndex:GM_VB_BASE + i];
    }
    if (p.ublob.length <= 4096) {
        [gm_enc setVertexBytes:p.ublob.bytes length:p.ublob.length atIndex:1];
        [gm_enc setFragmentBytes:p.ublob.bytes length:p.ublob.length atIndex:1];
    } else {
        id<MTLBuffer> ub = [gm_dev newBufferWithBytes:p.ublob.bytes length:p.ublob.length options:MTLResourceStorageModeShared];
        [gm_enc setVertexBuffer:ub offset:0 atIndex:1];
        [gm_enc setFragmentBuffer:ub offset:0 atIndex:1];
    }
    for (NSString* name in p.texIndex) {
        NSNumber* ti = p.texIndex[name];
        int unit = p.texUnit[ti] ? p.texUnit[ti].intValue & 15 : 0;
        int is3D = p.texIs3D[ti].intValue;
        GMTex* t = gm_Obj(is3D ? gm_unit3D[unit] : gm_unit2D[unit]);
        int ok = [t isKindOfClass:[GMTex class]] && t.tex;
        id<MTLTexture> tex = ok ? t.tex : (is3D ? gm_dummy3D : gm_dummy2D);
        id<MTLSamplerState> s = (ok && t.samp) ? t.samp : gm_dummySamp;
        [gm_enc setFragmentTexture:tex atIndex:ti.unsignedIntegerValue];
        [gm_enc setFragmentSamplerState:s atIndex:ti.unsignedIntegerValue];
        if ([p.texInVertex containsObject:ti]) { // read in the vertex shader too (the grass map)
            [gm_enc setVertexTexture:tex atIndex:ti.unsignedIntegerValue];
            [gm_enc setVertexSamplerState:s atIndex:ti.unsignedIntegerValue];
        }
    }
    return 1;
}

static MTLPrimitiveType gm_Prim(gfxPrim p) { return p == GFX_LINES ? MTLPrimitiveTypeLine : MTLPrimitiveTypeTriangle; }

void gfx_DrawIndexed16(gfxPrim p, int count, size_t byteOffset)
{
    if (count <= 0) return;
    GMBuf* ib = gm_Obj(gm_boundIB);
    if (![ib isKindOfClass:[GMBuf class]] || !ib.buf) return;
    if (!gm_PrepareDraw()) return;
    [gm_enc drawIndexedPrimitives:gm_Prim(p) indexCount:count indexType:MTLIndexTypeUInt16 indexBuffer:ib.buf indexBufferOffset:byteOffset];
}

void gfx_DrawArrays(gfxPrim p, int first, int count)
{
    if (count <= 0 || !gm_PrepareDraw()) return;
    [gm_enc drawPrimitives:gm_Prim(p) vertexStart:first vertexCount:count];
}

// ---- readback ------------------------------------------------------------------------------

// Read the window target (OpenGL convention: rows bottom-up, RGB, tight).
void gfx_ReadPixelsRGB8(int x, int y, int w, int h, void* out)
{
    gm_EndEncoder();
    if (!gm_winTex || w <= 0 || h <= 0) { if (w > 0 && h > 0) memset(out, 0, (size_t)w * h * 3); return; }
    if (x + w > gm_winW) w = gm_winW - x;
    if (y + h > gm_winH) h = gm_winH - y;
    NSUInteger rowBytes = (NSUInteger)w * 4;
    id<MTLBuffer> buf = [gm_dev newBufferWithLength:rowBytes * h options:MTLResourceStorageModeShared];
    id<MTLCommandBuffer> cb = gm_CommandBuffer();
    id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder];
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

// ---- MetalFX, natively (replaces the OpenGL bridge, src/Platform/macOS/std3D_metalfx.m) -------
// Same three functions std3D.c calls. The grade pass draws the finished frame at the render
// size into a target stored top-down like the window; MetalFX's spatial upscaler writes it
// straight into the window target, and the HUD is drawn on top as before.

static id<MTLFXSpatialScaler> gm_mfx = nil;
static gfxTarget gm_mfxTarget = 0;
static gfxTex gm_mfxIn = 0;
static int gm_mfxInW = 0, gm_mfxInH = 0, gm_mfxOutW = 0, gm_mfxOutH = 0;

// Temporal MetalFX: frames are rendered with a sub-pixel jitter (default_v.glsl, rain_v.glsl) and
// MetalFX gathers detail across them, using motion vectors and depth. Motion comes from a small
// pass here: each pixel's world position, from the scene's depth and this frame's camera,
// projected with last frame's camera (the level is static; the held weapon, very near, gets
// none). The pass also copies the depth top-down, the way MetalFX wants every input.
static id<MTLFXTemporalScaler> gm_mfxT = nil;
static int gm_mfxWantTemporal = 0, gm_mfxIsTemporal = 0;
static id<MTLTexture> gm_mfxMotion = nil, gm_mfxDepth = nil;
static id<MTLRenderPipelineState> gm_mfxMotionPipe = nil;
static id<MTLDepthStencilState> gm_mfxMotionDS = nil;
static float gm_mfxFrame[21];            // see std3D_MfxSetFrame
static float gm_mfxPrevCam[12];          // last frame's camera position and world axes
static int gm_mfxHavePrev = 0;
static float gm_mfxJitterSign = 1.0f;    // MetalFX's jitter convention vs ours: +1 measured closest to native (-1 was blurrier)
static gfxDepthBuf gm_mfxSceneDepth = 0;

static const char* gm_mfxMotionSrc =
"#include <metal_stdlib>\n"
"using namespace metal;\n"
"struct VO { float4 pos [[position]]; };\n"
"vertex VO mv_v(uint vid [[vertex_id]]) { float2 p = float2((vid << 1) & 2, vid & 2); VO o; o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0); return o; }\n"
"struct P { float4 cam; float4 ax0; float4 ax1; float4 ax2; float4 pcam; float4 pax0; float4 pax1; float4 pax2; float4 proj; float4 sizes; };\n"
"struct FO { float2 mv [[color(0)]]; float depth [[depth(any)]]; };\n"
"fragment FO mv_f(VO in [[stage_in]], constant P& u [[buffer(0)]], depth2d<float> sceneDepth [[texture(0)]]) {\n"
"  uint2 tp = uint2(in.pos.xy);\n"
"  uint2 sp = uint2(tp.x, uint(u.sizes.w) - 1u - tp.y);       // the scene is stored bottom-up\n"
"  float d = sceneDepth.read(sp);\n"
"  FO o; o.depth = d;\n"
"  float den = u.proj.w * (1.0 - 2.0 * d);                     // depth = (1 - 1/(Y far)) / 2\n"
"  float Y = den > 1e-6 ? 1.0 / den : 1e4;\n"
"  float2 cp = in.pos.xy * (u.sizes.xy / u.sizes.zw);           // canvas pixel, top-down\n"
"  float3 cv = float3((cp.x - u.proj.x) * Y / u.proj.z, Y, (u.proj.y - cp.y) * Y / u.proj.z);\n"
"  float3 W = u.cam.xyz + float3(dot(u.ax0.xyz, cv), dot(u.ax1.xyz, cv), dot(u.ax2.xyz, cv));\n"
"  float3 dw = W - u.pcam.xyz;\n"
"  float3 c = dw.x * u.pax0.xyz + dw.y * u.pax1.xyz + dw.z * u.pax2.xyz;\n"
"  float2 pp = float2(u.proj.x + u.proj.z * c.x / c.y, u.proj.y - u.proj.z * c.z / c.y);\n"
"  float2 mv = (c.y > 1e-4 && Y > 0.03) ? (pp - cp) * (u.sizes.zw / u.sizes.xy) : float2(0.0);\n"
"  o.mv = mv;\n"
"  return o;\n"
"}\n";

int std3D_MfxTemporalAvailable(void)
{
    if (!gm_dev) return 0;
    if (@available(macOS 13.0, *)) return [MTLFXTemporalScalerDescriptor supportsDevice:gm_dev] ? 1 : 0;
    return 0;
}

// Before std3D_MfxPrepare each frame: 1 = temporal (the scene is jittered this frame).
void std3D_MfxSetMode(int temporal) { gm_mfxWantTemporal = temporal && std3D_MfxTemporalAvailable(); }

// After std3D_MfxPrepare, before std3D_MfxUpscaleTo: this frame's jitter (render pixels, x right,
// y up), camera (position, world axes in camera space), projection (half width, half height,
// focal length, canvas width, height, far plane), a reset flag (camera cut), and the scene depth.
// f: [0..1] jitter, [2..4] camera, [5..13] axes, [14..16] half w, half h, focal, [17..18] canvas
// w, h, [19] far, [20] reset.
void std3D_MfxSetFrame(const float* f, unsigned int depthBuf)
{
    memcpy(gm_mfxFrame, f, sizeof(gm_mfxFrame));
    gm_mfxSceneDepth = depthBuf;
}

static int gm_MfxMakeTemporal(int inW, int inH, int outW, int outH)
{
    if (@available(macOS 13.0, *)) {
        MTLFXTemporalScalerDescriptor* td = [MTLFXTemporalScalerDescriptor new];
        td.inputWidth = inW;
        td.inputHeight = inH;
        td.outputWidth = outW;
        td.outputHeight = outH;
        td.colorTextureFormat = MTLPixelFormatBGRA8Unorm;
        td.depthTextureFormat = MTLPixelFormatDepth32Float;
        td.motionTextureFormat = MTLPixelFormatRG16Float;
        td.outputTextureFormat = MTLPixelFormatBGRA8Unorm;
        gm_mfxT = [td newTemporalScalerWithDevice:gm_dev];
        if (!gm_mfxT) return 0;
        MTLTextureDescriptor* md = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRG16Float width:inW height:inH mipmapped:NO];
        md.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
        md.storageMode = MTLStorageModePrivate;
        gm_mfxMotion = [gm_dev newTextureWithDescriptor:md];
        MTLTextureDescriptor* dd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float width:inW height:inH mipmapped:NO];
        dd.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
        dd.storageMode = MTLStorageModePrivate;
        gm_mfxDepth = [gm_dev newTextureWithDescriptor:dd];
        if (!gm_mfxMotionPipe) {
            NSError* err = nil;
            id<MTLLibrary> lib = [gm_dev newLibraryWithSource:[NSString stringWithUTF8String:gm_mfxMotionSrc] options:nil error:&err];
            if (!lib) { printf("gfx_metal: MetalFX motion shader: %s\n", err.localizedDescription.UTF8String); return 0; }
            MTLRenderPipelineDescriptor* pd = [MTLRenderPipelineDescriptor new];
            pd.vertexFunction = [lib newFunctionWithName:@"mv_v"];
            pd.fragmentFunction = [lib newFunctionWithName:@"mv_f"];
            pd.colorAttachments[0].pixelFormat = MTLPixelFormatRG16Float;
            pd.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
            gm_mfxMotionPipe = [gm_dev newRenderPipelineStateWithDescriptor:pd error:&err];
            if (!gm_mfxMotionPipe) { printf("gfx_metal: MetalFX motion pipeline: %s\n", err.localizedDescription.UTF8String); return 0; }
            MTLDepthStencilDescriptor* dsd = [MTLDepthStencilDescriptor new];
            dsd.depthCompareFunction = MTLCompareFunctionAlways;
            dsd.depthWriteEnabled = YES;
            gm_mfxMotionDS = [gm_dev newDepthStencilStateWithDescriptor:dsd];
        }
        gm_mfxHavePrev = 0;
        return 1;
    }
    return 0;
}

int std3D_MfxAvailable(void)
{
    if (!gm_dev) return 0;
    if (@available(macOS 13.0, *)) return [MTLFXSpatialScalerDescriptor supportsDevice:gm_dev] ? 1 : 0;
    return 0;
}

unsigned int std3D_MfxPrepare(int inW, int inH, int outW, int outH)
{
    if (!std3D_MfxAvailable() || inW <= 0 || inH <= 0) return 0;
    gm_EnsureWindowTex();
    if (outW != gm_winW || outH != gm_winH) return 0;   // it writes the window target directly
    if ((gm_mfx || gm_mfxT) && gm_mfxIsTemporal == gm_mfxWantTemporal
        && gm_mfxInW == inW && gm_mfxInH == inH && gm_mfxOutW == outW && gm_mfxOutH == outH) return gm_mfxTarget;
    gfx_TargetDelete(gm_mfxTarget);
    gfx_TexDelete(gm_mfxIn);
    gm_mfx = nil;
    gm_mfxT = nil;
    gm_mfxMotion = nil;
    gm_mfxDepth = nil;
    gm_mfxIsTemporal = 0;
    if (gm_mfxWantTemporal && gm_MfxMakeTemporal(inW, inH, outW, outH)) {
        gm_mfxIsTemporal = 1;
        gfxTexDesc td = {GFX_LINEAR, GFX_LINEAR, 0, 0, 0};
        gfxTarget prev = gm_boundTarget;
        gm_mfxIn = gfx_TexCreate2D(inW, inH, GFX_RGBA8_FROM_BGRA, &td, NULL);
        gm_mfxTarget = gfx_TargetCreate();
        gfx_TargetAttachColor(0, gm_mfxIn);
        ((GMTarget*)gm_Obj(gm_mfxTarget)).noFlip = 1;
        gm_boundTarget = prev;
        gm_mfxInW = inW; gm_mfxInH = inH; gm_mfxOutW = outW; gm_mfxOutH = outH;
        printf("gfx_metal: MetalFX temporal upscaler %dx%d -> %dx%d\n", inW, inH, outW, outH);
        return gm_mfxTarget;
    }
    MTLFXSpatialScalerDescriptor* sd = [MTLFXSpatialScalerDescriptor new];
    sd.inputWidth = inW;
    sd.inputHeight = inH;
    sd.outputWidth = outW;
    sd.outputHeight = outH;
    sd.colorTextureFormat = MTLPixelFormatBGRA8Unorm;
    sd.outputTextureFormat = MTLPixelFormatBGRA8Unorm;
    sd.colorProcessingMode = MTLFXSpatialScalerColorProcessingModePerceptual;   // graded, display-ready
    gm_mfx = [sd newSpatialScalerWithDevice:gm_dev];
    if (!gm_mfx) { printf("gfx_metal: MetalFX setup failed\n"); return 0; }
    gfxTexDesc td = {GFX_LINEAR, GFX_LINEAR, 0, 0, 0};
    gfxTarget prev = gm_boundTarget;
    gm_mfxIn = gfx_TexCreate2D(inW, inH, GFX_RGBA8_FROM_BGRA, &td, NULL);
    gm_mfxTarget = gfx_TargetCreate();
    gfx_TargetAttachColor(0, gm_mfxIn);
    ((GMTarget*)gm_Obj(gm_mfxTarget)).noFlip = 1;
    gm_boundTarget = prev;
    gm_mfxInW = inW; gm_mfxInH = inH; gm_mfxOutW = outW; gm_mfxOutH = outH;
    printf("gfx_metal: MetalFX spatial upscaler %dx%d -> %dx%d\n", inW, inH, outW, outH);
    return gm_mfxTarget;
}

static void gm_MfxMotionPass(void)
{
    GMDepth* sd = gm_Obj(gm_mfxSceneDepth);
    if (![sd isKindOfClass:[GMDepth class]] || !sd.tex) return;
    const float* f = gm_mfxFrame;
    // f[5..13]: the world X, Y, Z axes in camera space. Camera -> world: component k of the world
    // vector is dot(world axis k, camera vector); world -> camera: sum of world component k x axis k.
    float P[40] = {0};
    P[0] = f[2]; P[1] = f[3]; P[2] = f[4];
    for (int k = 0; k < 3; k++) { P[4 + k * 4] = f[5 + k * 3]; P[5 + k * 4] = f[6 + k * 3]; P[6 + k * 4] = f[7 + k * 3]; }
    const float* pc = gm_mfxHavePrev ? gm_mfxPrevCam : f + 2;           // first frame: no motion
    const float* pa = gm_mfxHavePrev ? gm_mfxPrevCam + 3 : f + 5;
    P[16] = pc[0]; P[17] = pc[1]; P[18] = pc[2];
    for (int k = 0; k < 3; k++) { P[20 + k * 4] = pa[k * 3]; P[21 + k * 4] = pa[k * 3 + 1]; P[22 + k * 4] = pa[k * 3 + 2]; }
    P[32] = f[14]; P[33] = f[15]; P[34] = f[16]; P[35] = f[19];
    P[36] = f[17]; P[37] = f[18]; P[38] = (float)gm_mfxInW; P[39] = (float)gm_mfxInH;
    gm_EndEncoder();
    MTLRenderPassDescriptor* rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = gm_mfxMotion;
    rp.colorAttachments[0].loadAction = MTLLoadActionDontCare;
    rp.colorAttachments[0].storeAction = MTLStoreActionStore;
    rp.depthAttachment.texture = gm_mfxDepth;
    rp.depthAttachment.loadAction = MTLLoadActionDontCare;
    rp.depthAttachment.storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> e = [gm_CommandBuffer() renderCommandEncoderWithDescriptor:rp];
    [e setRenderPipelineState:gm_mfxMotionPipe];
    [e setDepthStencilState:gm_mfxMotionDS];
    [e setFragmentBytes:P length:sizeof(P) atIndex:0];
    [e setFragmentTexture:sd.tex atIndex:0];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [e endEncoding];
    memcpy(gm_mfxPrevCam, f + 2, 3 * sizeof(float));
    memcpy(gm_mfxPrevCam + 3, f + 5, 9 * sizeof(float));
    gm_mfxHavePrev = 1;
}

// Added (remaster): film grain on the upscaled image (the grade pass adds it when nothing is
// upscaled). Apple GPUs let a fragment shader read the pixel it's drawing over, so it's one cheap
// full-screen draw on the window target. The maths of filmGrain in grade_f.glsl, with a cheaper
// integer hash and without the colour tint (at 25 megapixels the sine hashes cost 1.1 ms).
static float gm_film[4];   // strength, seed, size (pixels)
static id<MTLRenderPipelineState> gm_filmPipe = nil;
static const char* gm_filmSrc =
"#include <metal_stdlib>\n"
"using namespace metal;\n"
"struct VO { float4 pos [[position]]; };\n"
"vertex VO fg_v(uint vid [[vertex_id]]) { float2 p = float2((vid << 1) & 2, vid & 2); VO o; o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0); return o; }\n"
"static float fh(float2 q) { uint2 p = uint2(int2(floor(q)) + 65536); p = p * uint2(1597334673u, 3812015801u);\n"
"  uint n = (p.x ^ p.y) * 1597334673u; return float(n) * (1.0 / 4294967296.0); }   // integer hash: much cheaper than sin\n"
"static float fn(float2 p) { float2 i = floor(p), f = p - i; f = f * f * (3.0 - 2.0 * f);\n"
"  return mix(mix(fh(i), fh(i + float2(1, 0)), f.x), mix(fh(i + float2(0, 1)), fh(i + float2(1, 1)), f.x), f.y); }\n"
"fragment half4 fg_f(VO in [[stage_in]], half4 dst [[color(0)]], constant float4& u [[buffer(0)]]) {\n"
"  float3 c = float3(dst.rgb);\n"
"  float2 p = in.pos.xy / max(u.z, 1.0) + float2(u.y * 37.1, u.y * 11.7);\n"
"  float g = fn(p) + fn(p * 1.93 + 5.2) - 1.0;\n"

"  float l = dot(c, float3(0.2126, 0.7152, 0.0722));\n"
"  float w = mix(0.35, 1.0, clamp(4.0 * l * (1.0 - l), 0.0, 1.0));\n"
"  c += g * u.x * 0.09 * w;\n"
"  return half4(half3(clamp(c, 0.0, 1.0)), dst.a);\n"
"}\n";

void std3D_MfxSetFilm(float strength, float seed, float size) { gm_film[0] = strength; gm_film[1] = seed; gm_film[2] = size; }

static void gm_FilmPass(void)
{
    if (gm_film[0] <= 0.0f || !gm_winTex) return;
    if (!gm_filmPipe) {
        NSError* err = nil;
        id<MTLLibrary> lib = [gm_dev newLibraryWithSource:[NSString stringWithUTF8String:gm_filmSrc] options:nil error:&err];
        if (!lib) { printf("gfx_metal: film grain shader: %s\n", err.localizedDescription.UTF8String); gm_film[0] = 0; return; }
        MTLRenderPipelineDescriptor* pd = [MTLRenderPipelineDescriptor new];
        pd.vertexFunction = [lib newFunctionWithName:@"fg_v"];
        pd.fragmentFunction = [lib newFunctionWithName:@"fg_f"];
        pd.colorAttachments[0].pixelFormat = gm_winTex.pixelFormat;
        gm_filmPipe = [gm_dev newRenderPipelineStateWithDescriptor:pd error:&err];
        if (!gm_filmPipe) { printf("gfx_metal: film grain pipeline: %s\n", err.localizedDescription.UTF8String); gm_film[0] = 0; return; }
    }
    gm_EndEncoder();
    MTLRenderPassDescriptor* rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = gm_winTex;
    rp.colorAttachments[0].loadAction = MTLLoadActionLoad;
    rp.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> e = [gm_CommandBuffer() renderCommandEncoderWithDescriptor:rp];
    [e setRenderPipelineState:gm_filmPipe];
    float u[4] = {gm_film[0], gm_film[1], gm_film[2], 0.0f};
    [e setFragmentBytes:u length:sizeof(u) atIndex:0];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [e endEncoding];
}

int std3D_MfxUpscaleTo(unsigned int dstFbo)
{
    GMTex* in = gm_Obj(gm_mfxIn);
    if (gm_mfxT && dstFbo == 0 && [in isKindOfClass:[GMTex class]] && gm_winTex) {
        gm_MfxMotionPass();
        gm_EndEncoder();
        gm_mfxT.colorTexture = in.tex;
        gm_mfxT.depthTexture = gm_mfxDepth;
        gm_mfxT.motionTexture = gm_mfxMotion;
        gm_mfxT.outputTexture = gm_winTex;
        gm_mfxT.inputContentWidth = gm_mfxInW;
        gm_mfxT.inputContentHeight = gm_mfxInH;
        gm_mfxT.jitterOffsetX = gm_mfxJitterSign * gm_mfxFrame[0];
        gm_mfxT.jitterOffsetY = gm_mfxJitterSign * -gm_mfxFrame[1];   // y up in the renderer, down here
        gm_mfxT.motionVectorScaleX = 1.0f;   // render pixels, current -> previous (checked: x0.5, x2, -1 and 0 all worse)
        gm_mfxT.motionVectorScaleY = 1.0f;
        gm_mfxT.reset = gm_mfxFrame[20] > 0.5f || !gm_mfxHavePrev;
        gm_mfxT.depthReversed = NO;
        [gm_mfxT encodeToCommandBuffer:gm_CommandBuffer()];
        gm_FilmPass();
        return 1;
    }
    if (!gm_mfx || dstFbo != 0 || ![in isKindOfClass:[GMTex class]] || !gm_winTex) return 0;
    gm_EndEncoder();
    gm_mfx.colorTexture = in.tex;
    gm_mfx.outputTexture = gm_winTex;
    gm_mfx.inputContentWidth = gm_mfxInW;
    gm_mfx.inputContentHeight = gm_mfxInH;
    [gm_mfx encodeToCommandBuffer:gm_CommandBuffer()];
    gm_FilmPass();
    return 1;
}
