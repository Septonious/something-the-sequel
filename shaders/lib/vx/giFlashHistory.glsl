#ifndef SOLAS_GI_FLASH_HISTORY
#define SOLAS_GI_FLASH_HISTORY

#ifdef END
// End reuses the ordinary rare-energy bank for a separate, unit-intensity
// flash response. Block/ambient radiance never enters this bank, and the flash
// never enters the persistent GI, world cache or full-resolution seen history.
ivec2 giFlashHistoryAddress(ivec2 pixel, ivec2 size, int frame) {
    return clamp(pixel, ivec2(0), size - 1) + ivec2(0, (frame & 1) * size.y);
}

ivec2 giFlashDisplayAddress(ivec2 pixel, ivec2 size, int frame) {
    #ifdef GI_REUSE
    // The previous reservoir-state bank is dead after gather. The last display
    // pass can use it until next frame's gather writes that bank again.
    return clamp(pixel, ivec2(0), size - 1) + ivec2(size.x * 2, (1 - (frame & 1)) * size.y);
    #else
    return giFlashHistoryAddress(pixel, size, frame);
    #endif
}

vec4 giFlashAccumulate(vec4 history, vec3 sampleLight, float step, float limit) {
    if (!(getEndFlashStrength() > 0.0)) return vec4(0.0);

    if (!(previousEndFlashIntensity > 0.0) || any(isnan(history)) || any(isinf(history))) history = vec4(0.0);
    if (any(isnan(sampleLight)) || any(isinf(sampleLight))) sampleLight = vec3(0.0);

    // Skipped/check-only paths retain the previous estimate without inventing
    // another observation. A real dark hit is a valid zero-valued sample.
    if (!(step > 0.0)) return history;

    float age = clamp(history.a, 0.0, max(limit, 0.0));
    float alpha = min(step / (age + step), 1.0);
    return vec4(mix(history.rgb, max(sampleLight, vec3(0.0)), alpha), min(age + step, 250.0));
}
#endif

#endif
