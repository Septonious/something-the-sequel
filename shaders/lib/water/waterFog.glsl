vec4 getWaterFog(inout vec3 colorMult, vec3 viewPos) {
    // Absorption removes radiance; the ambient scattering source is separate.
    float opticalDepth = length(viewPos) * (- (WATER_FOG_EXPONENT) * WATER_FOG_DENSITY / 6.0);
    colorMult *= exp(-opticalDepth * vec3(0.09, 0.025, 0.012));
    float fog = 1.0 - exp(-opticalDepth * 0.035);
    vec3 waterFogColor = waterColor;

    #ifdef OVERWORLD
    waterFogColor = mix(waterFogColor, weatherCol.rgb * 0.25, wetness * 0.25);

    if (isEyeInWater == 1) {
        // Ambient scattering only. Directional sunlight belongs to the shadowed
        // volumetric pass, not an unoccluded view-dependent glare term.
        waterFogColor *= (0.035 + sunVisibility * 0.16) * (0.15 + eBS * 0.85);
    }
    #endif

    waterFogColor *= 0.5 * (1.0 - fog * 0.35) * (1.0 - blindFactor);
    #if MC_VERSION >= 11900
    waterFogColor *= 1.0 - darknessFactor;
    #endif
    return vec4(waterFogColor, fog);
}
