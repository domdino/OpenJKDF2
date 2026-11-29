// Added (remaster): bloom's composite in one pass. It used to be five full-screen passes (the glow
// buffer, then each blur level), each blended with (SRC_ALPHA, SRC_ALPHA): d = c*a + d*a. Chained,
// that is d0 * (a0 a1 a2 a3 a4) + the sum of c_i a_i times the alphas of the layers after it, so
// this pass outputs that sum with the product as alpha, blended with (ONE, SRC_ALPHA): the same
// picture with one read and write of the screen instead of five.
//   tex .. tex5 - glow buffer, blur 1 .. 4      param3 - gamma
uniform sampler2D tex;
uniform sampler2D tex2;
uniform sampler2D tex3;
uniform sampler2D tex4;
uniform sampler2D tex5;
uniform vec2 iResolution;
uniform float param1;
uniform float param2;
uniform float param3;
in vec4 f_color;
in vec2 f_uv;
in vec3 f_coord;
out vec4 fragColor;

vec4 layer(vec4 t, float w)
{
    vec3 c = clamp(pow(clamp(t.rgb * f_color.rgb * w, 0.0, 1e4), vec3(1.0 / param3)), 0.0, 1.0);
    return vec4(c, clamp(t.a * f_color.a, 0.0, 1.0));
}

void main(void)
{
    vec4 l0 = layer(texture(tex, f_uv), 1.5);
    vec4 l1 = layer(texture(tex2, f_uv), 1.5);
    vec4 l2 = layer(texture(tex3, f_uv), 1.0);
    vec4 l3 = layer(texture(tex4, f_uv), 1.0);
    vec4 l4 = layer(texture(tex5, f_uv), 0.8);
    vec3 s = l0.rgb * l0.a;
    s = s * l1.a + l1.rgb * l1.a;
    s = s * l2.a + l2.rgb * l2.a;
    s = s * l3.a + l3.rgb * l3.a;
    s = s * l4.a + l4.rgb * l4.a;
    fragColor = vec4(s, l0.a * l1.a * l2.a * l3.a * l4.a);
}
