#include <metal_stdlib>
using namespace metal;

// Port of the home card fragment shader in public/scripts/napa-crystal.js.
struct Vertex {
    float4 position [[position]];
    float2 uv;
};
struct Optics {
    float4 bounds;
    float4 mapping;
    float4 textRect;
    float4 metaRect;
    float4 lens;
    float4 appearance;
};

vertex Vertex vertexNapa(uint index [[vertex_id]]) {
    float2 p = float2(index == 1 ? 3 : -1, index == 2 ? 3 : -1);
    return {float4(p, 0, 1), float2(p.x * 0.5 + 0.5, 0.5 - p.y * 0.5)};
}

float roundedDistance(float2 p, float2 halfSize, float radius) {
    float2 q = abs(p) - halfSize + radius;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
}
float3 wallpaperColor(texture2d<float> wallpaper, sampler textureSampler, float2 screen, float4 mapping) {
    return wallpaper.sample(textureSampler, (screen - mapping.xy) / mapping.zw).rgb;
}
float3 linearColor(float3 c) {
    return mix(c / 12.92, pow((c + 0.055) / 1.055, float3(2.4)), step(float3(0.04045), c));
}
float3 displayColor(float3 c) {
    return mix(c * 12.92, 1.055 * pow(max(c, 0.0), float3(1.0 / 2.4)) - 0.055, step(float3(0.0031308), c));
}
float readingMask(float2 p, float4 r) {
    if (r.z <= r.x || r.w <= r.y) return 0;
    float2 outside = max(max(r.xy - p, p - r.zw), 0.0);
    return 1.0 - smoothstep(4.0, 38.0, length(outside));
}
float gaussian(float distance) { return exp(-distance * distance); }
float3 protectReading(float3 c, float lightInk) {
    float l = dot(c, float3(.2126, .7152, .0722));
    if (lightInk > 0.5) return c * min(1.0, 0.135 / max(l, 0.0001));
    return mix(c, float3(1.0), max(0.0, (0.245 - l) / max(1.0 - l, 0.0001)));
}

fragment float4 crystalNapa(Vertex v [[stage_in]], texture2d<float> wallpaper [[texture(0)]],
                             constant Optics &u [[buffer(0)]]) {
    constexpr sampler textureSampler(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 size = u.bounds.zw;
    float radius = min(u.lens.x, min(size.x, size.y) * 0.5);
    float2 p = v.uv * size, center = p - size * 0.5;
    float inside = -roundedDistance(center, size * 0.5, radius);
    if (inside < 0) return float4(0.0);
    float2 q = abs(center) - (size * 0.5 - radius);
    float2 normal = q.x > 0 && q.y > 0 ? normalize(q) * sign(center) :
                    (q.x > q.y ? float2(sign(center.x), 0) : float2(0, sign(center.y)));
    float corner = min(abs(normal.x), abs(normal.y)) * 1.41421356;
    constexpr float band = 22;
    float t = clamp(inside / band, 0.0, 1.0);
    float edge = smoothstep(0.0, 0.23, t) * (1.0 - smoothstep(0.43, 1.0, t));
    float2 offset = normal * mix(min(6.0, 6.0 * u.lens.y), min(12.0, 12.0 * u.lens.y), corner) * edge;
    float2 split = normal * 0.7 * pow(edge, 1.35) * (0.5 + 0.5 * corner);
    float2 screen = u.bounds.xy + p;
    float3 color = float3(
        wallpaperColor(wallpaper, textureSampler, screen + offset + split, u.mapping).r,
        wallpaperColor(wallpaper, textureSampler, screen + offset, u.mapping).g,
        wallpaperColor(wallpaper, textureSampler, screen + offset - split, u.mapping).b);
    float softness = u.lens.z;
    if (inside > band) {
        float3 soft = (wallpaperColor(wallpaper, textureSampler, screen + float2(softness, 0), u.mapping) +
                       wallpaperColor(wallpaper, textureSampler, screen - float2(softness, 0), u.mapping) +
                       wallpaperColor(wallpaper, textureSampler, screen + float2(0, softness), u.mapping) +
                       wallpaperColor(wallpaper, textureSampler, screen - float2(0, softness), u.mapping)) * 0.25;
        color = mix(color, soft, smoothstep(band, band + 8.0, inside) * 0.55);
    }
    float3 linear = linearColor(color) * mix(0.98, 0.84, u.appearance.x);
    float light = dot(normal, normalize(float2(-0.55, -0.85)));
    float silhouette = gaussian((inside - 0.8) / 0.7);
    float shoulder = gaussian((t - 0.22) / 0.17);
    float inner = gaussian((t - 0.77) / 0.15);
    float returnLight = gaussian((t - 0.94) / 0.07);
    float rim = 1.0 - smoothstep(0.90, 1.0, t);
    constexpr float relief = 0.52;
    float reflection = rim * relief * (silhouette * 0.11 + shoulder * (0.035 + 0.20 * max(light, 0.0)));
    linear = mix(linear, float3(0.88, 0.94, 1.0), clamp(reflection, 0.0, 0.55));
    linear *= 1.0 - rim * min(0.55, relief * inner * (0.19 + 0.14 * max(-light, 0.0)));
    linear = mix(linear, float3(0.88, 0.94, 1.0), rim * returnLight * 0.055 * relief * max(-light, 0.0));
    linear = mix(linear, protectReading(linear, u.appearance.y), readingMask(p, u.textRect));
    linear = mix(linear, protectReading(linear, u.appearance.z), readingMask(p, u.metaRect));
    float alpha = smoothstep(0.0, 0.8, inside);
    return float4(displayColor(clamp(linear, 0.0, 1.0)) * alpha, alpha);
}
