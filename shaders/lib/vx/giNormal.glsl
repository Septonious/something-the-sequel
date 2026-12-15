#ifdef TAA
#include "/lib/antialiasing/jitterPattern.glsl"
#endif

#ifndef GI_SCENE_DEPTH
#define GI_SCENE_DEPTH depthtex0
#endif

// Jitter is applied in clip space. UV displacement is half the NDC displacement.
vec2 giJitterUV(int frame) {
    #ifdef TAA
    return jitterOffsets8[0] * 0.5 / vec2(textureSize(depthtex0, 0));
    #else
    return vec2(0.0);
    #endif
}

vec3 giToView(vec3 screenPos) {
    return ToView(vec3(screenPos.xy - giJitterUV(frameCounter), screenPos.z));
}

// Convert a GI texel to the actual full-resolution depth sample selected by gather.
vec2 giDepthCoord(vec2 giUV) {
    vec2 viewSize = vec2(textureSize(depthtex0, 0));

    return (floor(giUV * viewSize - 0.5) + 0.5) / viewSize;
}

// Continuous confidence at the existing plane-reprojection boundary.
float giPlaneHistoryConfidence(float offset, float tolerance) {
    return 1.0 - smoothstep(0.5, 1.0, abs(offset) / max(tolerance, 1e-6));
}

float giFootprintKeep(vec3 worldNormal, vec3 view, vec3 normal, vec3 previousView, vec3 previousNormal, float zoom) {
    float range = length(view);
    float previousRange = length(previousView);
    float tiltLimit = abs(worldNormal.x) + abs(worldNormal.y) + abs(worldNormal.z) < 1.00001 ? 0.0001 : 0.02;
    float tilt = max(abs(dot(normal, view)) / range, tiltLimit);
    float previousTilt = max(abs(dot(previousNormal, previousView)) / previousRange, tiltLimit);

    return min(range * range * previousTilt * zoom * zoom / (previousRange * previousRange * tilt), 1.0);
}

float giDepthScale(float depth) {
    return gbufferProjectionInverse[2].w * (depth * 2.0 - 1.0) + gbufferProjectionInverse[3].w;
}

bool giThinAxis(float scale, float ahead, float aheadFar, float behind, float behindFar, float limit) {
    vec4 steps = scale / vec4(ahead, aheadFar, behind, behindFar) - 1.0;

    return (steps.x > limit && (steps.z > limit || steps.w > limit)) || (steps.z > limit && steps.y > limit) || (steps.x < -limit && (steps.z < -limit || steps.w < -limit)) || (steps.z < -limit && steps.y < -limit);
}

vec3 giViewNormal(vec2 coord, vec3 viewPos, out bool thin) {
    vec2 pixelSize = 1.0 / vec2(textureSize(depthtex0, 0));
    vec2 stepX = vec2(pixelSize.x, 0.0);
    vec2 stepY = vec2(0.0, pixelSize.y);
    float depth = texture2D(GI_SCENE_DEPTH, coord).r;
    float depthRight = texture2D(GI_SCENE_DEPTH, coord + stepX).r;
    float depthLeft = texture2D(GI_SCENE_DEPTH, coord - stepX).r;
    float depthUp = texture2D(GI_SCENE_DEPTH, coord + stepY).r;
    float depthDown = texture2D(GI_SCENE_DEPTH, coord - stepY).r;
    float depthRightFar = texture2D(GI_SCENE_DEPTH, coord + stepX * 2.0).r;
    float depthLeftFar = texture2D(GI_SCENE_DEPTH, coord - stepX * 2.0).r;
    float depthUpFar = texture2D(GI_SCENE_DEPTH, coord + stepY * 2.0).r;
    float depthDownFar = texture2D(GI_SCENE_DEPTH, coord - stepY * 2.0).r;
    bool useRight = abs(depthRight * 2.0 - depthRightFar - depth) < abs(depthLeft * 2.0 - depthLeftFar - depth);
    bool useUp = abs(depthUp * 2.0 - depthUpFar - depth) < abs(depthDown * 2.0 - depthDownFar - depth);
    float thinLimit = 8.0 * gbufferProjectionInverse[1].y * pixelSize.y;

    thin = giThinAxis(giDepthScale(depth), giDepthScale(depthRight), giDepthScale(depthRightFar), giDepthScale(depthLeft), giDepthScale(depthLeftFar), thinLimit) || giThinAxis(giDepthScale(depth), giDepthScale(depthUp), giDepthScale(depthUpFar), giDepthScale(depthDown), giDepthScale(depthDownFar), thinLimit);

    vec3 horizontal = useRight ? giToView(vec3(coord + stepX, depthRight)) - viewPos : viewPos - giToView(vec3(coord - stepX, depthLeft));
    vec3 vertical = useUp ? giToView(vec3(coord + stepY, depthUp)) - viewPos : viewPos - giToView(vec3(coord - stepY, depthDown));
    vec3 area = cross(horizontal, vertical);
    float area2 = dot(area, area);
    vec3 normal = area2 > 1e-20 && !isinf(area2) ? area * inversesqrt(area2) : vec3(0.0, 0.0, 1.0);

    normal = faceforward(normal, viewPos, normal);

    #ifdef GI_VOXEL_NORMALS
    vec3 blockDirection = mat3(gbufferModelViewInverse) * viewPos;
    vec3 blockPos = worldToVoxel(blockDirection + gbufferModelViewInverse[3].xyz);

    if (isInsideVoxelVolume(blockPos)) {
        vec3 plane = floor(blockPos + 0.5);
        vec3 gap = abs(blockPos - plane);
        vec3 lean = thin ? vec3(0.0) : abs(mat3(gbufferModelViewInverse) * normal) * 0.05;
        float fit = 0.0;
        int face = -1;
        bool solid = false;

        for (int i = 0; i < 3; i++) {
            if (gap[i] >= 0.05) continue;

            ivec3 cell = ivec3(floor(blockPos));

            cell[i] = int(plane[i]) - int(blockDirection[i] <= 0.0);

            if (any(lessThan(cell, ivec3(0))) || any(greaterThanEqual(cell, ivec3(voxelVolumeSize)))) continue;

            uint word = texelFetch(voxelGiSampler, cell, 0).r;

            if (word == 0u || (word >> 31u) != 0u) continue;

            bool holed = (word >> 28u) < 4u || giVoxelLeaves(word);

            if (!holed && gap[i] >= 0.004 - viewPos.z * 0.0002) continue;

            solid = solid || !holed;

            if (0.05 - gap[i] + lean[i] > fit) {
                fit = 0.05 - gap[i] + lean[i];
                face = i;
            }
        }

        if (face >= 0 && (thin || !solid)) {
            vec3 faceNormal = vec3(gbufferModelViewInverse[0][face], gbufferModelViewInverse[1][face], gbufferModelViewInverse[2][face]);

            thin = false;

            return faceforward(faceNormal, viewPos, faceNormal);
        }
    }

    #endif
    return normal;
}

#ifdef GI_MATERIAL_NORMALS
#include "/lib/util/octNormal.glsl"
#endif

// Cosine sampling around a generated normal is clipped by the geometric face.
// Normalize only the uniform End-sky estimator by that accepted cosine mass;
// the emitter BRDF and the geometry used for visibility remain unchanged.
float giSkyNormalWeight(vec3 shadingNormal, vec3 geometryNormal) {
    #ifdef END
    return 2.0 / (1.0 + clamp(dot(shadingNormal, geometryNormal), 0.0, 1.0));
    #else
    return 1.0;
    #endif
}

// Opaque staging already contains the generated/LabPBR shading normal in rg.
// ba is its separate geometric normal; keep that for depth planes and bias.
// Forward/particle records have no negative staging tag and fall back safely.
vec3 giDecodeShading(vec4 encoded) {
    #ifdef GI_MATERIAL_NORMALS
    if (encoded.a >= -2.0 && encoded.a <= -1.0 &&
        all(greaterThanEqual(encoded.rgb, vec3(0.0))) &&
        all(lessThanEqual(encoded.rgb, vec3(1.0))) &&
        !any(isnan(encoded)) && !any(isinf(encoded))) {
        return pbrOctDecode(encoded.rg);
    }
    #endif
    return vec3(0.0);
}

// Check each receiver separately, even when its decoded normal is shared.
vec3 giReceiverNormal(vec3 decoded, vec3 geometryNormal) {
    return dot(decoded, geometryNormal) > 0.02 ? decoded : geometryNormal;
}

vec3 giShadingNormal(vec4 encoded, vec3 geometryNormal) {
    return giReceiverNormal(giDecodeShading(encoded), geometryNormal);
}

// Display filtering may share samples on the same geometric plane without
// flattening differently oriented material details. This does not reject or
// shorten the raw temporal history/reservoir of that surface.
float giShadingAgreement(vec3 decoded, vec3 geometryNormal, vec3 shadingNormal) {
    vec3 receiver = giReceiverNormal(decoded, geometryNormal);
    float alignment = clamp(dot(receiver, shadingNormal), 0.0, 1.0);
    float a2 = alignment * alignment;
    float a4 = a2 * a2;
    return a4 * a4;
}

float giShadingAgreement(vec4 encoded, vec3 geometryNormal, vec3 shadingNormal) {
    return giShadingAgreement(giDecodeShading(encoded), geometryNormal, shadingNormal);
}

#if defined GI_MATERIAL_NORMALS && defined GI_VOXEL_NORMALS
bool giStagedTerrainNormal(vec4 encoded, vec4 meta, vec3 viewPos, out vec3 n) {
    if (encoded.a > -1.0 || encoded.a < -2.0 || meta.r > 0.03) return false;
    int flags = int(uint(meta.b * 65535.0 + 0.5) & 31u);

    if ((flags & 3) != 1 || (flags & 12) != 0) return false;
    vec3 decoded = pbrOctDecode(vec2(encoded.b, -1.0 - encoded.a));
    vec3 worldN = mat3(gbufferModelViewInverse) * decoded;
    vec3 axis = sign(worldN) * vec3(greaterThan(abs(worldN), vec3(0.999)));

    if (dot(axis, axis) != 1.0) return false;
    vec3 blockPos = worldToVoxel(mat3(gbufferModelViewInverse) * viewPos + gbufferModelViewInverse[3].xyz);
    vec3 owner = blockPos - axis * 0.04;

    if (!isInsideVoxelVolume(owner)) return false;
    uint word = texelFetch(voxelGiSampler, ivec3(owner), 0).r;

    if (word == 0u || giVoxelLeaves(word) || giVoxelPlant(word) || giVoxelSeeThrough(word)) return false;
    bool partial = giVoxelNonFull(word);

    // Axis-aligned terrain geometry already provides its actual geometric normal.
    // A grate/slab/fence face need not coincide with an integer voxel boundary.
    if (!partial && ((word >> 28u) < 4u || (word >> 28u) > 7u || abs(dot(blockPos - round(blockPos), axis)) > 0.01)) return false;
    vec3 viewN = vec3(dot(gbufferModelViewInverse[0].xyz, axis), dot(gbufferModelViewInverse[1].xyz, axis), dot(gbufferModelViewInverse[2].xyz, axis));
    n = faceforward(viewN, viewPos, viewN);

    return true;
}
#endif

vec3 giSurfaceNormal(vec2 coord, vec3 viewPos, vec4 encoded, vec4 meta, out bool thin) {
    #if defined GI_MATERIAL_NORMALS && defined GI_VOXEL_NORMALS
    vec3 n;

    if (giStagedTerrainNormal(encoded, meta, viewPos, n)) {
        thin = false;

        return n;
    }
    #endif
    return giViewNormal(coord, viewPos, thin);
}

vec3 giViewNormal(vec2 coord, vec3 viewPos) {
    bool thin;
    return giViewNormal(coord, viewPos, thin);
}

int giFace(vec3 normal) {
    vec3 extent = abs(normal);
    int axis = extent.x > extent.y ? (extent.x > extent.z ? 0 : 2) : (extent.y > extent.z ? 1 : 2);

    return axis * 2 + int(normal[axis] < 0.0);
}

// Face codes 0-5 are geometric faces; 6 is a foliage receiver.
bool giIsFoliage(float marker) {
    return marker > 0.125;
}

bool giIsCanopy(float marker) {
    return marker > 0.03 && marker < 0.125;
}

#include "/lib/vx/giParticleReactive.glsl"

bool giIsTransientSurface(float marker) {
    // Moving item geometry shares the transient-history path with particles.
    return giParticleReactive(marker)
        #ifdef GI_DYNAMIC_LIGHTS
        || abs(marker - 1.0 / 65535.0) < 0.5 / 65535.0
        #endif
        ;
}

int giStoredFace(vec4 surface) {
    return int(surface.r < 0.0) + int(surface.g < 0.0) * 2 + int(surface.a < 0.0) * 4;
}

// colortex15.b remains full precision nonnegative luminance in magnitude.
// Only positive finite luminance can carry the verified-axis flag, avoiding -0.
float giSurfaceLuminance(vec4 surface) {
    return abs(surface.b);
}

float giPackSurfaceLuminance(float value, bool cached) {
    #if defined GI_REUSE_FILTER_NORMAL && defined GI_MATERIAL_NORMALS
    return cached ? -abs(value) : abs(value);
    #else
    return value;
    #endif
}

#if defined GI_REUSE_FILTER_NORMAL && defined GI_MATERIAL_NORMALS && defined GI_VOXEL_NORMALS
vec3 giFilterNormal(sampler2D normals, vec2 coord, vec3 viewPos, vec4 meta, vec4 surface, out bool thin) {
    if (surface.b < 0.0 && abs(surface.g) >= 0.5) {
        int face = giStoredFace(surface);

        if (face < 6) {
            int axis = face >> 1;
            vec3 n = vec3(gbufferModelViewInverse[0][axis], gbufferModelViewInverse[1][axis], gbufferModelViewInverse[2][axis]);
            thin = false;

            return n * (1.0 - 2.0 * float(face & 1));
        }
    }

    return giSurfaceNormal(coord, viewPos, texture2D(normals, coord), meta, thin);
}
#endif

bool giSkyHistoryMarker(vec4 surface) {
    return abs(surface.g) < 0.5 && (surface.b == -1.0 || surface.b == -2.0);
}

#ifdef GI_SEEN_HISTORY
float giSeenSign(float value, int bit) {
    return uintBitsToFloat((floatBitsToUint(value) & 0x7fffffffu) | (uint(bit & 1) << 31u));
}

vec4 giSeenPack(vec4 light, float depth, int face, float count) {
    vec3 colour = max(light.rgb, vec3(0.0));
    float total = colour.r + colour.g + colour.b;
    vec2 share = total > 0.0 ? colour.rg / total : vec2(1.0 / 3.0);

    return vec4(giSeenSign(total, face), giSeenSign(floor(share.x * 4095.0 + 0.5) + floor(share.y * 4095.0 + 0.5) / 4096.0, face >> 1), giSeenSign(depth, face >> 2), floor(clamp(light.a, 0.0, 1.0) * 65535.0 + 0.5) + floor(clamp(count * 4.0, 0.0, 255.0) + 0.5) / 256.0);
}

bool giSeenFetch(vec2 coord, vec3 view, vec3 normal, int face, out vec4 light, out float count) {
    ivec2 size = textureSize(depthtex0, 0);
    vec2 pos = coord * vec2(size) - 0.5;
    ivec2 base = ivec2(floor(pos));
    vec2 blend = pos - vec2(base);
    vec2 scale = 1.0 / vec2(gbufferPreviousProjection[0].x, gbufferPreviousProjection[1].y);
    float weightSum = 0.0;

    light = vec4(0.0);
    count = 0.0;

    for (int i = 0; i < 4; i++) {
        ivec2 offset = ivec2(i & 1, i >> 1);
        ivec2 tap = base + offset;
        vec2 tapBlend = mix(1.0 - blend, blend, vec2(offset));
        float weight = tapBlend.x * tapBlend.y;

        if (weight <= 0.0 || any(lessThan(tap, ivec2(0))) || any(greaterThanEqual(tap, size))) continue;

        vec4 seen = imageLoad(gi_seen_img, tap + ivec2(0, (1 - (frameCounter & 1)) * size.y));
        float depth = abs(seen.b);
        int seenFace = int(floatBitsToUint(seen.r) >> 31u) | (int(floatBitsToUint(seen.g) >> 31u) << 1) | (int(floatBitsToUint(seen.b) >> 31u) << 2);

        if (depth <= 0.0 || seenFace != face || any(isnan(seen)) || any(isinf(seen))) continue;

        vec2 tapCoord = (vec2(tap) + 0.5) / vec2(size) - giJitterUV(frameCounter - 1);
        vec3 tapPos = vec3((tapCoord * 2.0 - 1.0) * scale * depth, -depth);

        if (face == 6 ? distance(tapPos, view) >= 0.5 - view.z * 0.02 : abs(dot(tapPos - view, normal)) >= 0.005 - view.z * 0.002) continue;

        vec2 share = vec2(floor(abs(seen.g)), fract(abs(seen.g)) * 4096.0) / 4095.0;

        light += vec4(abs(seen.r) * vec3(share, max(1.0 - share.x - share.y, 0.0)), floor(seen.a) / 65535.0) * weight;
        count += fract(seen.a) * 64.0 * weight;
        weightSum += weight;
    }

    if (weightSum <= 0.0) return false;

    light /= weightSum;
    count /= weightSum;

    return true;
}
#endif
