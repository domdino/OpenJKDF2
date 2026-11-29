// Added (remaster): final colour grading pass for the 3D scene (HUD is drawn after, ungraded).
//   tex    - composited scene in a half-float buffer, so bloom can go above 1.0
//   lut    - 3D colour lookup table loaded from a .cube file (Resolve, After Effects, etc.)
//   param1 - exposure multiplier
//   param2 - 1.0 = soft highlight roll-off instead of hard clipping, 0.0 = clip
//   param3 - LUT strength, 0.0 = no LUT, 1.0 = full
uniform sampler2D tex;
uniform sampler3D lut;
uniform float lutSize;
uniform vec3 lutDomainMin;
uniform vec3 lutDomainMax;
uniform vec2 iResolution;
uniform float param1;
uniform float param2;
uniform float param3;
uniform vec4 u_film;     // Added (remaster): contrast (0 = none), grain strength (0 = none here), grain seed, grain size (pixels)
in vec4 f_color;
in vec2 f_uv;
in vec3 f_coord;
out vec4 fragColor;

// Below the knee the image is untouched; above it values ease towards 1.0 instead of
// clipping. Continuous slope at the knee, so there's no visible band.
vec3 highlightRollOff(vec3 c)
{
    const float knee = 0.8;
    vec3 over = max(c - knee, 0.0);
    vec3 rolled = knee + (1.0 - knee) * (1.0 - exp(-over / (1.0 - knee)));
    return mix(c, rolled, step(knee, c));
}

// Added (remaster): film grain. Soft value noise in cells about u_film.w pixels across, a new
// pattern per seed (24 a second, like film frames), mostly monochrome with a touch of colour,
// strongest in the midtones. The same maths runs after MetalFX upscaling in gfx_metal.m.
float filmHash(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }
float filmNoise(vec2 p)
{
    vec2 i = floor(p), f = p - i;
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(filmHash(i), filmHash(i + vec2(1.0, 0.0)), f.x), mix(filmHash(i + vec2(0.0, 1.0)), filmHash(i + vec2(1.0, 1.0)), f.x), f.y);
}
vec3 filmGrain(vec3 c, vec2 px, float strength, float seed, float size)
{
    vec2 p = px / max(size, 1.0) + vec2(seed * 37.1, seed * 11.7);
    float g = (filmNoise(p) + filmNoise(p * 1.93 + 5.2) - 1.0);              // -1..1, roughly bell-shaped
    vec3 tint = vec3(filmNoise(p + 31.0), filmNoise(p + 57.0), filmNoise(p + 83.0)) - 0.5;
    float l = dot(c, vec3(0.2126, 0.7152, 0.0722));
    float w = mix(0.35, 1.0, clamp(4.0 * l * (1.0 - l), 0.0, 1.0));         // most in the midtones
    return c + (vec3(g) + tint * 0.25) * strength * 0.09 * w;
}

vec3 applyLut(vec3 c)
{
    vec3 t = clamp((c - lutDomainMin) / (lutDomainMax - lutDomainMin), 0.0, 1.0);
    // Sample at texel centres so 0 and 1 hit the first and last LUT entries exactly.
    vec3 uvw = t * ((lutSize - 1.0) / lutSize) + 0.5 / lutSize;
    return texture(lut, uvw).rgb;
}

void main(void)
{
    vec3 c = texture(tex, f_uv).rgb * param1;

    if (param2 > 0.5)
        c = highlightRollOff(c);
    c = clamp(c, 0.0, 1.0);

    if (param3 > 0.0 && lutSize > 1.0)
        c = mix(c, applyLut(c), clamp(param3, 0.0, 1.0));

    // Added (remaster): a gentle S-curve (deeper shadows, brighter highlights; black and white stay put).
    if (u_film.x > 0.0) c = mix(c, c * c * (3.0 - 2.0 * c), clamp(u_film.x, 0.0, 1.0));
    // Added (remaster): film grain here when nothing after this adds it (see filmGrain).
    if (u_film.y > 0.0) c = filmGrain(c, gl_FragCoord.xy, u_film.y, u_film.z, u_film.w);

    // Tiny dither so smooth gradients in dark scenes don't band after the grade.
    float n = fract(sin(dot(gl_FragCoord.xy, vec2(12.9898, 78.233))) * 43758.5453);
    c += (n - 0.5) / 255.0;

    fragColor = vec4(clamp(c, 0.0, 1.0), 1.0);
}
