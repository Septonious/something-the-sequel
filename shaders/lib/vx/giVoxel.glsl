bool giVoxelNonFull(uint word) {
    return (word >> 31u) != 0u || ((word >> 28u) >= 1u && (word >> 28u) <= 3u);
}

bool giVoxelSeeThrough(uint word) {
    return word != 0u && ((word >> 28u) == 0u || (word >> 30u) == 3u);
}

bool giVoxelLeaves(uint word) {
    return ((word >> 27u) & 1u) != 0u;
}

bool giVoxelPlant(uint word) {
    return ((word >> 26u) & 1u) != 0u;
}

float giVoxelSkyLight(uint word) {
    return float((word >> 21u) & 15u) / 15.0;
}

bool giVoxelReflective(uint word) {
    return ((word >> 25u) & 1u) != 0u;
}

vec3 giVoxelAlbedo(uint word) {
    vec3 albedo = vec3((word >> 14u) & 127u,(word >> 7u) & 127u, word & 127u) / 127.0;

    return pow(albedo, vec3(2.2));
}

int giBoundY16(int index) {
    return index <= 8 ? index : (index <= 11 ? 2 * index - 8 : index + 3);
}

uvec3 giBoundBits(uint bounds) {
    return uvec3(bounds & 511u, bounds >> 18u,(bounds >> 9u) & 511u);
}

ivec3 giBoundLow8(uint bounds) {
    ivec3 index = findLSB(giBoundBits(bounds));

    return ivec3(index.x, giBoundY16(index.y) >> 1, index.z);
}

ivec3 giBoundHigh8(uint bounds) {
    ivec3 index = findMSB(giBoundBits(bounds));

    return ivec3(index.x,(giBoundY16(index.y) + 1) >> 1, index.z);
}

vec3 giBoundLow32(uint bounds) {
    ivec3 index = findLSB(giBoundBits(bounds));
    int y16 = giBoundY16(index.y);

    return vec3(float(index.x * 4), max(float(y16 * 2) - 0.0625, float((y16 >> 1) * 4)), float(index.z * 4));
}

vec3 giBoundHigh32(uint bounds) {
    ivec3 index = findMSB(giBoundBits(bounds));
    int y16 = giBoundY16(index.y);

    return vec3(float(index.x * 4), min(float(y16 * 2) + 0.0625, float(((y16 + 1) >> 1) * 4)), float(index.z * 4));
}

#ifdef WORLD_SPACE_REFLECTIONS
const int giQuadClusterOffset = VOXEL_VOLUME_SIZE * 7 + VOXEL_VOLUME_SIZE / 16;
#elif defined GI_BRICK_TRAVERSAL
const int giQuadClusterOffset = VOXEL_VOLUME_SIZE * 3 + VOXEL_VOLUME_SIZE / 16;
#else
const int giQuadClusterOffset = VOXEL_VOLUME_SIZE * 3;
#endif

ivec3 giQuadClusterAddress(ivec3 cell, int word) {
    return ivec3(giQuadClusterOffset + cell.x * 3 + word, cell.yz);
}

float giQuadClusterEnter(uint bounds, vec3 local, vec3 rayInverse, float start) {
    if (bounds == 0u) return 1000000.0;

    vec3 boundA = (giBoundLow32(bounds) - 0.01 - local) * rayInverse;
    vec3 boundB = (giBoundHigh32(bounds) + 0.01 - local) * rayInverse;
    vec3 boundEnter = min(boundA, boundB);
    vec3 boundLeave = max(boundA, boundB);
    float boundExit = min(boundLeave.x, min(boundLeave.y, boundLeave.z));
    float boundStart = max(boundEnter.x, max(boundEnter.y, boundEnter.z));

    return boundStart > boundExit || boundExit < start ? 1000000.0 : boundStart;
}

int giQuadHalf(int frame) {
    #if GI_QUAD_REFRESH > 1
    return ((frame / GI_QUAD_REFRESH) & 1) * (VOXEL_VOLUME_SIZE == 256 ? 256 : (VOXEL_VOLUME_SIZE == 192 ? 128 : 64));
    #else
    return 0;
    #endif
}

#ifdef WORLD_SPACE_REFLECTIONS
ivec3 giFaceLightAddress(ivec3 cell) {
    return ivec3(VOXEL_VOLUME_SIZE * 6 + VOXEL_VOLUME_SIZE / 32 + cell.x, cell.yz);
}

uint giFaceLightShift(ivec3 face) {
    return uint(4 * ((face.x != 0 ? 0 : (face.y != 0 ? 2 : 4)) + int(face.x + face.y + face.z < 0)));
}
#endif

#if defined VSH && defined SHADOW
#if defined GI_BRICK_TRAVERSAL || defined WORLD_SPACE_REFLECTIONS
#include "/lib/vx/giBrick.glsl"
#endif

// The base word is monotonically accumulated in an atlas cleared each frame.
// Exactly the first nonzero writer sets the occupancy bit. This covers every
// write path (including invisible emitters), not just the first quad vertex.
void giWriteVoxelWord(ivec3 cell, uint word) {
    #if defined GI_BRICK_TRAVERSAL || defined WORLD_SPACE_REFLECTIONS
    uint previous = imageAtomicMax(voxel_gi_img, cell, word);

    if (previous == 0u && word != 0u) {
        #ifdef WORLD_SPACE_REFLECTIONS
        if (imageAtomicOr(voxel_gi_img, giBrickAddress(cell >> giBrickShift), giBrickBit(cell)) == 0u) atomicOr(giSuperBrick[giSuperBrickIndex(cell >> giBrickShift)], 1u);
        #else
        imageAtomicOr(voxel_gi_img, giBrickAddress(cell >> giBrickShift), giBrickBit(cell));
        #endif
    }
    #else
    imageAtomicMax(voxel_gi_img, cell, word);
    #endif
}

const uint giQuadSlots = VOXEL_VOLUME_SIZE == 256 ? 1048576u : (VOXEL_VOLUME_SIZE == 192 ? 524288u : 262144u);

#if GI_QUAD_REFRESH > 1
layout(std430, binding = 3) buffer giQuadAnchors {
    ivec4 giQuadAnchor[2];
};
#endif

uint giHash(uint value) {
    value ^= value >> 16u;
    value *= 0x7feb352du;
    value ^= value >> 15u;
    value *= 0x846ca68bu;

    return value ^ (value >> 16u);
}

void updateVoxelGi(int blockId, float skyLight) {
    #ifdef END
    skyLight = 1.0;
    #endif
    bool head = blockEntityId == 10086;
    bool blockEmitter = blockEntityId == 10100 || blockEntityId == 10101;
    bool entityModel = head || blockEmitter;

    if (!entityModel && (blockId == 10001 || !any(equal(ivec4(renderStage), ivec4(MC_RENDER_STAGE_TERRAIN_SOLID, MC_RENDER_STAGE_TERRAIN_TRANSLUCENT, MC_RENDER_STAGE_TERRAIN_CUTOUT, MC_RENDER_STAGE_TERRAIN_CUTOUT_MIPPED))))) return;

    vec3 midBlock = entityModel ? vec3(0.0) : at_midBlock;
    vec3 modelPos = gl_Vertex.xyz + midBlock / 64.0;
    vec3 viewPos = mat3(gl_ModelViewMatrix) * modelPos + gl_ModelViewMatrix[3].xyz;
    vec3 shadowPos = mat3(shadowModelViewInverse) * viewPos + shadowModelViewInverse[3].xyz;
    vec3 voxelPos = worldToVoxel(shadowPos);

    if (entityModel) {
        vec2 uvSide = sign(gl_MultiTexCoord0.xy - mc_midTexCoord.xy);
        vec3 outward = gl_Normal + at_tangent.xyz * uvSide.x + cross(at_tangent.xyz, gl_Normal) * (at_tangent.w * uvSide.y);

        blockId = blockEmitter ? blockEntityId : 0;
        midBlock = (floor(voxelPos - mat3(shadowModelViewInverse) * (mat3(gl_ModelViewMatrix) * outward) * 0.1) + 0.5 - voxelPos) * 64.0;
        voxelPos += midBlock / 64.0;
    }

    // Atlas addressing must never allow an upper-bound voxel into the next field.
    if (any(lessThan(voxelPos, vec3(0.0))) || any(greaterThanEqual(voxelPos, voxelVolumeSize))) return;

    if (blockId >= 10110 && blockId <= 10124) {
        giWriteVoxelWord(ivec3(voxelPos),(1u << 26u) | (uint(clamp(skyLight, 0.0, 1.0) * 15.0 + 0.5) << 21u));

        return;
    }

    bool plant = blockId == 10105 || blockId == 10109 || blockId == 10013 || (blockId >= 10304 && blockId <= 10319 && blockId != 10314) || (blockId >= 10035 && blockId <= 10040);
    bool corner = all(greaterThanEqual(abs(midBlock), vec3(31.5)));
    bool modeledLamp = blockId == 10100 || blockId == 10101 || blockId == 10103 || blockId == 10104 || blockId == 10108 || (blockId >= 10125 && blockId <= 10132) || (blockId >= 10137 && blockId <= 10140) || blockId == 10005 || blockId == 10006 || blockId == 10007 || blockId == 10014 || blockId == 10029 || blockId == 10083 || blockId == 10084 || (blockId >= 10043 && blockId <= 10059) || (blockId >= 10090 && blockId <= 10094);
    ivec3 cell = ivec3(voxelPos);

    if (blockEmitter && (gl_VertexID & 3) == 0) imageStore(voxel_img, cell, uvec4(uint(blockId - 10001), 0u, 0u, 0u));
    ivec3 previousCell = cell + ivec3(floor(cameraPosition) - floor(previousCameraPosition));
    int quadVertex = (gl_VertexID - gl_BaseVertexARB) & 3;
    uint shape = 0u;
    #if GI_QUAD_REFRESH > 1
    ivec3 quadBlock = cell + ivec3(floor(cameraPosition));
    ivec4 quadAnchor = giQuadAnchor[(frameCounter / GI_QUAD_REFRESH) & 1];
    ivec3 quadCell = quadBlock - quadAnchor.xyz;
    ivec3 quadSection = quadBlock >> 4;
    bool quadTurn = quadAnchor.w != 0 && ((quadSection.x + quadSection.y * 3 + quadSection.z * 5 + frameCounter) & (GI_QUAD_REFRESH - 1)) == 0 && all(greaterThanEqual(quadCell, ivec3(0))) && all(lessThan(quadCell, ivec3(voxelVolumeSize)));
    #else
    ivec3 quadCell = cell;
    const bool quadTurn = true;
    #endif

    if (quadTurn && !plant && all(lessThan(cell, ivec3(voxelVolumeSize))) && all(greaterThanEqual(previousCell, ivec3(0))) && all(lessThan(previousCell, ivec3(voxelVolumeSize)))) {
        shape = texelFetch(voxelShapeSampler, previousCell + ivec3(0,(1 - (frameCounter & 1)) * (VOXEL_VOLUME_SIZE / 2), 0), 0).r;
    }

    // These lamp families contain thin geometry and mixed corner/non-corner
    // quads. Register the whole quad in the current frame; a previous-frame
    // shape tag is not sufficient after placement or a camera-cell shift.
    bool thinLamp = blockId == 10005 || blockId == 10006 || blockId == 10007 || blockId == 10083 || blockId == 10084;

    if (quadTurn && (shape == uint((frameCounter + 254) % 255 + 1) || thinLamp || (modeledLamp && !corner))) {
        uint cellIndex = uint(quadCell.x + (quadCell.y + quadCell.z * (VOXEL_VOLUME_SIZE / 2)) * VOXEL_VOLUME_SIZE);
        uint quadId = uint(gl_VertexID - quadVertex) + uint(renderStage) * 0x9e3779b9u;
        uint keyA = giHash(quadId + giHash(cellIndex)) | 1u;
        uint keyB = giHash(cellIndex + giHash(quadId ^ 0x85ebca6bu)) | 1u;
        uint slot = (keyA >> 1u) & (giQuadSlots - 1u);
        uvec3 point = uvec3(clamp(floor((0.5 - midBlock / 64.0) * 32.0 + 0.5), 0.0, 32.0));
        uint uvCorner = uint(gl_MultiTexCoord0.x > mc_midTexCoord.x) | (uint(gl_MultiTexCoord0.y > mc_midTexCoord.y) << 1u);
        uint entry = point.x | (point.y << 6u) | (point.z << 12u) | ((quadVertex == 0 ? (cellIndex & 2047u) | (uvCorner << 11u) : (quadVertex == 1 ? (cellIndex >> 12u) | (uvCorner << 11u) : uvCorner | (((cellIndex >> 11u) & 1u) << 2u))) << 18u) | 0x80000000u;
        vec2 uvLow = min(gl_MultiTexCoord0.xy, mc_midTexCoord.xy);
        vec2 uvSize = abs(mc_midTexCoord.xy - gl_MultiTexCoord0.xy);
        uvec2 alphaMask = uvec2(0xFFFFFFFFu);

        if (texture2DLod(tex, uvLow + uvSize * 0.5, 4.0).a <= 0.99) {
            alphaMask = uvec2(0u);
            vec2 atlasTexels = vec2(textureSize(tex, 0));

            if (all(lessThan(abs(uvSize * atlasTexels - 8.0), vec2(0.01)))) {
                for (int i = 0; i < 16; i++) {
                    ivec2 block = ivec2(i & 3, i >> 2);
                    uvec4 opaque = uvec4(greaterThanEqual(textureGather(tex, uvLow + vec2(block * 2 + 1) / atlasTexels, 3), vec4(0.1)));
                    int bit = (block.x * 2 + block.y * 16) & 31;
                    uint blockBits = (opaque.w << uint(bit)) | (opaque.z << uint(bit + 1)) | (opaque.x << uint(bit + 8)) | (opaque.y << uint(bit + 9));

                    if (block.y < 2) alphaMask.x |= blockBits;
                    else alphaMask.y |= blockBits;
                }
            } else {
                for (int i = 0; i < 64; i++) {
                    uint texelBit = uint(texture2DLod(tex, uvLow + uvSize * (vec2(i % 8, i / 8) + 0.5) / 8.0, 0.0).a >= 0.1) << uint(i & 31);

                    if (i < 32) alphaMask.x |= texelBit;
                    else alphaMask.y |= texelBit;
                }
            }
        }

        for (int i = 0; i < 16 && (quadVertex != 2 || alphaMask != uvec2(0xFFFFFFFFu)); i++) {
            ivec3 base = ivec3(int(slot & 63u) * GI_QUAD_STRIDE, int((slot >> 6u) & 63u), int(slot >> 12u) + giQuadHalf(frameCounter));
            uint owner = imageAtomicCompSwap(quad_hash_img, base, 0u, keyA);

            if (owner == 0u || owner == keyA) {
                owner = imageAtomicCompSwap(quad_hash_img, base + ivec3(1, 0, 0), 0u, keyB);

                if (owner == 0u || owner == keyB) {
                    // Publish vertex presence independently of the packed position (which may be zero).
                    if (quadVertex != 2) imageStore(quad_hash_img, base + ivec3(2 + min(quadVertex, 2), 0, 0), uvec4(entry));
                    #ifdef WORLD_SPACE_REFLECTIONS
                    if (quadVertex == 0 && !head) {
                        vec2 otherUV = mc_midTexCoord.xy * 2.0 - gl_MultiTexCoord0.xy;
                        vec2 atlasPixels = vec2(textureSize(tex, 0));
                        uvec2 lowUV = uvec2(clamp(floor(min(gl_MultiTexCoord0.xy, otherUV) * atlasPixels + 0.5), 0.0, 65535.0));
                        uvec2 highUV = uvec2(clamp(floor(max(gl_MultiTexCoord0.xy, otherUV) * atlasPixels + 0.5), 0.0, 65535.0));
                        imageStore(quad_hash_img, base + ivec3(13, 0, 0), uvec4(lowUV.x | (lowUV.y << 16u)));
                        imageStore(quad_hash_img, base + ivec3(14, 0, 0), uvec4(highUV.x | (highUV.y << 16u)));
                    }
                    #endif
                    if (alphaMask.x != 0xFFFFFFFFu) imageStore(quad_hash_img, base + ivec3(5 + int(uvCorner) * 2, 0, 0), uvec4(~alphaMask.x));

                    if (alphaMask.y != 0xFFFFFFFFu) imageStore(quad_hash_img, base + ivec3(6 + int(uvCorner) * 2, 0, 0), uvec4(~alphaMask.y));

                    break;
                }
            }

            slot = (slot + 1u) & (giQuadSlots - 1u);
        }
    }

    if (quadVertex != 0 && corner) return;

    vec4 texel = texture2DLod(tex, mc_midTexCoord.xy, 4.0);

    if (entityModel && texel.a < 0.5) return;

    uvec3 albedo = uvec3(clamp(texel.rgb * gl_Color.rgb, 0.0, 1.0) * 127.0 + 0.5);
    uint priority = gl_Normal.y > 0.5 ? 3u : (gl_Normal.y > -0.5 ? 2u : 1u);

    bool translucentStage = renderStage == MC_RENDER_STAGE_TERRAIN_TRANSLUCENT;
    bool seeThrough = (translucentStage && texel.a < 0.5 && !modeledLamp) || (blockId >= 10201 && blockId <= 10216);
    bool cutout = (texel.a <= 0.99 || (modeledLamp && !corner)) && blockId != 10314 && renderStage != MC_RENDER_STAGE_TERRAIN_TRANSLUCENT;
    uint kind = corner ? (seeThrough ? 0u : (cutout ? priority : 4u | priority)) : (seeThrough ? 12u | priority : 8u | priority);
    uint word = (kind << 28u) | (uint(blockId == 10314) << 27u) | (uint(plant) << 26u) | (uint(blockId == 20301 || blockId == 20320) << 25u) | (uint(clamp(skyLight, 0.0, 1.0) * 15.0 + 0.5) << 21u) | (albedo.r << 14u) | (albedo.g << 7u) | albedo.b;

    giWriteVoxelWord(cell, word);

    #ifdef WORLD_SPACE_REFLECTIONS
    if (corner && !entityModel) {
        if (word == 0u) imageAtomicOr(voxel_gi_img, giClearMaskAddress(cell >> giBrickShift), giBrickBit(cell));
        vec2 atlasSize = vec2(textureSize(tex, 0));
        uvec2 spriteLow = min(uvec2(min(gl_MultiTexCoord0.xy, mc_midTexCoord.xy * 2.0 - gl_MultiTexCoord0.xy) * atlasSize + 0.5), uvec2(8191u));
        uint spriteSize = uint(abs(mc_midTexCoord.x - gl_MultiTexCoord0.x) * 2.0 * atlasSize.x + 0.5);
        uint sprite = (uint(texel.a >= 0.5) << 31u) | (uint(any(lessThan(gl_Color.rgb, vec3(0.99)))) << 30u) | (spriteLow.x << 17u) | (spriteLow.y << 4u) | uint(findMSB(max(spriteSize, 1u)));

        imageAtomicMax(voxel_gi_img, ivec3(VOXEL_VOLUME_SIZE * 3 + cell.x * 3 + (gl_Normal.y > 0.5 ? 0 : (gl_Normal.y < -0.5 ? 1 : 2)), cell.yz), sprite);
        ivec3 faceLight = giFaceLightAddress(cell);
        uint shift = giFaceLightShift(ivec3(round(gl_Normal)));
        uint level = uint(clamp(skyLight, 0.0, 1.0) * 15.0 + 0.5);
        uint validBit = 1u << (24u + shift / 4u);
        uint oldWord = imageAtomicOr(voxel_gi_img, faceLight, 0u);

        // CAS preserves other face nibbles while converging to the maximum level.
        while ((oldWord & validBit) == 0u || ((oldWord >> shift) & 15u) < level) {
            uint nextWord = (oldWord & ~(15u << shift)) | (max(level,(oldWord >> shift) & 15u) << shift) | validBit;
            uint observed = imageAtomicCompSwap(voxel_gi_img, faceLight, oldWord, nextWord);

            if (observed == oldWord) break;
            oldWord = observed;
        }
    }

    #endif

    if (!plant && giVoxelNonFull(word) && !giVoxelSeeThrough(word)) {
        imageStore(voxel_shape_img, cell + ivec3(0,(frameCounter & 1) * (VOXEL_VOLUME_SIZE / 2), 0), uvec4(frameCounter % 255 + 1));
    }
}
#endif
