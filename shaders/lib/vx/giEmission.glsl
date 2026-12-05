#ifndef SOLAS_GI_EMISSION
#define SOLAS_GI_EMISSION
const float giEmissionRange = max(EMISSION_STRENGTH, FLOODFILL_BRIGHTNESS * 16.0);

float giPackEmission(vec3 radiance) {
    #if !defined GENERATED_EMISSION && !defined GI_LABPBR_EMISSION
    return 0.0;
    #else
    if (max(radiance.r, max(radiance.g, radiance.b)) <= 0.0) return 32768.0 / 65535.0;
    uvec3 c = uvec3(sqrt(clamp(radiance / giEmissionRange, 0.0, 1.0)) * 31.0 + 0.5);
    return float(32768u | c.r | (c.g << 5u) | (c.b << 10u)) / 65535.0;
    #endif
}

bool giEmissionValid(float data) {
    return (uint(data * 65535.0 + 0.5) & 32768u) != 0u;
}

vec3 giUnpackEmission(float data) {
    uint bits = uint(data * 65535.0 + 0.5);
    vec3 c = vec3(bits & 31u,(bits >> 5u) & 31u,(bits >> 10u) & 31u) / 31.0;

    return c * c * giEmissionRange;
}
#endif
