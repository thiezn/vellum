#include "Shared.h"
#include <metal_raytracing>
using namespace metal::raytracing;

// MARK: Random numbers

struct Random {
    uint state;
    float2 offset;
    uint index;

    static uint hash(uint x) {
        x ^= x >> 16; x *= 0x7feb352du; x ^= x >> 15; x *= 0x846ca68bu; x ^= x >> 16;
        return x;
    }

    Random(uint2 pixel, uint sample, uint seed) {
        state = hash(pixel.x + hash(pixel.y + hash(seed)));
        offset = float2(hash(state), hash(state + 1)) * 0x1p-32f;
        index = sample;
        state = hash(state + sample * 0x9E3779B9u);
    }

    float next() {
        state = hash(state + 0x9E3779B9u);
        return float(state >> 8) * 0x1p-24f;
    }
    float2 pair() { return float2(next(), next()); }

    // A low-discrepancy pair (the R2 sequence, shifted per pixel): successive samples fill the square evenly.
    float2 even(uint dimension) {
        float2 shift = float2(hash(as_type<uint>(offset.x) + dimension), hash(as_type<uint>(offset.y) + dimension)) * 0x1p-32f;
        return fract(shift + float2(0.7548776662f, 0.5698402910f) * float(index & 0xffff));
    }
};

static float3 aroundAxis(float3 n, float3 local) {
    float s = n.z >= 0 ? 1 : -1, a = -1 / (s + n.z), b = n.x * n.y * a;
    float3 t = float3(1 + s * n.x * n.x * a, s * b, -s * n.x), u = float3(b, s + n.y * n.y * a, -n.y);
    return t * local.x + u * local.y + n * local.z;
}

static float3 cosineDirection(float3 n, float2 r) {
    float phi = 2 * M_PI_F * r.x, s = sqrt(r.y);
    return aroundAxis(n, float3(cos(phi) * s, sin(phi) * s, sqrt(max(0.0f, 1 - r.y))));
}

// MARK: Two ways to intersect the same triangles

struct HardwareScene {
    primitive_acceleration_structure structure;

    SurfaceHit closest(Ray r, float minDistance, float maxDistance) const {
        intersector<triangle_data> i;
        i.assume_geometry_type(geometry_type::triangle);
        i.force_opacity(forced_opacity::opaque);
        auto h = i.intersect(ray(r.origin, r.direction, minDistance, maxDistance), structure);
        return { h.distance, h.primitive_id, h.triangle_barycentric_coord, h.type != intersection_type::none };
    }
    bool blocked(Ray r, float minDistance, float maxDistance) const {
        intersector<triangle_data> i;
        i.assume_geometry_type(geometry_type::triangle);
        i.force_opacity(forced_opacity::opaque);
        i.accept_any_intersection(true);
        return i.intersect(ray(r.origin, r.direction, minDistance, maxDistance), structure).type != intersection_type::none;
    }
};

struct SoftwareScene {
    device const Node *nodes;
    device const uint *order;
    device const packed_float3 *positions;
    device const uint *indices;

    SurfaceHit walk(Ray r, float minDistance, float maxDistance, bool any) const {
        SurfaceHit hit = { maxDistance, 0, 0, false };
        float3 inv = 1 / select(r.direction, float3(1e-20f), abs(r.direction) < 1e-20f);
        uint stack[48];
        int top = 0;
        stack[top++] = 0;
        while (top > 0) {
            Node n = nodes[stack[--top]];
            float3 a = (n.lower.xyz - r.origin) * inv, b = (n.upper.xyz - r.origin) * inv;
            float3 lo = min(a, b), hi = max(a, b);
            float near = max(max(lo.x, lo.y), lo.z), far = min(min(hi.x, hi.y), hi.z);
            if (near > far || far < 0 || near > hit.distance) continue;
            uint first = as_type<uint>(n.lower.w), count = as_type<uint>(n.upper.w);
            if (count == 0) {
                if (top < 46) { stack[top++] = first; stack[top++] = first + 1; }
                continue;
            }
            for (uint k = first; k < first + count; k++) {
                uint t = order[k];
                float3 p = positions[indices[3 * t]], e1 = float3(positions[indices[3 * t + 1]]) - p, e2 = float3(positions[indices[3 * t + 2]]) - p;
                float3 h = cross(r.direction, e2);
                float det = dot(e1, h);
                if (abs(det) < 1e-14f) continue;
                float3 s = r.origin - p, q = cross(s, e1);
                float u = dot(s, h) / det, v = dot(r.direction, q) / det, d = dot(e2, q) / det;
                if (u < -1e-6f || v < -1e-6f || u + v > 1.000001f || d < minDistance || d >= hit.distance) continue;
                hit = { d, t, float2(u, v), true };
                if (any) return hit;
            }
        }
        return hit;
    }
    SurfaceHit closest(Ray r, float a, float b) const { return walk(r, a, b, false); }
    bool blocked(Ray r, float a, float b) const { return walk(r, a, b, true).found; }
};

// MARK: Camera

static Ray cameraRay(constant Frame &f, float2 plate) {
    float2 q = (plate - float2(f.lens.z / 2, 0.5f)) * f.lens.w + f.window.xy;
    float2 p = float2(q.x, -q.y);
    float k = f.up.w;
    if (k != 0) {
        float rd = length(p) / f.forward.w, r = rd;
        for (int i = 0; i < 6; i++) r -= (r * (1 + k * r * r) - rd) / (1 + 3 * k * r * r);
        if (rd > 1e-6f) p *= r / rd;
    }
    p = (p + f.lens.xy) / f.right.w;
    if (f.origin.w > 0.5f) return { f.origin.xyz + f.right.xyz * p.x + f.up.xyz * p.y - f.forward.xyz * 20, f.forward.xyz };
    return { f.origin.xyz, normalize(f.forward.xyz + f.right.xyz * p.x + f.up.xyz * p.y) };
}

// MARK: Surfaces

struct Surface { float3 position; float3 normal; float3 face; float3 albedo; float roughness; float coat; uint form; };

struct Geometry {
    device const packed_float3 *positions;
    device const packed_float3 *normals;
    device const uint *indices;
    device const uint *formOfTriangle;
    device const Material *materials;

    Surface surface(Ray r, SurfaceHit h) const {
        uint a = indices[3 * h.triangle], b = indices[3 * h.triangle + 1], c = indices[3 * h.triangle + 2];
        float w = 1 - h.uv.x - h.uv.y;
        float3 pa = positions[a], pb = positions[b], pc = positions[c];
        Surface s;
        s.position = pa * w + pb * h.uv.x + pc * h.uv.y;
        s.face = normalize(cross(pb - pa, pc - pa));
        s.normal = normalize(normals[a] * w + normals[b] * h.uv.x + normals[c] * h.uv.y);
        if (dot(s.face, r.direction) > 0) { s.face = -s.face; s.normal = -s.normal; }
        s.form = formOfTriangle[h.triangle];
        Material m = materials[s.form];
        s.albedo = m.albedo.rgb;
        s.roughness = max(m.albedo.a, 0.04f);
        s.coat = m.coat.x;
        return s;
    }
};

static float schlick(float c) { float x = saturate(1 - c), x2 = x * x; return 0.04f + 0.96f * x2 * x2 * x; }

// Reflectance times cosine. The coat takes its share first; the rest reaches the matte body.
static float3 reflect(Surface s, float3 toEye, float3 l, thread float3 &matte) {
    float nl = dot(s.normal, l), nv = max(dot(s.normal, toEye), 1e-3f);
    if (nl <= 0) { matte = 0; return 0; }
    float spec = 0, f = 0;
    if (s.coat > 0) {
        float3 h = normalize(l + toEye);
        float a = s.roughness * s.roughness, a2 = a * a, nh = saturate(dot(s.normal, h));
        float d = nh * nh * (a2 - 1) + 1;
        float D = a2 / (M_PI_F * d * d);
        float V = 0.5f / (nl * sqrt(nv * nv * (1 - a2) + a2) + nv * sqrt(nl * nl * (1 - a2) + a2));
        f = schlick(dot(toEye, h)) * s.coat;
        spec = D * V * f;
    }
    matte = (1 - f) * M_1_PI_F * nl;
    return s.albedo * matte + spec * nl;
}

template <typename Scene>
static float3 directLight(Scene scene, constant Frame &frame, constant Light *lights, Surface s, float3 toEye, thread Random &rng, uint depth, float bias) {
    float3 sum = 0;
    for (uint i = 0; i < frame.options.x; i++) {
        Light light = lights[i];
        float2 r = depth == 0 ? rng.even(i * 2) : rng.pair();
        float3 axis;
        float cosMax, reach;
        float3 weight;
        if (light.place.w > 0.5f) {
            axis = light.place.xyz;
            cosMax = cos(light.strength.w);
            reach = 1e4f;
            weight = light.strength.rgb;
        } else {
            float3 d = light.place.xyz - s.position;
            float d2 = length_squared(d), radius = light.strength.w;
            if (d2 <= radius * radius) continue;
            axis = d / sqrt(d2);
            cosMax = sqrt(max(0.0f, 1 - radius * radius / d2));
            // Solid angle of the lamp, written to stay accurate when it is small.
            float solid = 2 * M_PI_F * (radius * radius / d2) / (1 + cosMax);
            weight = light.strength.rgb * solid;
            reach = sqrt(d2) - radius;
        }
        float c = 1 - r.x * (1 - cosMax), sine = sqrt(max(0.0f, 1 - c * c)), phi = 2 * M_PI_F * r.y;
        float3 l = aroundAxis(axis, float3(cos(phi) * sine, sin(phi) * sine, c));
        if (dot(s.face, l) <= 0) continue;
        float3 matte;
        float3 f = reflect(s, toEye, l, matte);
        if (all(f <= 0)) continue;
        if (!scene.blocked({ s.position + s.face * bias, l }, 0, reach)) sum += f * weight;
    }
    return sum;
}

template <typename Scene>
static void tracePixel(Scene scene, Geometry geometry, constant Frame &frame, constant Light *lights, uint2 pixel,
                       texture2d<float, access::read_write> light, texture2d<float, access::read_write> albedoOut, texture2d<float, access::write> guide) {
    if (pixel.x >= frame.size.x || pixel.y >= frame.size.y) return;
    float3 total = 0;
    // The colour at the middle of the pixel is divided out of every sample, and multiplied back in for display.
    // That keeps it out of the filter, and is still exact where a pixel straddles an edge.
    float3 firstAlbedo = frame.size.z == 0 ? float3(1) : albedoOut.read(pixel).rgb;
    float4 firstGuide = float4(0, 0, 0, 0);
    for (uint n = 0; n < frame.size.w; n++) {
        uint sample = frame.size.z + n;
        Random rng(pixel, sample, frame.options.z);
        // The first sample goes through the middle of the pixel and fills the guide images.
        float2 jitter = sample == 0 ? 0.5f : rng.even(100);
        float2 plate = (float2(pixel) + jitter) / float(frame.size.y);
        Ray ray = cameraRay(frame, plate);
        float3 through = 1, sum = 0;

        // Lamps are visible to the eye as glowing balls.
        float lampDistance = INFINITY;
        float3 lampColour = 0;
        for (uint i = 0; i < frame.options.x; i++) {
            if (lights[i].place.w > 0.5f) continue;
            float3 oc = ray.origin - lights[i].place.xyz;
            float b = dot(oc, ray.direction), c = length_squared(oc) - lights[i].strength.w * lights[i].strength.w, d = b * b - c;
            if (d > 0 && -b - sqrt(d) > 0 && -b - sqrt(d) < lampDistance) { lampDistance = -b - sqrt(d); lampColour = lights[i].strength.rgb; }
        }

        bool mirrored = false;
        for (uint depth = 0; depth <= frame.options.y; depth++) {
            SurfaceHit hit = scene.closest(ray, depth == 0 ? 0.001f : 0.0f, 1e4f);
            if (depth == 0) {
                if (lampDistance < (hit.found ? hit.distance : INFINITY)) { sum = lampColour; break; }
                if (!hit.found) { sum = frame.backdrop.rgb; break; }
            } else if (!hit.found) { sum += through * frame.ambient.rgb; break; }

            Surface s = geometry.surface(ray, hit);
            // After a matte bounce, treat gloss as matte. Focused light would need thousands of samples and only shows as specks.
            if (depth > 0 && !mirrored) s.coat = 0;
            float bias = max(1e-4f, 2e-5f * (hit.distance + length(s.position)));
            float fade = 0;
            if (depth == 0) {
                if (s.form + 1 == frame.options.w) fade = smoothstep(frame.window.z, frame.window.w, distance(s.position.xz, frame.target.xz));
                if (sample == 0) {
                    firstGuide = float4(s.normal, dot(s.position - frame.origin.xyz, frame.forward.xyz));
                    firstAlbedo = max(s.albedo, 0.02f);
                    albedoOut.write(float4(firstAlbedo, float(s.form + 1)), pixel);
                }
            }
            float3 toEye = -ray.direction;
            // The fade into the backdrop belongs to the display of the ground, not to the light it sends out.
            float keep = 1 - fade;
            if (fade > 0) sum += fade * frame.backdrop.rgb;
            sum += through * keep * directLight(scene, frame, lights, s, toEye, rng, depth, bias);
            through *= keep;
            if (depth == frame.options.y) { sum += through * s.albedo * frame.ambient.rgb * (mirrored ? 0.0f : 0.5f); break; }

            // Choose between the glossy coat and the matte body.
            float f = s.coat > 0 ? schlick(max(dot(s.normal, toEye), 0.0f)) * s.coat : 0;
            float pick = s.coat > 0 ? clamp(f * 2, 0.15f, 0.6f) : 0;
            float2 r = depth == 0 ? rng.even(40) : rng.pair();
            float3 direction;
            if (s.coat > 0 && rng.next() < pick) {
                float a = s.roughness * s.roughness, phi = 2 * M_PI_F * r.x;
                float c = sqrt((1 - r.y) / (1 + (a * a - 1) * r.y)), sine = sqrt(max(0.0f, 1 - c * c));
                float3 h = aroundAxis(s.normal, float3(cos(phi) * sine, sin(phi) * sine, c));
                direction = metal::reflect(ray.direction, h);
                float nl = dot(s.normal, direction), nv = max(dot(s.normal, toEye), 1e-3f), nh = max(dot(s.normal, h), 1e-3f), vh = max(dot(toEye, h), 1e-3f);
                if (nl <= 0 || dot(s.face, direction) <= 0) break;
                float a2 = a * a;
                float G = 2 * nl * nv / (nl * sqrt(nv * nv * (1 - a2) + a2) + nv * sqrt(nl * nl * (1 - a2) + a2));
                through *= schlick(vh) * s.coat * G * vh / (nv * nh) / pick;
                mirrored = true;
            } else {
                direction = cosineDirection(s.normal, r);
                if (dot(s.face, direction) <= 0) break;
                through *= s.albedo * (1 - f) / (1 - pick);
                mirrored = false;
            }
            float strongest = max(max(through.r, through.g), through.b);
            if (strongest < 1e-4f) break;
            if (depth > 2) {
                float survive = min(strongest, 0.95f);
                if (rng.next() > survive) break;
                through /= survive;
            }
            ray = { s.position + s.face * bias, direction };
        }
        // Rare very bright paths would leave speckles for a long time.
        total += min(sum / firstAlbedo, 1e7f);
    }
    if (frame.size.z == 0) {
        guide.write(firstGuide, pixel);
        if (firstGuide.w == 0) albedoOut.write(float4(1, 1, 1, 0), pixel);
        light.write(float4(total, float(frame.size.w)), pixel);
    } else {
        light.write(light.read(pixel) + float4(total, float(frame.size.w)), pixel);
    }
}

kernel void traceHardware(uint2 place [[thread_position_in_grid]], constant uint &firstRow [[buffer(9)]],
                          constant Frame &frame [[buffer(0)]], constant Light *lights [[buffer(1)]],
                          device const packed_float3 *positions [[buffer(2)]], device const packed_float3 *normals [[buffer(3)]],
                          device const uint *indices [[buffer(4)]], device const uint *forms [[buffer(5)]], device const Material *materials [[buffer(6)]],
                          primitive_acceleration_structure structure [[buffer(7)]],
                          texture2d<float, access::read_write> light [[texture(0)]], texture2d<float, access::read_write> albedo [[texture(1)]],
                          texture2d<float, access::write> guide [[texture(2)]]) {
    tracePixel(HardwareScene{ structure }, Geometry{ positions, normals, indices, forms, materials }, frame, lights, uint2(place.x, place.y + firstRow), light, albedo, guide);
}

kernel void traceSoftware(uint2 place [[thread_position_in_grid]], constant uint &firstRow [[buffer(9)]],
                          constant Frame &frame [[buffer(0)]], constant Light *lights [[buffer(1)]],
                          device const packed_float3 *positions [[buffer(2)]], device const packed_float3 *normals [[buffer(3)]],
                          device const uint *indices [[buffer(4)]], device const uint *forms [[buffer(5)]], device const Material *materials [[buffer(6)]],
                          device const Node *nodes [[buffer(7)]], device const uint *order [[buffer(8)]],
                          texture2d<float, access::read_write> light [[texture(0)]], texture2d<float, access::read_write> albedo [[texture(1)]],
                          texture2d<float, access::write> guide [[texture(2)]]) {
    tracePixel(SoftwareScene{ nodes, order, positions, indices }, Geometry{ positions, normals, indices, forms, materials }, frame, lights, uint2(place.x, place.y + firstRow), light, albedo, guide);
}

// MARK: Edge-aware filter

struct FilterStep { int4 step; float4 strength; };

// First pass: turn sums into averages.
kernel void average(uint2 p [[thread_position_in_grid]], texture2d<float, access::read> sum [[texture(0)]], texture2d<float, access::write> out [[texture(1)]]) {
    float4 s = sum.read(p);
    out.write(float4(s.rgb / max(s.w, 1.0f), 1), p);
}

// An à-trous wavelet step (Dammertz 2010). Stops at changes of form, depth and direction, so edges stay sharp.
kernel void smoothLight(uint2 p [[thread_position_in_grid]], constant FilterStep &f [[buffer(0)]], constant Frame &frame [[buffer(1)]],
                        texture2d<float, access::read> in [[texture(0)]], texture2d<float, access::write> out [[texture(1)]],
                        texture2d<float, access::read> guide [[texture(2)]], texture2d<float, access::read> albedo [[texture(3)]]) {
    if (p.x >= frame.size.x || p.y >= frame.size.y) return;
    float4 g = guide.read(p);
    float3 c = in.read(p).rgb;
    float id = albedo.read(p).a;
    if (id == 0) { out.write(float4(c, 1), p); return; }
    const float kernelWeight[3] = { 0.375f, 0.25f, 0.0625f };
    float luminance = dot(c, float3(0.2126f, 0.7152f, 0.0722f));
    float3 sum = 0;
    float total = 0;
    for (int y = -2; y <= 2; y++) {
        for (int x = -2; x <= 2; x++) {
            int2 q = int2(p) + int2(x, y) * f.step.x;
            if (any(q < 0) || q.x >= int(frame.size.x) || q.y >= int(frame.size.y)) continue;
            uint2 u = uint2(q);
            if (albedo.read(u).a != id) continue;
            float4 h = guide.read(u);
            float3 d = in.read(u).rgb;
            float w = kernelWeight[abs(x)] * kernelWeight[abs(y)];
            w *= pow(saturate(dot(g.xyz, h.xyz)), f.strength.x);
            w *= exp(-abs(g.w - h.w) / (f.strength.y * g.w * float(f.step.x) + 1e-5f));
            float l = dot(d, float3(0.2126f, 0.7152f, 0.0722f));
            // Compare brightness relative to the average, so that dark areas keep their detail.
            w *= exp(-abs(l - luminance) / (f.strength.z * (l + luminance) + 1e-6f));
            sum += d * w;
            total += w;
        }
    }
    out.write(float4(total > 0 ? sum / total : c, 1), p);
}
