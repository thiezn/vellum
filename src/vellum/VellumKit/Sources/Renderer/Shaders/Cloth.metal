#include <metal_stdlib>
using namespace metal;

// Position-based cloth with small substeps. Mirrors of the Swift structs in ClothSolver.swift, 16-byte members only.
struct ClothFrame {
    float4 step;        // seconds per substep, drag factor, friction, gravity
    float4 field;       // origin of the distance field, w: size of a cell
    int4 size;          // cells of the field, w: 1 with ground
    float4 gap;         // from a body, between layers, cell of the neighbour grid, top speed
    int4 grid;          // columns, rows, 1 for a tube, size of the neighbour table
};
struct Link { int4 ends; float4 rest; };   // a, b; rest length, softness

static float distanceAt(float3 p, device const float *d, constant ClothFrame &f, thread float3 &n) {
    float3 q = (p - f.field.xyz) / f.field.w;
    int3 s = f.size.xyz;
    if (any(q < 0) || any(q >= float3(s - 1))) { n = float3(0); return 1; }
    int3 i = int3(q);
    float3 t = q - float3(i);
    int o = (i.z * s.y + i.y) * s.x + i.x, y = s.x, z = s.x * s.y;
    float a = d[o], b = d[o + 1], c = d[o + y], e = d[o + y + 1], g = d[o + z], h = d[o + z + 1], k = d[o + z + y], l = d[o + z + y + 1];
    float x00 = mix(a, b, t.x), x10 = mix(c, e, t.x), x01 = mix(g, h, t.x), x11 = mix(k, l, t.x);
    float y0 = mix(x00, x10, t.y), y1 = mix(x01, x11, t.y);
    n = float3(mix(mix(b - a, e - c, t.y), mix(h - g, l - k, t.y), t.z), mix(x10 - x00, x11 - x01, t.z), y1 - y0);
    float len = length(n);
    n = len > 1e-9 ? n / len : float3(0);
    return mix(y0, y1, t.z);
}

/// place.w is the inverse mass; 0 is held.
kernel void clothMove(device float4 *place [[buffer(0)]], device float4 *before [[buffer(1)]], device float4 *speed [[buffer(2)]], constant ClothFrame &f [[buffer(3)]], uint i [[thread_position_in_grid]]) {
    before[i] = place[i];
    if (place[i].w == 0) return;
    float3 v = speed[i].xyz * f.step.y;
    v.y -= f.step.w * f.step.x;
    place[i].xyz += v * f.step.x;
}

/// One group of links that share no ends.
kernel void clothLink(device float4 *place [[buffer(0)]], device const Link *links [[buffer(1)]], constant ClothFrame &f [[buffer(2)]], uint i [[thread_position_in_grid]]) {
    Link l = links[i];
    float4 a = place[l.ends.x], b = place[l.ends.y];
    float w = a.w + b.w;
    if (w == 0) return;
    float3 d = b.xyz - a.xyz;
    float len = length(d);
    if (len < 1e-9) return;
    float3 c = d / len * ((len - l.rest.x) / (w + l.rest.y / (f.step.x * f.step.x)));
    place[l.ends.x].xyz = a.xyz + c * a.w;
    place[l.ends.y].xyz = b.xyz - c * b.w;
}

/// Pushes layers of the cloth apart. The table lists all places by their cell, made at the start of the frame.
kernel void clothApart(device const float4 *place [[buffer(0)]], device float4 *moved [[buffer(1)]], constant ClothFrame &f [[buffer(2)]], device const uint *start [[buffer(3)]], device const uint *order [[buffer(4)]], uint i [[thread_position_in_grid]]) {
    float4 p = place[i];
    moved[i] = p;
    if (p.w == 0) return;
    int3 c = int3(floor(p.xyz / f.gap.z));
    int columns = f.grid.x, x = int(i) % columns, y = int(i) / columns;
    float3 push = 0;
    float count = 0;
    for (int dz = -1; dz <= 1; dz++) for (int dy = -1; dy <= 1; dy++) for (int dx = -1; dx <= 1; dx++) {
        int3 q = c + int3(dx, dy, dz);
        uint h = (uint(q.x * 73856093) ^ uint(q.y * 19349663) ^ uint(q.z * 83492791)) % uint(f.grid.w);
        for (uint k = start[h]; k < start[h + 1]; k++) {
            uint j = order[k];
            if (j == i) continue;
            int u = abs(int(j) % columns - x), v = abs(int(j) / columns - y);
            if (f.grid.z) u = min(u, columns - u);
            if (u <= 2 && v <= 2) continue;
            float3 d = p.xyz - place[j].xyz;
            float len = length(d);
            if (len < f.gap.y && len > 1e-7) { push += d / len * (f.gap.y - len) * (place[j].w == 0 ? 0.4 : 0.2); count += 1; }
        }
    }
    if (count > 0) moved[i].xyz += push / max(count * 0.6, 1.0);
}

kernel void clothCopy(device const float4 *from [[buffer(0)]], device float4 *to [[buffer(1)]], uint i [[thread_position_in_grid]]) { to[i] = from[i]; }

/// Keeps the cloth outside bodies and above the ground, with friction, and works out the new speed.
kernel void clothTouch(device float4 *place [[buffer(0)]], device const float4 *before [[buffer(1)]], device float4 *speed [[buffer(2)]], constant ClothFrame &f [[buffer(3)]], device const float *field [[buffer(4)]], uint i [[thread_position_in_grid]]) {
    float4 p = place[i];
    if (p.w == 0) { speed[i] = 0; return; }
    float3 n;
    float deep = f.gap.x - distanceAt(p.xyz, field, f, n);
    if (deep > 0) {
        p.xyz += n * deep;
        float3 slide = p.xyz - before[i].xyz;
        slide -= n * dot(slide, n);
        float s = length(slide);
        if (s > 1e-9) p.xyz -= slide * min(f.step.z * deep / s, 1.0);
    }
    if (f.size.w && p.y < f.gap.x) {
        float push = f.gap.x - p.y;
        p.y = f.gap.x;
        float2 slide = p.xz - before[i].xz;
        float s = length(slide);
        if (s > 1e-9) p.xz -= slide * min(f.step.z * push / s, 1.0);
    }
    float3 v = (p.xyz - before[i].xyz) / f.step.x;
    float s = length(v);
    if (s > f.gap.w) { v *= f.gap.w / s; p.xyz = before[i].xyz + v * f.step.x; }
    place[i].xyz = p.xyz;
    speed[i] = float4(v, 0);
}
