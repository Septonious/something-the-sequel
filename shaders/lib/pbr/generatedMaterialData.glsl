#ifndef SOLAS_GENERATED_MATERIAL_DATA_GLSL
#define SOLAS_GENERATED_MATERIAL_DATA_GLSL
#include "/lib/util/octNormal.glsl"

vec3 pbrF0(vec3 albedo, float metalness, float dielectric) {
    return mix(vec3(dielectric), clamp(pow(clamp(albedo, 0.0, 1.0), vec3(2.2)) * 0.86, vec3(0.0), vec3(0.88)), clamp(metalness, 0.0, 1.0));
}

vec3 pbrFresnel(vec3 f0, vec3 normal, vec3 viewPos) {
    return mix(f0, vec3(1.0), pow5(clamp(1.0 + dot(normal, normalize(viewPos)), 0.0, 1.0)));
}

// Smoothness is one minus perceptual roughness; the GGX alpha is its square.
// Generated matte materials retain a restrained environment lobe. Authored
// LabPBR materials keep their existing override behavior and conductor response.
float pbrLobe(float smoothness, bool metal) {
    #ifdef LABPBR_SPECULAR
    return metal ? 1.0 : smoothstep(0.34, 0.37, smoothness);
    #else
    return metal ? mix(0.35, 1.0, smoothstep(0.14, 0.60, smoothness)) : smoothstep(0.10, 0.55, smoothness);
    #endif
}

vec3 pbrReflectionWeight(vec3 f0, vec3 normal, vec3 viewPos, float smoothness, bool metal) {
    float NoV = clamp(-dot(normal, normalize(viewPos)), 0.0, 1.0);
    vec4 r = (1.0 - smoothness) * vec4(-1.0, -0.0275, -0.572, 0.022) + vec4(1.0, 0.0425, 1.04, -0.04);
    float bias = min(r.x * r.x, exp2(-9.28 * NoV)) * r.x + r.y;
    vec2 scale = vec2(-1.04, 1.04) * bias + r.zw;
    return clamp((f0 * scale.x + scale.y) * pbrLobe(smoothness, metal) * SPECULAR_STRENGTH, 0.0, 1.0);
}

// A visible-normal GGX sample has BRDF/pdf = Fresnel(V.H) * G1(L).
// Divide this response by pbrReflectionWeight only when storing demodulated
// radiance; the resolve multiplies it back once. Ignoring visibility turns
// below-horizon samples into extra mirror energy; applying it on top of the
// integrated split-sum weight instead would count masking twice.
vec3 pbrSampleResponse(vec3 f0, vec3 incident, vec3 direction, float visibility, float smoothness, bool metal) {
    float voH = sqrt(clamp(0.5 - 0.5 * dot(incident, direction), 0.0, 1.0));
    vec3 fresnel = mix(f0, vec3(1.0), pow5(1.0 - voH));
    return clamp(fresnel * visibility * pbrLobe(smoothness, metal) * SPECULAR_STRENGTH, 0.0, 1.0);
}

// Independently scrambled low-discrepancy sequences avoid the old Bayer
// checkerboard becoming visible when only one staggered ray is evaluated.
vec2 pbrSampleNoise(ivec2 pixel, int sampleIndex) {
    uvec2 h = uvec2(pixel) * uvec2(1597334677u, 3812015801u);
    uint seed = h.x ^ h.y ^ 0x9e3779b9u;
    seed ^= seed >> 16u;
    seed *= 2246822519u;
    seed ^= seed >> 13u;
    uvec2 bits = uvec2(seed, seed ^ 0x68bc21ebu) * uvec2(3266489917u, 668265263u);
    bits ^= bits >> 16u;
    vec2 shift = vec2(bits & 0x00ffffffu) * (1.0 / 16777216.0);
    return fract(shift + vec2(0.7548776662, 0.5698402910) * float(sampleIndex & 4095));
}

// Blue-noise spatial proposals make a compact reconstruction neighborhood
// cover the lobe more evenly than independent white-noise pixels. Keep the
// two-argument hash for stable kernel orientation and non-textured callers.
vec2 pbrSampleNoise(ivec2 pixel, int sampleIndex, sampler2D noiseTexture) {
    ivec2 size = textureSize(noiseTexture, 0);
    ivec2 a = ivec2(mod(vec2(pixel), vec2(size)));
    ivec2 b = ivec2(mod(vec2(pixel.yx + ivec2(173, 79)), vec2(size)));
    vec2 shift = vec2(texelFetch(noiseTexture, a, 0).b, texelFetch(noiseTexture, b, 0).b);
    return fract(shift + vec2(0.7548776662, 0.5698402910) * float(sampleIndex & 4095));
}

vec4 pbrEncode(vec3 normal, float smoothness, float sky, vec3 f0, float puddle, bool terrain, bool metal) {
    uint properties = uint(clamp(smoothness, 0.0, 1.0) * 127.0 + 0.5) | (uint(metal) << 7u) |
        (uint(clamp(sky, 0.0, 1.0) * 31.0 + 0.5) << 8u) | (uint(clamp(puddle, 0.0, 1.0) * 7.0 + 0.5) << 13u);
    uvec3 colour = uvec3(sqrt(clamp(f0, 0.0, 1.0)) * 31.0 + 0.5);
    uint reflectance = colour.r | (colour.g << 5u) | (colour.b << 10u) | (uint(terrain) << 15u);
    return vec4(float(properties) / 65535.0, pbrOctEncode(normal), float(reflectance) / 65535.0);
}

uint pbrProperties(vec4 data) {
    return uint(data.r * 65535.0 + 0.5);
}

uint pbrReflectance(vec4 data) {
    return uint(data.a * 65535.0 + 0.5);
}

float pbrSmoothness(vec4 data) {
    return float(pbrProperties(data) & 127u) / 127.0;
}

bool pbrMetal(vec4 data) {
    return (pbrProperties(data) & 128u) != 0u;
}

float pbrSky(vec4 data) {
    return float((pbrProperties(data) >> 8u) & 31u) / 31.0;
}

float pbrPuddle(vec4 data) {
    return float(pbrProperties(data) >> 13u) / 7.0;
}

bool pbrTerrain(vec4 data) {
    return (pbrReflectance(data) & 32768u) != 0u;
}

vec4 pbrEncodeTerrain(vec3 shading, vec3 geometry, float smoothness, float sky, vec3 f0, float puddle, bool metal) {
    vec4 data = pbrEncode(shading, smoothness, sky, f0, puddle, true, metal);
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
    return pow2(vec3(bits & 31u,(bits >> 5u) & 31u,(bits >> 10u) & 31u) / 31.0);
}

vec3 pbrReflectionDirection(vec3 incident, vec3 shading, vec3 geometry) {
    vec3 direction = reflect(incident, shading);

    if (dot(direction, geometry) <= 0.001) direction = reflect(incident, geometry);
    return normalize(direction);
}

// Density of the reflected visible-normal GGX proposal. This is separate
// from its Fresnel/visibility response so another proposal can share one ray
// with the correct mixture weight instead of adding specular light twice.
float pbrRoughPdf(vec3 incident, vec3 normal, vec3 direction, float smoothness) {
    float noV = max(-dot(normal, incident), 0.001);
    vec3 halfVector = direction - incident;
    float halfLength2 = dot(halfVector, halfVector);
    if (halfLength2 < 0.000001 || dot(normal, direction) <= 0.001) return 0.0;
    float noH = max(dot(normal, halfVector) * inversesqrt(halfLength2), 0.0);
    float alpha2 = pow2(max(pow2(1.0 - smoothness), 0.002));
    float denominator = 1.0 - noH * noH * (1.0 - alpha2);
    float distribution = alpha2 / (3.14159265359 * denominator * denominator);
    return distribution / (2.0 * (noV + sqrt(alpha2 + (1.0 - alpha2) * noV * noV)));
}

// GGX visible-normal sampling in the shading frame. The complete unit disk
// is required; truncating it narrows rough lobes and introduces mirror bias.
vec3 pbrRoughDirection(vec3 incident, vec3 normal, vec3 geometry, float smoothness, vec2 u, out float visibility) {
    vec3 mirror = pbrReflectionDirection(incident, normal, geometry);
    float alpha = max(pow2(1.0 - smoothness), 0.002);
    visibility = 1.0;
    vec3 tangent = normalize(cross(abs(normal.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0), normal));
    vec3 bitangent = cross(normal, tangent);
    vec3 view = -incident;
    vec3 v = vec3(dot(view, tangent), dot(view, bitangent), max(dot(view, normal), 0.001));
    vec3 vh = normalize(vec3(alpha * v.xy, v.z));
    float lensq = dot(vh.xy, vh.xy);
    vec3 t1 = lensq > 0.000001 ? vec3(-vh.y, vh.x, 0.0) * inversesqrt(lensq) : vec3(1.0, 0.0, 0.0);
    vec3 t2 = cross(vh, t1);
    float radius = sqrt(u.x);
    float angle = u.y * 6.28318531;
    vec2 disk = radius * vec2(cos(angle), sin(angle));
    disk.y = mix(sqrt(max(1.0 - disk.x * disk.x, 0.0)), disk.y, 0.5 * (1.0 + vh.z));
    vec3 nh = disk.x * t1 + disk.y * t2 + sqrt(max(1.0 - dot(disk, disk), 0.0)) * vh;
    vec3 h = normalize(vec3(alpha * nh.xy, max(nh.z, 0.0)));
    h = tangent * h.x + bitangent * h.y + normal * h.z;
    vec3 direction = reflect(incident, h);
    float noL = dot(normal, direction);

    if (dot(direction, geometry) <= 0.001 || noL <= 0.001) {
        visibility = 0.0;

        return mirror;
    }

    visibility = 2.0 * noL / (noL + sqrt(alpha * alpha + (1.0 - alpha * alpha) * noL * noL));
    return normalize(direction);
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
