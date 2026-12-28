#include "Shared.h"

struct MediumUniforms {
    float4 ink;         // rgb, a: opacity of the layer
    float4 mark;        // grain, 1 / grain size, softness, density
    float4 response;    // width from pressure, tone from pressure, wobble, progress 0...1
    float4 view;        // aspect, pixels per plate height, width scale, 0
    float4 window;      // the part of the plate that is shown: origin, size
    float4 nib;         // xy direction of the edge, how flat it is, pooling
};

struct MarkVertex {
    float4 place;       // xy position, zw direction across the line
    float4 mark;        // side (-1, 1), half width, pressure, tone
    float4 time;        // when it is drawn 0...1, distance along, seed, 0
};

struct MarkOut {
    float4 position [[position]];
    float2 plate;
    float side;
    float halfPixels;
    float pressure;
    float tone;
    float time;
    float along;
    float seed [[flat]];
};

vertex MarkOut markVertex(uint i [[vertex_id]], device const MarkVertex *v [[buffer(0)]], constant MediumUniforms &m [[buffer(1)]]) {
    MarkVertex a = v[i];
    float swell = mix(1.0f, a.mark.z, m.response.x);
    // An edge leaves its full width only when pulled across itself.
    float open = mix(1.0f, abs(dot(a.place.zw, m.nib.xy)), m.nib.z);
    float halfPixels = max(a.mark.y * swell * open * m.view.z * m.view.y, 0.35f);
    // A pixel of margin for a smooth edge.
    float reach = halfPixels + 1;
    float2 p = a.place.xy + a.place.zw * a.mark.x * reach / m.view.y;
    MarkOut o;
    o.plate = p;
    o.position = float4((p.x - m.window.x) / m.window.z * 2 - 1, 1 - (p.y - m.window.y) / m.window.w * 2, 0, 1);
    o.side = a.mark.x * reach;
    o.halfPixels = halfPixels;
    o.pressure = a.mark.z;
    o.tone = a.mark.w;
    o.time = a.time.x;
    o.along = a.time.y;
    o.seed = a.time.z;
    return o;
}

static float tooth(texture2d<float> paper, float2 plate, float frequency) {
    constexpr sampler s(filter::linear, address::repeat, mip_filter::linear);
    // Two scales turned against each other hide the repeat of the texture.
    float2 q = plate * frequency / 64;
    float a = paper.sample(s, q).r, b = paper.sample(s, float2(q.y * 0.61f - q.x * 0.79f, q.x * 0.61f + q.y * 0.79f) * 0.43f).r;
    return saturate((a * 0.68f + b * 0.32f - 0.5f) * 1.5f + 0.5f);
}

fragment float4 markFragment(MarkOut in [[stage_in]], constant MediumUniforms &m [[buffer(1)]], texture2d<float> paper [[texture(0)]]) {
    if (in.time > m.response.w || in.tone <= 0) discard_fragment();
    float across = abs(in.side) / in.halfPixels;
    float hard = saturate(in.halfPixels + 0.5f - abs(in.side));
    float soft = exp(-2.2f * across * across) * hard;
    float body = mix(hard, soft, m.mark.z);
    // The hand is never perfectly steady.
    float drift = 1 + m.response.z * (sin(in.along * 190 + in.seed * 40) * 0.5f + sin(in.along * 71 + in.seed * 17) * 0.5f);
    float press = in.pressure * drift;
    float height = tooth(paper, in.plate, m.mark.y);
    // Light pressure touches only the peaks; more pressure reaches into the valleys.
    float reach = mix(1.25f, height * 1.5f + press * 0.85f - 0.62f, m.mark.x);
    float contact = smoothstep(0.0f, 0.7f, reach);
    // Ink has no greys: a pen answers with width instead.
    float tone = mix(in.tone, 1.0f, m.nib.z * 0.75f) * mix(1.0f, press, m.response.y);
    float a = saturate(body * contact * tone * m.mark.w * (1 + 0.5f * m.mark.x)) * m.ink.a;
    // Wet ink dries darkest at the rim of a wide line and lets paper shine through in the middle.
    float rim = smoothstep(0.35f, 0.95f, across), flow = tooth(paper, in.plate, m.mark.y * 0.16f);
    a *= 1 - m.nib.w * saturate((in.halfPixels - 1.2f) / 3) * (1 - rim) * (0.35f + 0.65f * flow);
    return float4(m.ink.rgb * a, a);
}

struct PaperOut { float4 position [[position]]; float2 uv; };

vertex PaperOut paperVertex(uint i [[vertex_id]]) {
    float2 p = float2((i << 1) & 2, i & 2);
    return { float4(p * float2(2, -2) + float2(-1, 1), 0, 1), p };
}

// Warm paper with light raking across its surface.
fragment float4 paperFragment(PaperOut in [[stage_in]], constant MediumUniforms &m [[buffer(1)]], texture2d<float> paper [[texture(0)]]) {
    float2 plate = m.window.xy + in.uv * m.window.zw;
    float e = 0.8f / m.mark.y;
    float slope = tooth(paper, plate + e, m.mark.y) - tooth(paper, plate - e, m.mark.y);
    return float4(m.ink.rgb * (1 + slope * 0.028f), 1);
}
