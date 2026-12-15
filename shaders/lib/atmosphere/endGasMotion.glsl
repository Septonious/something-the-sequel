#ifndef SOLAS_END_GAS_MOTION
#define SOLAS_END_GAS_MOTION

const float endGasBurstRadius = 0.76;
const float endGasBirthRadius = 0.02;
const float endGasBurstWidth = 0.186;

vec3 endGasLocalDirection(vec3 direction, vec3 axis) {
    vec3 reference = abs(axis.y) < 0.9 ? vec3(0, 1, 0) : vec3(1, 0, 0);
    vec3 tangent = normalize(cross(reference, axis));
    return vec3(dot(direction, tangent), dot(direction, cross(axis, tangent)), dot(direction, axis));
}

float endGasFront(vec2 azimuth, float radius, float seed) {
    float angle = dot(azimuth, azimuth) > 0.00000001 ? atan(azimuth.y, azimuth.x) : 0.0;
    vec4 waves = sin(angle * vec4(1.0, 3.0, 7.0, 11.0)
                  + seed * vec4(13.7, 29.3, 41.1, 53.9) + vec4(0.7, 1.9, 3.1, 4.7));
    // The mask writer and visible gas share this immutable directional shape.
    return radius * (0.96 + dot(waves, vec4(0.10, 0.085, 0.045, 0.025)));
}

// Lower bound of the front over a spherical footprint around this direction.
// It protects every point a bilinear mask texel can affect, not only its center.
float endGasSupportedFront(vec3 local, float radius, float seed, float angularSupport) {
    float minimumFront = radius * 0.705;
    float sineRadius = length(local.xy);
    if (sineRadius <= sin(angularSupport)) return minimumFront;
    float azimuthSpread = asin(clamp(sin(angularSupport) / sineRadius, 0.0, 1.0));
    vec4 maximumWaveChange = min(vec4(2.0), vec4(1.0, 3.0, 7.0, 11.0) * azimuthSpread);
    float maximumChange = radius * dot(maximumWaveChange, vec4(0.10, 0.085, 0.045, 0.025));
    return max(minimumFront, endGasFront(local.xy, radius, seed) - maximumChange);
}

#endif
