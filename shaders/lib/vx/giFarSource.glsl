#ifndef SOLAS_GI_FAR_SOURCE
#define SOLAS_GI_FAR_SOURCE
// Preserve the foliage class, reserve low bits 10 for real terrain emitters.
// Moving models use code 1; late particles use code 65535.
float giFarSourceMarker(float marker, bool emits) {
    uint code = uint(clamp(marker, 0.0, 0.99) * 65535.0 + 0.5);
    return float((code & 65532u) | (emits ? 2u : 0u)) / 65535.0;
}

bool giFarVanillaSource(float marker) {
    return (uint(marker * 65535.0 + 0.5) & 3u) == 2u;
}

// Known vanilla emitting states and always-on light materials. The latter
// must still seed the far field when a renderer advertises the attribute but
// reports zero. Switchable mixed groups keep their real zero below.
bool giFarKnownVanillaSource(int id) {
    return id == 3 || (id >= 7 && id <= 9) || id == 11 || id == 12 ||
           id == 13 || id == 15 || id == 16 || id == 42 || id == 60 ||
           id == 83 || id == 84 || (id >= 95 && id <= 102) ||
           (id >= 105 && id <= 107) || id == 109 ||
           (id >= 125 && id <= 150);
}

// Compatibility for missing/unreliable emission attributes: additionally
// allow known vanilla emitters in mixed vanilla/modded material groups.
// Ambiguous vanilla redstone/sensor groups and decorative iPBR are excluded.
bool giFarMappedVanillaSource(int id) {
    return giFarKnownVanillaSource(id) || (id >= 5 && id <= 12) ||
           (id >= 31 && id <= 34) || id == 41;
}

bool giFarTerrainSource(int id, float blockEmission) {
    // Iris' reconstructed terrain attribute contains integer light levels
    // 0..15. Generic draws can instead carry -1 or a missing vec4's W=127.
    // Accepting every positive value makes that default seed all terrain.
    bool validEmission = !isnan(blockEmission) && !isinf(blockEmission)
                      && blockEmission >= 0.0 && blockEmission <= 15.01
                      && abs(blockEmission - floor(blockEmission + 0.5)) < 0.01;
    bool emits = validEmission && blockEmission > 0.5;
#if defined IRIS_FEATURE_BLOCK_EMISSION_ATTRIBUTE && !defined GI_FAR_MAPPED_SOURCES
    return emits || (validEmission ? giFarKnownVanillaSource(id) : giFarMappedVanillaSource(id));
#else
    return emits || giFarMappedVanillaSource(id);
#endif
}
#endif
