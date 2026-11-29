// Added (remaster): volumetric fog, back up to full resolution. The fog is marched at half width
// and height (fog_f.glsl, a quarter of the pixels: the air is soft) and this pass scales it up,
// weighting the four nearest half-resolution samples by how close their depth is to this pixel's,
// so fog doesn't bleed across the edges of walls and characters. Output as the fog pass's was:
// in-scattered light (rgb) and transmittance (a), blended with ONE, SRC_ALPHA.
//   tex  - the fog at half resolution
//   tex2 - the scene's depth target (z = camera-space depth, a = 1 where drawn)
uniform sampler2D tex;
uniform sampler2D tex2;
uniform vec2 iResolution;
uniform float param1;
uniform float param2;
uniform float param3;
in vec4 f_color;
in vec2 f_uv;
in vec3 f_coord;
out vec4 fragColor;

float sceneDepth(vec2 uv)
{
    vec4 d = texture(tex2, uv);
    return (d.a > 0.5 && d.z > 0.0 && d.z < 500.0) ? d.z : 500.0;   // sky and void: far, as the march treats them
}

void main(void)
{
    vec2 hs = vec2(textureSize(tex, 0));
    vec2 p = f_uv * hs - 0.5;
    vec2 b = floor(p);
    vec2 fr = p - b;
    float dc = sceneDepth(f_uv);
    vec4 acc = vec4(0.0);
    float wsum = 0.0;
    for (int j = 0; j < 2; j++)
    for (int i = 0; i < 2; i++)
    {
        vec2 uv = (b + vec2(float(i), float(j)) + 0.5) / hs;
        float bw = (i == 0 ? 1.0 - fr.x : fr.x) * (j == 0 ? 1.0 - fr.y : fr.y);
        float dl = sceneDepth(uv);
        float w = bw / (1e-3 + 20.0 * abs(dl - dc) / max(dc, 1e-3));
        acc += texture(tex, uv) * w;
        wsum += w;
    }
    fragColor = wsum > 1e-6 ? acc / wsum : texture(tex, f_uv);
}
