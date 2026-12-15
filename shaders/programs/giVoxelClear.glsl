#include "/lib/common.glsl"

layout(local_size_x = 256) in;

#if defined GI && VOXEL_VOLUME_SIZE <= 256 && (defined GI_BRICK_TRAVERSAL || defined WORLD_SPACE_REFLECTIONS)
#define GI_VOXEL_CLEAR_ACTIVE
#endif

#ifdef GI_VOXEL_CLEAR_ACTIVE
#ifdef GI_VOXEL_CLEAR_ALL
#if VOXEL_VOLUME_SIZE == 128
const ivec3 workGroups = ivec3(1024, 1, 1);
#elif VOXEL_VOLUME_SIZE == 192
const ivec3 workGroups = ivec3(3456, 1, 1);
#else
const ivec3 workGroups = ivec3(8192, 1, 1);
#endif
#else
#if VOXEL_VOLUME_SIZE == 128
const ivec3 workGroups = ivec3(128, 1, 1);
#elif VOXEL_VOLUME_SIZE == 192
const ivec3 workGroups = ivec3(432, 1, 1);
#else
const ivec3 workGroups = ivec3(1024, 1, 1);
#endif
#endif

layout(r32ui) uniform uimage3D voxel_gi_img;

#include "/lib/vx/giVoxel.glsl"
#include "/lib/vx/giBrick.glsl"
#else
const ivec3 workGroups = ivec3(1, 1, 1);
#endif

void main() {
    #ifdef GI_VOXEL_CLEAR_ACTIVE
    #ifdef WORLD_SPACE_REFLECTIONS
    if (gl_GlobalInvocationID.x < uint(giSuperBrickCount)) giSuperBrick[gl_GlobalInvocationID.x] = 0u;
    #endif
    #ifdef GI_VOXEL_CLEAR_ALL
    ivec3 size = imageSize(voxel_gi_img);
    int texels = size.x * size.y * size.z;

    for (int i = int(gl_GlobalInvocationID.x); i < texels; i += int(gl_NumWorkGroups.x) * 256) {
        imageStore(voxel_gi_img, ivec3(i % size.x,(i / size.x) % size.y, i / (size.x * size.y)), uvec4(0u));
    }
    #else
    const int bricks = VOXEL_VOLUME_SIZE / 4;

    // One invocation owns the whole brick. Its payload and masks are disjoint
    // from every other invocation, so retiring them needs no group barrier.
    int brickIndex = int(gl_GlobalInvocationID.x);
    ivec3 brick = ivec3(
        brickIndex % bricks,
        (brickIndex / bricks) % bricks,
        brickIndex / (bricks * bricks)
    );
    ivec3 occupancyAddress = giBrickAddress(brick);
    ivec3 clearAddress = giClearMaskAddress(brick);
    uint occupancy = imageLoad(voxel_gi_img, occupancyAddress).r;
    uint extra = imageLoad(voxel_gi_img, clearAddress).r;
    uint cells = occupancy | extra;

    while (cells != 0u) {
        int lane = findLSB(cells);
        cells &= cells - 1u;
        ivec3 cell = (brick << giBrickShift) + ivec3(lane & 3, lane >> 4, (lane >> 2) & 3);

        imageStore(voxel_gi_img, cell, uvec4(0u));
        imageStore(voxel_gi_img, ivec3(VOXEL_VOLUME_SIZE + cell.x * 2, cell.yz), uvec4(0u));
        imageStore(voxel_gi_img, ivec3(VOXEL_VOLUME_SIZE + cell.x * 2 + 1, cell.yz), uvec4(0u));
        imageStore(voxel_gi_img, giQuadClusterAddress(cell, 0), uvec4(0u));
        imageStore(voxel_gi_img, giQuadClusterAddress(cell, 1), uvec4(0u));
        imageStore(voxel_gi_img, giQuadClusterAddress(cell, 2), uvec4(0u));
        #ifdef WORLD_SPACE_REFLECTIONS
        imageStore(voxel_gi_img, ivec3(VOXEL_VOLUME_SIZE * 3 + cell.x * 3, cell.yz), uvec4(0u));
        imageStore(voxel_gi_img, ivec3(VOXEL_VOLUME_SIZE * 3 + cell.x * 3 + 1, cell.yz), uvec4(0u));
        imageStore(voxel_gi_img, ivec3(VOXEL_VOLUME_SIZE * 3 + cell.x * 3 + 2, cell.yz), uvec4(0u));
        imageStore(voxel_gi_img, giFaceLightAddress(cell), uvec4(0u));
        #endif
    }

    if (occupancy != 0u) imageStore(voxel_gi_img, occupancyAddress, uvec4(0u));

    if (extra != 0u) imageStore(voxel_gi_img, clearAddress, uvec4(0u));
    #endif
    #endif
}
