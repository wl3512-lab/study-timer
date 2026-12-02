// The glass orb, ported line for line from the approved WebGL mockups
// (.superpowers/brainstorm/.../menubar-v3.html, orb-states-v3.html), plus:
// 2×2 supersampling (AA), ambient occlusion where buds meet the body,
// more raymarch steps, and a premultiplied-alpha output.
let orbShaderSource = #"""
#include <metal_stdlib>
using namespace metal;

struct OrbU {
    float2 R; float T, S, B, BR, A, DIM, ZM, AA;
    float4 C0, C1, C2, C3, BG0, BG1;
};

struct VOut { float4 pos [[position]]; };

vertex VOut orbVertex(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2);
    VOut o; o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
    return o;
}

static float smin(float a, float b, float k) {
    float h = clamp(0.5 + 0.5 * (b - a) / k, 0.0, 1.0);
    return mix(b, a, h) - k * h * (1.0 - h);
}
static float pulse(float t, float per, float ph) {
    float x = fract(t / per + ph); float s = 0.5 - 0.5 * cos(6.2831 * x);
    return s * s * (3.0 - 2.0 * s);
}
static float pw(float x, float e) { return x > 0.0 ? pow(x, e) : 0.0; }

static float mapOrb(float3 p, constant OrbU& u) {
    float t = u.T;
    float w = (1.0 - 0.85 * u.B) * 0.045 * sin(3.1 * p.x + t * 0.9) * sin(2.7 * p.y + t * 0.7) * sin(2.9 * p.z + t * 0.8);
    float d = length(p) - (mix(0.62, 0.50, u.B) + 0.13 * u.BR) + w;
    float3 dirs[4] = { normalize(float3(0.9, 0.55, 0.2)), normalize(float3(-0.85, -0.6, 0.3)),
                       normalize(float3(-0.4, 0.95, -0.2)), normalize(float3(0.6, -0.8, -0.3)) };
    float rad[4] = { 0.2, 0.16, 0.13, 0.18 };
    for (int i = 0; i < 4; i++) {
        float o = pulse(t, 11.0 + float(i) * 1.7, float(i) * 0.27) * (1.0 - u.B);
        d = smin(d, length(p - dirs[i] * (0.35 + 0.62 * o)) - rad[i] * (1.0 - u.B), 0.28);
    }
    float3 q = normalize(p);
    float sp = sin(6.0 * q.x + t * 1.6) * sin(5.5 * q.y - t * 1.9) * sin(6.5 * q.z + t * 1.3);
    float sp2 = sin(4.0 * q.y + t * 1.1) * sin(4.5 * q.z - t * 1.4);
    d = smin(d, d - u.A * 0.24 * pw(sp, 1.5) - u.A * 0.06 * max(sp2, 0.0), 0.06);
    return d;
}

static float3 nrm(float3 p, constant OrbU& u) {
    float2 e = float2(0.002, 0.0);
    return normalize(float3(mapOrb(p + e.xyy, u) - mapOrb(p - e.xyy, u),
                            mapOrb(p + e.yxy, u) - mapOrb(p - e.yxy, u),
                            mapOrb(p + e.yyx, u) - mapOrb(p - e.yyx, u)));
}

static float3 pal(float h, constant OrbU& u) {
    h = fract(h) * 4.0;
    if (h < 1.0) return mix(u.C0.rgb, u.C1.rgb, smoothstep(0.0, 1.0, h));
    if (h < 2.0) return mix(u.C1.rgb, u.C2.rgb, smoothstep(1.0, 2.0, h));
    if (h < 3.0) return mix(u.C2.rgb, u.C3.rgb, smoothstep(2.0, 3.0, h));
    return mix(u.C3.rgb, u.C0.rgb, smoothstep(3.0, 4.0, h));
}

static float3 bg(float2 q, constant OrbU& u) {
    return mix(u.BG0.rgb, u.BG1.rgb, clamp(0.5 - q.y * 0.35 + q.x * 0.1, 0.0, 1.0));
}

static float ao(float3 p, float3 n, constant OrbU& u) {
    float occ = 0.0, sca = 1.0;
    for (int i = 0; i < 5; i++) {
        float h = 0.02 + 0.06 * float(i);
        occ += (h - mapOrb(p + h * n, u)) * sca; sca *= 0.85;
    }
    return clamp(1.0 - 2.0 * occ, 0.0, 1.0);
}

static float4 shade(float2 uv, constant OrbU& u) {
    float3 ro = float3(0.0, 0.0, 3.2), rd = normalize(float3(uv, -2.6));
    float t = 0.0, md = 1e9; bool hit = false;
    for (int i = 0; i < 160; i++) {
        float3 p = ro + rd * t; float d = mapOrb(p, u); md = min(md, d);
        if (d < 0.0007) { hit = true; break; }
        t += d * (1.0 - 0.45 * u.A);
        if (t > 6.0) break;
    }
    if (!hit) {                                  // soft look: a faint colored halo
        float halo = u.S * 0.35 * exp(-md * 14.0);
        return float4(mix(u.C1.rgb, u.C0.rgb, 0.5), halo * (1.0 - u.DIM * 0.45));
    }
    float3 p = ro + rd * t, n = nrm(p, u), v = -rd;
    float nv = max(dot(n, v), 0.0);
    float fr = pow(1.0 - nv, 2.4);
    float h = dot(n, normalize(float3(0.4, 0.8, 0.3))) * 0.3 + p.y * 0.12 + u.T * 0.01;
    float3 L = normalize(float3(-0.5, 0.7, 0.6));
    float rl = max(dot(reflect(-L, n), v), 0.0);

    // glass: refraction of the panel behind, tinted, rainbow thin-film rim
    float3 refr = bg(uv + n.xy * 0.35, u);
    float3 tint = pal(h + 0.15, u);
    float3 film = pal(h + fr * 1.6, u);
    float3 glass = refr * mix(float3(1.0), tint, 0.45) + film * fr * 0.9;
    glass += pow(rl, 120.0) * 1.2 + pow(rl, 14.0) * 0.10;
    glass += float3(1.0) * pow(fr, 5.0) * 0.55;
    float ga = clamp(0.30 + 0.85 * fr + pow(rl, 120.0), 0.0, 1.0);

    // soft: milky, diffused
    float3 milk = mix(float3(1.0), pal(h + fr * 0.6, u), 0.42 + 0.35 * fr) * (0.86 + 0.14 * dot(n, L));
    milk += pow(rl, 10.0) * 0.18;

    float3 col = mix(glass, milk, u.S);
    float a = mix(ga, 0.94, u.S);
    col *= mix(0.72, 1.0, ao(p, n, u));          // soft shading where buds meet the body
    col = mix(col, pal(h + fr * 0.8, u) * (0.75 + 0.5 * fr), u.A * 0.75);
    a = mix(a, max(a, 0.9), u.A);
    col = mix(col, float3(dot(col, float3(0.33))), u.DIM * 0.6);
    a *= 1.0 - u.DIM * 0.45;
    return float4(col, a);
}

fragment float4 orbFragment(VOut in [[stage_in]], constant OrbU& u [[buffer(0)]]) {
    float2 fc = float2(in.pos.x, u.R.y - in.pos.y);      // flip to GL's bottom-left origin
    int n = max(1, int(u.AA));
    float4 acc = float4(0.0);
    for (int j = 0; j < n; j++) {
        for (int i = 0; i < n; i++) {
            float2 off = (float2(i, j) + 0.5) / float(n) - 0.5;
            float2 uv = (fc + off - 0.5 * u.R) / u.R.y * u.ZM;
            float4 c = shade(uv, u);
            acc += float4(c.rgb * c.a, c.a);              // premultiplied
        }
    }
    return acc / float(n * n);
}
"""#
