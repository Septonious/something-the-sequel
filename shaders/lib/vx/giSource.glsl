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
    return giSourceReference(id).r > 0.0;
}

float giSourceGain(int id) {
    return (id == 5 || id == 6 || id == 7 || id == 83 || id == 84) ? 3.5 : 1.0;
}

vec3 giSourceMean(int id, vec3 configured) {
    return configured * (FLOODFILL_BRIGHTNESS * giSourceGain(id));
}

vec3 giSourcePixel(int id, vec3 configured, vec3 raw) {
    vec3 reference = giSourceReference(id);

    if (reference.r <= 0.0) return raw * EMISSION_STRENGTH;
    return giSourceMean(id, configured) * clamp(raw / max(reference, vec3(0.015)), vec3(0.0), vec3(8.0));
}
#endif
