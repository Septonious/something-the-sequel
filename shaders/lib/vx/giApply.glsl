#ifndef SOLAS_GI_APPLY
#define SOLAS_GI_APPLY
vec3 giAmbientDelta(vec4 gi, float ambientWeight, float fade, vec3 viewPos) {
    #ifdef END
    // The End environment has equal radiance in every direction. A cosine
    // hemisphere miss estimator is therefore normalized to one for *every*
    // receiver normal. Replace the existing ambient instead of adding it a
    // second time; an open receiver is identical inside/outside GI coverage.
    // An absent cache has no measured occlusion and retains that same baseline.
    if (any(isnan(gi)) || any(isinf(gi)) || gi.a < 0.0) return vec3(0.0);
    float visibility = mix(1.0, clamp(gi.a, 0.0, 1.0), GI_SKY_SHADOW);
    return endSkyAmbient * ambientWeight * (visibility - 1.0)
        + max(gi.rgb, vec3(0.0)) * GI_STRENGTH;
    #else
    vec3 skyAmbient = ambientCol * (1.0 - clamp(dot(normalize(viewPos), lightVec), 0.0, 1.0) * 0.5);
    vec3 ambient = skyAmbient * mix(ambientWeight, gi.a * GI_SKY_INTENSITY * mix(ambientWeight, clamp(ambientWeight * 8.0, 0.0, 1.0), fade), GI_SKY_SHADOW) + gi.rgb * GI_STRENGTH;
    vec3 tinted = ambient + gi.rgb * GI_STRENGTH * (GI_COLOR - 1.0);

    return tinted * dot(ambient, vec3(0.2126, 0.7152, 0.0722)) / max(dot(tinted, vec3(0.2126, 0.7152, 0.0722)), 0.000001) - skyAmbient * ambientWeight;
    #endif
}
#endif
