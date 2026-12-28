#include <metal_stdlib>
using namespace metal;

// Shape blending and linear blend skinning for the adjustable body. Mirrors BodyModel.rest and BodyModel.skin.

/// size: points, shapes.
kernel void blendBody(device const packed_float3 *base [[buffer(0)]],
                      device const packed_short3 *shapes [[buffer(1)]],
                      device const float *weights [[buffer(2)]],
                      device packed_float3 *out [[buffer(3)]],
                      constant uint2 &size [[buffer(4)]],
                      uint i [[thread_position_in_grid]]) {
    float3 p = base[i];
    for (uint s = 0; s < size.y; s++) {
        float w = weights[s];
        if (w != 0) p += w * float3(short3(shapes[s * size.x + i]));
    }
    out[i] = p;
}

kernel void skinBody(device const packed_float3 *rest [[buffer(0)]],
                     device const int *start [[buffer(1)]],
                     device const uchar *bones [[buffer(2)]],
                     device const float *weights [[buffer(3)]],
                     device const float4x4 *moves [[buffer(4)]],
                     device packed_float3 *out [[buffer(5)]],
                     uint i [[thread_position_in_grid]]) {
    float4 p = float4(float3(rest[i]), 1), sum = 0;
    for (int k = start[i]; k < start[i + 1]; k++) sum += weights[k] * (moves[bones[k]] * p);
    out[i] = sum.xyz;
}
