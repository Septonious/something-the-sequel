#ifndef SOLAS_GI_MOVING_EMISSION
#define SOLAS_GI_MOVING_EMISSION
// This marker covers the complete dynamic model. Only nonzero encoded RGB emits.
const float giMovingMarker = 1.0 / 65535.0;
const float giMovingScale = 256.0;
const float giMovingAreaReference = 64.0;

bool giIsMovingEmitter(float marker) {
    return abs(marker - giMovingMarker) < 0.5 / 65535.0;
}

// RGB565 with sqrt encoding. Moving radiance is independent of the static
// lamp calibration, and the marker disambiguates it from normal GI emission.
float giPackMovingEmission(vec3 radiance) {
    vec3 c = sqrt(clamp(radiance / EMISSION_STRENGTH, 0.0, 1.0));
    uvec3 b = uvec3(c * vec3(31.0, 63.0, 31.0) + 0.5);
    return float(b.r | (b.g << 5u) | (b.b << 11u)) / 65535.0;
}

vec3 giUnpackMovingEmission(float data) {
    uint b = uint(data * 65535.0 + 0.5);
    vec3 c = vec3(b & 31u,(b >> 5u) & 63u, b >> 11u) / vec3(31.0, 63.0, 31.0);

    return c * c * EMISSION_STRENGTH;
}

// Preserve actual sprite depth even for translucent particles that never write depthtex0.
vec2 giPackMovingDepth(float depth) {
    uint b = floatBitsToUint(depth);
    return vec2(b & 65535u, b >> 16u) / 65535.0;
}

float giUnpackMovingDepth(vec2 packedDepth) {
    uvec2 b = uvec2(packedDepth * 65535.0 + 0.5);
    return uintBitsToFloat(b.x | (b.y << 16u));
}
#endif
