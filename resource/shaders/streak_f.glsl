// Added (remaster): anamorphic lens streaks. Bright lights smear into long, thin horizontal streaks,
// the look of widescreen film lenses. Three kinds of pass at quarter resolution:
//   param2 = 0: pick out the brightest light from the glow buffer (tex), above a threshold
//   param2 = 1: smear tex sideways: 9 taps, param1 texels apart, weighted towards the centre
//   param2 = 2: (composite) tint and strength for adding onto the scene: param1 = strength
// Each smear pass reaches 4 times further than the last, so three of them make a long streak that
// fades towards its ends.
uniform sampler2D tex;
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
    if (param2 < 0.5)
    {
        vec3 c = texture(tex, f_uv).rgb;
        float l = max(c.r, max(c.g, c.b));
        float k = smoothstep(0.55, 1.4, l);            // only real light sources streak
        fragColor = vec4(c * k, 1.0);
        return;
    }
    if (param2 < 1.5)
    {
        vec2 ts = 1.0 / vec2(textureSize(tex, 0));
        vec3 acc = vec3(0.0);
        float wsum = 0.0;
        for (int i = -4; i <= 4; i++)
        {
            float w = exp(-float(i * i) / 9.0);
            acc += texture(tex, f_uv + vec2(float(i) * param1 * ts.x, 0.0)).rgb * w;
            wsum += w;
        }
        fragColor = vec4(acc / wsum, 1.0);
        return;
    }
    // Composite: a cool blue, the classic anamorphic streak colour, kept a little of the light's own.
    vec3 c = texture(tex, f_uv).rgb;
    float l = dot(c, vec3(0.2126, 0.7152, 0.0722));
    vec3 tint = mix(vec3(0.35, 0.55, 1.0) * l * 1.6, c, 0.25);
    fragColor = vec4(tint * param1 * 0.5, 1.0);    // r_anamorphic 0.5 = a faint streak (Dom, two playtests: 95% under the first cut)
}
