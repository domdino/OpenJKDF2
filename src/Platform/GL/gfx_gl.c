// Added (remaster): the graphics layer (src/Platform/gfx.h) on OpenGL. These are the exact
// calls std3D.c made itself before the layer existed, so the picture is unchanged.
#include "types.h"
#include "SDL2_helper.h"   // OpenGL headers, as std3D.c gets them
#include "Platform/gfx.h"
#include "Platform/GL/shader_utils.h"
#include <stdlib.h>
#include <string.h>

#ifndef GL_TEXTURE_MAX_ANISOTROPY_EXT
#define GL_TEXTURE_MAX_ANISOTROPY_EXT 0x84FE
#endif

// Internal format, upload format and upload type for each gfxFormat.
static void gfx_GlFormat(gfxFormat f, int uploadHalf, GLint* pInternal, GLenum* pFormat, GLenum* pType)
{
    switch (f) {
    case GFX_R8:              *pInternal = GL_R8;      *pFormat = GL_RED;  *pType = GL_UNSIGNED_BYTE; break;
    case GFX_RGB8:            *pInternal = GL_RGB8;    *pFormat = GL_RGB;  *pType = GL_UNSIGNED_BYTE; break;
    case GFX_RGBA8:           *pInternal = GL_RGBA8;   *pFormat = GL_RGBA; *pType = GL_UNSIGNED_BYTE; break;
    case GFX_RGBA8_FROM_BGRA: *pInternal = GL_RGBA8;   *pFormat = GL_BGRA; *pType = GL_UNSIGNED_BYTE; break;
    case GFX_RGB8_FROM_BGR:   *pInternal = GL_RGB8;    *pFormat = GL_BGR;  *pType = GL_UNSIGNED_BYTE; break;
    case GFX_RGB16F:          *pInternal = GL_RGB16F;  *pFormat = GL_RGB;  *pType = uploadHalf ? GL_HALF_FLOAT : GL_FLOAT; break;
    case GFX_RGBA16F:         *pInternal = GL_RGBA16F; *pFormat = GL_RGBA; *pType = uploadHalf ? GL_HALF_FLOAT : GL_FLOAT; break;
    case GFX_RGB32F:          *pInternal = GL_RGB32F;  *pFormat = GL_RGB;  *pType = GL_FLOAT; break;
    case GFX_RGBA32F:         *pInternal = GL_RGBA32F; *pFormat = GL_RGBA; *pType = GL_FLOAT; break;
    case GFX_RGB565:          *pInternal = GL_RGB8;    *pFormat = GL_RGB;  *pType = GL_UNSIGNED_SHORT_5_6_5; break;
    case GFX_RGB565_REV:      *pInternal = GL_RGB8;    *pFormat = GL_RGB;  *pType = GL_UNSIGNED_SHORT_5_6_5_REV; break;
    case GFX_RGBA5551:        *pInternal = GL_RGBA8;   *pFormat = GL_RGBA; *pType = GL_UNSIGNED_SHORT_5_5_5_1; break;
    case GFX_RGBA1555_REV:    *pInternal = GL_RGBA8;   *pFormat = GL_RGBA; *pType = GL_UNSIGNED_SHORT_1_5_5_5_REV; break;
    default:                  *pInternal = GL_RGBA8;   *pFormat = GL_RGBA; *pType = GL_UNSIGNED_BYTE; break;
    }
}

static GLint gfx_GlFilter(gfxFilter f)
{
    switch (f) {
    case GFX_LINEAR:              return GL_LINEAR;
    case GFX_NEAREST_MIP_NEAREST: return GL_NEAREST_MIPMAP_NEAREST;
    case GFX_LINEAR_MIP_NEAREST:  return GL_LINEAR_MIPMAP_NEAREST;
    case GFX_NEAREST_MIP_LINEAR:  return GL_NEAREST_MIPMAP_LINEAR;
    case GFX_LINEAR_MIP_LINEAR:   return GL_LINEAR_MIPMAP_LINEAR;
    default:                      return GL_NEAREST;
    }
}

static void gfx_GlSampling(GLenum target, const gfxTexDesc* d)
{
    glTexParameteri(target, GL_TEXTURE_MAG_FILTER, gfx_GlFilter(d->magFilter));
    glTexParameteri(target, GL_TEXTURE_MIN_FILTER, gfx_GlFilter(d->minFilter));
    GLint wrap = d->repeat == 1 ? GL_REPEAT : GL_CLAMP_TO_EDGE;
    glTexParameteri(target, GL_TEXTURE_WRAP_S, d->repeat ? GL_REPEAT : GL_CLAMP_TO_EDGE);
    glTexParameteri(target, GL_TEXTURE_WRAP_T, wrap);
    if (target == GL_TEXTURE_3D) glTexParameteri(target, GL_TEXTURE_WRAP_R, wrap);
    if (d->maxLevel != 0) {
        glTexParameteri(target, GL_TEXTURE_BASE_LEVEL, 0);
        glTexParameteri(target, GL_TEXTURE_MAX_LEVEL, d->maxLevel > 0 ? d->maxLevel : 0);
    }
    if (d->anisotropy > 0.0f) glTexParameterf(target, GL_TEXTURE_MAX_ANISOTROPY_EXT, d->anisotropy);
}

gfxTex gfx_TexCreate2D(int w, int h, gfxFormat fmt, const gfxTexDesc* d, const void* data)
{
    static const gfxTexDesc def = {0};
    if (!d) d = &def;
    GLint internal; GLenum format, type;
    gfx_GlFormat(fmt, d->uploadHalf, &internal, &format, &type);
    GLuint t = 0;
    glGenTextures(1, &t);
    glBindTexture(GL_TEXTURE_2D, t);
    glPixelStorei(GL_UNPACK_ROW_LENGTH, 0);   // rows packed tightly, no padding
    glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
    glTexImage2D(GL_TEXTURE_2D, 0, internal, w, h, 0, format, type, data);
    glPixelStorei(GL_UNPACK_ALIGNMENT, 4);    // back to OpenGL's default for raw GL callers
    gfx_GlSampling(GL_TEXTURE_2D, d);
    if (d->genMips) glGenerateMipmap(GL_TEXTURE_2D);
    return t;
}

gfxTex gfx_TexCreate3D(int w, int h, int depth, gfxFormat fmt, const gfxTexDesc* d, const void* data)
{
    static const gfxTexDesc def = {0};
    if (!d) d = &def;
    GLint internal; GLenum format, type;
    gfx_GlFormat(fmt, d->uploadHalf, &internal, &format, &type);
    GLuint t = 0;
    glGenTextures(1, &t);
    glBindTexture(GL_TEXTURE_3D, t);
    glPixelStorei(GL_UNPACK_ROW_LENGTH, 0);
    glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
    glTexImage3D(GL_TEXTURE_3D, 0, internal, w, h, depth, 0, format, type, data);
    glPixelStorei(GL_UNPACK_ALIGNMENT, 4);
    gfx_GlSampling(GL_TEXTURE_3D, d);
    if (d->genMips) glGenerateMipmap(GL_TEXTURE_3D);
    return t;
}

void gfx_TexSetSampling(gfxTex t, const gfxTexDesc* d)
{
    glBindTexture(GL_TEXTURE_2D, t);
    gfx_GlSampling(GL_TEXTURE_2D, d);
}

void gfx_TexUpdate2D(gfxTex t, int x, int y, int w, int h, gfxFormat fmt, const void* data)
{
    GLint internal; GLenum format, type;
    gfx_GlFormat(fmt, 0, &internal, &format, &type);
    glBindTexture(GL_TEXTURE_2D, t);
    glPixelStorei(GL_UNPACK_ROW_LENGTH, 0);
    glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
    glTexSubImage2D(GL_TEXTURE_2D, 0, x, y, w, h, format, type, data);
    glPixelStorei(GL_UNPACK_ALIGNMENT, 4);
}

void gfx_TexUpdate2DRows(gfxTex t, int x, int y, int w, int h, gfxFormat fmt, int rowPixels, const void* data)
{
    GLint internal; GLenum format, type;
    gfx_GlFormat(fmt, 0, &internal, &format, &type);
    glBindTexture(GL_TEXTURE_2D, t);
    glPixelStorei(GL_UNPACK_ROW_LENGTH, rowPixels);
    glTexSubImage2D(GL_TEXTURE_2D, 0, x, y, w, h, format, type, data);
    glPixelStorei(GL_UNPACK_ROW_LENGTH, 0);
}

void gfx_TexGenMips(gfxTex t)
{
    glBindTexture(GL_TEXTURE_2D, t);
    glGenerateMipmap(GL_TEXTURE_2D);
}

void gfx_TexBind(int unit, gfxTex t)
{
    glActiveTexture(GL_TEXTURE0 + unit);
    glBindTexture(GL_TEXTURE_2D, t);
}

void gfx_TexBind3D(int unit, gfxTex t)
{
    glActiveTexture(GL_TEXTURE0 + unit);
    glBindTexture(GL_TEXTURE_3D, t);
}

void gfx_TexUnit(int unit)
{
    glActiveTexture(GL_TEXTURE0 + unit);
}

void gfx_TexBindActive(gfxTex t)
{
    glBindTexture(GL_TEXTURE_2D, t);
}

void gfx_TexBindActive3D(gfxTex t)
{
    glBindTexture(GL_TEXTURE_3D, t);
}

void gfx_TexDelete(gfxTex t)
{
    GLuint id = t;
    if (id) glDeleteTextures(1, &id);
}

void gfx_TexFree(gfxTex* t)
{
    if (t && *t) {
        GLuint id = *t;
        glDeleteTextures(1, &id);
        *t = 0;
    }
}

// ---- slice 2: buffers, vertex attributes, draws ----------------------------------------

static GLenum gfx_GlBufTarget(gfxBufKind k) { return k == GFX_BUF_INDEX ? GL_ELEMENT_ARRAY_BUFFER : GL_ARRAY_BUFFER; }
static GLenum gfx_GlPrim(gfxPrim p) { return p == GFX_LINES ? GL_LINES : GL_TRIANGLES; }

void gfx_VertexArrayInit(void)
{
    GLuint vao = 0;
    glGenVertexArrays(1, &vao);
    glBindVertexArray(vao);
}

gfxBuf gfx_BufCreate(void)
{
    GLuint b = 0;
    glGenBuffers(1, &b);
    return b;
}

void gfx_BufBind(gfxBufKind k, gfxBuf b) { glBindBuffer(gfx_GlBufTarget(k), b); }

void gfx_BufData(gfxBufKind k, size_t bytes, const void* data, gfxBufUsage u)
{
    glBufferData(gfx_GlBufTarget(k), (GLsizeiptr)bytes, data, u == GFX_STATIC ? GL_STATIC_DRAW : GL_STREAM_DRAW);
}

void gfx_BufDelete(gfxBuf b)
{
    GLuint id = b;
    if (id) glDeleteBuffers(1, &id);
}

void gfx_VertexAttrib(int loc, int comps, gfxAttrType t, int norm, int stride, size_t offset)
{
    glVertexAttribPointer(loc, comps, t == GFX_ATTR_UBYTE ? GL_UNSIGNED_BYTE : GL_FLOAT, norm ? GL_TRUE : GL_FALSE,
                          stride, (const GLvoid*)offset);
}

void gfx_AttribEnable(int loc, int on)
{
    if (on) glEnableVertexAttribArray(loc); else glDisableVertexAttribArray(loc);
}

void gfx_AttribConst1f(int loc, float x) { glVertexAttrib1f(loc, x); }
void gfx_AttribConst4f(int loc, float x, float y, float z, float w) { glVertexAttrib4f(loc, x, y, z, w); }

void gfx_DrawIndexed16(gfxPrim p, int count, size_t byteOffset)
{
    glDrawElements(gfx_GlPrim(p), count, GL_UNSIGNED_SHORT, (const GLvoid*)byteOffset);
}

void gfx_DrawArrays(gfxPrim p, int first, int count) { glDrawArrays(gfx_GlPrim(p), first, count); }

// ---- slice 3: shader programs and parameters ---------------------------------------------

gfxProgram gfx_ProgramLoad(const char* pathBase)
{
    char* vpath = (char*)malloc(strlen(pathBase) + 32);
    char* fpath = (char*)malloc(strlen(pathBase) + 32);
    strcpy(vpath, pathBase);
    strcat(vpath, "_v.glsl");
    strcpy(fpath, pathBase);
    strcat(fpath, "_f.glsl");
    GLuint vs = load_shader_file(vpath, GL_VERTEX_SHADER);
    GLuint fs = vs ? load_shader_file(fpath, GL_FRAGMENT_SHADER) : 0;
    free(vpath);
    free(fpath);
    if (!vs || !fs) return 0;
    GLuint p = glCreateProgram();
    glAttachShader(p, vs);
    glAttachShader(p, fs);
    glLinkProgram(p);
    GLint ok = GL_FALSE;
    glGetProgramiv(p, GL_LINK_STATUS, &ok);
    if (!ok) {
        print_log(p);
        return 0;
    }
    return p;
}

void gfx_ProgramUse(gfxProgram p) { glUseProgram(p); }
void gfx_ProgramDelete(gfxProgram p) { glDeleteProgram(p); }
int gfx_UniformLocation(gfxProgram p, const char* name) { return glGetUniformLocation(p, name); }
int gfx_AttribLocation(gfxProgram p, const char* name) { return glGetAttribLocation(p, name); }
void gfx_Uniform1i(int loc, int x) { glUniform1i(loc, x); }
void gfx_Uniform1f(int loc, float x) { glUniform1f(loc, x); }
void gfx_Uniform2f(int loc, float x, float y) { glUniform2f(loc, x, y); }
void gfx_Uniform3f(int loc, float x, float y, float z) { glUniform3f(loc, x, y, z); }
void gfx_Uniform4f(int loc, float x, float y, float z, float w) { glUniform4f(loc, x, y, z, w); }
void gfx_Uniform3fv(int loc, int count, const float* v) { glUniform3fv(loc, count, v); }
void gfx_Uniform4fv(int loc, int count, const float* v) { glUniform4fv(loc, count, v); }
void gfx_UniformMatrix4fv(int loc, int count, int transpose, const float* m) { glUniformMatrix4fv(loc, count, transpose ? GL_TRUE : GL_FALSE, m); }

// ---- slice 4: draw state -----------------------------------------------------------------

static GLenum gfx_GlBlend(gfxBlendFactor f)
{
    switch (f) {
    case GFX_BF_ZERO: return GL_ZERO;
    case GFX_BF_ONE: return GL_ONE;
    case GFX_BF_SRC_ALPHA: return GL_SRC_ALPHA;
    default: return GL_ONE_MINUS_SRC_ALPHA;
    }
}
static GLenum gfx_GlState(gfxState s)
{
    switch (s) {
    case GFX_STATE_BLEND: return GL_BLEND;
    case GFX_STATE_CULL: return GL_CULL_FACE;
    case GFX_STATE_DEPTH_TEST: return GL_DEPTH_TEST;
    default: return GL_SCISSOR_TEST;
    }
}
void gfx_BlendFunc(gfxBlendFactor src, gfxBlendFactor dst) { glBlendFunc(gfx_GlBlend(src), gfx_GlBlend(dst)); }
void gfx_BlendEquationAdd(void) { glBlendEquation(GL_FUNC_ADD); }
void gfx_DepthTest(gfxDepthTest f) { glDepthFunc(f == GFX_DEPTH_ALWAYS ? GL_ALWAYS : GL_LESS); }
void gfx_DepthWrite(int on) { glDepthMask(on ? GL_TRUE : GL_FALSE); }
void gfx_CullFace(gfxCull c) { glCullFace(c == GFX_CULL_BACK ? GL_BACK : GL_FRONT); }
void gfx_Enable(gfxState s, int on) { if (on) glEnable(gfx_GlState(s)); else glDisable(gfx_GlState(s)); }
int gfx_IsEnabled(gfxState s) { return glIsEnabled(gfx_GlState(s)) ? 1 : 0; }
void gfx_Scissor(int x, int y, int w, int h) { glScissor(x, y, w, h); }
void gfx_ClearColor(float r, float g, float b, float a) { glClearColor(r, g, b, a); }
void gfx_Clear(int color, int depth)
{
    GLbitfield m = (color ? GL_COLOR_BUFFER_BIT : 0) | (depth ? GL_DEPTH_BUFFER_BIT : 0);
    if (m) glClear(m);
}

// ---- slice 5: render targets ---------------------------------------------------------------

gfxTarget gfx_TargetCreate(void)
{
    GLuint f = 0;
    glGenFramebuffers(1, &f);
    glBindFramebuffer(GL_FRAMEBUFFER, f);
    return f;
}
void gfx_TargetBind(gfxTarget t) { glBindFramebuffer(GL_FRAMEBUFFER, t); }
void gfx_TargetDelete(gfxTarget t) { GLuint f = t; if (f) glDeleteFramebuffers(1, &f); }
void gfx_TargetAttachColor(int index, gfxTex t) { glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0 + index, GL_TEXTURE_2D, t, 0); }
void gfx_TargetAttachDepth(gfxDepthBuf d) { glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_STENCIL_ATTACHMENT, GL_RENDERBUFFER, d); }
int gfx_TargetComplete(void) { return glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE; }
void gfx_TargetDrawCount(int n)
{
    static const GLenum bufs[8] = {GL_COLOR_ATTACHMENT0, GL_COLOR_ATTACHMENT1, GL_COLOR_ATTACHMENT2, GL_COLOR_ATTACHMENT3,
                                   GL_COLOR_ATTACHMENT4, GL_COLOR_ATTACHMENT5, GL_COLOR_ATTACHMENT6, GL_COLOR_ATTACHMENT7};
    glDrawBuffers(n, bufs);
}
gfxDepthBuf gfx_DepthBufCreate(int w, int h)
{
    GLuint r = 0;
    glGenRenderbuffers(1, &r);
    glBindRenderbuffer(GL_RENDERBUFFER, r);
    glRenderbufferStorage(GL_RENDERBUFFER, GL_DEPTH24_STENCIL8, w, h);
    glBindRenderbuffer(GL_RENDERBUFFER, 0);
    return r;
}
void gfx_DepthBufDelete(gfxDepthBuf d) { GLuint r = d; if (r) glDeleteRenderbuffers(1, &r); }
gfxTarget gfx_TargetCurrent(void) { GLint f = 0; glGetIntegerv(GL_FRAMEBUFFER_BINDING, &f); return (gfxTarget)f; }
void gfx_Viewport(int x, int y, int w, int h) { glViewport(x, y, w, h); }
void gfx_ReadWindowBack(void) { glReadBuffer(GL_BACK); }
void gfx_ReadPixelsRGBAf(int x, int y, int w, int h, float* out) { glReadPixels(x, y, w, h, GL_RGBA, GL_FLOAT, out); }
void gfx_ReadPixelsRGB8(int x, int y, int w, int h, void* out)
{
    glPixelStorei(GL_PACK_ALIGNMENT, 1);
    glReadPixels(x, y, w, h, GL_RGB, GL_UNSIGNED_BYTE, out);
    glPixelStorei(GL_PACK_ALIGNMENT, 4);
}
void gfx_TexGenMipsActive(void) { glGenerateMipmap(GL_TEXTURE_2D); }
float gfx_MaxAnisotropy(void)
{
    GLfloat v = 1.0f;
    while (glGetError() != GL_NO_ERROR) {}
    glGetFloatv(GL_MAX_TEXTURE_MAX_ANISOTROPY_EXT, &v);
    return (glGetError() == GL_NO_ERROR && v > 1.0f) ? v : 1.0f;
}
