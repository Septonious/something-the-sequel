// After deferred, colortex11.r == 1 is reserved for particle coverage.
bool giParticleReactive(float marker) {
    return marker > 0.995;
}
