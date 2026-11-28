// Metal port of shaders/menu_v.glsl + menu_f.glsl (graphics layer, docs/metal-stage3-design.md).
// The 8-bit menu buffer through the display palette; index 0 is transparent.
#include <metal_stdlib>
using namespace metal;

struct VIn {
    float3 coord3d [[attribute(0)]];
    float4 v_color [[attribute(1)]];
    float2 v_uv    [[attribute(2)]];
};
struct V2F {
    float4 pos [[position]];
    float4 f_color;
    float2 f_uv;
};
struct U {
    float4x4 mvp;
};

vertex V2F vmain(VIn in [[stage_in]], constant U& u [[buffer(1)]])
{
    V2F o;
    float4 pos = u.mvp * float4(in.coord3d, 1.0);
    pos.w = 1.0 / (1.0 - in.coord3d.z);
    pos.xyz *= pos.w;
    pos.z = (pos.z + pos.w) * 0.5;   // OpenGL depth (-w..w) to Metal (0..w)
    o.pos = pos;
    o.f_color = in.v_color;
    o.f_uv = in.v_uv;
    return o;
}

fragment float4 fmain(V2F in [[stage_in]], constant U& u [[buffer(1)]],
                      texture2d<float> tex [[texture(0)]], sampler texS [[sampler(0)]],
                      texture2d<float> displayPalette [[texture(2)]], sampler displayPaletteS [[sampler(2)]])
{
    float index = tex.sample(texS, in.f_uv).r;
    if (index == 0.0) discard_fragment();
    float4 palvald = displayPalette.sample(displayPaletteS, float2(index, 0.5));
    return float4(palvald.rgb, 1.0) * in.f_color;
}
