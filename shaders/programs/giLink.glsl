#include "/lib/common.glsl"
#include "/lib/vx/giVoxel.glsl"
#if defined GI_BRICK_TRAVERSAL || defined WORLD_SPACE_REFLECTIONS
#include "/lib/vx/giBrick.glsl"
#endif

layout(local_size_x = 8, local_size_y = 8, local_size_z = 8) in;

#if VOXEL_VOLUME_SIZE == 256
const ivec3 workGroups = ivec3(8, 8, 32);
#elif VOXEL_VOLUME_SIZE == 192
const ivec3 workGroups = ivec3(8, 8, 16);
#else
const ivec3 workGroups = ivec3(8, 8, 8);
#endif

uniform usampler3D quadHashSampler;
#if defined GI_BRICK_TRAVERSAL || defined WORLD_SPACE_REFLECTIONS
uniform usampler3D voxelGiSampler;
#endif

layout(r32ui) uniform uimage3D voxel_gi_img;
layout(r32ui) uniform uimage3D light_grid_img;
#ifdef GI_LAMP_MASK
#define GI_LAMP_MASK_BUILD
#include "/lib/vx/giLampMask.glsl"
#endif
uniform vec3 cameraPosition;
#ifdef GI_EDIT_RECOVERY
layout(rg32f) uniform image3D gi_reactive_img;
uniform vec3 previousCameraPosition;
#endif
layout(rgba32ui) uniform uimage3D quad_pool_img;

layout(std430, binding = 0) buffer giSurfaceList {
    uvec4 surfaceDispatch;
    uvec4 surfaceDense;
    uvec2 surfaceCells[];
};

layout(std430, binding = 1) buffer giWantedList {
    uint giWantedBits[];
};

#if GI_QUAD_REFRESH > 1
layout(std430, binding = 3) buffer giQuadAnchors {
    ivec4 giQuadAnchor[2];
};
#endif

uniform int frameCounter;

const int giWantedWords = VOXEL_VOLUME_SIZE * VOXEL_VOLUME_SIZE * (VOXEL_VOLUME_SIZE / 2) / 32;

shared uint linkReactive[4];
shared uint linkLampMask[16];
shared uint linkInnerMask[4];

void main() {
    ivec3 slot = ivec3(gl_GlobalInvocationID);
    ivec3 base = ivec3(slot.x * GI_QUAD_STRIDE, slot.y, slot.z + giQuadHalf(frameCounter + GI_QUAD_REFRESH));

    if (slot == ivec3(0)) {
        surfaceDispatch = uvec4(0u, 1u, 1u, 0u);
        surfaceDense = uvec4(0u);
    }

    const ivec3 gridSize = ivec3(VOXEL_VOLUME_SIZE / 16, VOXEL_VOLUME_SIZE / 32, VOXEL_VOLUME_SIZE / 16);
    const int gridCells = gridSize.x * gridSize.y * gridSize.z;
    int slotIndex = slot.x + slot.y * 64 + slot.z * 4096;
    int linkGroup = int(gl_WorkGroupID.x + gl_NumWorkGroups.x * (gl_WorkGroupID.y + gl_NumWorkGroups.y * gl_WorkGroupID.z));
    int linkLocal = int(gl_LocalInvocationIndex);
    int linkCell = linkGroup * 4 + (linkLocal >> 7);
    int linkProbe = linkLocal & 127;

    if (linkGroup * 4 < gridCells) {
        if (linkProbe == 0) {
            linkReactive[linkLocal >> 7] = 0u;
            linkInnerMask[linkLocal >> 7] = 0u;
        }

        if (linkProbe < 4) linkLampMask[(linkLocal >> 7) * 4 + linkProbe] = 0u;

        barrier();

        ivec3 grid = ivec3(linkCell % gridSize.x,(linkCell / gridSize.x) % gridSize.y, linkCell / (gridSize.x * gridSize.y));

        if (linkCell < gridCells && linkProbe < 125) {
            ivec3 offset = ivec3(linkProbe % 5,(linkProbe / 5) % 5, linkProbe / 25) - 2;
            ivec3 probe = grid + offset;
            bool probeInside = all(greaterThanEqual(probe, ivec3(0))) && all(lessThan(probe, gridSize));

            #ifdef GI_EDIT_RECOVERY
            // A small coarse-grid dilation is far cheaper than a light search per pixel.
            // A nearby edit is only a hint: correlated probes decide strong rejection.
            int distanceSquared = offset.x * offset.x + offset.y * offset.y + offset.z * offset.z;

            if (distanceSquared <= 6 && probeInside && imageLoad(light_grid_img, ivec3(probe.x * GI_LIGHT_STRIDE + 16, probe.yz)).r != 0u) {
                float d = sqrt(float(distanceSquared));
                atomicMax(linkReactive[linkLocal >> 7], floatBitsToUint(max(1.0 - d * 0.38, 0.0)));
            }
            #endif

            if (probeInside) {
                ivec3 gridHeader = ivec3(grid.x * GI_LIGHT_STRIDE, grid.yz);
                ivec3 probeHeader = ivec3(probe.x * GI_LIGHT_STRIDE, probe.yz);

                if ((imageAtomicOr(light_grid_img, gridHeader, 0u) & 0x7fffffffu) != 0u)
                    imageAtomicOr(light_grid_img, probeHeader, 0x80000000u);
                #ifdef GI_LAMP_MASK
                if ((imageAtomicOr(light_grid_img, probeHeader, 0u) & 0x7fffffffu) != 0u) {
                    bool central = all(lessThanEqual(abs(offset), ivec3(1)));
                    uint inner = 0x80000000u;

                    if (central) {
                        ivec3 a = offset + 1;
                        inner |= 1u << uint(a.x + 3 * a.y + 9 * a.z);
                    }

                    atomicOr(linkInnerMask[linkLocal >> 7], inner);
                    #ifdef GI_PHASE_LAMP_MASK
                    if (!central) {
                        int bit = (linkProbe % 7) * 18 + linkProbe / 7;
                    #else
                    {
                        int bit = linkProbe;
                    #endif
                        atomicOr(linkLampMask[(linkLocal >> 7) * 4 + (bit >> 5)], 1u << uint(bit & 31));
                    }
                }
                #endif
            }
        }

        barrier();

        #ifdef GI_LAMP_MASK
        if (linkCell < gridCells && linkProbe < 4) imageStore(light_grid_img, giLampMaskAddress(grid, linkProbe + 1), uvec4(linkLampMask[(linkLocal >> 7) * 4 + linkProbe]));

        if (linkCell < gridCells && linkProbe == 0) imageStore(light_grid_img, giLampMaskAddress(grid, 0), uvec4(linkInnerMask[linkLocal >> 7]));
        #endif

        if (linkCell < gridCells && linkProbe == 0) {
        #ifdef GI_EDIT_RECOVERY
        float reactive = uintBitsToFloat(linkReactive[linkLocal >> 7]);

        // Surface-cache work is staggered over four (or sixteen) frames. Keep
        // the edit signal alive in a separate, tiny ping-pong grid for that work.
        float previous = 0.0;
        float lastEdit = 0.0;

        if (frameCounter > 1) {
            vec3 previousGrid = vec3(grid) + (floor(cameraPosition) - floor(previousCameraPosition)) / 16.0;
            ivec3 previousBase = ivec3(floor(previousGrid));
            vec3 blend = fract(previousGrid);
            ivec3 readOffset = ivec3((2 - (frameCounter & 1)) * gridSize.x, 0, 0);

            for (int i = 0; i < 8; i++) {
                ivec3 offset = ivec3(i & 1,(i >> 1) & 1, i >> 2);
                ivec3 tap = previousBase + offset;

                if (any(lessThan(tap, ivec3(0))) || any(greaterThanEqual(tap, gridSize))) continue;
                vec3 weight = mix(1.0 - blend, blend, vec3(offset));
                vec2 value = imageLoad(gi_reactive_img, tap + readOffset).rg;
                float tapWeight = weight.x * weight.y * weight.z;

                if (!isnan(value.r) && !isinf(value.r)) previous += clamp(value.r, 0.0, 1.0) * tapWeight;

                // Timestamps do not decay. Max only contributing world-aligned
                // cells; averaging stamps could make an old archive valid again.
                // Iris resets/wraps frameCounter, so never inherit future stamps.
                if (tapWeight > 0.0 && !isnan(value.g) && !isinf(value.g) && value.g <= float(frameCounter))
                    lastEdit = max(lastEdit, max(value.g, 0.0));
            }
        }

        if (reactive > 0.0) lastEdit = float(frameCounter);
        imageStore(gi_reactive_img, grid, vec4(reactive, lastEdit, 0.0, 0.0));
        float recovery = max(reactive, previous * 0.97);
        ivec3 writeOffset = ivec3((1 + (frameCounter & 1)) * gridSize.x, 0, 0);
        imageStore(gi_reactive_img, grid + writeOffset, vec4(recovery > 0.025 ? recovery : 0.0, lastEdit, 0.0, 0.0));
        #endif
        }
    }

    if ((frameCounter & 31) == 0 && slotIndex < giWantedWords) giWantedBits[((frameCounter >> 5) & 1) * giWantedWords + slotIndex] = 0u;

    #if GI_QUAD_REFRESH > 1
    ivec4 quadAnchor = giQuadAnchor[(frameCounter / GI_QUAD_REFRESH + 1) & 1];

    if (quadAnchor.w == 0) return;
    #endif

    if (texelFetch(quadHashSampler, base, 0).r == 0u) return;

    uint corner = texelFetch(quadHashSampler, base + ivec3(2, 0, 0), 0).r;
    uint edgeA = texelFetch(quadHashSampler, base + ivec3(3, 0, 0), 0).r;
    uint edgeB = texelFetch(quadHashSampler, base + ivec3(4, 0, 0), 0).r;

    if ((corner & edgeA & edgeB & 0x80000000u) == 0u) return;
    uint uvFlags = (corner >> 29u) & 3u;
    int cellIndex = int(((corner >> 18u) & 2047u) | (((edgeB >> 20u) & 1u) << 11u) | (((edgeA >> 18u) & 2047u) << 12u));
    ivec3 cell = ivec3(cellIndex % VOXEL_VOLUME_SIZE,(cellIndex / VOXEL_VOLUME_SIZE) % (VOXEL_VOLUME_SIZE / 2), cellIndex / (VOXEL_VOLUME_SIZE * (VOXEL_VOLUME_SIZE / 2)));
    uint index = uint(slot.x + slot.y * 64 + slot.z * 4096);

    if (cell.z >= VOXEL_VOLUME_SIZE) return;
    #if GI_QUAD_REFRESH > 1
    cell += quadAnchor.xyz - ivec3(floor(cameraPosition));

    if (any(lessThan(cell, ivec3(0))) || any(greaterThanEqual(cell, ivec3(VOXEL_VOLUME_SIZE, VOXEL_VOLUME_SIZE / 2, VOXEL_VOLUME_SIZE)))) return;
    #endif
    ivec3 pointA = ivec3(corner & 63u,(corner >> 6u) & 63u,(corner >> 12u) & 63u);
    ivec3 pointB = ivec3(edgeA & 63u,(edgeA >> 6u) & 63u,(edgeA >> 12u) & 63u);
    ivec3 pointC = ivec3(edgeB & 63u,(edgeB >> 6u) & 63u,(edgeB >> 12u) & 63u);
    ivec3 spanA = pointB - pointA;
    ivec3 spanB = pointC - pointA;
    ivec3 facing = spanA.yzx * spanB.zxy - spanA.zxy * spanB.yzx;
    ivec3 low = min(min(pointA, pointB), min(pointC, pointB + spanB));
    ivec3 high = max(max(pointA, pointB), max(pointC, pointB + spanB));

    if (facing == ivec3(0) || any(lessThan(low, ivec3(0))) || any(greaterThan(high, ivec3(32)))) return;
    int upper = int(low.y + high.y >= 32);
    uint previous = imageAtomicExchange(voxel_gi_img, upper == 0 ? ivec3(VOXEL_VOLUME_SIZE + cell.x * 2, cell.yz) : giQuadClusterAddress(cell, 0), index + 1u);
    #if defined GI_BRICK_TRAVERSAL || defined WORLD_SPACE_REFLECTIONS
    if (previous == 0u && (texelFetch(voxelGiSampler, giBrickAddress(cell >> giBrickShift), 0).r & giBrickBit(cell)) == 0u) imageAtomicOr(voxel_gi_img, giClearMaskAddress(cell >> giBrickShift), giBrickBit(cell));
    #endif
    uvec3 boundLow = uvec3(low >> 2);
    uvec3 boundHigh = uvec3((high + 3) >> 2);
    uvec4 quad = uvec4(corner & 262143u, edgeA & 262143u, edgeB & 262143u, previous);
    bool aligned = int(spanA.x != 0) + int(spanA.y != 0) + int(spanA.z != 0) == 1 && int(spanB.x != 0) + int(spanB.y != 0) + int(spanB.z != 0) == 1 && facing != ivec3(0);
    int axis = facing.x != 0 ? 0 : (facing.y != 0 ? 1 : 2);
    ivec2 plane = ivec2(axis == 0 ? 1 : 0, axis == 2 ? 1 : 2);
    ivec2 uvCorner = ivec2(uvFlags, uvFlags >> 1u) & 1;
    ivec2 uvSpanA = (ivec2(edgeA >> 29u, edgeA >> 30u) & 1) - uvCorner;
    ivec2 uvSpanB = (ivec2(edgeB >> 18u, edgeB >> 19u) & 1) - uvCorner;
    bool sideways = aligned && spanA[plane.x] == 0;
    ivec2 start = aligned ? (sideways ? ivec2(spanA[plane.y] < 0, spanB[plane.x] < 0) : ivec2(spanA[plane.x] < 0, spanB[plane.y] < 0)) : ivec2(0);
    ivec2 uvStart = uvCorner + start.x * uvSpanA + start.y * uvSpanB;
    bool holes = false;

    int low16 = low.y >> 1;
    int high16 = (high.y + 1) >> 1;
    uint yLow = uint(low16 <= 8 ? low16 : (low16 <= 14 ? 8 + ((low16 - 8) >> 1) : low16 - 3));
    uint yHigh = uint(high16 <= 8 ? high16 : (high16 <= 14 ? 8 + ((high16 - 7) >> 1) : high16 - 3));

    uint boundBits = (1u << boundLow.x) | (1u << boundHigh.x) | (512u << boundLow.z) | (512u << boundHigh.z) | (262144u << yLow) | (262144u << yHigh);
    imageAtomicOr(voxel_gi_img, ivec3(VOXEL_VOLUME_SIZE + cell.x * 2 + 1, cell.yz), boundBits);
    imageAtomicOr(voxel_gi_img, giQuadClusterAddress(cell, 1 + upper), boundBits);

    if (abs(uvSpanA.x) + abs(uvSpanA.y) == 1 && abs(uvSpanB.x) + abs(uvSpanB.y) == 1 && abs(uvSpanA.x) != abs(uvSpanB.x)) {
        for (int i = 0; i < 8; i++) {
            holes = holes || texelFetch(quadHashSampler, base + ivec3(5 + i, 0, 0), 0).r != 0u;
        }
    }

    quad.a |= (uint((sideways ? uvSpanB.x : uvSpanA.x) == 0) << 21u) | (uint(uvStart.x & 1) << 22u) | (uint(uvStart.y & 1) << 23u) | (uint(holes) << 24u);

    if (aligned) {
        uint face = uint(axis * 2 + int(facing[axis] > 0));

        quad.r = uint(low.x) | (uint(low.y) << 6u) | (uint(low.z) << 12u) | (face << 18u) | 0x80000000u;
        quad.g = uint(high.x) | (uint(high.y) << 6u) | (uint(high.z) << 12u);
    }

    imageStore(quad_pool_img, ivec3(index & 63u,(index >> 6u) & 63u, index >> 12u), quad);
}
