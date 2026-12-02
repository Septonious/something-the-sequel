#ifndef SOLAS_GI_CACHE_ADDRESS_INCLUDED
#define SOLAS_GI_CACHE_ADDRESS_INCLUDED
// The cache is indexed by a periodic lattice of world-space integer cells.
// A cell changes banks only on its own update phase, not on every frame.
// No copy is required for cells outside the active phase.
#ifdef GI_CACHE_RING_ACTIVE
ivec3 giCacheSlot(ivec3 cell) {
    const ivec3 size = ivec3(VOXEL_VOLUME_SIZE, VOXEL_VOLUME_SIZE / 2, VOXEL_VOLUME_SIZE);
    ivec3 slot = (cell + ivec3(floor(cameraPosition))) % size;
    return slot + ivec3(lessThan(slot, ivec3(0))) * size;
}
int giCachePhase(ivec3 slot) { return (slot.x + 3 * slot.y + 5 * slot.z) & 3; }
ivec3 giCacheAddressAt(ivec3 cell, int frame) {
    ivec3 slot = giCacheSlot(cell);
    int bank = ((frame + giCachePhase(slot)) >> 2) & 1;
    return slot + ivec3(0, bank * (VOXEL_VOLUME_SIZE / 2), 0);
}
#else
ivec3 giCacheAddressAt(ivec3 cell, int frame) {
    return cell + ivec3(0, (1 - (frame & 1)) * (VOXEL_VOLUME_SIZE / 2), 0);
}
#endif
#endif
