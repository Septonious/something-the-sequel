#include "/lib/common.glsl"

layout(local_size_x = 16, local_size_y = 1, local_size_z = 1) in;

#if VOXEL_VOLUME_SIZE == 128
const ivec3 workGroups = ivec3(8, 4, 8);
#elif VOXEL_VOLUME_SIZE == 192
const ivec3 workGroups = ivec3(12, 6, 12);
#else
const ivec3 workGroups = ivec3(16, 8, 16);
#endif

#if defined GI && VOXEL_VOLUME_SIZE <= 256
uniform usampler3D voxelGiSampler;

layout(r32ui) uniform uimage3D light_grid_img;

#include "/lib/vx/giVoxel.glsl"
#endif

void main() {
    #if defined GI && VOXEL_VOLUME_SIZE <= 256
    ivec3 grid = ivec3(gl_WorkGroupID);
    int slot = int(gl_LocalInvocationID.x);
    uint stored = min(imageLoad(light_grid_img, ivec3(grid.x * GI_LIGHT_STRIDE, grid.yz)).r & 0x7FFFFFFFu, 15u);

    if (slot >= int(stored)) return;

    ivec3 address = ivec3(grid.x * GI_LIGHT_STRIDE + 1 + slot, grid.yz);
    uint data = imageLoad(light_grid_img, address).r;
    ivec3 lamp = ivec3(data & 1023u,(data >> 10u) & 1023u,(data >> 20u) & 1023u);
    uint word = texelFetch(voxelGiSampler, lamp, 0).r;

    if (giVoxelNonFull(word) && !giVoxelSeeThrough(word) && !giVoxelPlant(word) && texelFetch(voxelGiSampler, ivec3(VOXEL_VOLUME_SIZE + lamp.x * 2 + 1, lamp.yz), 0).r == 0u) {
        imageStore(light_grid_img, address, uvec4(data & 0x3FFFFFFFu));
    }
    #endif
}
