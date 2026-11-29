#if VOLUMETRICS_RESOLUTION == 4
#define VOLUMETRICS_SHIFT 2
#elif VOLUMETRICS_RESOLUTION == 2
#define VOLUMETRICS_SHIFT 1
#else
#define VOLUMETRICS_SHIFT 0
#endif

ivec2 getVolumetricSubPixel() {
    ivec2 subPixel = ivec2(0);
    #if defined TAA && VOLUMETRICS_RESOLUTION > 1
    subPixel = ivec2(((frameCounter + 1) >> 1) & 1, frameCounter & 1);
    #if VOLUMETRICS_RESOLUTION == 4
    subPixel = subPixel * 2 + ivec2((((frameCounter >> 2) + 1) >> 1) & 1, (frameCounter >> 2) & 1);
    #endif
    #endif
    return subPixel;
}

ivec2 getVolumetricPixel() {
    return ivec2(gl_FragCoord.xy) * VOLUMETRICS_RESOLUTION + getVolumetricSubPixel();
}

#if VOLUMETRICS_RESOLUTION > 1
ivec2 getVolumetricTapCell(ivec2 cell, int i) {
    return clamp(cell + ivec2(i & 1, i >> 1), ivec2(0), textureSize(depthtex0, 0) / VOLUMETRICS_RESOLUTION - 1);
}

vec4 getVolumetricTapWeights(ivec2 pixel, float depth, float maxDistance, bool soften, out ivec2 cell) {
    ivec2 subPixel = getVolumetricSubPixel();
    ivec2 aligned = pixel - subPixel;
    ivec2 remainder = aligned & (VOLUMETRICS_RESOLUTION - 1);
    ivec2 onSample = soften ? ivec2(equal(remainder, ivec2(0))) : ivec2(0);
    int tieBreak = (pixel.x >> VOLUMETRICS_SHIFT) + (pixel.y >> VOLUMETRICS_SHIFT);
    #ifdef TAA
        tieBreak += frameCounter >> (VOLUMETRICS_SHIFT * 2);
    #endif

    cell = (aligned >> VOLUMETRICS_SHIFT) - onSample * ivec2(tieBreak & 1, (tieBreak >> 1) & 1);

    vec2 blend = mix(vec2(remainder) / float(VOLUMETRICS_RESOLUTION), vec2(0.5), vec2(onSample));
    vec2 depthScale = vec2(gbufferProjectionInverse[2][3] * 2.0, gbufferProjectionInverse[3][3] - gbufferProjectionInverse[2][3]);
    float linearDepth = min(1.0 / (depth * depthScale.x + depthScale.y), maxDistance);
    vec4 weights = vec4(0.0);

    for (int i = 0; i < 4; i++) {
        float tapDepth = min(1.0 / (texelFetch(depthtex0, getVolumetricTapCell(cell, i) * VOLUMETRICS_RESOLUTION + subPixel, 0).r * depthScale.x + depthScale.y), maxDistance);
        float depthDelta = (tapDepth - linearDepth) / (tapDepth + linearDepth);
        vec2 tapBlend = mix(1.0 - blend, blend, vec2(i & 1, i >> 1));

        weights[i] = tapBlend.x * tapBlend.y / (0.001 + depthDelta * depthDelta);
    }

    return weights / (weights.x + weights.y + weights.z + weights.w);
}
#endif
