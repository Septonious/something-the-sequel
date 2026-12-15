#ifndef SOLAS_REFLECTION_JITTER_INCLUDED
#define SOLAS_REFLECTION_JITTER_INCLUDED
#ifdef TAA
#ifndef SOLAS_JITTER_PATTERN
#include "/lib/antialiasing/jitterPattern.glsl"
#endif
#endif
#endif

float voxelHitScreen(sampler2D depthSampler, vec3 hitPos, ivec3 hitFace, out vec2 hitUv) {
    vec3 worldHit = voxelToWorld(hitPos);
    vec3 viewHit = mat3(gbufferModelView) * worldHit + gbufferModelView[3].xyz;
    vec3 screen = ToScreen(viewHit);
    vec2 jitter = vec2(0.0);
    #ifdef TAA
    jitter = jitterOffsets8[0] * 0.5 / vec2(textureSize(depthSampler, 0));
    #endif
    screen.xy += jitter;

    hitUv = screen.xy;

    if (dot(giHitNormal, worldHit) >= 0.0 || viewHit.z > -near || clamp(screen.xy, 0.0, 1.0) != screen.xy) return 0.0;

    vec2 edge = min(screen.xy, 1.0 - screen.xy);

    ivec2 size = textureSize(depthSampler, 0);
    ivec2 px = clamp(ivec2(screen.xy * vec2(size)), ivec2(0), size - 1);
    float z = texelFetch(depthSampler, px, 0).r;

    if (z <= 0.56 || z >= 1.0) return 0.0;
    vec2 depthUV = (vec2(px) + 0.5) / vec2(size);
    vec3 actual = ToView(vec3(depthUV - jitter, z));
    float tolerance = clamp(-viewHit.z * 0.0015, 0.02, 0.075);

    if (abs(actual.z - viewHit.z) > tolerance) return 0.0;
    vec3 actualVoxel = worldToVoxel(mat3(gbufferModelViewInverse) * actual + gbufferModelViewInverse[3].xyz);

    if (any(lessThan(actualVoxel, vec3(giHitOwner) - 0.06)) || any(greaterThan(actualVoxel, vec3(giHitOwner) + 1.06))) return 0.0;

    return (1.0 - smoothstep(tolerance * 0.5, tolerance, abs(actual.z - viewHit.z))) * clamp(min(edge.x, edge.y) * 20.0, 0.0, 1.0);
}

#include "/lib/vx/giBrick.glsl"

uint reflectionQuadIndex = 0xffffffffu;
vec2 reflectionQuadUV = vec2(0.0);

vec3 reflectionGlassTint(uint word) {
    vec3 glass = vec3((word >> 14u) & 127u,(word >> 7u) & 127u, word & 127u) / 127.0;
    float peak = max(maxOf(glass), 0.001);
    glass /= peak;

    return glass * glass * mix(peak, 1.0, 1.0 - min(glass.r, min(glass.g, glass.b)));
}

bool voxelReflectionHit(vec3 origin, vec3 direction, out ivec3 hitCell, out ivec3 hitFace, out float hitDistance, out uint hitWord) {
    vec3 directionSign = vec3(greaterThanEqual(direction, vec3(0.0))) * 2.0 - 1.0;
    vec3 delta = 1.0 / max(abs(direction), vec3(0.00001));
    ivec3 cell = ivec3(floor(origin));
    ivec3 cellStep = ivec3(directionSign);
    vec3 rayInverse = directionSign * delta;
    vec3 side = (vec3(cell) + max(directionSign, 0.0) - origin) * rayInverse;
    uint frontFaces = (directionSign.x > 0.0 ? 1u : 2u) | (directionSign.y > 0.0 ? 4u : 8u) | (directionSign.z > 0.0 ? 16u : 32u);
    const vec3 brickSize = vec3(giBrickSize);
    ivec3 brickCount = ivec3(voxelVolumeSize) >> giBrickShift;
    uint brickMask = 0u;
    bool first = true;
    bool advance = false;
    bool sameBrick = false;

    hitCell = cell;
    hitFace = ivec3(0);
    hitDistance = 0.0;
    hitWord = 0u;
    giHitNormal = vec3(0.0);
    reflectionQuadIndex = 0xffffffffu;
    reflectionQuadUV = vec2(0.0);
    giPassLight = vec3(0.0);
    giPassTint = vec3(1.0);

    vec3 local = vec3(0.0);
    int i = 0;

    for (int rounds = 0; rounds < 768; rounds++) {
        int pending = 0;
        uint walkHead = 0u, walkHeadUp = 0u, walkLow = 0u, walkHigh = 0u;

        for (; i < 384; i++) {
            if (advance) {
                ivec3 previousCell = cell;

                if (side.x < side.y && side.x < side.z) {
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

                sameBrick = (cell >> giBrickShift) == (previousCell >> giBrickShift);
            }

            advance = true;

            if (any(lessThan(cell, ivec3(0))) || any(greaterThanEqual(cell, ivec3(voxelVolumeSize)))) return false;

            // A corner/edge touch has zero traversal length; do not shade that voxel.
            if (minOf(side) <= hitDistance) {
                sameBrick = false;
                first = false;

                continue;
            }

            if (!sameBrick) {
                ivec3 brick = cell >> giBrickShift;

                brickMask = texelFetch(voxelGiSampler, giBrickAddress(brick), 0).r;

                if (brickMask == 0u) {
                    pending = 1;

                    break;
                }

                sameBrick = true;
            }

            if ((brickMask & giBrickBit(cell)) == 0u) {
                first = false;

                continue;
            }

            hitWord = texelFetch(voxelGiSampler, cell, 0).r;

            bool skipFirst = first && !giVoxelNonFull(hitWord);

            first = false;

            if (skipFirst || hitWord == 0u) continue;

            if (giVoxelSeeThrough(hitWord) || giVoxelPlant(hitWord)) {
                vec4 passFloodfill = (frameCounter & 1) == 0 ? texelFetch(floodfillSamplerCopy, cell, 0) : texelFetch(floodfillSampler, cell, 0);

                if (passFloodfill.a > 1.5 && (passFloodfill.a < 199.5 || passFloodfill.a > 216.5)) {
                    // Do not render luminous voxels as cubes in specular rays.
                } else if (passFloodfill.a > 199.5) {
                    if (giVoxelNonFull(hitWord)) giPassTint *= reflectionGlassTint(hitWord);
                    else {
                        ivec3 behindCell = cell + hitFace;
                        bool behindInside = isInsideVoxelVolume(vec3(behindCell));
                        uint behindWord = behindInside ? texelFetch(voxelGiSampler, behindCell, 0).r : 0u;
                        float behindId = behindInside ? ((frameCounter & 1) == 0 ? texelFetch(floodfillSamplerCopy, behindCell, 0).a : texelFetch(floodfillSampler, behindCell, 0).a) : 0.0;

                        if (!giVoxelSeeThrough(behindWord) || giVoxelNonFull(behindWord) || abs(behindId - passFloodfill.a) > 0.5) {
                            hitCell = cell;
                            giHitOwner = cell;
                            giHitNormal = vec3(hitFace);

                            return true;
                        }
                    }
                }

                continue;
            }

            if (giVoxelNonFull(hitWord)) {
                uint bounds = texelFetch(voxelGiSampler, ivec3(VOXEL_VOLUME_SIZE + cell.x * 2 + 1, cell.yz), 0).r;

                if (bounds == 0u) continue;

                local = (origin - vec3(cell)) * 32.0;

                vec3 boundA = (vec3(giBoundLow32(bounds)) - local) * rayInverse;
                vec3 boundB = (vec3(giBoundHigh32(bounds)) - local) * rayInverse;
                vec3 boundEnter = min(boundA, boundB);
                vec3 boundLeave = max(boundA, boundB);
                float boundExit = min(boundLeave.x, min(boundLeave.y, boundLeave.z));

                if (max(boundEnter.x, max(boundEnter.y, boundEnter.z)) > boundExit || boundExit < hitDistance * 32.0 - 0.01) continue;

                // Thin geometry usually misses its cell bounds. Fetch the quad
                // list and cluster headers only after that inexpensive test.
                walkHead = texelFetch(voxelGiSampler, ivec3(VOXEL_VOLUME_SIZE + cell.x * 2, cell.yz), 0).r;
                walkHeadUp = texelFetch(voxelGiSampler, giQuadClusterAddress(cell, 0), 0).r;
                walkLow = texelFetch(voxelGiSampler, giQuadClusterAddress(cell, 1), 0).r;
                walkHigh = texelFetch(voxelGiSampler, giQuadClusterAddress(cell, 2), 0).r;
                pending = 2;

                break;
            }

            hitCell = cell;
            giHitOwner = cell;
            giHitNormal = vec3(hitFace);

            return true;
        }

        if (pending == 0) return false;

        if (pending == 1) {
            ivec3 brick = cell >> giBrickShift;

            vec3 brickSide = ((vec3(brick) + max(directionSign, 0.0)) * brickSize - origin) * rayInverse;
            vec3 brickDelta = delta * brickSize;
            ivec3 axis = ivec3(0);
            ivec3 superBrick = ivec3(-100);
            bool superEmpty = true;

            for (int j = 0; j < 160; j++) {
                if (superEmpty && (brick >> 2) == superBrick) {
                    // Skip the interior of a known empty 16 x 8 x 16 region.
                    // Advance each component with the same repeated additions
                    // as the ordered brick DDA, stopping before its first exit.
                    // The ordinary step below retains exact edge/corner order.
                    ivec3 remaining = ivec3(mix(vec3((brick & 3) + 1), vec3(4 - (brick & 3)), greaterThan(cellStep, ivec3(0))));
                    vec3 superSide = brickSide;

                    for (int k = 1; k < 4; k++) {
                        if (remaining.x > k) superSide.x += brickDelta.x;
                        if (remaining.y > k) superSide.y += brickDelta.y;
                        if (remaining.z > k) superSide.z += brickDelta.z;
                    }

                    float superExit = minOf(superSide);

                    for (int k = 0; k < 3; k++) {
                        if (brickSide.x < superExit) { brickSide.x += brickDelta.x; brick.x += cellStep.x; }
                        if (brickSide.y < superExit) { brickSide.y += brickDelta.y; brick.y += cellStep.y; }
                        if (brickSide.z < superExit) { brickSide.z += brickDelta.z; brick.z += cellStep.z; }
                    }
                }

                if (brickSide.x < brickSide.y && brickSide.x < brickSide.z) {
                    hitDistance = brickSide.x;
                    brickSide.x += brickDelta.x;
                    brick.x += cellStep.x;
                    axis = ivec3(1, 0, 0);
                } else if (brickSide.y < brickSide.z) {
                    hitDistance = brickSide.y;
                    brickSide.y += brickDelta.y;
                    brick.y += cellStep.y;
                    axis = ivec3(0, 1, 0);
                } else {
                    hitDistance = brickSide.z;
                    brickSide.z += brickDelta.z;
                    brick.z += cellStep.z;
                    axis = ivec3(0, 0, 1);
                }

                if ((brick >> 2) != superBrick) {
                    if (any(lessThan(brick, ivec3(0))) || any(greaterThanEqual(brick, brickCount))) return false;

                    superBrick = brick >> 2;
                    superEmpty = giSuperBrick[giSuperBrickIndex(brick)] == 0u;
                }

                if (superEmpty) continue;

                brickMask = texelFetch(voxelGiSampler, giBrickAddress(brick), 0).r;

                if (brickMask != 0u) break;
            }

            cell = clamp(ivec3(floor(origin + direction * (hitDistance + 0.0001))), brick << giBrickShift,(brick << giBrickShift) + ivec3(3, 1, 3));
            side = (vec3(cell) + max(directionSign, 0.0) - origin) * rayInverse;
            hitFace = -cellStep * axis;
            first = false;
            sameBrick = true;
            advance = false;

            continue;
        }

        vec3 nearestNormal = vec3(0.0);
        float nearest = 1000000.0;
        float enterLow = giQuadClusterEnter(walkLow, local, rayInverse, hitDistance * 32.0 - 0.01);
        float enterHigh = giQuadClusterEnter(walkHigh, local, rayInverse, hitDistance * 32.0 - 0.01);
        bool highFirst = enterHigh < enterLow;
        uint nearestIndex = 0xffffffffu;
        vec2 nearestUV = vec2(0.0);
        float cellExit = min(side.x, min(side.y, side.z)) * 32.0;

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

                    if (boxDistance < max(hitDistance * 32.0 - 0.01, 0.001) || boxDistance > cellExit + 0.01 || boxDistance >= nearest) continue;
                    ivec2 plane = ivec2(axis == 0 ? 1 : 0, axis == 2 ? 1 : 2);
                    vec3 boxPoint = (local + direction * boxDistance - corner) / max(edgeA, vec3(0.001));
                    vec2 quadCoord = vec2(boxPoint[plane.x], boxPoint[plane.y]);

                    if (any(lessThan(quadCoord, vec2(-0.0001))) || any(greaterThan(quadCoord, vec2(1.0001)))) continue;
                    quadCoord = clamp(quadCoord, 0.0, 1.0);

                    if (holes && giQuadOpen(index, flags, quadCoord)) continue;
                    nearestIndex = index;
                    nearestUV = mix((flags & 1u) != 0u ? quadCoord.yx : quadCoord, 1.0 - ((flags & 1u) != 0u ? quadCoord.yx : quadCoord), vec2((flags >> 1u) & 1u,(flags >> 2u) & 1u));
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

                    if (quadDistance < max(hitDistance * 32.0 - 0.01, 0.001) || quadDistance > cellExit + 0.01 || quadDistance >= nearest || clamp(quadCoord, 0.0, 1.0) != quadCoord) continue;

                    if (holes && giQuadOpen(index, flags, quadCoord)) continue;

                    nearestIndex = index;
                    vec2 uv = (flags & 1u) != 0u ? quadCoord.yx : quadCoord;
                    nearestUV = mix(uv, 1.0 - uv, vec2((flags >> 1u) & 1u,(flags >> 2u) & 1u));
                    nearest = quadDistance;
                    nearestNormal = normal;
                }
            }
        }

        if (nearestNormal != vec3(0.0)) {
            vec3 dominant = abs(nearestNormal);

            hitDistance = nearest / 32.0;
            int axis = dominant.x >= dominant.y && dominant.x >= dominant.z ? 0 : (dominant.y >= dominant.z ? 1 : 2);
            hitFace = ivec3(0);
            hitFace[axis] = nearestNormal[axis] > 0.0 ? 1 : -1;
            reflectionQuadIndex = nearestIndex;
            reflectionQuadUV = nearestUV;
            hitCell = ivec3(floor(origin + direction * hitDistance + normalize(nearestNormal) * 0.01)) - hitFace;
            giHitOwner = cell;
            giHitNormal = normalize(nearestNormal);

            return true;
        }

        i++;
    }

    return false;
}
