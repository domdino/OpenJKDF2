// Added (remaster): MetalFX upscaling for the OpenGL renderer (docs/metal-plan.md, stage 2).
//
// The finished frame (after grading, before the HUD) is drawn by OpenGL at the render size into
// an IOSurface, a GPU image macOS lets OpenGL and Metal share without copying. Metal runs
// Apple's MetalFX spatial upscaler from it into a second, window-sized IOSurface, which OpenGL
// then copies onto the window; the HUD is drawn on top at full resolution as before.
//
// OpenGL sees IOSurfaces only as rectangle textures (GL_TEXTURE_RECTANGLE), which is fine for
// render targets and framebuffer blits, all this needs.

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <MetalFX/MetalFX.h>
#import <IOSurface/IOSurface.h>
#define GL_SILENCE_DEPRECATION
#import <OpenGL/OpenGL.h>
#import <OpenGL/gl3.h>
#import <OpenGL/CGLIOSurface.h>

typedef struct {
    IOSurfaceRef surf;
    id<MTLTexture> mtl;
    GLuint glTex;
    GLuint fbo;
    int w, h;
} MfxImage;

static id<MTLDevice> mfx_dev = nil;
static id<MTLCommandQueue> mfx_queue = nil;
static id<MTLFXSpatialScaler> mfx_scaler = nil;
static MfxImage mfx_inA[2], mfx_outA[2];   // double-buffered: frame N upscales while N-1 is shown
static id<MTLCommandBuffer> mfx_cb[2];
static int mfx_cur = 0, mfx_haveOut = 0;
static int mfx_inW = 0, mfx_inH = 0, mfx_outW = 0, mfx_outH = 0;
static int mfx_state = 0;   // 0 = not tried, 1 = ready, -1 = unavailable

static void mfx_FreeImage(MfxImage* im)
{
    if (im->fbo) glDeleteFramebuffers(1, &im->fbo);
    if (im->glTex) glDeleteTextures(1, &im->glTex);
    im->mtl = nil;
    if (im->surf) CFRelease(im->surf);
    memset(im, 0, sizeof(*im));
}

static int mfx_MakeImage(MfxImage* im, int w, int h, MTLTextureUsage usage)
{
    mfx_FreeImage(im);
    NSDictionary* props = @{
        (id)kIOSurfaceWidth: @(w), (id)kIOSurfaceHeight: @(h),
        (id)kIOSurfaceBytesPerElement: @4, (id)kIOSurfacePixelFormat: @((uint32_t)'BGRA'),
    };
    im->surf = IOSurfaceCreate((__bridge CFDictionaryRef)props);
    if (!im->surf) return 0;
    MTLTextureDescriptor* td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                  width:w height:h mipmapped:NO];
    td.usage = usage | MTLTextureUsageShaderRead;
    td.storageMode = MTLStorageModeShared;
    im->mtl = [mfx_dev newTextureWithDescriptor:td iosurface:im->surf plane:0];
    if (!im->mtl) return 0;

    GLint prevTex = 0, prevFbo = 0;
    glGetIntegerv(GL_TEXTURE_BINDING_RECTANGLE, &prevTex);
    glGetIntegerv(GL_FRAMEBUFFER_BINDING, &prevFbo);
    glGenTextures(1, &im->glTex);
    glBindTexture(GL_TEXTURE_RECTANGLE, im->glTex);
    CGLError err = CGLTexImageIOSurface2D(CGLGetCurrentContext(), GL_TEXTURE_RECTANGLE, GL_RGBA, w, h,
                                          GL_BGRA, GL_UNSIGNED_INT_8_8_8_8_REV, im->surf, 0);
    glTexParameteri(GL_TEXTURE_RECTANGLE, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_RECTANGLE, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    glGenFramebuffers(1, &im->fbo);
    glBindFramebuffer(GL_FRAMEBUFFER, im->fbo);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_RECTANGLE, im->glTex, 0);
    GLenum status = glCheckFramebufferStatus(GL_FRAMEBUFFER);
    glBindFramebuffer(GL_FRAMEBUFFER, prevFbo);
    glBindTexture(GL_TEXTURE_RECTANGLE, prevTex);
    im->w = w;
    im->h = h;
    return err == kCGLNoError && status == GL_FRAMEBUFFER_COMPLETE;
}

// 1 if MetalFX can run here (macOS 13+, a supported GPU).
int std3D_MfxAvailable(void)
{
    if (mfx_state) return mfx_state > 0;
    mfx_state = -1;
    if (@available(macOS 13.0, *)) {
        mfx_dev = MTLCreateSystemDefaultDevice();
        if (mfx_dev && [MTLFXSpatialScalerDescriptor supportsDevice:mfx_dev]) {
            mfx_queue = [mfx_dev newCommandQueue];
            if (mfx_queue) mfx_state = 1;
        }
    }
    printf("metalfx: %s\n", mfx_state > 0 ? "available" : "not available");
    return mfx_state > 0;
}

// Make (or keep) the shared images and the scaler for this render size and window size.
// Returns the OpenGL framebuffer to draw the finished frame into, or 0 on failure.
unsigned int std3D_MfxPrepare(int inW, int inH, int outW, int outH)
{
    if (!std3D_MfxAvailable() || inW <= 0 || inH <= 0 || outW <= 0 || outH <= 0) return 0;
    if (mfx_scaler && mfx_inW == inW && mfx_inH == inH && mfx_outW == outW && mfx_outH == outH)
        return mfx_inA[mfx_cur].fbo;
    for (int i = 0; i < 2; i++) { if (mfx_cb[i]) [mfx_cb[i] waitUntilCompleted]; mfx_cb[i] = nil; }
    mfx_scaler = nil;
    mfx_haveOut = 0;
    MTLFXSpatialScalerDescriptor* sd = [MTLFXSpatialScalerDescriptor new];
    sd.inputWidth = inW;
    sd.inputHeight = inH;
    sd.outputWidth = outW;
    sd.outputHeight = outH;
    sd.colorTextureFormat = MTLPixelFormatBGRA8Unorm;
    sd.outputTextureFormat = MTLPixelFormatBGRA8Unorm;
    sd.colorProcessingMode = MTLFXSpatialScalerColorProcessingModePerceptual;   // graded, display-ready
    id<MTLFXSpatialScaler> sc = [sd newSpatialScalerWithDevice:mfx_dev];
    int ok = sc != nil;
    for (int i = 0; ok && i < 2; i++)
        ok = mfx_MakeImage(&mfx_inA[i], inW, inH, sc.colorTextureUsage) && mfx_MakeImage(&mfx_outA[i], outW, outH, sc.outputTextureUsage);
    if (!ok) {
        printf("metalfx: setup failed for %dx%d -> %dx%d\n", inW, inH, outW, outH);
        for (int i = 0; i < 2; i++) { mfx_FreeImage(&mfx_inA[i]); mfx_FreeImage(&mfx_outA[i]); }
        return 0;
    }
    mfx_scaler = sc;
    mfx_inW = inW; mfx_inH = inH; mfx_outW = outW; mfx_outH = outH;
    printf("metalfx: spatial upscaler %dx%d -> %dx%d\n", inW, inH, outW, outH);
    return mfx_inA[mfx_cur].fbo;
}

// Upscale what OpenGL drew into this frame's input image (on the GPU, not waited for), and copy
// the previous frame's finished upscale onto dstFbo (the window): one frame of latency instead
// of the CPU stalling every frame until the GPU catches up. The very first frame waits.
int std3D_MfxUpscaleTo(unsigned int dstFbo)
{
    if (!mfx_scaler) return 0;
    int cur = mfx_cur, prev = cur ^ 1;
    glFlush();   // OpenGL's writes to the shared input must reach the GPU before Metal reads them
    id<MTLCommandBuffer> cb = [mfx_queue commandBuffer];
    mfx_scaler.colorTexture = mfx_inA[cur].mtl;
    mfx_scaler.outputTexture = mfx_outA[cur].mtl;
    mfx_scaler.inputContentWidth = mfx_inW;
    mfx_scaler.inputContentHeight = mfx_inH;
    [mfx_scaler encodeToCommandBuffer:cb];
    [cb commit];
    mfx_cb[cur] = cb;
    int show = prev;
    if (!mfx_haveOut) { [cb waitUntilCompleted]; show = cur; mfx_haveOut = 1; }
    else if (mfx_cb[prev]) [mfx_cb[prev] waitUntilCompleted];   // nearly always done already
    GLint prevRead = 0, prevDraw = 0;
    glGetIntegerv(GL_READ_FRAMEBUFFER_BINDING, &prevRead);
    glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING, &prevDraw);
    glBindFramebuffer(GL_READ_FRAMEBUFFER, mfx_outA[show].fbo);
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, dstFbo);
    glBlitFramebuffer(0, 0, mfx_outW, mfx_outH, 0, 0, mfx_outW, mfx_outH, GL_COLOR_BUFFER_BIT, GL_NEAREST);
    glBindFramebuffer(GL_READ_FRAMEBUFFER, prevRead);
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, prevDraw);
    mfx_cur = prev;   // next frame draws into the other input (its upscale is finished by then)
    return 1;
}

// Added (remaster): temporal MetalFX is native-Metal only (gfx_metal.m); the OpenGL bridge stays spatial.
int std3D_MfxTemporalAvailable(void) { return 0; }
void std3D_MfxSetMode(int temporal) { (void)temporal; }
void std3D_MfxSetFrame(const float* f, unsigned int depthBuf) { (void)f; (void)depthBuf; }
void std3D_MfxSetFilm(float strength, float seed, float size) { (void)strength; (void)seed; (void)size; }   // grain stays in the grade pass here
