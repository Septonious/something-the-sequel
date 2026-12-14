#ifndef SOLAS_WATER_OPTICS
#define SOLAS_WATER_OPTICS

struct WaterOptics {
    vec3 transmittance;
    vec3 scattering;
};

struct WaterMedium {
    vec3 extinction;
    vec3 scatteringAlbedo;
};

vec3 getWaterTint(vec3 biomeWaterColor) {
    vec3 tint = vec3(WATER_R, WATER_G, WATER_B) / 255.0;
    #ifdef VANILLA_WATER
    vec3 biomeTint = clamp(biomeWaterColor / max(maxOf(biomeWaterColor), 0.0001), 0.0, 1.0);
    tint *= mix(vec3(1.0), biomeTint, 0.25);
    #endif
    // Native water vertex colors and underwater fogColor are different
    // palettes. Custom water uses one configured spectrum on both sides.
    return tint;
}

vec3 getWaterAmbientLight(vec2 lightmap) {
    lightmap = clamp(lightmap, 0.0, 1.0);
    float blockLight = pow6(lightmap.x * lightmap.x) * 2.0 + max(lightmap.x - 0.05, 0.0);
          blockLight *= blockLight * 0.5;

    #if defined OVERWORLD
    vec3 skyLight = ambientCol * lightmap.y * lightmap.y;
    #elif defined END
    vec3 skyLight = ambientCol;
    #else
    vec3 skyLight = netherColSqrt * netherColSqrt * 0.035;
    #endif

    // The medium scatters incident radiance. There is no independent night or
    // cave brightness floor; block light can still illuminate enclosed water.
    return max(skyLight + blockLightCol * blockLight, vec3(0.0));
}

WaterMedium getWaterMedium(vec3 tint) {
    WaterMedium medium;
    medium.extinction = vec3(0.0);
    medium.scatteringAlbedo = vec3(0.0);
    #ifdef WATER_FOG
    float density = max(-(WATER_FOG_EXPONENT) * WATER_FOG_DENSITY / 6.0, 0.0) * (2.0 * WATER_A);
    vec3 rejectedColor = vec3(1.0) - clamp(tint, 0.0, 1.0);
    // Neutral absorption removes more green/blue energy at depth, rather than
    // leaving a saturated blue channel behind as red light disappears.
    vec3 absorption = vec3(0.050) + 0.060 * rejectedColor * rejectedColor;
    const float scattering = 0.025;
    vec3 extinction = absorption + scattering;
    medium.extinction = density * extinction;
    medium.scatteringAlbedo = tint * tint * (WATER_I * WATER_I) * (scattering / extinction);
    #endif
    return medium;
}

vec3 getWaterScatteringWeight(WaterMedium medium, inout vec3 transmittance, float pathLength) {
    vec3 nextTransmittance = transmittance * exp(-max(pathLength, 0.0) * medium.extinction);
    vec3 weight = (transmittance - nextTransmittance) * medium.scatteringAlbedo;
    transmittance = nextTransmittance;
    return weight;
}

vec3 getWaterDirectionalLight(vec3 sourceColor, float viewLightCosine) {
    // A broad, bounded lobe. The same source is used through the surface and
    // below it; enabling the shadowed raymarch must not add another blue fog.
    float phase = 0.75 + 0.75 * pow4(clamp(viewLightCosine, 0.0, 1.0));
    // Normalize the user strength around its default 0.40, with the same
    // response in the surface, shadowed volume and analytic fallback paths.
    return max(sourceColor, vec3(0.0)) * (0.625 * VL_STRENGTH * phase);
}

float getWaterDirectionalTimeResponse(float sunVisibility, float timeBrightness) {
    // Retain the water-specific moonlight reduction, and the user's daylight
    // controls, without the air-only forward boost or cave-density factors.
    return mix(VL_NIGHT * 0.18, mix(VL_MORNING_EVENING, VL_DAY, timeBrightness), sunVisibility);
}

WaterOptics getWaterOptics(float pathLength, vec3 tint, vec3 illumination) {
    WaterOptics result;
    result.transmittance = vec3(1.0);
    result.scattering = vec3(0.0);

    // Surface transmission, underwater fog, reflections and directional VL
    // all integrate this same RGB medium. Extinction is applied exactly once.
    vec3 weight = getWaterScatteringWeight(getWaterMedium(tint), result.transmittance, pathLength);
    result.scattering = max(illumination, vec3(0.0)) * weight;
    result.scattering *= 1.0 - clamp(blindFactor, 0.0, 1.0);
    #if MC_VERSION >= 11900
    result.scattering *= 1.0 - clamp(darknessFactor, 0.0, 1.0);
    #endif
    return result;
}

vec4 getWaterBlendLayer(vec3 resolvedColor, vec3 backgroundColor, vec3 transmittance) {
    // The render target blends in display space. Resolve spectral transmission
    // in linear space first, then recover a layer which reproduces that result
    // over the opaque capture. Other translucent layers retain normal blending.
    float alpha = clamp(1.0 - minOf(transmittance), 0.025, 1.0);
    vec3 layer = max(resolvedColor - backgroundColor * (1.0 - alpha), vec3(0.0)) / alpha;

    return vec4(layer, alpha);
}

#endif
