// Added (remaster): source for the light shafts, at a quarter of the scene's resolution.
// The shaft pass marches 16 steps per pixel per light towards each light; reading these
// small packed values instead of the full-size scene buffers keeps those reads cheap.
//   tex  - glow (emissive) buffer     -> r: its brightness
//   tex2 - depth target                -> b: 1 where the pixel is open sky
//   tex3 - scene colour                -> g: how far its brightness is over the shaft threshold
// Four taps per output pixel, so thin light strips aren't lost.
uniform sampler2D tex;
uniform sampler2D tex2;
uniform sampler2D tex3;
uniform vec2 iResolution;
uniform float param1;
uniform float param2;
uniform float param3;
in vec4 f_color;
in vec2 f_uv;
in vec3 f_coord;
out vec4 fragColor;

void main(void)
{
    vec2 o = 1.0 / vec2(textureSize(tex, 0)); // one source pixel: each bilinear tap averages 2x2 of the 4x4 block
    const vec3 L = vec3(0.2126, 0.7152, 0.0722);
    float glow = 0.0, lum = 0.0, sky = 0.0;
    for (int i = 0; i < 4; i++)
    {
        vec2 uv = f_uv + vec2((i & 1) == 0 ? -o.x : o.x, i < 2 ? -o.y : o.y);
        glow += dot(texture(tex, uv).rgb, L);
        lum += dot(texture(tex3, uv).rgb, L);
        sky += texture(tex2, uv).z < -500.0 ? 1.0 : 0.0;
    }
    fragColor = vec4(glow * 0.25, lum * 0.25, sky * 0.25, 1.0);
}
