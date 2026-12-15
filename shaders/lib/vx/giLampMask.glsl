#ifndef SOLAS_GI_LAMP_MASK
#define SOLAS_GI_LAMP_MASK
const int giLampMaskStride = 5;

ivec3 giLampGridSize() {
    return ivec3(VOXEL_VOLUME_SIZE / 16, VOXEL_VOLUME_SIZE / 32, VOXEL_VOLUME_SIZE / 16);
}

ivec3 giLampMaskAddress(ivec3 cell, int word) {
    return ivec3(giLampGridSize().x * GI_LIGHT_STRIDE + cell.x * giLampMaskStride + word, cell.yz);
}

bool giLampGridValid(ivec3 cell) {
    return all(greaterThanEqual(cell, ivec3(0))) && all(lessThan(cell, giLampGridSize()));
}
#ifdef GI_LAMP_MASK_BUILD
void giBuildLampMask(ivec3 grid) {
    uvec4 outer = uvec4(0u);
    uint inner = 0u;
    bool occupied = false;

    for (int i = 0; i < 125; ++i) {
        ivec3 off = ivec3(i % 5,(i / 5) % 5, i / 25) - 2;
        ivec3 cell = grid + off;

        if (!giLampGridValid(cell)) continue;

        if ((imageLoad(light_grid_img, ivec3(cell.x * GI_LIGHT_STRIDE, cell.yz)).r & 0x7fffffffu) == 0u) continue;
        occupied = true;
        bool central = all(lessThanEqual(abs(off), ivec3(1)));
        #ifdef GI_PHASE_LAMP_MASK
        if (!central) {
            int bit = (i % 7) * 18 + i / 7;
            outer[bit >> 5] |= 1u << uint(bit & 31);
        }
        #else
        outer[i >> 5] |= 1u << uint(i & 31);
        #endif
        if (central) {
            ivec3 a = off + 1;
            inner |= 1u << uint(a.x + 3 * a.y + 9 * a.z);
        }
    }

    if (occupied) inner |= 0x80000000u;
    imageStore(light_grid_img, giLampMaskAddress(grid, 0), uvec4(inner));

    for (int i = 0; i < 4; ++i) imageStore(light_grid_img, giLampMaskAddress(grid, i + 1), uvec4(outer[i]));
}

#else
bool giLampMaskAvailable(ivec3 cell) {
    return giLampGridValid(cell) && textureSize(lightGridSampler, 0).x >= giLampGridSize().x * (GI_LIGHT_STRIDE + giLampMaskStride);
}

uint giLampInnerMask(ivec3 cell) {
    return texelFetch(lightGridSampler, giLampMaskAddress(cell, 0), 0).r;
}
#ifdef GI_PHASE_LAMP_MASK
// Seven interleaved schedules, each with eighteen candidate positions.
// A phase occupies one or two consecutive words in the same 128-bit allocation.
uint giLampPhaseMask(ivec3 cell, int phase) {
    int start = phase * 18;
    int word = start >> 5;
    int shift = start & 31;
    uint bits = texelFetch(lightGridSampler, giLampMaskAddress(cell, word + 1), 0).r >> uint(shift);

    if (shift > 14) bits |= texelFetch(lightGridSampler, giLampMaskAddress(cell, word + 2), 0).r << uint(32 - shift);

    return bits & 0x3ffffu;
}

#else
uvec4 giLampOuterMask(ivec3 cell) {
    return uvec4(texelFetch(lightGridSampler, giLampMaskAddress(cell, 1), 0).r,
        texelFetch(lightGridSampler, giLampMaskAddress(cell, 2), 0).r,
        texelFetch(lightGridSampler, giLampMaskAddress(cell, 3), 0).r,
        texelFetch(lightGridSampler, giLampMaskAddress(cell, 4), 0).r);
}

bool giLampMaskContains(uvec4 mask, int i) {
    return (mask[i >> 5] & (1u << uint(i & 31))) != 0u;
}
#endif
#endif
#endif
