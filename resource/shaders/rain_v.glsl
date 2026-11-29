// Added (remaster): rain (std3D_DrawRain, tools/lightbake/rain.py). A field of streaks that repeats
// around the camera: each drop falls through a column about the camera's height and is drawn as a
// thin streak facing the camera, only where nothing solid is above it (the level's shelter map:
// the highest solid surface at each spot), and cut off where it reaches that surface.
in vec3 coord3d;   // the drop's place in its tile (x, y) and its phase (z, 0..1)
in vec2 v_uv;      // this corner: across the streak (x, -1 or 1), along it (y, 0 top, 1 bottom)
in float v_light;  // the drop's rank (0..1: fewer drops in lighter rain), plus 1 for the far layer
uniform vec3 u_cam;          // camera position (world)
uniform vec3 u_axX;          // world axes in camera space
uniform vec3 u_axY;
uniform vec3 u_axZ;
uniform vec4 u_proj;         // half screen width, half screen height, focal length
uniform vec4 u_screen;       // canvas width, height
uniform float u_far;
uniform float u_time;
uniform vec2 u_jitter;       // sub-pixel camera jitter for temporal MetalFX (clip units), else 0
uniform vec4 u_rain;         // how much rain (0..1), near tile size, near column height (world units), brightness
uniform vec4 u_rainFar;      // far layer: tile size, column height; z: 1 = draw splashes instead of streaks
uniform vec4 u_rainRect;     // shelter map origin x, y and 1 / its size x, y
uniform sampler2D rainMap;   // highest solid surface at each spot
out float f_a;
out vec2 f_c;
out float f_depth;    // camera-space depth (world units), for the depth test

void main(void)
{
    const float SPEED = 0.85;           // fall speed, units per second (about 8.5 m/s)
    const float LEN = 0.04;             // streak length (40 cm: the motion blur of a drop)
    const vec2 SLANT = vec2(0.10, 0.04);// wind slant (horizontal per unit of fall)
    // Two layers, like the grass: fine streaks near the camera, a coarser layer further out that
    // fades in as the near one fades out. Each fades at its tile's edge and its column's top and
    // bottom, so the rain has no visible boundary.
    bool isFar = v_light >= 1.0;
    float rank = isFar ? v_light - 1.0 : v_light;
    float T = isFar ? u_rainFar.x : u_rain.y, H = isFar ? u_rainFar.y : u_rain.z;
    vec2 xy = coord3d.xy + T * floor((u_cam.xy - coord3d.xy) / T + 0.5);
    float base = coord3d.z * H - u_time * SPEED;
    float zc = u_cam.z + 0.15 * H;                        // the column: from 0.35 H below the camera to 0.65 H above
    float z = base + H * floor((zc - base) / H + 0.5);
    float colFade = smoothstep(0.0, 0.15, (z - (zc - 0.5 * H)) / H) * (1.0 - smoothstep(0.45, 1.0, (z - (zc - 0.5 * H)) / H));
    float rxy = length(xy - u_cam.xy);
    float layer = isFar ? smoothstep(0.35, 0.55, rxy) * (1.0 - smoothstep(0.42 * T, 0.5 * T, rxy))
                      : 1.0 - smoothstep(0.42 * T, 0.5 * T, rxy);
    vec2 muv = (xy - u_rainRect.xy) * u_rainRect.zw;
    float ground = (muv.x > 0.0 && muv.y > 0.0 && muv.x < 1.0 && muv.y < 1.0) ? textureLod(rainMap, muv, 0.0).r : -100.0;
    // Splashes (a second draw of the near layer): each drop makes a small splash where it lands, for
    // 0.15 s after it reaches the ground (it keeps falling unseen below it until it wraps round),
    // a little burst facing the camera that widens and fades. Near the camera only.
    if (u_rainFar.z > 0.5)
    {
        const float DUR = 0.15;
        float life = (ground - z) / (SPEED * DUR);
        float ks = (rank < u_rain.x && ground > -50.0 && life >= 0.0 && life < 1.0) ? 1.0 : 0.0;
        vec3 rightW = normalize(vec3(u_axX.x, u_axY.x, u_axZ.x));   // the camera's right, in the world
        float sw = mix(0.0025, 0.009, life), sh = mix(0.0015, 0.005, life);
        vec3 sp = vec3(xy, ground + 0.0008) + rightW * (v_uv.x * sw) + vec3(0.0, 0.0, (1.0 - v_uv.y) * sh);
        vec3 sd = sp - u_cam;
        vec3 sc = sd.x * u_axX + sd.y * u_axY + sd.z * u_axZ;
        float sdist = length(sc);
        ks *= 1.0 - smoothstep(0.25, 0.4, sdist);
        if (ks < 0.5) sc = vec3(0.0, -1e3, 0.0);
        f_a = ks * u_rain.w * 1.4 * pow(1.0 - life, 1.5) * smoothstep(0.02, 0.06, sdist);
        f_c = vec2(v_uv.x, v_uv.y + 2.0);   // y past 2 tells the fragment shader it's a splash
        f_depth = sc.y;
        float sf = u_proj.z, sfar = u_far;
        gl_Position = vec4(((2.0 * u_proj.x / u_screen.x - 1.0) * sc.y + 2.0 * sf * sc.x / u_screen.x) * sfar,
                           ((1.0 - 2.0 * u_proj.y / u_screen.y) * sc.y + 2.0 * sf * sc.z / u_screen.y) * sfar,
                           -1.0, sc.y * sfar);
        gl_Position.xy += u_jitter * gl_Position.w;
        return;
    }

    // Streaks stop a few cm above the surface they fall onto: right on it, a roof seen from below
    // (a slab with no thickness) would be at the same depth as the drops' ends and let them through.
    float keep = (rank < u_rain.x && z > ground + 0.012 && layer * colFade > 0.0) ? 1.0 : 0.0;
    float zb = max(z - LEN, ground + 0.008);
    vec3 top = vec3(xy, z);
    vec3 bot = vec3(xy + SLANT * (z - zb), zb);
    vec3 p = mix(top, bot, v_uv.y);
    vec3 d = p - u_cam;
    vec3 c = d.x * u_axX + d.y * u_axY + d.z * u_axZ;          // x right, y depth, z up
    vec3 dirC = (bot - top).x * u_axX + (bot - top).y * u_axY + (bot - top).z * u_axZ;
    vec3 side = cross(dirC, c);
    side = side / max(length(side), 1e-6);
    float dist = length(c);
    float w = max(isFar ? 0.0012 : 0.0006, dist * 0.0016);         // at least about a pixel wide
    c += side * v_uv.x * 0.5 * w * keep;
    if (keep < 0.5) c = d.x * u_axX + d.y * u_axY + d.z * u_axZ - vec3(0.0, 1e3, 0.0);   // behind the camera: dropped
    f_a = keep * u_rain.w * (0.0006 / w + 0.35) * smoothstep(0.02, 0.1, dist) * layer * colFade * (isFar ? 0.7 : 1.0);
    f_c = v_uv;
    f_depth = c.y;
    float f = u_proj.z, far = u_far;
    gl_Position = vec4(((2.0 * u_proj.x / u_screen.x - 1.0) * c.y + 2.0 * f * c.x / u_screen.x) * far,
                       ((1.0 - 2.0 * u_proj.y / u_screen.y) * c.y + 2.0 * f * c.z / u_screen.y) * far,
                       -1.0, c.y * far);
    gl_Position.xy += u_jitter * gl_Position.w;
}
