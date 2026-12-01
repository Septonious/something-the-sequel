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
#endif
