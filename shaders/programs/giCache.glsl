#include "/lib/common.glsl"

#ifdef GI_CACHE_SURFACE
layout(local_size_x = 64) in;

const ivec3 workGroups = ivec3(1, 1, 1);
#else
layout(local_size_x = 16, local_size_y = 1, local_size_z = 32) in;

#if VOXEL_VOLUME_SIZE == 128
const ivec3 workGroups = ivec3(2, 64, 4);
#elif VOXEL_VOLUME_SIZE == 192
const ivec3 workGroups = ivec3(3, 96, 6);
#else
const ivec3 workGroups = ivec3(4, 128, 8);
#endif

#endif

uniform int frameCounter;

#ifdef END
const float timeAngle = 0.0, timeBrightness = 1.0, wetness = 0.0;
#else
uniform float timeAngle, timeBrightness, wetness;
#endif
#ifdef END
const float shadowFade = 1.0;
#else
uniform float shadowFade;
#endif

uniform vec3 cameraPosition, previousCameraPosition;

uniform sampler2D shadowtex1;

uniform sampler3D floodfillSampler, floodfillSamplerCopy;
uniform sampler3D giCacheSampler;
uniform usampler3D voxelGiSampler;
uniform usampler3D quadPoolSampler;
uniform usampler3D quadHashSampler;
uniform usampler3D lightGridSampler;

layout(rgba16f) writeonly uniform image3D gi_cache_img;

#ifdef LPV_FOG
layout(r16f) uniform image3D fog_visibility_img;
#endif

#if defined GI_CACHE_TRACE || defined GI_CACHE_SURFACE
layout(std430, binding = 0) buffer giSurfaceList {
    uvec4 surfaceDispatch;
    uvec4 surfaceDense;
    uvec2 surfaceCells[];
};

#if defined GI_CACHE_RING_ACTIVE && GI_CACHE_SAMPLES == 4
const int giDenseLanes = 8;
#else
const int giDenseLanes = 4;
#endif
const uint giDenseCells = 64u / uint(giDenseLanes);
#endif

uniform mat4 shadowProjection;
uniform mat4 shadowModelView;
#ifdef END
uniform mat4 gbufferModelViewInverse;
#endif

const vec2 sunRotationData = vec2(cos(sunPathRotation * 0.01745329251994), -sin(sunPathRotation * 0.01745329251994));
float fractTimeAngle = fract(timeAngle - 0.25);
float ang = (fractTimeAngle + (cos(fractTimeAngle * 3.14159265358979) * -0.5 + 0.5 - fractTimeAngle) / 3.0) * 6.28318530717959;
#ifdef END
vec3 sunDirection = mat3(gbufferModelViewInverse) * getEndFlashViewDirection();
#else
vec3 sunDirection = normalize(vec3(-sin(ang), cos(ang) * sunRotationData));
#endif
float sunVisibility = clamp((sunDirection.y + 0.15) * 3.0, 0.0, 1.0);
#ifdef END
vec3 lightDirection = sunDirection;
#else
vec3 lightDirection = sunDirection * ((timeAngle < 0.5325 || timeAngle > 0.9675) ? 1.0 : -1.0);
#endif

#include "/lib/util/transformMacros.glsl"
#include "/lib/util/ToShadow.glsl"
#include "/lib/color/lightColor.glsl"
#include "/lib/vx/voxelization.glsl"
#include "/lib/vx/giVoxel.glsl"
#ifdef GI_EDIT_RECOVERY
#include "/lib/vx/giReactive.glsl"
#ifdef GI_CACHE_SURFACE

float giCacheEditConfidence(vec3 position) {
    ivec3 size = textureSize(giReactiveSampler, 0) / ivec3(3, 1, 1);
    vec3 grid = position / 16.0 - 0.5;
    ivec3 base = ivec3(floor(grid));
    vec3 blend = fract(grid);
    ivec3 bank = ivec3((1 + (frameCounter & 1)) * size.x, 0, 0);
    float result = 0.0;

    for (int i = 0; i < 8; i++) {
        ivec3 offset = ivec3(i & 1,(i >> 1) & 1, i >> 2);
        vec3 weight = mix(1.0 - blend, blend, vec3(offset));
        result += texelFetch(giReactiveSampler, clamp(base + offset, ivec3(0), size - 1) + bank, 0).r * weight.x * weight.y * weight.z;
    }

    return clamp(result, 0.0, 1.0);
}
#endif
#endif

#ifdef GI_CACHE_TRACE
#include "/lib/vx/giWanted.glsl"
bool giCacheEvent = false;
#endif

vec4 giCacheFetch(ivec3 cell) {
    ivec3 previousCell = cell + ivec3(floor(cameraPosition) - floor(previousCameraPosition));

    if (any(lessThan(previousCell, ivec3(0))) || any(greaterThanEqual(previousCell, ivec3(voxelVolumeSize)))) return vec4(0.0, 0.0, 0.0, -1.0);

    #ifdef GI_CACHE_RING_ACTIVE
    if (frameCounter <= 1) return vec4(0.0, 0.0, 0.0, -1.0);

    // Read the completed phase bank, never a bank being traced in this dispatch.
    return texelFetch(giCacheSampler, giCacheAddressAt(cell, frameCounter - 1), 0);
    #else
    vec4 cache = texelFetch(giCacheSampler, giCacheAddressAt(previousCell, frameCounter - 1), 0);
    #ifdef GI_EDIT_RECOVERY
    // Non-ring recursive reads still address the previous-frame bank. Remove
    // edited RGB there as well as in this frame's copied destination bank.
    ivec3 gridSize = textureSize(giReactiveSampler, 0) / ivec3(3, 1, 1);
    ivec3 grid = clamp(cell >> 4, ivec3(0), gridSize - 1);

    if (texelFetch(giReactiveSampler, grid, 0).r > 0.08) cache.rgb = vec3(0.0);
    #endif

    return cache;
    #endif
}

#if defined VC_SHADOWS && defined VOLUMETRIC_CLOUDS && defined OVERWORLD
uniform float frameTimeCounter;

#include "/lib/lighting/cloudShadows.glsl"
#endif

#if defined GI_CACHE_SURFACE && defined GI_EDIT_RECOVERY
float giCacheBounceScale = 1.0;
#endif
#include "/lib/vx/giTrace.glsl"

// The trace dispatch owns 64 x 1 x 32 voxels per workgroup. The occupancy
// halo covers 18 x 2 x 10 bricks, including all six face neighbours.
#if defined GI_CACHE_TRACE && (defined GI_BRICK_TRAVERSAL || defined WORLD_SPACE_REFLECTIONS) && !defined LPV_FOG
#define GI_CACHE_OCCUPANCY_TILE
#include "/lib/vx/giBrick.glsl"
shared uint cacheBrickTile[360];
ivec3 cacheBrickBase;
int cacheBrickAdjacent;

void giLoadCacheBricks() {
    ivec3 group = ivec3(gl_WorkGroupID);
    cacheBrickBase = ivec3(group.x * 16 - 1, group.y >> 1, group.z * 8 - 1);
    cacheBrickAdjacent = (group.y & 1) == 0 ? -1 : 1;
    uint i = gl_LocalInvocationIndex;

    if (i < 360u) {
        ivec3 b = cacheBrickBase + ivec3(int(i % 18u), int((i / 18u) % 2u) * cacheBrickAdjacent, int(i / 36u));
        ivec3 limit = ivec3(voxelVolumeSize) >> giBrickShift;
        cacheBrickTile[i] = any(lessThan(b, ivec3(0))) || any(greaterThanEqual(b, limit)) ? 0u : texelFetch(voxelGiSampler, giBrickAddress(b), 0).r;
    }

    barrier();
}

bool giCacheOccupied(ivec3 cell) {
    ivec3 b = (cell >> giBrickShift) - cacheBrickBase;
    int i = b.x + 18 * (abs(b.y) + 2 * b.z);

    return (cacheBrickTile[i] & giBrickBit(cell)) != 0u;
}

bool giCacheHasNeighbour(ivec3 pos) {
    for (int i = 0; i < 6; ++i) {
        ivec3 off = ivec3(i == 0, i == 1, i == 2) - ivec3(i == 3, i == 4, i == 5);

        if (giCacheOccupied(pos + off)) return true;
    }

    return false;
}
#endif

bool giSolid(ivec3 cell) {
    if (any(lessThan(cell, ivec3(0))) || any(greaterThanEqual(cell, ivec3(voxelVolumeSize)))) return false;

    uint word = texelFetch(voxelGiSampler, cell, 0).r;

    return word != 0u && !(giVoxelNonFull(word) || giVoxelSeeThrough(word) || giVoxelPlant(word) || giVoxelLeaves(word));
}

uint giSolidFaces(ivec3 pos) {
    uint solidFaces = 0u;

    for (int i = 0; i < 6; i++) {
        ivec3 offset = ivec3(i == 0, i == 1, i == 2) - ivec3(i == 3, i == 4, i == 5);

        uint neighbour = any(lessThan(pos + offset, ivec3(0))) || any(greaterThanEqual(pos + offset, ivec3(voxelVolumeSize))) ? 0u : texelFetch(voxelGiSampler, pos + offset, 0).r;

        if (neighbour != 0u && !giVoxelSeeThrough(neighbour) && !giVoxelPlant(neighbour)) solidFaces |= 1u << uint(i);
    }

    return solidFaces;
}

bool giCacheDense(ivec3 pos) {
    return all(lessThan(abs(vec3(pos) + 0.5 - voxelVolumeSize * 0.5), voxelVolumeSize * (0.5 * GI_CACHE_RANGE)));
}

int giNthFace(uint faces, int n) {
    faces &= 63u;

    for (int i = 0; i < n && faces != 0u; i++) faces &= faces - 1u;

    return n < 0 ? 0 : max(findLSB(faces), 0);
}

vec4 giCacheRead(ivec3 pos) {
    vec4 cache = giCacheFetch(pos);

    if (any(isnan(cache)) || any(isinf(cache))) cache = vec4(0.0, 0.0, 0.0, -1.0);

    cache = clamp(cache, vec4(0.0, 0.0, 0.0, -1.0), vec4(64.0, 64.0, 64.0, 1.0));

    #if defined GI_EDIT_RECOVERY && defined GI_CACHE_TRACE
    // Do not rely on a sampler seeing an imageStore from this same dispatch.
    // The scheduler already fetched the shared edit region for these cells.
    if (giCacheEvent) cache.rgb = vec3(0.0);
    #endif

    return cache;
}

void giCacheStore(ivec3 pos, vec4 cache) {
    imageStore(gi_cache_img, giCacheAddressAt(pos, frameCounter), cache);
}

void giCacheFog(ivec3 pos, bool fogTurn) {
    #ifdef LPV_FOG
    vec3 fogLight = fogTurn ? ((frameCounter & 1) == 0 ? texelFetch(floodfillSamplerCopy, pos, 0).rgb : texelFetch(floodfillSampler, pos, 0).rgb) : vec3(0.0);

    if (fogTurn && maxOf(fogLight) > 0.0001) {
        float offsetX = giRandom();
        float offsetY = giRandom();
        float offsetZ = giRandom();
        ivec3 fogSlot = ivec3(mod(vec3(pos) + floor(cameraPosition), voxelVolumeSize));
        float fogVisibility = giBlockVisibility(vec3(pos) + 0.05 + vec3(offsetX, offsetY, offsetZ) * 0.9);
        float fogHistory = imageLoad(fog_visibility_img, fogSlot).r;

        imageStore(fog_visibility_img, fogSlot, vec4(fogHistory >= 0.0 && fogHistory <= 1.0 ? mix(fogHistory, fogVisibility, 0.0625) : fogVisibility));
    }
    #endif
}

#ifdef GI_CACHE_TRACE
void giCacheCell(ivec3 pos, int jobFace, bool fogTurn, bool dense) {
    vec4 cache = vec4(0.0, 0.0, 0.0, -1.0);

    // The scheduler already classified the centre voxel. Copy only if this
    // cell owns a surface; scheduled empty cells are invalidated below.
    giSeed = uint(pos.x) * 1973u + uint(pos.y) * 9277u + uint(pos.z) * 26699u + uint(frameCounter) * 4099u;
    giRandom();

    uint solidFaces = giSolidFaces(pos);

    if (solidFaces != 0u) {
        #ifndef GI_CACHE_RING_ACTIVE
        giCacheStore(pos, giCacheRead(pos));
        #endif
        bool slow = !dense && !giWanted(pos) && !all(lessThan(abs(vec3(pos) + 0.5 - voxelVolumeSize * 0.5), vec3(48.0)));
        #ifdef GI_EDIT_RECOVERY
        // Temporarily promote edited distant surface cells to the normal 4-frame
        // schedule instead of letting stale energy survive the 16-frame schedule.
        if (slow) {
            ivec3 gridSize = textureSize(giReactiveSampler, 0) / ivec3(3, 1, 1);
            ivec3 grid = clamp(pos / 16, ivec3(0), gridSize - 1);
            float recovery = texelFetch(giReactiveSampler, grid + ivec3((1 + (frameCounter & 1)) * gridSize.x, 0, 0), 0).r;

            if (recovery > 0.10) slow = false;
        }
        #endif

        #ifdef GI_CACHE_RING_ACTIVE
        ivec3 worldSlot = giCacheSlot(pos);
        int scheduleKey = worldSlot.x + worldSlot.y * 3 + worldSlot.z * 7;
        #else
        int scheduleKey = pos.x + pos.y * 3 + pos.z * 7;
        #endif
        if (!slow || (((frameCounter >> 2) + scheduleKey) & 3) == 0) {
            #ifdef GI_CACHE_RING_ACTIVE
            uint pick = (uint(frameCounter >> (slow ? 4 : 2)) + uint(scheduleKey)) % uint(bitCount(solidFaces));
            #else
            uint pick = ((dense ? uint(frameCounter) : uint(frameCounter) >> (slow ? 4u : 2u)) + uint(pos.x + pos.y * 3 + pos.z * 7)) % uint(bitCount(solidFaces));
            #endif
            uint item;

            if (dense) {
                item = atomicAdd(surfaceDense.x, 1u);

                if (item % giDenseCells == 0u) atomicAdd(surfaceDispatch.x, 1u);
                item = uint(surfaceCells.length()) - 1u - item;
            } else {
                item = atomicAdd(surfaceDispatch.w, 1u);

                if ((item & 63u) == 0u) atomicAdd(surfaceDispatch.x, 1u);
            }

            surfaceCells[item] = uvec2(uint(pos.x) | (uint(pos.y) << 9u) | (uint(pos.z) << 18u) | (uint(giNthFace(solidFaces, int(pick))) << 27u) | (uint(fogTurn) << 30u) | (uint(dense) << 31u), giSeed);

            return;
        }
        #ifdef GI_CACHE_RING_ACTIVE
        giCacheStore(pos, giCacheRead(pos));
        #endif
    }

    giCacheFog(pos, fogTurn);

    // The scheduler already copied surface cells.
    if (solidFaces != 0u) return;

    giCacheStore(pos, cache);
}
#endif

#ifdef GI_CACHE_SURFACE
vec4 surfaceCache = vec4(0.0, 0.0, 0.0, -1.0);
vec4 surfaceCurrent = vec4(0.0);
int surfacePairs = 1;
float surfaceAlpha = 0.0;
uint surfaceSolidFaces = 0u;
int surfaceFirstFace = 0;

uint giPairSeed(uint seed, int pair) {
    uint value = seed ^ (uint(pair) * 0x9E3779B9u);
    value ^= value >> 16u;
    value *= 0x7feb352du;
    value ^= value >> 15u;
    value *= 0x846ca68bu;

    return value ^ (value >> 16u);
}

// Dense ray lanes share this cell-level setup; it does not advance the RNG.
void giCacheSurfacePrepare(ivec3 pos, int jobFace, bool dense) {
    vec4 cache = giCacheRead(pos);
    uint solidFaces = dense ? giSolidFaces(pos) | (1u << uint(jobFace)) : 1u << uint(jobFace);
    int firstFace = bitCount(solidFaces & ((1u << uint(jobFace)) - 1u));
    int pairs = dense ? 4 : 1;
    float cacheAlpha = dense ? 0.015625 : 0.03125;
    #ifdef GI_EDIT_RECOVERY
    float editConfidence = giCacheEditConfidence(vec3(pos) + 0.5);
    float fallingConfidence = 0.0;
    ivec3 prior = pos + ivec3(floor(cameraPosition) - floor(previousCameraPosition));

    if (all(greaterThanEqual(prior, ivec3(0))) && all(lessThan(prior, ivec3(voxelVolumeSize)))) {
        vec3 nowFlood = (frameCounter & 1) == 0 ? texelFetch(floodfillSamplerCopy, pos, 0).rgb : texelFetch(floodfillSampler, pos, 0).rgb;
        vec3 oldFlood = (frameCounter & 1) == 0 ? texelFetch(floodfillSampler, prior, 0).rgb : texelFetch(floodfillSamplerCopy, prior, 0).rgb;
        float change = maxOf(abs(nowFlood - oldFlood)) / max(max(maxOf(nowFlood), maxOf(oldFlood)), 0.0002);
        float falling = float(maxOf(nowFlood) < maxOf(oldFlood));
        float confidence = smoothstep(0.15, 0.75, change);
        fallingConfidence = falling * confidence;
        cacheAlpha = mix(cacheAlpha, mix(0.25, 0.70, falling), confidence);
    }

    cacheAlpha = max(cacheAlpha, 0.65 * editConfidence);

    // Break stale recursive feedback during a real lighting/geometry edit.
    // Direct source and sun terms are still evaluated at their full strength.
    giCacheBounceScale = 1.0 - 0.85 * max(editConfidence, fallingConfidence);
    #endif

    // Use fewer independent samples only for established, non-reactive dense cells.
    // Match old exponential forgetting per traced pair; edits and initialization
    // keep the original four-pair budget and fast response.
    #ifdef GI_CACHE_RING_ACTIVE
    if (dense && cache.a >= 0.0 && cacheAlpha <= 0.065) {
        pairs = GI_CACHE_SAMPLES * 2;
        cacheAlpha = 1.0 - pow(1.0 - cacheAlpha, float(pairs) * 0.25);
    }
    #else
    if (dense && cache.a >= 0.0 && cacheAlpha <= 0.065 && GI_CACHE_SAMPLES < 4) {
        pairs = GI_CACHE_SAMPLES;
        cacheAlpha = 1.0 - pow(1.0 - cacheAlpha, float(pairs) * 0.25);
    }
    #endif

    surfaceCache = cache;
    surfacePairs = pairs;
    surfaceAlpha = cacheAlpha;
    surfaceSolidFaces = solidFaces;
    surfaceFirstFace = firstFace;
}

void giCacheSurfacePairs(ivec3 pos, int pairLane, int pairStride, uint seed) {
    vec4 current = vec4(0.0);
    uint solidFaces = surfaceSolidFaces;

    for (int i = pairLane; i < surfacePairs; i += pairStride) {
        if (i > 0 && pairStride > 1) giSeed = giPairSeed(seed, i);

        int face = giNthFace(solidFaces,(surfaceFirstFace + i) % bitCount(solidFaces));
        vec3 normal = -vec3(ivec3(face == 0, face == 1, face == 2) - ivec3(face == 3, face == 4, face == 5));
        vec3 origin = vec3(pos) + 0.5 - normal * 0.45;
        vec3 direction, lampDirection;
        vec2 weights = giLampedDirections(origin, normal, direction, lampDirection);

        current += giTraceRadiance(origin, direction, lightDirection) * weights.x;

        if (weights.y > 0.0) current += giTraceRadiance(origin, lampDirection, lightDirection) * weights.y;
    }

    surfaceCurrent = current;
}

void giCacheSurfaceFinish(ivec3 pos, bool fogTurn) {
    vec4 cache = surfaceCache;
    vec4 current = surfaceCurrent / float(surfacePairs);
    float cacheAlpha = surfaceAlpha;

    if (any(isnan(current)) || any(isinf(current))) current = vec4(0.0);
    #ifdef GI_EDIT_RECOVERY
    float currentLum = dot(max(current.rgb, vec3(0.0)), vec3(0.2126, 0.7152, 0.0722));
    float cacheLum = dot(max(cache.rgb, vec3(0.0)), vec3(0.2126, 0.7152, 0.0722));
    float stableLimit = max(0.25, cacheLum * 8.0 + 0.12);
    float limit = cache.a < 0.0 ? 64.0 : mix(stableLimit, 64.0, smoothstep(0.065, 0.20, cacheAlpha));
    current.rgb *= min(1.0, limit / max(currentLum, 0.000001));
    #endif
    cache = cache.a < 0.0 ? current : mix(cache, current, cacheAlpha);
    cache = clamp(cache, vec4(0.0), vec4(64.0, 64.0, 64.0, 1.0));

    giCacheFog(pos, fogTurn);

    giCacheStore(pos, cache);
}

shared vec4 densePartial[64];
shared vec4 denseCache[giDenseCells];
// Solid faces, first face/pair count, alpha, and edit bounce scale.
shared uvec4 denseSetup[giDenseCells];
#endif

void main() {
    #ifdef GI_CACHE_SURFACE
    uint denseGroups = (surfaceDense.x + giDenseCells - 1u) / giDenseCells;

    if (gl_WorkGroupID.x < denseGroups) {
        uint lane = gl_LocalInvocationIndex;
        uint cellSlot = gl_WorkGroupID.x * giDenseCells + lane / uint(giDenseLanes);
        int pairLane = int(lane % uint(giDenseLanes));
        bool valid = cellSlot < surfaceDense.x;
        uvec2 job = valid ? surfaceCells[uint(surfaceCells.length()) - 1u - cellSlot] : uvec2(0u);
        ivec3 pos = ivec3(job.x & 511u,(job.x >> 9u) & 511u,(job.x >> 18u) & 511u);

        uint localCell = lane / uint(giDenseLanes);

        if (valid && pairLane == 0) {
            giCacheSurfacePrepare(pos, int((job.x >> 27u) & 7u),(job.x >> 31u) != 0u);
            denseCache[localCell] = surfaceCache;
            denseSetup[localCell] = uvec4(surfaceSolidFaces, uint(surfaceFirstFace) | (uint(surfacePairs) << 8u), floatBitsToUint(surfaceAlpha), 0u);
            #ifdef GI_EDIT_RECOVERY
            denseSetup[localCell].w = floatBitsToUint(giCacheBounceScale);
            #endif
        }

        // The entire dense workgroup reaches both barriers, including padding.
        barrier();

        if (valid) {
            uvec4 setup = denseSetup[localCell];
            surfaceCache = denseCache[localCell];
            surfaceSolidFaces = setup.x;
            surfaceFirstFace = int(setup.y & 255u);
            surfacePairs = int(setup.y >> 8u);
            surfaceAlpha = uintBitsToFloat(setup.z);
            #ifdef GI_EDIT_RECOVERY
            giCacheBounceScale = uintBitsToFloat(setup.w);
            #endif
            giSeed = job.y;
            giCacheSurfacePairs(pos, pairLane, giDenseLanes, job.y);
        }

        densePartial[lane] = valid ? surfaceCurrent : vec4(0.0);
        barrier();

        if (valid && pairLane == 0) {
            vec4 sum = densePartial[lane];

            for (int i = 1; i < min(surfacePairs, giDenseLanes); i++) sum += densePartial[lane + uint(i)];

            surfaceCurrent = sum;
            giCacheSurfaceFinish(pos,((job.x >> 30u) & 1u) != 0u);
        }

        return;
    }

    uint jobIndex = gl_GlobalInvocationID.x - denseGroups * 64u;

    if (jobIndex >= surfaceDispatch.w) return;

    uvec2 job = surfaceCells[jobIndex];
    ivec3 pos = ivec3(job.x & 511u,(job.x >> 9u) & 511u,(job.x >> 18u) & 511u);

    giSeed = job.y;
    giCacheSurfacePrepare(pos, int((job.x >> 27u) & 7u),(job.x >> 31u) != 0u);
    giCacheSurfacePairs(pos, 0, 1, job.y);
    giCacheSurfaceFinish(pos,((job.x >> 30u) & 1u) != 0u);
    #elif defined GI_CACHE_TRACE
    #ifdef GI_CACHE_OCCUPANCY_TILE
    giLoadCacheBricks();
    #endif
    ivec3 base = ivec3(gl_GlobalInvocationID);
    ivec3 first = ivec3(base.x * 4, base.yz);
    bool edited = false;
    #ifdef GI_EDIT_RECOVERY
    // All four x cells belong to the same aligned 16^3 edit region. Retire
    // both history banks once on the event, including cells not traced today.
    ivec3 editGrid = clamp(first >> 4, ivec3(0), textureSize(giReactiveSampler, 0) / ivec3(3, 1, 1) - 1);
    edited = texelFetch(giReactiveSampler, editGrid, 0).r > 0.08;
    #endif
    giCacheEvent = edited;
    #ifdef GI_CACHE_RING_ACTIVE
    ivec3 shift = ivec3(floor(cameraPosition) - floor(previousCameraPosition));
    int phase = (- (giCachePhase(giCacheSlot(first)) + frameCounter)) & 3;
    bool resetHistory = frameCounter <= 1;

    // Invalidate both banks on newly exposed world cells. Only the scheduler
    // owns these slots; no tracing runs until this dispatch has completed.
    // A real source/occluder edit retires RGB immediately. Keep its measured
    // sky visibility so removing one lamp does not also clear ambient light.
    if (resetHistory || shift != ivec3(0) || edited) {
        for (int i = 0; i < 4; ++i) {
            ivec3 p = first + ivec3(i, 0, 0);
            ivec3 old = p + shift;

            bool exposed = resetHistory || !isInsideVoxelVolume(vec3(old));

            if (exposed || edited) {
                vec4 retired = vec4(0.0, 0.0, 0.0, -1.0);

                if (!exposed) {
                    float sky = texelFetch(giCacheSampler, giCacheAddressAt(p, frameCounter - 1), 0).a;

                    if (!isnan(sky) && !isinf(sky)) retired.a = clamp(sky, -1.0, 1.0);
                }
                // Active cells write their current bank later in this dispatch
                // or in the ray dispatch. Avoid two stores to that address.
                if (i != phase) {
                    imageStore(gi_cache_img, giCacheAddressAt(p, frameCounter), retired);
                    imageStore(gi_cache_img, giCacheAddressAt(p, frameCounter + 4), retired);
                } else {
                    imageStore(gi_cache_img, giCacheAddressAt(p, frameCounter - 1), retired);
                }
            }
        }
    }

    for (int i = phase; i == phase; ++i) {
    #else
    int phase = (- (base.y * 3 + base.z * 5 + frameCounter)) & 3;

    for (int i = 0; i < 4; i++) {
    #endif
        ivec3 pos = ivec3(base.x * 4 + i, base.yz);

        #ifdef GI_CACHE_OCCUPANCY_TILE
        bool solid = giCacheOccupied(pos) && giSolid(pos);
        #else
        bool solid = giSolid(pos);
        #endif
        if (solid) {
            giCacheStore(pos, vec4(0.0, 0.0, 0.0, -1.0));

            continue;
        }
        #ifdef GI_CACHE_OCCUPANCY_TILE
        if (!giCacheHasNeighbour(pos)) {
            giCacheStore(pos, vec4(0.0, 0.0, 0.0, -1.0));

            continue;
        }
        #endif
        bool dense = giCacheDense(pos) && giWanted(pos);
        #ifndef GI_CACHE_RING_ACTIVE
        bool scheduled = i == phase || dense;

        if (!scheduled) {
            giCacheStore(pos, giCacheRead(pos));

            continue;
        }
        #endif
        giCacheCell(pos, -1, i == phase, dense);
    }
    #endif
}
