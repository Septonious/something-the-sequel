#ifndef SOLAS_GI_SOURCE
#define SOLAS_GI_SOURCE
// Mean linear emissive RGB, nontransparent vanilla 1.21.8 texture texels.
vec3 giSourceReference(int id) {
    if (id == 5) return vec3(0.1278, 0.0855, 0.0334);

    if (id == 6) return vec3(0.0532, 0.1502, 0.1556);

    if (id == 7) return vec3(0.3376, 0.3085, 0.2703);

    if (id == 8) return vec3(0.30, 0.40, 0.36); // approximate animated sea lantern
    if (id == 9) return vec3(0.2069, 0.1406, 0.0752);

    if (id == 95) return vec3(0.6157, 0.2634, 0.0943); // shroomlight
    if (id == 32) return vec3(0.2324, 0.2004, 0.0952);

    if (id == 33) return vec3(0.1485, 0.2009, 0.1458);

    if (id == 34) return vec3(0.2039, 0.1799, 0.1825);
    return vec3(0.0);
}

bool giCalibratedSource(int id) {
    return id == 80 || id == 100 || giSourceReference(id).r > 0.0;
}

float giSourceGain(int id) {
    return (id == 5 || id == 6 || id == 7 || id == 83 || id == 84) ? 3.5 : 1.0;
}

vec3 giSourceMean(int id, vec3 configured) {
    // Apply chorus excitation on read, keeping the emitter grid stable during
    // the pulse instead of marking every flower as an edited block each frame.
    float flash = id == 80 ? chorusFlashBoost() : 1.0;
    return configured * (FLOODFILL_BRIGHTNESS * giSourceGain(id) * flash);
}

vec3 giSourcePixel(int id, vec3 configured, vec3 raw) {
    if (id == 100) {
        // Use the eye's hue for transported light. Multiplying the source by
        // the whole chest/lock albedo made the model emit strong yellow-green.
        float eye = dot(max(raw, vec3(0.0)), vec3(0.2126, 0.7152, 0.0722)) / 0.12;
        return configured * FLOODFILL_BRIGHTNESS * clamp(eye, 0.0, 1.0);
    }

    if (id == 80) {
        // Keep the per-texel bright-center mask and its texture variations,
        // but never tint the emitted light with the flower's purple shell.
        float center = dot(max(raw, vec3(0.0)), vec3(0.2126, 0.7152, 0.0722)) / 0.125;
        // The visible emission mask already contains chorusFlashBoost().
        // Do not multiply it twice when encoding the same source for GI.
        return configured * FLOODFILL_BRIGHTNESS * clamp(center, 0.0, 2.0 * chorusFlashBoost());
    }
    vec3 reference = giSourceReference(id);

    if (reference.r <= 0.0) return raw * EMISSION_STRENGTH;
    return giSourceMean(id, configured) * clamp(raw / max(reference, vec3(0.015)), vec3(0.0), vec3(8.0));
}
#endif
