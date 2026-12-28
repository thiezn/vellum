#pragma once
#include <metal_stdlib>
using namespace metal;

// Mirrors of the Swift structs in GPUTypes.swift. Only 16-byte members, so the layouts agree.
struct Frame {
    float4 origin;      // w: 1 for orthographic
    float4 right;       // w: focal scale
    float4 up;          // w: lens distortion
    float4 forward;     // w: half diagonal
    float4 lens;        // shift.xy, aspect, frame scale
    float4 window;      // frame offset.xy, backdrop fade start and end
    float4 target;      // xyz, w: ambient occlusion only
    float4 ambient;     // luminance of the surroundings
    float4 backdrop;    // luminance behind the scene
    uint4 size;         // width, height, first sample, samples per pass
    uint4 options;      // lights, bounces, seed, ground form index + 1
};

struct Material {
    float4 albedo;      // w: roughness
    float4 coat;        // x: strength of the glossy coat
};

struct Light {
    float4 place;       // xyz, w: 1 for the sun
    float4 strength;    // rgb, w: radius
};

struct Ray { float3 origin; float3 direction; };

struct SurfaceHit { float distance; uint triangle; float2 uv; bool found; };

struct Node { float4 lower; float4 upper; };
