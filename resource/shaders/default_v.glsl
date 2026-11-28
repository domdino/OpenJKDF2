in vec3 coord3d;
in vec4 v_color;
in float v_light;
in vec2 v_uv;
in float v_invz; // Added (remaster): 1/(32*view depth), for per-pixel lighting
in float v_lmSurf; // Added (remaster): light map world surface + 1 (0 = none)
in float v_glow; // Added (remaster): light-probe overbright on models, added on top as glow
uniform mat4 mvp;
// Added (remaster): terrain skin (tools/lightbake/terrain_skin.py). Its vertices are world
// positions; project them here exactly as the engine projects level faces (rdCamera_PerspProject,
// then rdCache's depth and the mvp above), so they sit in the same depth buffer.
uniform int u_worldSpace;
uniform vec3 u_skinCam;      // camera position in world space
uniform float u_skinFar;     // far plane
uniform vec3 u_skyWX;        // world axes in camera space
uniform vec3 u_skyWY;
uniform vec3 u_skyWZ;
uniform vec4 u_pplProj;      // half screen width, half screen height, focal length
uniform vec4 u_pplScreen;    // canvas width, height (pixels the projection works in)
uniform int u_surfFx;        // Added (remaster): procedural surface, 1 = water (lifted by the swell)
uniform float u_time;
out vec4 f_color;
out float f_light;
out vec2 f_uv;
out vec3 f_coord;
noperspective out float f_invz; // 1/depth is linear in screen space, so no perspective correction
flat out float f_lmSurf;
out vec3 f_rockN; // Added (remaster): crease rubble's smooth normal, camera space
out float f_glow;

// Added (remaster): procedural water's swell, the long waves that lift the water mesh (vertex
// shader) and tilt its normals (fragment shader); the two copies must match. p in world units
// (1 unit is about 10 m). x = direction (degrees), y = wavelength, z = height.
const vec3 SWELL[3] = vec3[3](vec3(30.0, 0.6, 0.006), vec3(-50.0, 0.38, 0.004), vec3(110.0, 0.23, 0.0025));
float waterSwell(vec2 p, float t, out vec2 slope)
{
    float h = 0.0;
    slope = vec2(0.0);
    for (int i = 0; i < 3; i++)
    {
        float a = radians(SWELL[i].x);
        vec2 d = vec2(cos(a), sin(a));
        float k = 6.2831853 / SWELL[i].y;
        float ph = dot(d, p) * k - t * sqrt(0.98 * k) * 0.7 + float(i) * 2.3;
        h += SWELL[i].z * sin(ph);
        slope += d * (SWELL[i].z * k * cos(ph));
    }
    return h;
}

void main(void)
{
    if (u_worldSpace != 0) {
        vec3 wp = coord3d;
        // Water meshes carry how far each corner is from the bank in u (0 at the edge, 1 in open water).
        if (u_worldSpace == 1 && u_surfFx == 1) { vec2 sl; wp.z += waterSwell(wp.xy, u_time, sl) * v_uv.x; }
        vec3 d = wp - u_skinCam;
        vec3 c = d.x * u_skyWX + d.y * u_skyWY + d.z * u_skyWZ;   // x right, y depth, z up
        // Clip space, written so it stays linear in the camera-space point (GL clips the
        // triangles that cross the near plane): x and y are the engine's pixel projection
        // (half size + X f / Y) taken to -1..1 and times w; w = Y far as the level's own; depth
        // -1/w is the level's 1 - 1/(Y far), less 1.
        float f = u_pplProj.z, far = u_skinFar;
        gl_Position = vec4(((2.0 * u_pplProj.x / u_pplScreen.x - 1.0) * c.y + 2.0 * f * c.x / u_pplScreen.x) * far,
                           ((1.0 - 2.0 * u_pplProj.y / u_pplScreen.y) * c.y + 2.0 * f * c.z / u_pplScreen.y) * far,
                           -1.0, c.y * far);
        f_coord = vec3(0.0);
        f_invz = 0.0;   // the fragment shader takes it from gl_FragCoord.w instead
    } else {
        vec4 pos = mvp * vec4(coord3d, 1.0);
        pos.w = 1.0/(1.0-coord3d.z);
        pos.xyz *= pos.w;
        gl_Position = pos;
        f_coord = coord3d;
        f_invz = v_invz;
    }
    f_color = (u_worldSpace == 2) ? vec4(v_color.rgb, 1.0) : v_color.bgra; // rubble: baked light, as is
    f_uv = v_uv;
    f_light = v_light;
    f_lmSurf = v_lmSurf;
    f_glow = v_glow;
    f_rockN = vec3(0.0);
    if (u_worldSpace == 2) {   // rubble: v_invz, v_glow, v_lmSurf carry its world normal
        f_rockN = v_invz * u_skyWX + v_glow * u_skyWY + v_lmSurf * u_skyWZ;
        f_lmSurf = 0.0;
        f_glow = 0.0;
    }
}
