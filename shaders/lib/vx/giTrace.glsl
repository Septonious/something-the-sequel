#include "/lib/vx/giSource.glsl"
#ifdef GI_BRICK_TRAVERSAL
#include "/lib/vx/giBrick.glsl"
#endif
const int giTraceSteps = GI_RAY_STEPS;
float giTraceLimit = float(giTraceSteps);

uint giSeed = 0u;
float giHitBlockLuminance = 0.0;
vec3 giHitEmission = vec3(0.0);
#if defined END && !defined GENERATED_REFLECTION_TRACE
// The persistent diffuse estimator never stores the flash envelope. Gather
// accumulates this normalized first-bounce response separately and applies the
// current pulse at display time; the irradiance cache keeps static light only.
#define GI_SEPARATE_END_FLASH
vec3 giHitFlashRadiance = vec3(0.0);
#endif
bool giHitLamp = false;
vec3 giPassLight = vec3(0.0);
vec3 giPassTint = vec3(1.0);
ivec3 giPassCell = ivec3(0);
ivec3 giHitOwner = ivec3(0);
bool giLeafAimed = false;
ivec3 giLeafCell = ivec3(-1);
ivec3 giEntryFace = ivec3(0);
vec3 giHitNormal = vec3(0.0);

float giRandom() {
    giSeed = giSeed * 747796405u + 2891336453u;
    uint word = ((giSeed >> ((giSeed >> 28u) + 4u)) ^ giSeed) * 277803737u;

    return float(((word >> 22u) ^ word) >> 8u) * (1.0 / 16777216.0);
}

vec3 giCosineDirection(vec3 normal, vec2 point) {
    float radius = sqrt(clamp(point.x, 0.0, 1.0));
    float angle = point.y * 6.28318530718;
    vec3 tangent = normalize(cross(abs(normal.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0), normal));
    vec3 bitangent = cross(normal, tangent);
    return normalize(normal * sqrt(max(1.0 - point.x, 0.0)) + radius * (tangent * cos(angle) + bitangent * sin(angle)));
}

vec3 giCosineDirection(vec3 normal) {
    float pointX = giRandom();
    float pointY = giRandom();

    return giCosineDirection(normal, vec2(pointX, pointY));
}

bool giQuadOpen(uint index, uint flags, vec2 point) {
    vec2 uv = (flags & 1u) != 0u ? point.yx : point;

    uv = mix(uv, 1.0 - uv, vec2((flags >> 1u) & 1u,(flags >> 2u) & 1u));

    ivec2 grid = clamp(ivec2(uv * 16.0), ivec2(0), ivec2(15));
    int bit = (grid.x & 7) + (grid.y & 7) * 8;
    uint mask = texelFetch(quadHashSampler, ivec3(int(index & 63u) * GI_QUAD_STRIDE + 5 + (grid.x >> 3) * 2 + (grid.y >> 3) * 4 + (bit >> 5), int((index >> 6u) & 63u), int(index >> 12u) + giQuadHalf(frameCounter + GI_QUAD_REFRESH)), 0).r;

    return ((mask >> uint(bit & 31)) & 1u) != 0u;
}

uint giTraceAhead(inout vec3 aheadSide, inout ivec3 aheadCell, vec3 delta, ivec3 cellStep) {
    vec3 axis = aheadSide.x < aheadSide.y && aheadSide.x < aheadSide.z ? vec3(1.0, 0.0, 0.0) : (aheadSide.y < aheadSide.z ? vec3(0.0, 1.0, 0.0) : vec3(0.0, 0.0, 1.0));

    aheadSide += axis * delta;
    aheadCell += ivec3(axis) * cellStep;

    return texelFetch(voxelGiSampler, clamp(aheadCell, ivec3(0), ivec3(voxelVolumeSize) - 1), 0).r;
}

bool giTrace(vec3 origin, vec3 direction, ivec3 targetCell, out ivec3 hitCell, out ivec3 hitFace, out float hitDistance, out uint hitWord) {
    vec3 directionSign = vec3(greaterThanEqual(direction, vec3(0.0))) * 2.0 - 1.0;
    vec3 delta = 1.0 / max(abs(direction), vec3(0.00001));
    ivec3 cell = ivec3(floor(origin));
    ivec3 cellStep = ivec3(directionSign);
    vec3 side = (vec3(cell) + max(directionSign, 0.0) - origin) * directionSign * delta;
    vec3 rayInverse = directionSign * delta;
    uint frontFaces = (directionSign.x > 0.0 ? 1u : 2u) | (directionSign.y > 0.0 ? 4u : 8u) | (directionSign.z > 0.0 ? 16u : 32u);

    hitCell = cell;
    hitFace = giEntryFace;
    hitDistance = 0.0;
    hitWord = 0u;
    giHitNormal = vec3(0.0);
    giHitOwner = cell;
    giPassLight = vec3(0.0);
    giPassTint = vec3(1.0);
    #ifdef GI_SEPARATE_END_FLASH
    giHitFlashRadiance = vec3(0.0);
    #endif

    vec3 local = vec3(0.0);
    int i = 0;
    #ifdef GI_BRICK_TRAVERSAL
    ivec3 lastBrick = ivec3(-1);
    uint brickMask = 0u;
    int emptyRun = 0;
    #else
    vec3 aheadSide = side;
    ivec3 aheadCell = cell;
    uint nearWord = texelFetch(voxelGiSampler, clamp(cell, ivec3(0), ivec3(voxelVolumeSize) - 1), 0).r;
    uint midWord = giTraceAhead(aheadSide, aheadCell, delta, cellStep);
    uint farWord = giTraceAhead(aheadSide, aheadCell, delta, cellStep);
    #endif

    for (int walks = 0; walks < giTraceSteps; walks++) {
        bool walk = false;
        uint walkHead = 0u, walkHeadUp = 0u, walkLow = 0u, walkHigh = 0u;

        for (; i < giTraceSteps * 2; i++) {
            if (i == 0) {
            } else if (side.x < side.y && side.x < side.z) {
                hitDistance = side.x;
                side.x += delta.x;
                cell.x += cellStep.x;
                hitFace = ivec3(-cellStep.x, 0, 0);
            } else if (side.y < side.z) {
                hitDistance = side.y;
                side.y += delta.y;
                cell.y += cellStep.y;
                hitFace = ivec3(0, -cellStep.y, 0);
            } else {
                hitDistance = side.z;
                side.z += delta.z;
                cell.z += cellStep.z;
                hitFace = ivec3(0, 0, -cellStep.z);
            }

            #ifndef GI_BRICK_TRAVERSAL
            uint cellWord = nearWord;
            nearWord = midWord;
            midWord = farWord;
            farWord = giTraceAhead(aheadSide, aheadCell, delta, cellStep);
            #endif

            if (cell == targetCell || hitDistance > giTraceLimit || any(lessThan(cell, ivec3(0))) || any(greaterThanEqual(cell, ivec3(voxelVolumeSize)))) return false;

            #ifndef GI_BRICK_TRAVERSAL
            if (cellWord == 0u) continue;
            #endif
            // Numerical corner ties must not introduce tiny phantom blockers.
            if (minOf(side) <= hitDistance + 0.00001) continue;
            #ifdef GI_BRICK_TRAVERSAL
            // Short rays in dense geometry stay on the ordinary DDA path.
            if (emptyRun >= 2) {
                ivec3 brick = cell >> giBrickShift;

                if (brick != lastBrick) {
                    brickMask = texelFetch(voxelGiSampler, giBrickAddress(brick), 0).r;
                    lastBrick = brick;
                }

                // Preserve the exact DDA step count, floating-point crossing times,
                // endpoint checks and RNG sequence; only elide known-empty reads.
                if ((brickMask & giBrickBit(cell)) == 0u) {
                    hitWord = 0u;

                    // In a completely empty brick, advance to its last cell without
                    // repeating voxel/volume/material tests. Keep the original float
                    // additions and tie priority, and stop before the next brick,
                    // target, ray limit or step-budget boundary.
                    if (brickMask == 0u && (targetCell >> giBrickShift) != brick) {
                        ivec3 localCell = cell & (giBrickSize - 1);

                        for (int skip = 0; skip < 7 && i + 1 < giTraceSteps * 2; ++skip) {
                            int axis = side.x < side.y && side.x < side.z ? 0 : (side.y < side.z ? 1 : 2);
                            int next = localCell[axis] + cellStep[axis];

                            if (next < 0 || next >= giBrickSize[axis] || side[axis] > giTraceLimit) break;
                            hitDistance = side[axis];
                            side[axis] += delta[axis];
                            cell[axis] += cellStep[axis];
                            localCell[axis] = next;
                            hitFace = ivec3(0);
                            hitFace[axis] = -cellStep[axis];
                            ++i;
                        }
                    }

                    continue;
                }
            }

            hitWord = texelFetch(voxelGiSampler, cell, 0).r;
            emptyRun = hitWord == 0u ? min(emptyRun + 1, 2) : 0;
            #else
            hitWord = cellWord;
            #endif

            if (i == 0 && giEntryFace == ivec3(0) && !giVoxelNonFull(hitWord) && !giVoxelSeeThrough(hitWord)) continue;

            if (hitWord == 0u) continue;

            if (giVoxelSeeThrough(hitWord) || giVoxelPlant(hitWord)) {
                vec4 passFloodfill = (frameCounter & 1) == 0 ? texelFetch(floodfillSamplerCopy, cell, 0) : texelFetch(floodfillSampler, cell, 0);

                if (passFloodfill.a > 1.5 && (passFloodfill.a < 199.5 || passFloodfill.a > 216.5)) {
                    giPassLight += giPassTint * pow(passFloodfill.rgb, vec3(1.0 / FLOODFILL_RADIUS)) * (FLOODFILL_BRIGHTNESS * 0.28 * (max(min(min(side.x, min(side.y, side.z)), giTraceLimit) - hitDistance, 0.0)));
                    giPassCell = cell;
                } else if (passFloodfill.a > 199.5) {
                    vec3 glass = vec3((hitWord >> 14u) & 127u,(hitWord >> 7u) & 127u, hitWord & 127u) / 127.0;
                    float peak = max(maxOf(glass), 0.001);

                    glass /= peak;
                    giPassTint *= glass * glass * mix(peak, 1.0, 1.0 - min(glass.r, min(glass.g, glass.b)));
                }

                continue;
            }

            #ifdef GI_TRACE_VISIBILITY_ONLY
            if (giVoxelLeaves(hitWord)) {
                giPassTint *= vec3(GI_LEAF_PASS);

                continue;
            }
            #else
            if (giVoxelLeaves(hitWord) && (giLeafAimed ? cell != giLeafCell : giRandom() < GI_LEAF_PASS)) continue;
            #endif

            if (giVoxelNonFull(hitWord)) {
                uint bounds = texelFetch(voxelGiSampler, ivec3(VOXEL_VOLUME_SIZE + cell.x * 2 + 1, cell.yz), 0).r;
                walkHead = texelFetch(voxelGiSampler, ivec3(VOXEL_VOLUME_SIZE + cell.x * 2, cell.yz), 0).r;
                walkHeadUp = texelFetch(voxelGiSampler, giQuadClusterAddress(cell, 0), 0).r;
                walkLow = texelFetch(voxelGiSampler, giQuadClusterAddress(cell, 1), 0).r;
                walkHigh = texelFetch(voxelGiSampler, giQuadClusterAddress(cell, 2), 0).r;

                #if GI_DEBUG == 12
                if (bounds == 0u) {
                    hitWord = 2080895u;
                    hitCell = cell;
                    giHitOwner = cell;
                    giHitNormal = vec3(hitFace);

                    return true;
                }
                #endif

                if (bounds == 0u) continue;

                local = (origin - vec3(cell)) * 32.0;
                vec3 boundA = (vec3(giBoundLow32(bounds)) - local) * rayInverse;
                vec3 boundB = (vec3(giBoundHigh32(bounds)) - local) * rayInverse;
                vec3 boundEnter = min(boundA, boundB);
                vec3 boundLeave = max(boundA, boundB);
                float boundExit = min(boundLeave.x, min(boundLeave.y, boundLeave.z));

                if (max(boundEnter.x, max(boundEnter.y, boundEnter.z)) > boundExit || boundExit < hitDistance * 32.0 - 0.01) continue;

                walk = true;

                break;
            }

            hitCell = cell;
            giHitOwner = cell;
            giHitNormal = vec3(hitFace);

            return true;
        }

        if (!walk) return false;

        vec3 nearestNormal = vec3(0.0);
        float nearest = 1000000.0;
        float enterLow = giQuadClusterEnter(walkLow, local, rayInverse, hitDistance * 32.0 - 0.01);
        float enterHigh = giQuadClusterEnter(walkHigh, local, rayInverse, hitDistance * 32.0 - 0.01);
        bool highFirst = enterHigh < enterLow;

        for (int cluster = 0; cluster < 2; cluster++) {
            float enter = (cluster == 0) == highFirst ? enterHigh : enterLow;

            if (enter >= 1000000.0 || enter >= nearest + 0.01) continue;

            uint node = (cluster == 0) == highFirst ? walkHeadUp : walkHead;

            for (int j = 0; j < 128 && node != 0u; j++) {
                uint index = node - 1u;
                uvec4 quad = texelFetch(quadPoolSampler, ivec3(index & 63u,(index >> 6u) & 63u, index >> 12u), 0);

                node = quad.a & 2097151u;

                uint flags = quad.a >> 21u;
                bool holes = (flags & 8u) != 0u;

                if ((quad.r >> 31u) != 0u && !holes && ((frontFaces >> ((quad.r >> 18u) & 7u)) & 1u) == 0u) continue;

                vec3 corner = vec3(quad.r & 63u,(quad.r >> 6u) & 63u,(quad.r >> 12u) & 63u);
                vec3 edgeA = vec3(quad.g & 63u,(quad.g >> 6u) & 63u,(quad.g >> 12u) & 63u) - corner;

                if ((quad.r >> 31u) != 0u) {
                    uint face = (quad.r >> 18u) & 7u;
                    int axis = int(face >> 1u);

                    if (abs(direction[axis]) < 0.00001) continue;
                    float boxDistance = (corner[axis] - local[axis]) / direction[axis];
                    float cellExit = min(minOf(side), giTraceLimit) * 32.0;

                    if (boxDistance < max(hitDistance * 32.0 - 0.01, 0.001) || boxDistance > cellExit + 0.01 || boxDistance >= nearest) continue;
                    ivec2 plane = ivec2(axis == 0 ? 1 : 0, axis == 2 ? 1 : 2);
                    vec3 boxPoint = (local + direction * boxDistance - corner) / max(edgeA, vec3(0.001));
                    vec2 quadCoord = vec2(boxPoint[plane.x], boxPoint[plane.y]);

                    if (any(lessThan(quadCoord, vec2(-0.0001))) || any(greaterThan(quadCoord, vec2(1.0001)))) continue;

                    if (holes && giQuadOpen(index, flags, clamp(quadCoord, 0.0, 1.0))) continue;

                    nearest = boxDistance;
                    nearestNormal = vec3(equal(ivec3(face >> 1u), ivec3(0, 1, 2))) * (float(face & 1u) * 2.0 - 1.0) * (((frontFaces >> face) & 1u) == 0u ? -1.0 : 1.0);
                } else {
                    vec3 edgeB = vec3(quad.b & 63u,(quad.b >> 6u) & 63u,(quad.b >> 12u) & 63u) - corner;
                    vec3 normal = cross(edgeA, edgeB);
                    float facing = dot(normal, direction);

                    if (facing >= 0.0) continue;

                    float quadDistance = dot(normal, corner - local) / facing;
                    vec3 point = local + direction * quadDistance - corner;
                    vec2 quadCoord = vec2(dot(cross(point, edgeB), normal), dot(cross(edgeA, point), normal)) / dot(normal, normal);

                    if (quadDistance < max(hitDistance * 32.0 - 0.01, 0.001) || quadDistance > min(minOf(side), giTraceLimit) * 32.0 + 0.01 || quadDistance >= nearest || clamp(quadCoord, 0.0, 1.0) != quadCoord) continue;

                    if (holes && giQuadOpen(index, flags, quadCoord)) continue;

                    nearest = quadDistance;
                    nearestNormal = normal;
                }

            }
        }

        if (nearestNormal != vec3(0.0) && nearest <= giTraceLimit * 32.0) {
            vec3 dominant = abs(nearestNormal);

            hitDistance = nearest / 32.0;
            int axis = dominant.x >= dominant.y && dominant.x >= dominant.z ? 0 : (dominant.y >= dominant.z ? 1 : 2);
            hitFace = ivec3(0);
            hitFace[axis] = nearestNormal[axis] > 0.0 ? 1 : -1;
            hitCell = ivec3(floor(origin + direction * hitDistance + normalize(nearestNormal) * 0.01)) - hitFace;
            giHitOwner = cell;
            giHitNormal = normalize(nearestNormal);

            return true;
        }

        i++;
    }

    return false;
}

#ifndef GI_TRACE_VISIBILITY_ONLY
// Main-branch light-grid packing.
#ifdef GI_LAMP_MASK
#include "/lib/vx/giLampMask.glsl"
#endif

uvec3 giLampPosition(uint key) {
    return uvec3(key & 1023u,(key >> 10u) & 1023u,(key >> 20u) & 1023u);
}

uint giLampCount(ivec3 cell) {
    return texelFetch(lightGridSampler, ivec3(cell.x * GI_LIGHT_STRIDE, cell.yz), 0).r & 0x7FFFFFFFu;
}

bool giLampsNear(vec3 origin) {
    ivec3 cell = ivec3(origin) >> 4;

    #ifdef GI_LAMP_MASK
    if (giLampMaskAvailable(cell)) return (giLampInnerMask(cell) >> 31u) != 0u;
    #endif
    return any(lessThan(cell, ivec3(0))) || any(greaterThanEqual(cell, ivec3(voxelVolumeSize) >> 4)) || (texelFetch(lightGridSampler, ivec3(cell.x * GI_LIGHT_STRIDE, cell.yz), 0).r >> 31u) != 0u;
}

float giBlockVisibility(vec3 origin) {
    ivec3 gridCell = ivec3(origin) >> 4;
    ivec3 gridSize = ivec3(voxelVolumeSize) >> 4;
    vec3 lightPos = vec3(0.0);
    float weightSum = 0.0;

    #if defined GI_LAMP_MASK && defined GI_PHASE_LAMP_MASK
    uint candidates = giLampMaskAvailable(gridCell) ? giLampInnerMask(gridCell) & 0x07ffffffu : 0x07ffffffu;

    while (candidates != 0u) {
        int i = findLSB(candidates);
        candidates &= candidates - 1u;
    #else
    for (int i = 0; i < 27; i++) {
    #endif
        ivec3 cell = gridCell + ivec3(i % 3,(i / 3) % 3, i / 9) - 1;

        if (any(lessThan(cell, ivec3(0))) || any(greaterThanEqual(cell, gridSize)) || distance(clamp(origin, vec3(cell) * 16.0, vec3(cell) * 16.0 + 16.0), origin) >= 16.0) continue;

        uint nextData = texelFetch(lightGridSampler, ivec3(cell.x * GI_LIGHT_STRIDE + 1, cell.yz), 0).r;
        uint count = giLampCount(cell);
        uint stored = min(count, 15u);

        for (uint slot = 0u; slot < stored; slot++) {
            uint data = nextData;
            nextData = texelFetch(lightGridSampler, ivec3(cell.x * GI_LIGHT_STRIDE + 2 + int(slot), cell.yz), 0).r;
            vec3 candidate = vec3(giLampPosition(data)) + 0.5;
            vec3 toLight = candidate - origin;
            float lightDistance = length(toLight);
            float weight = float(count) / float(stored) * clamp(1.0 - lightDistance / 16.0, 0.0, 1.0) / (lightDistance * lightDistance + 0.5);

            weightSum += weight;

            if (giRandom() * weightSum < weight) lightPos = candidate;
        }
    }

    if (weightSum <= 0.0 || ivec3(lightPos) == ivec3(floor(origin))) return 1.0;

    ivec3 hitCell, hitFace;
    float hitDistance;
    uint hitWord;

    return giTrace(origin, normalize(lightPos - origin), ivec3(lightPos), hitCell, hitFace, hitDistance, hitWord) ? 0.0 : 1.0;
}

float giCellSphere(ivec3 cell, out vec3 centre) {
    centre = vec3(cell) + 0.5;

    if (any(lessThan(cell, ivec3(0))) || any(greaterThanEqual(cell, ivec3(voxelVolumeSize)))) return 0.765625;

    uint bounds = texelFetch(voxelGiSampler, ivec3(VOXEL_VOLUME_SIZE + cell.x * 2 + 1, cell.yz), 0).r;

    uint word = texelFetch(voxelGiSampler, cell, 0).r;

    if (!giVoxelNonFull(word) || giVoxelSeeThrough(word) || giVoxelPlant(word)) return 0.765625;

    if (bounds == 0u) return 0.0;

    vec3 low = vec3(giBoundLow8(bounds)) * 0.125;
    vec3 high = vec3(giBoundHigh8(bounds)) * 0.125;

    centre = vec3(cell) + (low + high) * 0.5;

    return dot(high - low, high - low) * 0.255;
}

float giCellCone(ivec3 cell, vec3 origin, out vec3 axis) {
    vec3 centre;
    float radiusSquared = giCellSphere(cell, centre);
    vec3 toCentre = centre - origin;
    float distanceSquared = dot(toCentre, toCentre);
    float sineSquared = clamp(radiusSquared / max(distanceSquared, 0.000001), 0.000001, 1.0);
    axis = distanceSquared > 0.000001 ? toCentre * inversesqrt(distanceSquared) : vec3(0.0, 1.0, 0.0);

    return sineSquared / (1.0 + sqrt(1.0 - sineSquared));
}

float giCosinePdf(vec3 normal, vec3 direction) {
    float facing = max(dot(normal, direction), 0.0);

    return facing * 0.31830988618;
}

vec3 giConeDirection(vec3 axis, float size, vec2 point) {
    vec3 tangent = normalize(cross(axis, abs(axis.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
    float cosine = 1.0 - point.x * size;
    float angle = point.y * 6.28318530718;

    return axis * cosine + (tangent * cos(angle) + cross(axis, tangent) * sin(angle)) * sqrt(max(1.0 - cosine * cosine, 0.0));
}

bool giLampGridInRange(ivec3 cell, ivec3 gridSize, vec3 origin, vec3 normal) {
    if (any(lessThan(cell, ivec3(0))) || any(greaterThanEqual(cell, gridSize))) return false;

    vec3 centre = vec3(cell) * 16.0 + 8.0;
    vec3 offset = centre - origin;
    vec3 nearest = max(abs(offset) - 8.0, 0.0);

    if (dot(nearest, nearest) >= 256.0) return false;

    // Upper bound of dot(normal, candidate - origin) over the stored centres.
    return dot(normal, offset) + 7.5 * dot(abs(normal), vec3(1.0)) > -0.875 - 0.0001;
}

float giLampWeight(vec3 origin, vec3 normal, uint data, out vec3 lampCentre) {
    lampCentre = vec3(giLampPosition(data)) + 0.5;

    vec3 toLamp = lampCentre - origin;
    float distanceSquared = dot(toLamp, toLamp);
    float level = float(data >> 30u);

    if (distanceSquared < 0.16 || distanceSquared >= 256.0 || dot(normal, toLamp) + 0.875 <= 0.0) return 0.0;

    return level * level * (1.0 - sqrt(distanceSquared) / 16.0) / (distanceSquared + 0.5);
}

float giLampPick(vec3 origin, vec3 normal, out ivec3 lampCell, out uint activeCells) {
    ivec3 gridCell = ivec3(origin) >> 4;
    ivec3 gridSize = ivec3(voxelVolumeSize) >> 4;
    float total = 0.0;

    lampCell = ivec3(-1);
    activeCells = 0u;

    if (!giLampsNear(origin)) return 0.0;

    #if defined GI_LAMP_MASK && defined GI_PHASE_LAMP_MASK
    uint candidates = giLampMaskAvailable(gridCell) ? giLampInnerMask(gridCell) & 0x07ffffffu : 0x07ffffffu;

    while (candidates != 0u) {
        int i = findLSB(candidates);
        candidates &= candidates - 1u;
    #else
    for (int i = 0; i < 27; i++) {
    #endif
        ivec3 cell = gridCell + ivec3(i % 3,(i / 3) % 3, i / 9) - 1;

        if (!giLampGridInRange(cell, gridSize, origin, normal)) continue;

        uint nextData = texelFetch(lightGridSampler, ivec3(cell.x * GI_LIGHT_STRIDE + 1, cell.yz), 0).r;
        uint stored = min(giLampCount(cell), 15u);

        if (stored == 0u) continue;
        activeCells |= 1u << uint(i);

        for (uint slot = 0u; slot < stored; slot++) {
            uint data = nextData;
            nextData = texelFetch(lightGridSampler, ivec3(cell.x * GI_LIGHT_STRIDE + 2 + int(slot), cell.yz), 0).r;
            vec3 lampCentre;
            float weight = giLampWeight(origin, normal, data, lampCentre);

            total += weight;

            if (weight > 0.0 && giRandom() * total < weight) lampCell = ivec3(lampCentre);
        }
    }

    return total;
}

float giLampPick(vec3 origin, vec3 normal, out ivec3 lampCell) {
    uint activeCells;

    return giLampPick(origin, normal, lampCell, activeCells);
}

vec2 giLampDensity(vec3 origin, vec3 normal, vec3 directionA, vec3 directionB, ivec3 lampCell, uint activeCells) {
    ivec3 gridCell = ivec3(origin) >> 4;
    vec2 density = vec2(0.0);

    while (activeCells != 0u) {
        int i = findLSB(activeCells);
        activeCells &= activeCells - 1u;
        ivec3 cell = gridCell + ivec3(i % 3,(i / 3) % 3, i / 9) - 1;

        uint nextData = texelFetch(lightGridSampler, ivec3(cell.x * GI_LIGHT_STRIDE + 1, cell.yz), 0).r;
        uint stored = min(giLampCount(cell), 15u);

        for (uint slot = 0u; slot < stored; slot++) {
            uint data = nextData;
            nextData = texelFetch(lightGridSampler, ivec3(cell.x * GI_LIGHT_STRIDE + 2 + int(slot), cell.yz), 0).r;
            vec3 lampCentre;
            float weight = giLampWeight(origin, normal, data, lampCentre);

            if (weight <= 0.0) continue;

            vec3 toLamp = lampCentre - origin;
            float reach = dot(toLamp, toLamp) > 1.5625 ? sqrt(dot(toLamp, toLamp) - 1.5625) : -2.0;
            bool chosen = ivec3(lampCentre) == lampCell;

            if (!chosen && dot(directionA, toLamp) < reach && dot(directionB, toLamp) < reach) continue;

            vec3 axis;
            float size = giCellCone(ivec3(lampCentre), origin, axis);

            density += weight / (6.28318530718 * size) * vec2(dot(directionA, axis) >= 1.0 - size, chosen || dot(directionB, axis) >= 1.0 - size);
        }
    }

    return density;
}

#ifdef GENERATED_REFLECTION_TRACE
#include "/lib/pbr/vanillaEmission.glsl"
bool giReflectionTextureValid = false;

float giReflectionEmission(int id, vec3 albedo) {
    #ifndef GENERATED_EMISSION
    return 0.0;
    #else
    vec3 c = pow(clamp(albedo, 0.0, 1.0), vec3(1.0 / 2.2));
    float l = clamp(length(c), 0.0, 1.0);
    float vanillaMask = vanillaEmissionMask(id, c);

    if (vanillaMask >= 0.0) return vanillaMask;

    if (id == 5 || id == 15) return float((c.r > 0.8 && c.g > 0.5) || (c.r > 0.6 && c.b < 0.2)) * 0.7;

    if (id == 6 || id == 16) return float(c.b > 0.5);

    if (id == 7 || id == 8 || id == 9 || id == 31) return l * l * 0.5;

    if (id == 10) return float((c.g - c.r < 0.25 && c.r - c.b > 0.485) || (c.r > 0.9 && c.r - c.g - c.b > -1.0));

    if (id == 11) return l * l * 0.5;

    if (id == 12) return l;

    if (id == 13) return float(c.r > 0.6);

    if (id == 21) return float(c.r > 0.7 && l > 0.4) * l * 0.25;

    if (id >= 32 && id <= 34) return l * 0.5;

    if (id == 3) return float(l > 0.99) * 0.25;

    if (id == 80) return l * float(c.r - c.b > 0.0 && c.g > 0.4) * 0.125 * chorusFlashBoost();

    if (id >= 90 && id <= 94) return pow8(l) * 0.0125;

    // Unknown emissive texture: a conservative bright-texel mask, not the
    // propagated RGB light multiplied into the whole block housing.
    return smoothstep(0.55, 0.95, maxOf(c)) * 0.25;
    #endif
}
#endif

#ifdef GENERATED_REFLECTION_TRACE
#include "/lib/vx/giReflectionCache.glsl"
#include "/lib/vx/giApply.glsl"
#endif

vec3 giSurfaceRadiance(ivec3 hitCell, ivec3 hitFace, vec3 hitPos, uint hitWord, float skyLight, vec4 floodfill, vec3 lightDirection, float sunBounce, vec3 albedo) {
    #ifdef GENERATED_REFLECTION_TRACE
    vec4 cached = giReflectionCache(hitCell, hitFace, hitPos, hitWord);
    #else
    vec4 cached = giCacheFetch(hitCell + hitFace);
    #endif
    vec3 faceNormal = dot(giHitNormal, giHitNormal) > 0.5 ? giHitNormal : vec3(hitFace);
    #ifdef GENERATED_REFLECTION_TRACE
    if (!giVoxelNonFull(hitWord) && isInsideVoxelVolume(vec3(giHitOwner)) && abs(hitFace.x) + abs(hitFace.y) + abs(hitFace.z) == 1) {
        uint shift = giFaceLightShift(hitFace);
        uint packedSky = texelFetch(voxelGiSampler, giFaceLightAddress(giHitOwner), 0).r;

        if ((packedSky & (1u << (24u + shift / 4u))) != 0u) skyLight = float((packedSky >> shift) & 15u) / 15.0;
    }
    #endif

    #ifdef END
    skyLight = 1.0;
    #endif
    float sunFacing = clamp(dot(faceNormal, lightDirection) * 1.01 - 0.01, 0.0, 1.0);
    float sunLight = 0.0;

    #if !defined END || (!defined GI_CACHE_TRACE && !defined GI_CACHE_SURFACE)
    if (sunFacing > 0.0 && shadowFade > 0.0
        #ifdef END
        && getEndFlashStrength() > 0.0
        #endif
        ) {
        vec3 hitWorld = voxelToWorld(hitPos);
        vec3 shadowClip = projMAD(shadowProjection, mat3(shadowModelView) * hitWorld + shadowModelView[3].xyz);
        vec3 shadowPos = ToShadow(hitWorld + faceNormal * (2.0 * shadowDistance / float(shadowMapResolution) * (length(shadowClip.xy) * shadowMapBias + (1.0 - shadowMapBias))));
             shadowPos.z -= 0.0512 / float(shadowMapResolution) + 2.0 / 65536.0;
        #ifdef END
        sunLight = 0.0; // No vanilla skylight fallback outside the shadow map.
        #else
        sunLight = pow32(skyLight * skyLight);
        #endif

        if (clamp(shadowPos, 0.0, 1.0) == shadowPos) sunLight = clamp((texture2D(shadowtex1, shadowPos.xy).r - shadowPos.z) * 65536.0, 0.0, 1.0);

        sunLight *= sunFacing * (1.0 - wetness * 0.5) * shadowFade;

        #ifdef CLOUD_SHADOWS_GLSL
        if (sunLight > 0.0) sunLight *= getCloudShadow(hitWorld + cameraPosition, lightDirection);
        #endif
    }
    #endif

    float vanillaDiffuse = (0.25 * faceNormal.y + 0.75) + (0.667 - abs(faceNormal.x)) * (1.0 - abs(faceNormal.y)) * 0.15;
          vanillaDiffuse *= vanillaDiffuse;
    #ifdef END
    vanillaDiffuse = 1.0;
    #endif

    vec3 blockLight = floodfill.a > 1.5 && (floodfill.a < 199.5 || floodfill.a > 216.5) ? pow(floodfill.rgb, vec3(1.0 / FLOODFILL_RADIUS)) * FLOODFILL_BRIGHTNESS * (giVoxelNonFull(hitWord) ? 10.0 : 2.0) : vec3(0.0);

    if (any(isnan(cached)) || any(isinf(cached))) cached = vec4(0.0, 0.0, 0.0, -1.0);
    cached = clamp(cached, vec4(0.0, 0.0, 0.0, -1.0), vec4(64.0, 64.0, 64.0, 1.0));
    #ifdef GENERATED_REFLECTION_TRACE
    vec3 hitView = mat3(gbufferModelView) * voxelToWorld(hitPos) + gbufferModelView[3].xyz;
    float ambientWeight = vanillaDiffuse * skyLight;
    #ifdef END
    vec3 ambient = giAmbientDelta(cached, ambientWeight, 1.0, hitView) + endSkyAmbient * ambientWeight;
    #else
    vec3 bounce = cached.a < 0.0 ? vec3(0.0) : cached.rgb * GI_STRENGTH;
    vec3 ambient = cached.a < 0.0 ? vec3(0.0) : giAmbientDelta(cached, ambientWeight, 1.0, hitView) + ambientCol * (1.0 - clamp(dot(normalize(hitView), lightVec), 0.0, 1.0) * 0.5) * ambientWeight;
    #endif
    #else
    #if defined GI_CACHE_SURFACE && defined GI_EDIT_RECOVERY
    cached.rgb *= giCacheBounceScale;
    #endif
    #ifdef END
    // Trace the same normalized, isotropic environment used by the visible
    // receiver. Alpha is sky visibility; RGB is reflected/emitted radiance.
    // Missing cells keep the far-surface baseline until occlusion is measured.
    float skyVisibility = cached.a < 0.0 ? 1.0 : clamp(cached.a, 0.0, 1.0);
    vec3 ambient = endSkyAmbient * mix(1.0, skyVisibility, GI_SKY_SHADOW)
        + (cached.a < 0.0 ? vec3(0.0) : cached.rgb * GI_MULTI_BOUNCE);
    #else
    vec3 ambient = cached.a < 0.0 ? vec3(0.0) : ambientCol * cached.a * clamp(skyLight * 8.0, 0.0, 1.0) + cached.rgb * GI_MULTI_BOUNCE;
    #endif
    #endif
    #ifdef GENERATED_REFLECTION_TRACE
    float emission = giReflectionTextureValid && maxOf(blockLight) > 0.0 ? giReflectionEmission(int(floodfill.a + 0.5) + 1, albedo) : 0.0;
    #ifdef END
    // The flash adds directional light to the same occludable ambient.
    vec3 lighting = ambient + vanillaDiffuse * lightCol * sunBounce * sunLight;
    #else
    vec3 lighting = vanillaDiffuse * (lightCol * (0.15 + skyLight * 0.85) * sunBounce * sunLight + minLightCol * (1.0 - skyLight)) + ambient * (1.0 - sunLight) + bounce * sunLight;
    #endif
    #else
    #ifdef END
    vec3 lighting = ambient + blockLight;
    #else
    vec3 lighting = mix(ambient, lightCol * (0.15 + skyLight * 0.85) * sunBounce, sunLight) + blockLight;
    #endif
    #endif
    vec3 surface = albedo * vanillaDiffuse;
    #if defined GI_SEPARATE_END_FLASH && !defined GI_CACHE_TRACE && !defined GI_CACHE_SURFACE
    giHitFlashRadiance = surface * (endFlashCol * (0.25 * sunBounce * sunLight)) * giPassTint;
    #endif

    int sourceId = int(floodfill.a + 0.5) + 1;
    vec3 source = surface * blockLight;

    if (maxOf(blockLight) > 0.0 && giCalibratedSource(sourceId)) {
        vec3 configured = pow(max(floodfill.rgb, vec3(0.0)), vec3(1.0 / FLOODFILL_RADIUS));
        source = giSourceMean(sourceId, configured);
    }

    giHitEmission = source * giPassTint;
    giHitBlockLuminance = dot(giHitEmission, vec3(0.2126, 0.7152, 0.0722));
    #ifndef GENERATED_REFLECTION_TRACE
    // In a sealed dark cell, recursive cached radiance is predominantly block
    // light, not sky. Track it separately from the directly emissive hit.
    vec3 bouncedBlock = cached.a < 0.0 ? vec3(0.0) : surface * cached.rgb * GI_MULTI_BOUNCE * giPassTint *
    #ifdef END
    (1.0 - clamp(cached.a, 0.0, 1.0));
    #else
    (1.0 - sunLight) * (1.0 - smoothstep(0.0, 0.27, skyLight));
    #endif
    giHitBlockLuminance += dot(bouncedBlock, vec3(0.2126, 0.7152, 0.0722));
    #endif
    giHitLamp = maxOf(blockLight) > 0.0;

    #ifdef GENERATED_REFLECTION_TRACE
    return (albedo * lighting + albedo * emission * EMISSION_STRENGTH) * giPassTint;
    #else
    return (surface * (lighting - blockLight) + source) * giPassTint;
    #endif
}

vec3 giHitRadianceWithAlbedo(ivec3 hitCell, ivec3 hitFace, vec3 hitPos, uint hitWord, vec3 lightDirection, float sunBounce, vec3 albedo) {
    vec4 floodfill = (frameCounter & 1) == 0 ? texelFetch(floodfillSamplerCopy, giHitOwner, 0) : texelFetch(floodfillSampler, giHitOwner, 0);

    return giSurfaceRadiance(hitCell, hitFace, hitPos, hitWord, giVoxelSkyLight(hitWord), floodfill, lightDirection, sunBounce, albedo);
}

vec3 giHitRadiance(ivec3 hitCell, ivec3 hitFace, vec3 hitPos, uint hitWord, vec3 lightDirection, float sunBounce) {
    return giHitRadianceWithAlbedo(hitCell, hitFace, hitPos, hitWord, lightDirection, sunBounce, giVoxelAlbedo(hitWord));
}

vec4 giTraceRadiance(vec3 origin, vec3 direction, vec3 lightDirection) {
    vec4 radiance = vec4(0.0, 0.0, 0.0, 1.0);
    ivec3 hitCell, hitFace;
    float hitDistance;
    uint hitWord;

    if (giTrace(origin, direction, ivec3(-1), hitCell, hitFace, hitDistance, hitWord)) radiance = vec4(giHitRadiance(hitCell, hitFace, origin + direction * hitDistance, hitWord, lightDirection, GI_SUN_BOUNCE), 0.0);

    radiance.rgb += giPassLight;

    return radiance;
}

vec2 giLampedDirections(vec3 origin, vec3 normal, out vec3 direction, out vec3 lampDirection) {
    ivec3 lampCell;
    uint activeCells;
    float lampTotal = giLampPick(origin, normal, lampCell, activeCells);

    direction = giCosineDirection(normal);
    lampDirection = direction;

    if (lampTotal <= 0.0) return vec2(1.0, 0.0);

    vec3 lampAxis;
    float lampSize = giCellCone(lampCell, origin, lampAxis);
    float pointX = giRandom();
    float pointY = giRandom();

    lampDirection = giConeDirection(lampAxis, lampSize, vec2(pointX, pointY));

    vec2 lampDensity = giLampDensity(origin, normal, direction, lampDirection, lampCell, activeCells) / lampTotal;
    float cosineDensity = giCosinePdf(normal, direction);
    float lampCosineDensity = giCosinePdf(normal, lampDirection);

    return vec2(lampDensity.x > 0.0 ? cosineDensity / (cosineDensity + lampDensity.x) : 1.0, lampCosineDensity > 0.0 ? lampCosineDensity / (lampCosineDensity + lampDensity.y) : 0.0);
}

#endif // GI_TRACE_VISIBILITY_ONLY
