#include "Shared.h"

struct Display {
    float4 gain;        // exposure and white balance, number of value groups (0 for none)
    float4 used;        // part of the textures in use (width, height), form index + 1 of the selection, line width in pixels
    float4 accent;      // selection colour, linear
    float4 limits;      // lightness between value groups, 0...1
    float4 values;      // lightness of the first four groups
    float4 lastValue;   // lightness of the fifth
};

struct Corner { float4 position [[position]]; float2 uv; };

vertex Corner displayVertex(uint i [[vertex_id]]) {
    float2 p = float2((i << 1) & 2, i & 2);
    return { float4(p * float2(2, -2) + float2(-1, 1), 0, 1), p };
}

// Straight up to 80% and then an even roll-off, so that highlights keep a little shape.
static float3 shoulder(float3 c) {
    const float a = 0.8f;
    float3 x = max(c - a, 0.0f) / (1 - a);
    return select(c, a + (1 - a) * (1 - exp(-x)), c > a);
}

fragment float4 displayFragment(Corner in [[stage_in]], constant Display &d [[buffer(0)]],
                                texture2d<float> light [[texture(0)]], texture2d<float> albedo [[texture(1)]]) {
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    float2 size = float2(light.get_width(), light.get_height());
    float2 limit = d.used.xy - 0.5f;
    float2 uv = min(in.uv * d.used.xy, limit) / size;
    float3 c = light.sample(smooth, uv).rgb * albedo.sample(smooth, uv).rgb;
    c = shoulder(c * d.gain.rgb);
    if (d.gain.w > 1) {
        // Sort by perceived lightness (CIE L*) into the groups found in this picture.
        float y = saturate(dot(c, float3(0.2126f, 0.7152f, 0.0722f)));
        float l = y > 0.008856f ? 1.16f * pow(y, 1.0f / 3) - 0.16f : 9.033f * y;
        int band = 0;
        while (band < int(d.gain.w) - 1 && l >= d.limits[band]) band++;
        float shown = band < 4 ? d.values[band] : d.lastValue.x;
        c = shown > 0.08f ? pow((shown + 0.16f) / 1.16f, 3.0f) : shown / 9.033f;
    }
    if (d.used.z > 0) {
        // Outline the selected form where its number changes.
        float reach = d.used.w * d.used.y / (1 / max(abs(dfdy(in.uv.y)), 1e-6f));
        int2 p = int2(min(in.uv * d.used.xy, limit));
        bool inside = albedo.read(uint2(p)).a == d.used.z, edge = false;
        for (int k = 0; k < 12 && !edge; k++) {
            float a = float(k) * M_PI_F / 6;
            int2 q = clamp(int2(float2(p) + 0.5f + float2(cos(a), sin(a)) * max(reach, 1.0f)), int2(0), int2(limit));
            edge = (albedo.read(uint2(q)).a == d.used.z) != inside;
        }
        if (edge && !inside) c = mix(c, d.accent.rgb, d.accent.a);
    }
    return float4(c, 1);
}
