#ifndef SOLAS_GI_APPLY
#define SOLAS_GI_APPLY
vec3 giAmbientDelta(vec4 gi, float ambientWeight, float fade, vec3 viewPos) {
    #ifdef END
    // The End has no diffuse luminous atmosphere. Visibility in gi.a is
    // geometry metadata, not incoming sky radiance. Only traced RGB may add
    // light; the low base ambient is already applied by surface lighting.
    return max(gi.rgb, vec3(0.0)) * GI_STRENGTH;
    #else
    vec3 skyAmbient = ambientCol * (1.0 - clamp(dot(normalize(viewPos), lightVec), 0.0, 1.0) * 0.5);
    vec3 ambient = skyAmbient * mix(ambientWeight, gi.a * GI_SKY_INTENSITY * mix(ambientWeight, clamp(ambientWeight * 8.0, 0.0, 1.0), fade), GI_SKY_SHADOW) + gi.rgb * GI_STRENGTH;
    vec3 tinted = ambient + gi.rgb * GI_STRENGTH * (GI_COLOR - 1.0);

    return tinted * dot(ambient, vec3(0.2126, 0.7152, 0.0722)) / max(dot(tinted, vec3(0.2126, 0.7152, 0.0722)), 0.000001) - skyAmbient * ambientWeight;
    #endif
}
#endif
