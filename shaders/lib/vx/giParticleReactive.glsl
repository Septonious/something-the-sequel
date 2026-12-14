#ifndef SOLAS_GI_PARTICLE_REACTIVE
#define SOLAS_GI_PARTICLE_REACTIVE
// The early/fallback path uses 0.45; the dedicated late particle pass uses 1.
// Both tags must reject temporal reuse. Neither represents static foliage.
bool giParticleReactive(float marker) {
    return marker > 0.995 || (marker > 0.4 && marker < 0.5);
}
#endif
