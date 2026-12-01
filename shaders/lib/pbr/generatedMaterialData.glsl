#ifndef SOLAS_GENERATED_MATERIAL_DATA_GLSL
#define SOLAS_GENERATED_MATERIAL_DATA_GLSL
vec2 pbrOctEncode(vec3 n) {
    n /= max(dot(abs(n), vec3(1.0)), 0.000001);
    if (n.z < 0.0) n.xy = (1.0 - abs(n.yx)) * (step(vec2(0.0), n.xy) * 2.0 - 1.0);
    return n.xy * 0.5 + 0.5;
}

vec3 pbrOctDecode(vec2 v) {
    vec2 p = v * 2.0 - 1.0;
    vec3 n = vec3(p, 1.0 - abs(p.x) - abs(p.y));
    n.xy -= (step(vec2(0.0), n.xy) * 2.0 - 1.0) * max(-n.z, 0.0);
    return normalize(n);
}

vec3 pbrF0(vec3 albedo, float metalness) {
    return mix(vec3(0.04), clamp(pow(clamp(albedo, 0.0, 1.0), vec3(2.2)) * 0.86, vec3(0.0), vec3(0.88)), clamp(metalness, 0.0, 1.0));
}

vec3 pbrFresnel(vec3 f0, vec3 normal, vec3 viewPos) {
    return mix(f0, vec3(1.0), pow5(clamp(1.0 + dot(normal, normalize(viewPos)), 0.0, 1.0)));
}

// Smoothness selects the lobe width; F0 controls its energy. Very matte
// generated materials use only the analytic highlight, not expensive world rays.
float pbrLobe(float smoothness) {
    return smoothstep(0.10, 0.35, smoothness);
}

vec3 pbrReflectionWeight(vec3 f0, vec3 normal, vec3 viewPos, float smoothness) {
    return clamp(pbrFresnel(f0, normal, viewPos) * pbrLobe(smoothness) * SPECULAR_STRENGTH, 0.0, 1.0);
}

vec4 pbrEncode(vec3 normal, float smoothness, float sky, vec3 f0, float puddle, bool terrain) {
    uint properties = uint(clamp(smoothness, 0.0, 1.0) * 255.0 + 0.5) |
        (uint(clamp(sky, 0.0, 1.0) * 31.0 + 0.5) << 8u) | (uint(clamp(puddle, 0.0, 1.0) * 7.0 + 0.5) << 13u);
    uvec3 colour = uvec3(sqrt(clamp(f0, 0.0, 1.0)) * 31.0 + 0.5);
    uint reflectance = colour.r | (colour.g << 5u) | (colour.b << 10u) | (uint(terrain) << 15u);
    return vec4(float(properties) / 65535.0, pbrOctEncode(normal), float(reflectance) / 65535.0);
}

uint pbrProperties(vec4 data) { return uint(data.r * 65535.0 + 0.5); }
uint pbrReflectance(vec4 data) { return uint(data.a * 65535.0 + 0.5); }
float pbrSmoothness(vec4 data) { return float(pbrProperties(data) & 255u) / 255.0; }
float pbrSky(vec4 data) { return float((pbrProperties(data) >> 8u) & 31u) / 31.0; }
float pbrPuddle(vec4 data) { return float(pbrProperties(data) >> 13u) / 7.0; }
bool pbrTerrain(vec4 data) { return (pbrReflectance(data) & 32768u) != 0u; }
vec4 pbrEncodeTerrain(vec3 shading, vec3 geometry, float smoothness, float sky, vec3 f0, float puddle) {
    vec4 data = pbrEncode(shading, smoothness, sky, f0, puddle, true);
    vec3 n = abs(geometry);
    int axis = n.x >= n.y && n.x >= n.z ? 0 : (n.y >= n.z ? 1 : 2);
    uint face = n[axis] >= 0.9999 ? uint(axis * 2 + int(geometry[axis] < 0.0)) : 7u;
    uvec2 normalBits = uvec2(clamp(data.gb, 0.0, 1.0) * 16383.0 + 0.5);
    normalBits.x |= (face & 3u) << 14u;
    normalBits.y |= (face >> 2u) << 14u;
    data.gb = vec2(normalBits) / 65535.0;
    return data;
}

vec3 pbrDecodeNormal(vec4 data) {
    if (!pbrTerrain(data)) return pbrOctDecode(data.gb);
    uvec2 normalBits = uvec2(data.gb * 65535.0 + 0.5);
    return pbrOctDecode(vec2(normalBits & 16383u) / 16383.0);
}

vec3 pbrGeometryNormal(vec4 data) {
    if (!pbrTerrain(data)) return vec3(0.0);
    uvec2 normalBits = uvec2(data.gb * 65535.0 + 0.5);
    uint face = (normalBits.x >> 14u) | ((normalBits.y >> 14u) << 2u);
    if (face >= 6u) return vec3(0.0);
    vec3 n = vec3(0.0);
    n[int(face >> 1u)] = (face & 1u) != 0u ? -1.0 : 1.0;
    return n;
}

vec3 pbrDecodeF0(vec4 data) {
    uint bits = pbrReflectance(data);
    return pow2(vec3(bits & 31u, (bits >> 5u) & 31u, (bits >> 10u) & 31u) / 31.0);
}

// Keep geometric visibility and proposal PDFs unchanged; limit grazing-angle variance.
float pbrNormalWeight(vec3 geometry, vec3 shading, vec3 direction) {
    if (dot(geometry, shading) > 0.9999) return 1.0;
    float cosine = dot(geometry, direction);
    if (cosine <= 0.0) return 0.0;
    float weight = max(dot(shading, direction), 0.0) / max(cosine, 0.05);
    return min(weight, 2.0) * (2.0 / (1.0 + max(dot(geometry, shading), 0.0)));
}

#endif
