// Added (remaster): rain streaks (rain_v.glsl): a soft, see-through line, brightest in the middle.
// Depth is tested here rather than with the depth buffer: the sky is a real ceiling face a few metres
// up, which would hide every drop above it. The scene's reflection buffer holds each pixel's
// camera-space depth in world units (z, signed by whether it reflects) and 0 on the sky, so rain
// shows against the sky and still stops behind solid things.
uniform vec3 u_rainCol;
uniform sampler2D sceneDepth;
uniform vec4 u_posTest;      // 1 / target width, 1 / height, 1 = test against sceneDepth (else the depth buffer did)
in float f_a;
in vec2 f_c;
in float f_depth;
layout(location = 0) out vec4 fragColor;

void main(void)
{
    if (u_posTest.z > 0.5)
    {
        float sd = abs(texture(sceneDepth, gl_FragCoord.xy * u_posTest.xy).z);
        if (sd > 1e-4 && f_depth > sd * 1.004 + 0.001) discard;
    }
    if (f_c.y > 1.5)   // a splash: a soft burst, brightest at its base
    {
        float y = f_c.y - 2.0;   // 0 top, 1 base
        float a = (1.0 - f_c.x * f_c.x) * y * y;
        fragColor = vec4(u_rainCol * 1.15, clamp(f_a * a, 0.0, 1.0));
        return;
    }
    float across = 1.0 - abs(f_c.x);
    float along = smoothstep(0.0, 0.35, f_c.y) * (1.0 - smoothstep(0.75, 1.0, f_c.y));
    fragColor = vec4(u_rainCol, clamp(f_a * across * along, 0.0, 1.0));
}
