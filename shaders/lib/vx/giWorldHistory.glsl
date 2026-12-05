#ifndef SOLAS_GI_WORLD_HISTORY
#define SOLAS_GI_WORLD_HISTORY
// The existing bottom three atlas columns contain a persistent radiance prior.
// Read only in gather; publish only in the later display pass. The checksum
// rejects torn records if different invocations collide in the same slot.
uint giWorldHistoryMix(uint x) {
    x ^= x >> 16u;
    x *= 0x7feb352du;
    x ^= x >> 15u;
    x *= 0x846ca68bu;

    return x ^ (x >> 16u);
}

ivec2 giWorldHistoryAddress(vec3 world, int face, float pitch, ivec2 size, vec3 jitter, out float key) {
    // Stable world bins, independent of pixel RNG and camera translation.
    int scale = 1 << int(clamp(floor(-log2(pitch)), 0.0, 10.0));
    vec3 n = vec3(0.0);
    n[face >> 1] = 1.0 - 2.0 * float(face & 1);
    ivec3 axisScale = ivec3(scale);
    axisScale[face >> 1] = min(scale, 8);
    ivec3 cell = ivec3(floor(cameraPosition)) * axisScale + ivec3(floor((world + fract(cameraPosition) - n * 0.015) * vec3(axisScale) + (jitter - 0.5) * (1.0 - abs(n))));
    uint h = giWorldHistoryMix(uint(cell.x) * 73856093u ^ uint(cell.y) * 19349663u ^ uint(cell.z) * 83492791u ^ uint(face) * 2654435761u ^ uint(scale) * 668265263u);
    key = float(1u + (giWorldHistoryMix(h ^ 0x9e3779b9u) & 0x7fffffu));
    int slot = int(h % uint(size.x * size.y));
    return ivec2((slot % size.x) * 3, size.y * 2 + slot / size.x);
}

float giWorldHistoryChecksum(vec4 light, vec4 meta, float stamp, float age) {
    uvec4 a = floatBitsToUint(light), b = floatBitsToUint(meta);
    uint h = a.x * 0x9e3779b9u ^ a.y * 0x85ebca6bu ^ a.z * 0xc2b2ae35u ^ a.w * 0x27d4eb2fu;
    h ^= b.x * 0x165667b1u ^ b.y * 0xd3a2646cu ^ b.z * 0xfd7046c5u ^ b.w * 0x94d049bbu;
    h ^= floatBitsToUint(stamp) * 0x7feb352du ^ floatBitsToUint(age) * 0x846ca68bu;
    return float(giWorldHistoryMix(h) & 0xffffffu);
}

bool giWorldHistoryFinite(vec4 v) {
    return !any(isnan(v)) && !any(isinf(v));
}
#endif
