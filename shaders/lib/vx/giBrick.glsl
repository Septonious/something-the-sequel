#ifndef SOLAS_GI_BRICK_INCLUDED
#define SOLAS_GI_BRICK_INCLUDED
// A brick contains 4 x 2 x 4 cells, encoded by one occupancy word.
const ivec3 giBrickShift = ivec3(2, 1, 2);
const ivec3 giBrickSize = ivec3(4, 2, 4);
#ifdef WORLD_SPACE_REFLECTIONS
const int giBrickOffset = VOXEL_VOLUME_SIZE * 6;
#else
const int giBrickOffset = VOXEL_VOLUME_SIZE * 3;
#endif

ivec3 giBrickAddress(ivec3 brick) {
    return ivec3(giBrickOffset + (brick.x >> 3), brick.y * 2 + (brick.x & 1), brick.z * 4 + ((brick.x >> 1) & 3));
}

uint giBrickBit(ivec3 cell) {
    return 1u << uint((cell.x & 3) | ((cell.z & 3) << 2) | ((cell.y & 1) << 4));
}
#ifdef WORLD_SPACE_REFLECTIONS
const int giClearMaskOffset = VOXEL_VOLUME_SIZE * 7 + VOXEL_VOLUME_SIZE / 32;
#else
const int giClearMaskOffset = VOXEL_VOLUME_SIZE * 3 + VOXEL_VOLUME_SIZE / 32;
#endif

ivec3 giClearMaskAddress(ivec3 brick) {
    return ivec3(giClearMaskOffset + (brick.x >> 3), brick.y * 2 + (brick.x & 1), brick.z * 4 + ((brick.x >> 1) & 3));
}
#ifdef WORLD_SPACE_REFLECTIONS
const int giSuperBrickCount = (VOXEL_VOLUME_SIZE / 16) * (VOXEL_VOLUME_SIZE / 16) * (VOXEL_VOLUME_SIZE / 16);
layout(std430, binding = 6) buffer giSuperBrickList {
    uint giSuperBrick[];
};

int giSuperBrickIndex(ivec3 brick) {
    ivec3 superBrick = brick >> 2;

    return superBrick.x + (superBrick.y + superBrick.z * (VOXEL_VOLUME_SIZE / 16)) * (VOXEL_VOLUME_SIZE / 16);
}
#endif
#endif
