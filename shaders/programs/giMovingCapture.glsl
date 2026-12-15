#include "/lib/common.glsl"
layout(local_size_x = 16, local_size_y = 16) in;
const vec2 workGroupsRender = vec2(1.0, 1.0);
#if defined GI && defined GI_DYNAMIC_LIGHTS
#include "/lib/vx/giMovingPixels.glsl"
#define GI_MOVING_ACCESS
#include "/lib/vx/giMovingBuffer.glsl"
#include "/lib/vx/giMovingSeen.glsl"
shared float tileFlux[256];
#endif

void main() {
#if defined GI && defined GI_DYNAMIC_LIGHTS
    ivec2 base = textureSize(depthtex0, 0), tiles = giMovingTileSize(base);
    ivec2 tile = ivec2(gl_WorkGroupID.xy), lo, hi;

    if (any(greaterThanEqual(tile, tiles))) return; // uniform within workgroup
    if (giMovingSeen == 0u) {
        if (gl_LocalInvocationIndex == 0u) movingWeights[tile.x + tile.y * tiles.x] = 0.0;

        return;
    }

    giMovingTileBounds(tile, base, tiles, lo, hi);
    float sum = 0.0;

    // Exact partition, including the final odd-size row or column.
    for (int y = lo.y + int(gl_LocalInvocationID.y); y < hi.y; y += 16)
        for (int x = lo.x + int(gl_LocalInvocationID.x); x < hi.x; x += 16)
            sum += giMovingWeight(giMovingPixel(ivec2(x, y)));
    uint lane = gl_LocalInvocationIndex;
    tileFlux[lane] = sum;
    barrier();

    for (uint stride = 128u; stride > 0u; stride >>= 1u) {
        if (lane < stride) tileFlux[lane] += tileFlux[lane + stride];
        barrier();
    }

    if (lane == 0u) movingWeights[tile.x + tile.y * tiles.x] = tileFlux[0];
#endif
}
