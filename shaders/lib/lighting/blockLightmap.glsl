#ifndef SOLAS_BLOCK_LIGHTMAP
#define SOLAS_BLOCK_LIGHTMAP

// Native gbuffers remove the lightmap texel offset and cap block light at
// 14/15. Reuse that range for opaque, forward and far-fallback receivers.
// Approximate distance in light levels, with a soft 1.5-block source core.
// This only shapes the vanilla fallback; PT retains geometric transport.
// The squared window reaches zero smoothly at the existing light radius.
float vanillaBlockLightFalloff(float blockLight) {
    if (isnan(blockLight) || isinf(blockLight)) return 0.0;
    float level = clamp(blockLight * (15.0 / 14.0), 0.0, 1.0);
    float distance = (1.0 - level) * 14.0;
    return level * level / (1.0 + 0.45 * distance * distance);
}

#endif
