#include <metal_stdlib>
using namespace metal;

// Sonoma's registered wallpaper and rounded-edge sampling from Napa Crystal,
// extended with two optical interfaces, Gaussian diffusion and material presets.
struct Vertex { float4 position [[position]]; float2 uv; };
struct Glass {
    float4 bounds, mapping, textRect, metaRect, optical, tone, options;
};

vertex Vertex uniGlassVertex(uint id [[vertex_id]]) {
    float2 p = float2(id == 1 ? 3 : -1, id == 2 ? 3 : -1);
    return {float4(p, 0, 1), float2(p.x * 0.5 + 0.5, 0.5 - p.y * 0.5)};
}

float roundedDistance(float2 p, float2 halfSize, float r) {
    float2 q = abs(p) - halfSize + r;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

float3 sampleScene(texture2d<float> scene, sampler s, float2 pixel, float4 mapping) {
    return scene.sample(s, (pixel - mapping.xy) / mapping.zw).rgb;
}

float3 diffuse(texture2d<float> scene, sampler s, float2 p, float4 mapping, float radius, uint quality) {
    if (radius < 0.05) return sampleScene(scene, s, p, mapping);
    float d = radius * 0.72;
    // Symmetric Gaussian quadrature. The first cross and diagonal ring sum to one.
    float3 center = sampleScene(scene, s, p, mapping);
    float3 cardinal = sampleScene(scene, s, p + float2(d, 0), mapping) +
                      sampleScene(scene, s, p - float2(d, 0), mapping) +
                      sampleScene(scene, s, p + float2(0, d), mapping) +
                      sampleScene(scene, s, p - float2(0, d), mapping);
    if (quality == 0) return center * 0.52 + cardinal * 0.12;
    float3 diagonal = sampleScene(scene, s, p + float2(d, d), mapping) +
                      sampleScene(scene, s, p + float2(-d, d), mapping) +
                      sampleScene(scene, s, p + float2(d, -d), mapping) +
                      sampleScene(scene, s, p - float2(d, d), mapping);
    float3 base = center * 0.36 + cardinal * 0.12 + diagonal * 0.04;
    if (quality == 1) return base;
    float3 outer = sampleScene(scene, s, p + float2(2*d, 0), mapping) +
                   sampleScene(scene, s, p - float2(2*d, 0), mapping) +
                   sampleScene(scene, s, p + float2(0, 2*d), mapping) +
                   sampleScene(scene, s, p - float2(0, 2*d), mapping);
    float3 balanced = base * 0.94 + outer * 0.015;
    if (quality == 2) return balanced;
    float e = 2 * d;
    float3 outerDiagonal = sampleScene(scene, s, p + float2(e, e), mapping) +
                           sampleScene(scene, s, p + float2(-e, e), mapping) +
                           sampleScene(scene, s, p + float2(e, -e), mapping) +
                           sampleScene(scene, s, p + float2(-e, -e), mapping);
    return balanced * 0.98 + outerDiagonal * 0.005;
}

float3 linearColor(float3 c) {
    return mix(c / 12.92, pow((c + 0.055) / 1.055, float3(2.4)), step(float3(0.04045), c));
}

float3 displayColor(float3 c) {
    return mix(c * 12.92, 1.055 * pow(max(c, 0.0), float3(1.0 / 2.4)) - 0.055, step(float3(0.0031308), c));
}

float luma(float3 c) { return dot(c, float3(.2126, .7152, .0722)); }
float gaussian(float x) { return exp(-x * x); }

float readingMask(float2 p, float4 r) {
    if (r.z <= r.x || r.w <= r.y) return 0;
    return 1.0 - smoothstep(4.0, 38.0, length(max(max(r.xy-p, p-r.zw), 0.0)));
}

float3 protect(float3 c, float lightInk) {
    float l = luma(c);
    if (lightInk > 0.5) return c * min(1.0, 0.14 / max(l, 0.0001));
    return mix(c, float3(1), max(0.0, (0.245 - l) / max(1.0 - l, 0.0001)));
}

fragment float4 uniGlassFragment(Vertex v [[stage_in]], texture2d<float> scene [[texture(0)]],
                                 constant Glass &u [[buffer(0)]]) {
    constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 size = u.bounds.zw;
    float r = min(u.optical.x, min(size.x, size.y) * .5);
    float2 p = v.uv * size, center = p - size * .5;
    float inside = -roundedDistance(center, size * .5, r);
    if (inside < 0) return float4(0);
    float2 q = abs(center) - (size * .5 - r);
    float2 normal = q.x > 0 && q.y > 0 ? normalize(q) * sign(center) :
                    (q.x > q.y ? float2(sign(center.x), 0) : float2(0, sign(center.y)));
    float corner = min(abs(normal.x), abs(normal.y)) * 1.41421356;
    float t = clamp(inside / max(u.optical.z, 1.0), 0.0, 1.0);
    float edge = smoothstep(0.0, .23, t) * (1.0 - smoothstep(.43, 1.0, t));
    float2 screen = u.bounds.xy + p;
    float2 displacement = normal * u.optical.y * (1.0 + corner) * edge;
    float2 split = normal * .5 * u.tone.z * pow(edge, 1.35) * (.5 + .5 * corner);
    float3 front = sampleScene(scene, s, screen + displacement, u.mapping);
    if (u.tone.z > 0.01 && edge > 0.01) {
        front.r = sampleScene(scene, s, screen + displacement + split, u.mapping).r;
        front.b = sampleScene(scene, s, screen + displacement - split, u.mapping).b;
    }
    uint role = uint(u.options.w) / 4;
    uint quality = uint(u.options.w) % 4;
    // The rear interface is recessed and transmits a wider Gaussian sample.
    // At the polished edge the front interface takes over.
    float2 rearPos = screen + displacement * (0.34 + 0.24 * u.tone.w) - normal * gaussian((t-.74)/.2) * u.optical.y * .17;
    float3 rear = diffuse(scene, s, rearPos, u.mapping, u.optical.w, quality);
    float weight = role == 0 ? (0.40 + 0.15 * u.tone.w) : (0.76 + 0.09 * u.tone.w);
    float3 c = linearColor(mix(front, rear, min(.98, weight) * (1.0 - .93 * edge)));
    c = max(float3(0), mix(float3(luma(c)), c, u.tone.y));
    c *= mix(.98, .81, u.options.x);
    float tint = fmod(u.options.z, 2.0);
    if (u.options.z >= 2.0) tint = max(tint, smoothstep(.17, .74, luma(c)) * .31);
    if (u.options.x > .5 && role != 0) tint = max(tint, role == 1 ? .30 : .47);
    float3 tintColor = u.options.x > .5 ? float3(.018, .031, .060) : float3(.82, .89, .95);
    c = mix(c, tintColor, tint);
    float facing = clamp(1.0 - t, 0.0, 1.0);
    float fresnel = facing * facing * facing * facing * facing;
    float light = dot(normal, normalize(float2(-.55, -.85)));
    float shine = u.tone.x * (fresnel * (.035 + .11 * max(light, 0.0)) +
                   gaussian((t-.22)/.17) * (.024 + .16 * max(light, 0.0)));
    c = mix(c, float3(.88, .94, 1.0), min(.56, shine));
    float interiorShade = gaussian((t-.77)/.15) * (.10 + .10 * max(-light, 0.0));
    c *= 1.0 - min(.40, u.tone.x * u.tone.w * interiorShade);
    c = mix(c, protect(c, u.options.y >= 2.0 ? 1.0 : 0.0), readingMask(p, u.textRect));
    c = mix(c, protect(c, fmod(u.options.y, 2.0)), readingMask(p, u.metaRect));
    float alpha = smoothstep(0.0, .85, inside);
    return float4(displayColor(clamp(c, 0.0, 1.0)) * alpha, alpha);
}
