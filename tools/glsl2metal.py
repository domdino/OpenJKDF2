#!/usr/bin/env python3
"""Translate one of the renderer's GLSL shader pairs to Metal Shading Language.

    python3 tools/glsl2metal.py NAME          resource/shaders/NAME_v.glsl + NAME_f.glsl
                                              -> resource/shaders_metal/NAME.metal

For the Metal graphics layer (src/Platform/Metal/gfx_metal.m, docs/metal-stage3-design.md).
GLSL lets helper functions use uniforms, textures and inputs as globals; Metal doesn't. So each
stage becomes a struct ("context") whose members are those globals and whose member functions
are the GLSL functions; the entry points vmain/fmain fill a context and call its run().

Conventions the layer relies on:
  - one parameter struct U at [[buffer(1)]] in both stages, members named as the GLSL uniforms,
    plus gfx_yflip (1 when drawing into an offscreen target) and gfx_targetH (its height),
    which the layer sets on every draw;
  - vertex inputs [[attribute(N)]] with N from the layer's name table (GM_ATTRIBS below);
  - each GLSL sampler becomes a texture plus a sampler at the same index.
OpenGL conventions kept: offscreen targets are drawn Y-flipped so they're stored bottom-up like
OpenGL's; gl_FragCoord and dFdy are made to match; depth goes from -w..w to 0..w.
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GM_ATTRIBS = ["coord3d", "v_color", "v_uv", "v_light", "v_normal", "v_invz", "v_glow", "v_lmSurf"]
DEFINES = ("#define CAN_BILINEAR_FILTER\n#define HAS_MIPS\n#define HAS_TEXTUREGATHER\n"
           "#define radians(x) ((x) * 0.017453292519943295)\n"
           "#define greaterThan(a, b) ((a) > (b))\n#define lessThan(a, b) ((a) < (b))\n"
           "#define greaterThanEqual(a, b) ((a) >= (b))\n#define lessThanEqual(a, b) ((a) <= (b))\n"
           "#define equal(a, b) ((a) == (b))\n#define notEqual(a, b) ((a) != (b))\n")

TYPES = [(r"\bvec([234])\b", r"float\1"), (r"\bivec([234])\b", r"int\1"), (r"\buvec([234])\b", r"uint\1"),
         (r"\bbvec([234])\b", r"bool\1"), (r"\bmat([234])\b", r"float\1x\1")]


def mtype(t):
    for a, b in TYPES:
        t = re.sub(a, b, t)
    return t


def find_close(s, i):
    """s[i] == '(' -> index of the matching ')'."""
    d = 0
    for k in range(i, len(s)):
        if s[k] == "(":
            d += 1
        elif s[k] == ")":
            d -= 1
            if d == 0:
                return k
    raise ValueError("unbalanced at %d" % i)


def split_args(a):
    out, d, cur = [], 0, ""
    for c in a:
        if c in "([{":
            d += 1
        elif c in ")]}":
            d -= 1
        if c == "," and d == 0:
            out.append(cur.strip())
            cur = ""
        else:
            cur += c
    if cur.strip():
        out.append(cur.strip())
    return out


def rewrite_calls(s, name, fn):
    """Replace every call name(args) (word boundary) with fn(args) (args already rewritten)."""
    out, i = "", 0
    pat = re.compile(r"\b%s\s*\(" % re.escape(name))
    while True:
        m = pat.search(s, i)
        if not m:
            return out + s[i:]
        j = m.end() - 1
        k = find_close(s, j)
        inner = rewrite_calls(s[j + 1:k], name, fn)
        out += s[i:m.start()] + fn(split_args(inner))
        i = k + 1


def strip_comments(s):
    s = re.sub(r"/\*.*?\*/", "", s, flags=re.S)
    return re.sub(r"//[^\n]*", "", s)


def parse(src):
    """Split a GLSL stage into declarations and the remaining body."""
    src = strip_comments(src).replace("#ifdef GL_ARB_texture_gather", "#if 1")
    decl = {"uniforms": [], "textures": [], "ins": [], "outs": []}
    body = []
    for line in src.split("\n"):
        t = line.strip()
        m = re.match(r"^uniform\s+(sampler2D|sampler3D)\s+(\w+)\s*;$", t)
        if m:
            decl["textures"].append((m.group(2), m.group(1) == "sampler3D"))
            continue
        m = re.match(r"^uniform\s+(\w+)\s+(\w+)\s*(\[\s*\w+\s*\])?\s*;$", t)
        if m:
            decl["uniforms"].append((mtype(m.group(1)), m.group(2), (m.group(3) or "").replace(" ", "")))
            continue
        m = re.match(r"^(flat\s+|noperspective\s+)?in\s+(\w+)\s+(\w+)\s*;$", t)
        if m:
            decl["ins"].append(((m.group(1) or "").strip(), mtype(m.group(2)), m.group(3)))
            continue
        m = re.match(r"^(?:layout\s*\(\s*location\s*=\s*(\d+)\s*\)\s*)?(flat\s+|noperspective\s+)?out\s+(\w+)\s+(\w+)\s*;$", t)
        if m:
            decl["outs"].append((m.group(1), (m.group(2) or "").strip(), mtype(m.group(3)), m.group(4)))
            continue
        body.append(line)
    return decl, "\n".join(body)


def translate_body(body, tex3d, samplerFns):
    """GLSL statements/functions -> MSL (types, built-ins, texture calls)."""
    b = mtype(body)
    # top-level and local array constructors: float3[7](...) -> {...}
    while True:
        m = re.search(r"\b(float[234]?|int[234]?)\s*\[\s*\w*\s*\]\s*\(", b)
        if not m:
            break
        j = m.end() - 1
        k = find_close(b, j)
        b = b[:m.start()] + "{" + b[j + 1:k] + "}" + b[k + 1:]
    b = re.sub(r"\bdiscard\s*;", "discard_fragment();", b)
    b = re.sub(r"\binversesqrt\b", "rsqrt", b)
    b = re.sub(r"\bdFdx\b", "dfdx", b)
    b = re.sub(r"\bdFdy\s*\(", "GFX_DFDY(", b)
    # out/inout parameters -> references; samplers as parameters -> texture + sampler
    b = re.sub(r"\b(?:out|inout)\s+(\w+)\s+(\w+)(?=\s*[,)])", r"thread \1& \2", b)
    b = re.sub(r"\bsampler2D\s+(\w+)(?=\s*[,)])", r"texture2d<float> \1, sampler \1S", b)
    b = re.sub(r"\bsampler3D\s+(\w+)(?=\s*[,)])", r"texture3d<float> \1, sampler \1S", b)
    is3 = lambda n: n in tex3d
    b = rewrite_calls(b, "atan", lambda a: ("atan2(%s, %s)" % (a[0], a[1])) if len(a) == 2 else "atan(%s)" % a[0])
    b = rewrite_calls(b, "texture", lambda a: "%s.sample(%sS, %s%s)" % (a[0], a[0], a[1], (", bias(%s)" % a[2]) if len(a) > 2 else ""))
    b = rewrite_calls(b, "textureLod", lambda a: "%s.sample(%sS, %s, level(%s))" % (a[0], a[0], a[1], a[2]))
    b = rewrite_calls(b, "textureGrad", lambda a: "%s.sample(%sS, %s, %s(%s, %s))" % (a[0], a[0], a[1], "gradient3d" if is3(a[0]) else "gradient2d", a[2], a[3]))
    b = rewrite_calls(b, "textureGather", lambda a: "%s.gather(%sS, %s)" % (a[0], a[0], a[1]))
    b = rewrite_calls(b, "textureSize", lambda a: ("int3(%s.get_width(%s), %s.get_height(%s), %s.get_depth(%s))" % ((a[0], a[1]) * 3)) if is3(a[0])
                      else "int2(%s.get_width(%s), %s.get_height(%s))" % (a[0], a[1], a[0], a[1]))
    b = rewrite_calls(b, "texelFetch", lambda a: "%s.read(%s(%s), %s)" % (a[0], "uint3" if is3(a[0]) else "uint2", a[1], a[2]))
    # calls to functions that take a sampler: pass its sampler too
    for fn, positions in samplerFns.items():
        def fix(a, positions=positions, fn=fn):
            # a definition (typed parameters), not a call: leave it
            if any(re.match(r"^(texture[23]d<float>|float[234]?|int[234]?|sampler|thread)\b", x) for x in a):
                return "%s(%s)" % (fn, ", ".join(a))
            out = []
            for i, x in enumerate(a):
                out.append(x)
                if i in positions:
                    out.append(x + "S")
            return "%s(%s)" % (fn, ", ".join(out))
        b = rewrite_calls(b, fn, fix)
    b = re.sub(r"\bvoid\s+main\s*\(\s*(void)?\s*\)", "void run()", b)
    return b


def sampler_functions(body):
    out = {}
    for m in re.finditer(r"\b\w+\s+(\w+)\s*\(([^)]*)\)\s*\{", body):
        params = [p.strip() for p in m.group(2).split(",")]
        pos = [i for i, p in enumerate(params) if re.match(r"sampler[23]D\b", p)]
        if pos:
            out[m.group(1)] = pos
    return out


def hoist_consts(body):
    """Top-level `const T NAME[...] = ...;` -> program scope (constant address space).
    Top-level function prototypes are dropped (inside the context struct they'd be redeclarations)."""
    out, consts, depth = [], [], 0
    for line in body.split("\n"):
        t = line.strip()
        if depth == 0 and re.match(r"^\w+\s+\w+\s*\([^;{}]*\)\s*;$", t) and not t.startswith("return"):
            continue
        if depth == 0 and t.startswith("const ") and t.endswith(";"):
            consts.append("constant " + t[len("const "):])
        else:
            out.append(line)
        depth += line.count("{") - line.count("}")
    return "\n".join(out), consts


def main():
    name = sys.argv[1]
    vsrc = open(os.path.join(ROOT, "resource", "shaders", name + "_v.glsl")).read()
    fsrc = open(os.path.join(ROOT, "resource", "shaders", name + "_f.glsl")).read()
    vd, vbody = parse(vsrc)
    fd, fbody = parse(fsrc)
    vbody, vconsts = hoist_consts(vbody)
    fbody, fconsts = hoist_consts(fbody)
    tex3d = {n for n, is3 in fd["textures"] + vd["textures"] if is3}
    vbody = translate_body(vbody, tex3d, sampler_functions(vbody))
    fbody = translate_body(fbody, tex3d, sampler_functions(fbody))
    consts, seen = [], set()
    for c in vconsts + fconsts:
        c = translate_body(c, tex3d, {})
        key = re.findall(r"\b(\w+)\s*\[", c)[:1] or [c]
        if key[0] not in seen:
            seen.add(key[0])
            consts.append(c)

    uniforms, seenU = [], set()
    for t, n, arr in vd["uniforms"] + fd["uniforms"]:
        if n not in seenU:
            seenU.add(n)
            uniforms.append((t, n, arr))
    uniforms += [("float", "gfx_yflip", ""), ("float", "gfx_targetH", "")]
    textures, seenT = [], set()
    for n, is3 in fd["textures"] + vd["textures"]:   # vertex-only textures after the fragment's
        if n not in seenT:
            seenT.add(n)
            textures.append((n, is3))
    vtex = [(i, n, is3) for i, (n, is3) in enumerate(textures) if n in {m for m, _ in vd["textures"]}]

    L = ["// Generated by tools/glsl2metal.py from shaders/%s_v.glsl + %s_f.glsl. Do not edit;" % (name, name),
         "// change the GLSL and regenerate.",
         "#include <metal_stdlib>", "using namespace metal;", ""]
    L += [DEFINES]
    L += consts
    L.append("struct U {")
    L += ["    %s %s%s;" % (t, n, a) for t, n, a in uniforms]
    L.append("};")
    # vertex inputs
    L.append("struct VIn {")
    for q, t, n in vd["ins"]:
        L.append("    %s %s [[attribute(%d)]];" % (t, n, GM_ATTRIBS.index(n)))
    L.append("};")
    # varyings: vertex outs (fragment ins must match by name)
    vary = [(q, t, n) for _, q, t, n in vd["outs"]]
    qual = {"flat": " [[flat]]", "noperspective": " [[center_no_perspective]]", "": ""}
    L.append("struct V2F {")
    L.append("    float4 gl_Position [[position]];")
    L += ["    %s %s%s;" % (t, n, qual[q]) for q, t, n in vary]
    L.append("};")
    L.append("struct FOut {")
    for loc, q, t, n in fd["outs"]:
        L.append("    %s %s [[color(%s)]];" % (t, n, loc or 0))
    L.append("};")
    L.append("")
    macros_on = ["#define %s (gfxU->%s)" % (n, n) for t, n, a in uniforms] + ["#define GFX_DFDY(x) (gfx_yflip > 0.5 ? dfdy(x) : -dfdy(x))"]
    macros_off = ["#undef %s" % n for t, n, a in uniforms] + ["#undef GFX_DFDY"]
    L += macros_on
    # vertex context
    L.append("struct VCtx {")
    L.append("    constant U* gfxU;")
    for i, n, is3 in vtex:
        L.append("    %s %s;" % ("texture3d<float>" if is3 else "texture2d<float>", n))
        L.append("    sampler %sS;" % n)
    L += ["    %s %s;" % (t, n) for q, t, n in vd["ins"]]
    L += ["    %s %s;" % (t, n) for q, t, n in vary]
    L.append("    float4 gl_Position;")
    L.append(vbody)
    L.append("};")
    L += macros_off
    vparams = ["VIn in [[stage_in]]", "constant U& u [[buffer(1)]]"]
    for i, n, is3 in vtex:
        vparams.append("%s %s [[texture(%d)]]" % ("texture3d<float>" if is3 else "texture2d<float>", n, i))
        vparams.append("sampler %sS [[sampler(%d)]]" % (n, i))
    L.append("vertex V2F vmain(%s)" % ",\n                 ".join(vparams))
    L.append("{")
    L.append("    VCtx c;")
    L.append("    c.gfxU = &u;")
    for i, n, is3 in vtex:
        L.append("    c.%s = %s;" % (n, n))
        L.append("    c.%sS = %sS;" % (n, n))
    L += ["    c.%s = in.%s;" % (n, n) for q, t, n in vd["ins"]]
    L += ["    c.%s = %s(0);" % (n, t) for q, t, n in vary]
    L.append("    c.run();")
    L.append("    V2F o;")
    L.append("    float4 p = c.gl_Position;")
    L.append("    p.z = (p.z + p.w) * 0.5;               // OpenGL depth -w..w -> Metal 0..w")
    L.append("    if (u.gfx_yflip > 0.5) p.y = -p.y;     // offscreen targets stored bottom-up, as OpenGL's")
    L.append("    o.gl_Position = p;")
    L += ["    o.%s = c.%s;" % (n, n) for q, t, n in vary]
    L.append("    return o;")
    L.append("}")
    L.append("")
    # fragment context
    L += macros_on
    L.append("struct FCtx {")
    L.append("    constant U* gfxU;")
    for n, is3 in textures:
        L.append("    %s %s;" % ("texture3d<float>" if is3 else "texture2d<float>", n))
        L.append("    sampler %sS;" % n)
    L += ["    %s %s;" % (t, n) for q, t, n in fd["ins"]]
    L += ["    %s %s;" % (t, n) for loc, q, t, n in fd["outs"]]
    L.append("    float4 gl_FragCoord;")
    L.append(fbody)
    L.append("};")
    L += macros_off
    params = ["V2F in [[stage_in]]", "constant U& u [[buffer(1)]]"]
    for i, (n, is3) in enumerate(textures):
        params.append("%s %s [[texture(%d)]]" % ("texture3d<float>" if is3 else "texture2d<float>", n, i))
        params.append("sampler %sS [[sampler(%d)]]" % (n, i))
    L.append("fragment FOut fmain(%s)" % (",\n                   ".join(params)))
    L.append("{")
    L.append("    FCtx c;")
    L.append("    c.gfxU = &u;")
    for n, is3 in textures:
        L.append("    c.%s = %s;" % (n, n))
        L.append("    c.%sS = %sS;" % (n, n))
    names = {n for q, t, n in vary}
    for q, t, n in fd["ins"]:
        L.append("    c.%s = %s;" % (n, ("in." + n) if n in names else "%s(0)" % t))
    L += ["    c.%s = %s(0);" % (n, t) for loc, q, t, n in fd["outs"]]
    L.append("    float4 fc = in.gl_Position;   // Metal: x, y from the top-left, z, 1/w")
    L.append("    c.gl_FragCoord = float4(fc.x, u.gfx_yflip > 0.5 ? fc.y : u.gfx_targetH - fc.y, fc.z, fc.w);")
    L.append("    c.run();")
    L.append("    FOut o;")
    L += ["    o.%s = c.%s;" % (n, n) for loc, q, t, n in fd["outs"]]
    L.append("    return o;")
    L.append("}")
    out = os.path.join(ROOT, "resource", "shaders_metal", name + ".metal")
    open(out, "w").write("\n".join(L) + "\n")
    print("wrote", os.path.relpath(out, ROOT))


if __name__ == "__main__":
    main()
