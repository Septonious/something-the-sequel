#include "/lib/common.glsl"

layout(local_size_x = 16, local_size_y = 32) in;

#if GI_RESOLUTION == 1
const vec2 workGroupsRender = vec2(1.0, 1.0);
#elif GI_RESOLUTION == 2
const vec2 workGroupsRender = vec2(0.5, 0.5);
#elif GI_RESOLUTION == 3
const vec2 workGroupsRender = vec2(0.33333334, 0.33333334);
#else
const vec2 workGroupsRender = vec2(0.25, 0.25);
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
uniform float frameTime;

uniform vec3 cameraPosition, previousCameraPosition;

uniform sampler2D depthtex0;
uniform sampler2D depthtex2;
#define GI_SCENE_DEPTH depthtex2
uniform sampler2D colortex11;
#if defined GI_MATERIAL_NORMALS || defined GI_SCREEN_TRACE
uniform sampler2D colortex9;
#endif
#ifdef GI_SCREEN_TRACE
uniform sampler2D colortex0, colortex13;
#endif
uniform sampler2D colortex14;
uniform sampler2D colortex15;
uniform sampler2D shadowtex1;

uniform sampler3D floodfillSampler, floodfillSamplerCopy;
uniform sampler3D giCacheSampler;
uniform usampler3D voxelGiSampler;
uniform usampler3D lightGridSampler;
uniform usampler3D quadPoolSampler;
uniform usampler3D quadHashSampler;

layout(rgba32ui) uniform uimage2D gi_guide_img;
layout(rgba32f) uniform image2D gi_far_img;
#if GI_RESOLUTION > 1
layout(rgba32f) readonly uniform image2D gi_seen_img;

#define GI_SEEN_HISTORY
#endif

layout(std430, binding = 2) buffer giGatherBuffer {
    vec4 giGatherOut[];
};

uniform mat4 gbufferProjectionInverse;
uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;
uniform mat4 gbufferPreviousProjection;
uniform mat4 gbufferPreviousModelView;
uniform mat4 shadowProjection;
uniform mat4 shadowModelView;

const vec2 sunRotationData = vec2(cos(sunPathRotation * 0.01745329251994), -sin(sunPathRotation * 0.01745329251994));
float fractTimeAngle = fract(timeAngle - 0.25);
float ang = (fractTimeAngle + (cos(fractTimeAngle * 3.14159265358979) * -0.5 + 0.5 - fractTimeAngle) / 3.0) * 6.28318530717959;
#ifdef END
vec3 sunVec = getEndFlashViewDirection();
#else
vec3 sunVec = normalize((gbufferModelView * vec4(vec3(-sin(ang), cos(ang) * sunRotationData) * 2000.0, 1.0)).xyz);
#endif
vec3 upVec = normalize(gbufferModelView[1].xyz);
float sunVisibility = clamp((dot(sunVec, upVec) + 0.15) * 3.0, 0.0, 1.0);
#ifdef END
vec3 lightVec = sunVec;
#else
vec3 lightVec = sunVec * ((timeAngle < 0.5325 || timeAngle > 0.9675) ? 1.0 : -1.0);
#endif

#include "/lib/util/transformMacros.glsl"
#include "/lib/util/ToView.glsl"
#include "/lib/util/ToWorld.glsl"
#include "/lib/util/ToShadow.glsl"
#include "/lib/color/lightColor.glsl"
#include "/lib/vx/voxelization.glsl"
#include "/lib/vx/giVoxel.glsl"
#include "/lib/vx/giWanted.glsl"

vec4 giCacheFetch(ivec3 cell) {
    if (any(lessThan(cell, ivec3(0))) || any(greaterThanEqual(cell, ivec3(voxelVolumeSize)))) return vec4(0.0, 0.0, 0.0, -1.0);

    giWantedMark(cell);

    return texelFetch(giCacheSampler, giCacheAddressAt(cell, frameCounter), 0);
}

#if defined VC_SHADOWS && defined VOLUMETRIC_CLOUDS && defined OVERWORLD
uniform float frameTimeCounter;

#include "/lib/lighting/cloudShadows.glsl"
#endif

#include "/lib/vx/giTrace.glsl"
#define GI_VOXEL_NORMALS
#include "/lib/vx/giNormal.glsl"
#include "/lib/lighting/opaqueMaterial.glsl"
#include "/lib/vx/giSpiral.glsl"
#include "/lib/vx/giHistoryReconstruct.glsl"
#include "/lib/vx/giWorldHistory.glsl"
#include "/lib/vx/giFlashHistory.glsl"
#ifdef GI_REUSE
#include "/lib/vx/giVariance.glsl"
#endif
#include "/lib/vx/giReactive.glsl"
#include "/lib/vx/giEmission.glsl"
#include "/lib/vx/giMovingEmission.glsl"

ivec3 giGuideCell(uint code) {
    return ivec3(code & 255u,(code >> 8u) & 127u,(code >> 15u) & 255u);
}

float giGuideWeight(uint code) {
    return (code >> 23u) == 0u ? 0.0 : exp2((float(code >> 23u) - 256.0) / 8.0);
}

uint giGuidePack(ivec3 cell, float weight, float dither) {
    if (!(weight > 0.0) || clamp(cell, ivec3(0), ivec3(255, 127, 255)) != cell) return 0u;

    return uint(cell.x) | (uint(cell.y) << 8u) | (uint(cell.z) << 15u) | (uint(clamp(floor(log2(weight) * 8.0 + 256.0 + dither), 1.0, 511.0)) << 23u);
}

const float giFloodBand = 0.8;
const float giFloodFloor = 0.00001;
const float giCheckBand = 0.8;

vec4 giLampLight(ivec3 cell) {
    ivec3 address = clamp(cell, ivec3(0), ivec3(voxelVolumeSize) - 1);

    return (frameCounter & 1) == 0 ? texelFetch(floodfillSamplerCopy, address, 0) : texelFetch(floodfillSampler, address, 0);
}

float giFloodfillNearby(vec3 position) {
    vec3 base = floor(position - 0.5);
    vec3 blend = clamp((position - 0.5 - base - 0.02) / 0.96, 0.0, 1.0);
    float total = 0.0;
    float weight = 0.0;
    vec4 lights[8];

    for (int i = 0; i < 8; i++) {
        ivec3 offset = ivec3(i & 1,(i >> 1) & 1, i >> 2);
        ivec3 cell = ivec3(base) + offset;
        bool outside = any(lessThan(cell, ivec3(0))) || any(greaterThanEqual(cell, ivec3(voxelVolumeSize)));

        lights[i] = outside || any(lessThanEqual(mix(1.0 - blend, blend, vec3(offset)), vec3(0.0))) ? vec4(0.0) : giLampLight(cell);
    }

    for (int i = 0; i < 8; i++) {
        ivec3 offset = ivec3(i & 1,(i >> 1) & 1, i >> 2);
        ivec3 cell = ivec3(base) + offset;

        if (any(lessThan(cell, ivec3(0))) || any(greaterThanEqual(cell, ivec3(voxelVolumeSize)))) continue;

        vec3 weights = mix(1.0 - blend, blend, vec3(offset));

        if (any(lessThanEqual(weights, vec3(0.0)))) continue;
        vec4 light = lights[i];

        if ((light.a > 1.5 && (light.a < 199.5 || light.a > 216.5) && maxOf(light.rgb) <= 0.0) || any(isnan(light))) continue;

        total += dot(light.rgb, vec3(0.2126, 0.7152, 0.0722)) * weights.x * weights.y * weights.z;
        weight += weights.x * weights.y * weights.z;
    }

    return weight > 0.001 ? total / weight : -1.0;
}

bool giCellEmits(ivec3 cell, vec4 light) {
    if (any(lessThan(cell, ivec3(0))) || any(greaterThanEqual(cell, ivec3(voxelVolumeSize)))) return false;

    return light.a > 1.5 && (light.a < 199.5 || light.a > 216.5) && maxOf(light.rgb) > 0.0;
}

#ifdef GI_REUSE
const float giReuseSpread = 0.3;
const float giReuseRadius = 16.0;
const int giReuseTaps = 3;
const float giReuseOwn = 0.25;
const float giReuseStretch = 2.0;

vec3 giReuseDirection(vec4 point, vec3 receiver) {
    return point.a > 6.5 ? point.xyz : normalize(point.xyz - receiver);
}

float giReuseDensity(vec4 point, vec3 receiver, vec3 normal) {
    if (point.a > 6.5) return giCosinePdf(normal, point.xyz);

    vec3 toPoint = point.xyz - receiver;
    float range = max(dot(toPoint, toPoint), 0.000001);
    vec3 direction = toPoint * inversesqrt(range);
    float density = giCosinePdf(normal, direction) / range;

    if (point.a < 5.5) {
        int pointFace = int(point.a + 0.5);

        density *= max(-dot(vec3(equal(ivec3(pointFace >> 1), ivec3(0, 1, 2))) * (1.0 - 2.0 * float(pointFace & 1)), direction), 0.0);
    }

    return density;
}

ivec3 giPointCell(vec4 point) {
    int pointFace = int(point.a + 0.5);

    return point.a < 5.5 ? ivec3(floor(point.xyz - vec3(equal(ivec3(pointFace >> 1), ivec3(0, 1, 2))) * (0.01 - 0.02 * float(pointFace & 1)))) : ivec3(-1);
}

#endif

#ifdef GI_SCREEN_TRACE
vec4 giScreenHitRadiance(ivec2 scenePixel, vec4 sceneNormals, vec3 scenePoint, float hitDistance, bool emits) {
    vec3 sceneNormal = materialSafeNormal(mat3(gbufferModelViewInverse) * pbrOctDecode(vec2(sceneNormals.b, -1.0 - sceneNormals.a)));
    vec3 sceneAlbedo = pow(max(texelFetch(colortex0, scenePixel, 0).rgb, vec3(0.0)), vec3(2.2));
    vec4 sceneMeta = texelFetch(colortex11, scenePixel, 0);

    giHitNormal = sceneNormal;

    vec3 radiance = giSurfaceRadiance(ivec3(floor(scenePoint + sceneNormal * 0.5)), ivec3(0), scenePoint, 0u, texelFetch(colortex13, scenePixel, 0).g, vec4(0.0), mat3(gbufferModelViewInverse) * lightVec, GI_SUN_BOUNCE, sceneAlbedo);

    if (emits && !giIsMovingEmitter(sceneMeta.r) && giEmissionValid(sceneMeta.a)) {
        vec3 emission = giUnpackEmission(sceneMeta.a);

        radiance += emission;
        giHitBlockLuminance += dot(emission, vec3(0.2126, 0.7152, 0.0722));
    }

    return vec4(radiance, hitDistance);
}
#endif

vec4 giFarScreenTrace(vec3 viewPos, vec3 viewNormal, vec3 viewDirection) {
    #ifdef GI_SCREEN_TRACE
    vec2 viewScale = vec2(gbufferProjectionInverse[0].x, gbufferProjectionInverse[1].y);
    ivec2 sceneSize = textureSize(depthtex0, 0);
    vec3 stepVector = viewDirection * 0.628318530718;
    vec3 endPos = viewPos + stepVector * 10.0;

    if (endPos.z < -0.05) {
        vec2 endScreen = abs(endPos.xy / (-endPos.z * viewScale));

        stepVector *= min(1.0 / max(endScreen.x, 1.0), 1.0 / max(endScreen.y, 1.0));
    }

    float travel = 1.0 / 6.0;
    float jitter = giRandom();

    for (int i = 0; i < 11; i++) {
        vec3 rayPos = viewPos + stepVector * travel;

        travel += i == 0 ? jitter : 1.0;

        if (rayPos.z > -0.05) break;

        vec2 rayCoord = rayPos.xy / (-rayPos.z * viewScale) * 0.5 + 0.5 + giJitterUV(frameCounter);

        if (clamp(rayCoord, 0.0, 1.0) != rayCoord) break;

        float sceneDepth = texture2D(GI_SCENE_DEPTH, rayCoord).r;

        if (sceneDepth < 0.56 || sceneDepth >= 1.0) continue;

        vec3 scenePos = giToView(vec3(rayCoord, sceneDepth));
        float gap = scenePos.z - rayPos.z;

        if (gap <= 0.0 || gap > -rayPos.z * 0.1 || dot(scenePos - viewPos, viewNormal) < 0.005 - viewPos.z * 0.002) continue;

        ivec2 scenePixel = min(ivec2(rayCoord * vec2(sceneSize)), sceneSize - 1);
        vec4 sceneNormals = texelFetch(colortex9, scenePixel, 0);

        if (texture2D(depthtex0, rayCoord).r < sceneDepth || !materialIsOpaque(sceneNormals)) continue;

        return giScreenHitRadiance(scenePixel, sceneNormals, worldToVoxel(ToWorld(scenePos)), distance(scenePos, viewPos), gap <= 0.5 + abs(stepVector.z));
    }
    #endif

    return vec4(0.0, 0.0, 0.0, -1.0);
}

vec4 giScreenTrace(vec3 viewPos, vec3 viewNormal, vec3 viewDirection) {
    #ifdef GI_SCREEN_TRACE
    vec2 viewScale = vec2(gbufferProjectionInverse[0].x, gbufferProjectionInverse[1].y);
    ivec2 sceneSize = textureSize(depthtex0, 0);
    float reach = min(0.025 - viewPos.z * 0.0005, -viewPos.z * 0.015);
    float jitter = giRandom();
    bool found = false;
    vec2 rayCoord = vec2(0.0);
    float sceneDepth = 0.0;
    vec3 scenePos = vec3(0.0);
    vec3 toScene = vec3(0.0);

    for (int i = 0; i < 6; i++) {
        float travel = (float(i) + jitter) * (float(i) + jitter) * reach;
        vec3 rayPos = viewPos + viewDirection * travel;

        if (rayPos.z > -0.05) break;

        rayCoord = rayPos.xy / (-rayPos.z * viewScale) * 0.5 + 0.5 + giJitterUV(frameCounter);

        if (clamp(rayCoord, 0.0, 1.0) != rayCoord) break;

        sceneDepth = texture2D(GI_SCENE_DEPTH, rayCoord).r;

        if (sceneDepth < 0.56 || sceneDepth >= 1.0) continue;

        scenePos = giToView(vec3(rayCoord, sceneDepth));
        toScene = scenePos - viewPos;

        float behind = scenePos.z - rayPos.z;
        float alongRay = dot(toScene, viewDirection);
        vec3 offRay = toScene - viewDirection * alongRay;
        float thickness = max(0.025, -scenePos.z * viewScale.y * 3.0 / float(sceneSize.y));

        if (alongRay <= 0.0 || dot(toScene, viewNormal) < 0.005 - viewPos.z * 0.002 || dot(offRay, offRay) > thickness * thickness || behind > reach * 13.0) continue;

        found = true;

        break;
    }

    if (found) {
        ivec2 scenePixel = min(ivec2(rayCoord * vec2(sceneSize)), sceneSize - 1);
        vec4 sceneNormals = texelFetch(colortex9, scenePixel, 0);
        ivec3 sceneCell = ivec3(floor(worldToVoxel(ToWorld(scenePos + viewDirection * 0.02))));
        vec3 scenePoint = worldToVoxel(ToWorld(scenePos));
        float sceneReach = 0.03 - scenePos.z * viewScale.y * 3.0 / float(sceneSize.y);
        vec3 sceneSide = (step(0.5, fract(scenePoint)) * 2.0 - 1.0) * sceneReach;
        bool rejected = texture2D(depthtex0, rayCoord).r < sceneDepth || !materialIsOpaque(sceneNormals) || giCellEmits(sceneCell, giLampLight(sceneCell));
        bool voxelized = false;
        bvec3 varies = notEqual(floor(scenePoint), floor(scenePoint + sceneSide));
        int probeMask = int(varies.x) | (int(varies.y) << 1) | (int(varies.z) << 2);

        for (int i = 0; i < 8 && !rejected && !voxelized; i++) {
            if ((i & ~probeMask) != 0) continue;

            ivec3 probe = ivec3(floor(scenePoint + sceneSide * vec3(i & 1,(i >> 1) & 1, i >> 2)));

            if (any(lessThan(probe, ivec3(0))) || any(greaterThanEqual(probe, ivec3(voxelVolumeSize)))) continue;

            uint probeWord = texelFetch(voxelGiSampler, probe, 0).r;
            vec3 probeLow = vec3(probe);
            vec3 probeHigh = probeLow + 1.0;

            if (probeWord == 0u || giVoxelSeeThrough(probeWord) || giVoxelPlant(probeWord)) continue;

            if (giVoxelNonFull(probeWord)) {
                uint bounds = texelFetch(voxelGiSampler, ivec3(VOXEL_VOLUME_SIZE + probe.x * 2 + 1, probe.yz), 0).r;

                if (bounds == 0u) continue;

                probeHigh = probeLow + vec3(giBoundHigh8(bounds)) * 0.125;
                probeLow += vec3(giBoundLow8(bounds)) * 0.125;
            }

            if (all(greaterThan(scenePoint, probeLow - sceneReach)) && all(lessThan(scenePoint, probeHigh + sceneReach))) voxelized = true;
        }

        if (!rejected && !voxelized) return giScreenHitRadiance(scenePixel, sceneNormals, scenePoint, length(toScene), true);
    }
    #endif

    return vec4(0.0, 0.0, 0.0, -1.0);
}

// Project a verified world hit; a visible texel may refine radiance, never visibility.
vec3 giVisibleEmission(vec3 hitPos, ivec3 hitFace, vec3 radiance) {
    #if defined GI_PIXEL_EMISSION && (defined GENERATED_EMISSION || defined GI_LABPBR_EMISSION)
    #ifndef GI_LABPBR_EMISSION
    if (!giHitLamp) return radiance;
    #endif
    vec3 view = (gbufferModelView * vec4(voxelToWorld(hitPos), 1.0)).xyz;

    if (view.z >= -0.05) return radiance;
    vec2 scale = vec2(gbufferProjectionInverse[0].x, gbufferProjectionInverse[1].y);
    vec2 uv = view.xy / (-view.z * scale) * 0.5 + 0.5 + giJitterUV(frameCounter);
    ivec2 size = textureSize(depthtex0, 0);

    if (any(lessThan(uv, vec2(0.0))) || any(greaterThanEqual(uv, vec2(1.0)))) return radiance;
    vec2 samplePos = uv * vec2(size) - 0.5;
    ivec2 base = ivec2(floor(samplePos));
    vec2 blend = fract(samplePos);
    float footprint = min(0.10, max(0.015, -view.z * scale.y * 2.0 / float(size.y)));
    float detail = giHitLamp ? 0.35 : 1.0;
    detail *= (1.0 - smoothstep(0.025, 0.10, footprint)) * smoothstep(0.08, 0.5, abs(dot(mat3(gbufferModelView) * vec3(hitFace), normalize(view))));

    if (detail <= 0.0) return max(radiance, vec3(0.0));

    // Refine from individually validated texels. Never interpolate packed data,
    // and never borrow a nearby emitter from a different voxel or depth layer.
    vec3 pixelLight = vec3(0.0);
    float support = 0.0;

    for (int i = 0; i < 4; ++i) {
        ivec2 offset = ivec2(i & 1, i >> 1), pixel = base + offset;

        if (any(lessThan(pixel, ivec2(0))) || any(greaterThanEqual(pixel, size))) continue;
        vec2 w = mix(1.0 - blend, blend, vec2(offset));

        if (any(lessThanEqual(w, vec2(0.0)))) continue;
        float depth = texelFetch(depthtex0, pixel, 0).r;

        if (depth <= 0.56 || depth >= 1.0) continue;
        vec3 actual = giToView(vec3((vec2(pixel) + 0.5) / vec2(size), depth));
        float separation = distance(view, actual);

        if (separation >= footprint) continue;
        vec3 actualVoxel = worldToVoxel(ToWorld(actual));

        if (any(lessThan(actualVoxel, vec3(giHitOwner) - 0.02)) || any(greaterThan(actualVoxel, vec3(giHitOwner) + 1.02))) continue;
        vec4 emitterData = texelFetch(colortex11, pixel, 0);

        if (giIsMovingEmitter(emitterData.r) || !giEmissionValid(emitterData.a)) continue;
        float weight = w.x * w.y * (1.0 - smoothstep(footprint * 0.5, footprint, separation));
        pixelLight += giUnpackEmission(emitterData.a) * weight;
        support += weight;
    }

    if (support <= 0.00001) return radiance;
    pixelLight *= giPassTint / support;
    float confidence = smoothstep(0.0, 0.04, min(min(uv.x, uv.y), min(1.0 - uv.x, 1.0 - uv.y))) * support;

    if (giHitLamp) pixelLight = min(pixelLight, max(giHitEmission * 3.0, vec3(0.05)));
    vec3 refined = mix(giHitEmission, pixelLight, confidence * detail);
    radiance += refined - giHitEmission;
    giHitBlockLuminance = max(0.0, giHitBlockLuminance + dot(refined - giHitEmission, vec3(0.2126, 0.7152, 0.0722)));
    #endif
    return max(radiance, vec3(0.0));
}

vec4 giSceneRadiance(vec3 viewPos, vec3 worldNormal, vec3 origin, vec3 direction, float fade) {
    giPassLight = vec3(0.0);
    giPassTint = vec3(1.0);
    giHitLamp = false;
    giHitBlockLuminance = 0.0;
    // A tilted shading hemisphere must never see through its geometric face.
    if (dot(worldNormal, direction) <= 0.0) return vec4(0.0);
    bool farRay = fade < 1.0 && giRandom() >= fade;
    vec3 viewNormal = mat3(gbufferModelView) * worldNormal, viewDirection = mat3(gbufferModelView) * direction;
    vec4 screenHit = farRay ? giFarScreenTrace(viewPos, viewNormal, viewDirection) : giScreenTrace(viewPos, viewNormal, viewDirection);

    if (screenHit.a >= 0.0) return vec4(screenHit.rgb, 0.0);

    if (farRay) return vec4(0.0, 0.0, 0.0, 1.0);
    ivec3 cell, face;
    uint word;
    float d;

    if (!giTrace(origin, direction, ivec3(-1), cell, face, d, word)) return vec4(giPassLight, 1.0);
    vec3 point = origin + direction * d;
    vec3 radiance = giHitRadiance(cell, face, point, word, mat3(gbufferModelViewInverse) * lightVec, GI_SUN_BOUNCE);
    return vec4(giVisibleEmission(point, face, radiance) + giPassLight, 0.0);
}

// Reuse evaluates each proposal at its own receiver normal. Reproject the
// receiver to the existing staging attachment; do not generate normals again
// or assume that every bump on one voxel face has the center's orientation.
vec3 giReceiverShadingNormal(vec3 receiver, vec3 geometryNormal) {
    #ifdef GI_MATERIAL_NORMALS
    vec3 view = (gbufferModelView * vec4(voxelToWorld(receiver - geometryNormal * 0.05), 1.0)).xyz;
    vec3 plane = mat3(gbufferModelView) * geometryNormal;

    if (view.z < -0.05) {
        vec2 uv = view.xy / (-view.z * vec2(gbufferProjectionInverse[0].x, gbufferProjectionInverse[1].y)) * 0.5 + 0.5 + giJitterUV(frameCounter);

        if (all(greaterThanEqual(uv, vec2(0.0))) && all(lessThan(uv, vec2(1.0)))) {
            ivec2 size = textureSize(depthtex2, 0), pixel = ivec2(uv * vec2(size));
            float depth = texelFetch(depthtex2, pixel, 0).r;
            vec3 surface = giToView(vec3((vec2(pixel) + 0.5) / vec2(size), depth));

            if (depth > 0.56 && depth < 1.0 && abs(dot(surface - view, plane)) < 0.01 - view.z * 0.002)
                return mat3(gbufferModelViewInverse) * giShadingNormal(texelFetch(colortex9, pixel, 0), plane);
        }
    }
    #endif
    return geometryNormal;
}

vec3 giGuideFaces(vec3 origin, vec3 low, vec3 high) {
    vec3 side = (low + high) * 0.5 - origin;
    vec3 gap = max(low - origin, 0.0) + max(origin - high, 0.0);
    vec3 range = gap * gap + side.yzx * side.yzx + side.zxy * side.zxy;

    return gap / max(range * sqrt(range), 0.000001);
}

float giGuideBox(ivec3 cell, vec3 origin, vec3 normal, out vec3 low, out vec3 high, out uint word) {
    ivec3 address = clamp(cell, ivec3(0), ivec3(voxelVolumeSize) - 1);
    uint stored = texelFetch(voxelGiSampler, address, 0).r;
    uint bounds = texelFetch(voxelGiSampler, ivec3(VOXEL_VOLUME_SIZE + address.x * 2 + 1, address.yz), 0).r;

    word = address == cell ? stored : 0u;
    low = vec3(cell);
    high = low + 1.0;

    if (giVoxelNonFull(word) && !giVoxelSeeThrough(word) && !giVoxelPlant(word)) {
        if (bounds == 0u) return 0.0;
        high = low + vec3(giBoundHigh8(bounds)) * 0.125;
        low += vec3(giBoundLow8(bounds)) * 0.125;
    }

    vec3 extent = high - low;

    if (dot(normal,(low + high) * 0.5 - origin) + dot(abs(normal), extent) * 0.5 <= 0.0) return 0.0;

    return dot(giGuideFaces(origin, low, high), extent.yzx * extent.zxy);
}

float giGuideDensity(vec3 origin, vec3 direction, vec3 low, vec3 high, float total) {
    vec3 slope = direction + vec3(lessThan(abs(direction), vec3(0.000001))) * 0.000002;
    vec3 planeA = (low - origin) / slope;
    vec3 planeB = (high - origin) / slope;
    vec3 enter = min(planeA, planeB);
    vec3 leave = max(planeA, planeB);
    float reach = max(enter.x, max(enter.y, enter.z));

    if (reach <= 0.0 || reach > min(leave.x, min(leave.y, leave.z))) return 0.0;

    int axis = reach == enter.x ? 0 : (reach == enter.y ? 1 : 2);

    return reach * reach * giGuideFaces(origin, low, high)[axis] / (max(abs(direction[axis]), 0.000001) * total);
}

float giGuideAim(vec3 origin, vec3 low, vec3 high, float total, vec2 point, out vec3 direction) {
    vec3 extent = high - low;
    vec3 faceShares = giGuideFaces(origin, low, high);
    vec3 faceWeights = faceShares * extent.yzx * extent.zxy;
    float facePick = giRandom() * total;
    int axis = faceWeights.z > 0.0 ? 2 : (faceWeights.y > 0.0 ? 1 : 0);

    if (facePick < faceWeights.x + faceWeights.y && faceWeights.y > 0.0) axis = 1;

    if (facePick < faceWeights.x) axis = 0;

    vec3 target = low + extent * (axis == 0 ? vec3(0.0, point) : (axis == 1 ? vec3(point.x, 0.0, point.y) : vec3(point, 0.0)));

    target[axis] = origin[axis] < low[axis] ? low[axis] : high[axis];

    vec3 toTarget = target - origin;

    direction = normalize(toTarget);

    return dot(toTarget, toTarget) * faceShares[axis] / (max(abs(direction[axis]), 0.000001) * total);
}

const int giLampDraws = 2;

float giLampTarget(ivec3 cell, vec3 origin, float total, uint word, vec4 light) {
    vec3 toLamp = vec3(cell) + 0.5 - origin;

    if (total <= 0.0 || dot(toLamp, toLamp) >= float(giTraceSteps * giTraceSteps) || any(lessThan(cell, ivec3(0))) || any(greaterThanEqual(cell, ivec3(voxelVolumeSize))) || any(greaterThan(abs((cell >> 4) - (ivec3(origin) >> 4)), ivec3(2))) || (dot(toLamp, toLamp) < 16.0 && giLampCount(cell >> 4) > 15u)) return 0.0;

    if (!(light.a > 1.5 && (light.a < 199.5 || light.a > 216.5) && maxOf(light.rgb) > 0.0) || word == 0u || giVoxelSeeThrough(word) || giVoxelPlant(word)) return 0.0;

    return total * pow(maxOf(light.rgb), 1.0 / FLOODFILL_RADIUS) * (giVoxelNonFull(word) ? 5.0 : 1.0);
}

uvec3 giLampSeed(vec3 origin, vec3 normal) {
    if (!giLampsNear(origin)) return uvec3(0u);

    ivec3 gridCell = ivec3(origin) >> 4;
    ivec3 gridSize = ivec3(voxelVolumeSize) >> 4;
    ivec3 cells[3] = ivec3[3](ivec3(0), ivec3(0), ivec3(0));
    vec3 weights = vec3(0.0);

    #ifdef GI_LAMP_MASK
    uint inner = giLampMaskAvailable(gridCell) ? giLampInnerMask(gridCell) & 0x07ffffffu : 0x07ffffffu;

    while (inner != 0u) {
        int i = findLSB(inner);
        inner &= inner - 1u;
    #else
    for (int i = 0; i < 27; i++) {
    #endif
        ivec3 cell = gridCell + ivec3(i % 3,(i / 3) % 3, i / 9) - 1;

        if (!giLampGridInRange(cell, gridSize, origin, normal)) continue;

        uint nextData = texelFetch(lightGridSampler, ivec3(cell.x * GI_LIGHT_STRIDE + 1, cell.yz), 0).r;
        uint stored = min(giLampCount(cell), 15u);

        for (uint slot = 0u; slot < stored; slot++) {
            uint data = nextData;
            nextData = texelFetch(lightGridSampler, ivec3(cell.x * GI_LIGHT_STRIDE + 2 + int(slot), cell.yz), 0).r;
            vec3 lampCentre;
            float weight = giLampWeight(origin, normal, data, lampCentre);
            ivec3 lampCell = ivec3(lampCentre);

            for (int j = 0; j < 3; j++) {
                if (weight > weights[j]) {
                    float lowerWeight = weights[j];
                    ivec3 lowerCell = cells[j];

                    weights[j] = weight;
                    cells[j] = lampCell;
                    weight = lowerWeight;
                    lampCell = lowerCell;
                }
            }
        }
    }

    weights *= 0.01 / max(weights.x, 0.000001);

    return uvec3(giGuidePack(cells[0], weights.x, 0.5), giGuidePack(cells[1], weights.y, 0.5), giGuidePack(cells[2], weights.z, 0.5));
}

#ifdef GI_REUSE
// A nearby, sparse multi-lamp field has strongly receiver-dependent visibility.
// Neighbour reservoirs are unreliable across perforations and close shadow edges.
// The probability is based on the current sparse grid and second-nearest source,
// not on a random guide winner. Fade from 3.5 to 6 blocks.
float giIndependentLocal(vec3 origin) {
    if (!giLampsNear(origin)) return 0.0;
    ivec3 gridSize = ivec3(voxelVolumeSize) >> 4;
    const float radius = 6.0;
    ivec3 low = ivec3(floor((origin - radius) / 16.0));
    ivec3 high = ivec3(floor((origin + radius) / 16.0));
    int total = 0;
    vec2 nearest = vec2(radius * radius);
    #ifdef GI_LAMP_MASK
    ivec3 maskCell = ivec3(origin) >> 4;
    bool masked = giLampMaskAvailable(maskCell);
    uint inner = masked ? giLampInnerMask(maskCell) & 0x07ffffffu : 0x07ffffffu;

    if (inner == 0u) return 0.0;
    #endif
    for (int i = 0; i < 8; ++i) {
        ivec3 cell = low + ivec3(i & 1,(i >> 1) & 1, i >> 2);

        if (any(greaterThan(cell, high)) || any(lessThan(cell, ivec3(0))) || any(greaterThanEqual(cell, gridSize))) continue;
        #ifdef GI_LAMP_MASK
        if (masked) {
            ivec3 offset = cell - maskCell + 1;

            if (any(lessThan(offset, ivec3(0))) || any(greaterThan(offset, ivec3(2)))) continue;

            if ((inner & (1u << uint(offset.x + 3 * offset.y + 9 * offset.z))) == 0u) continue;
        }
        #endif
        int count = int(giLampCount(cell));

        if (count > 8 - total) return 0.0;
        total += count;
        uint nextKey = texelFetch(lightGridSampler, ivec3(cell.x * GI_LIGHT_STRIDE + 1, cell.yz), 0).r;

        for (int j = 0; j < count; ++j) {
            uint key = nextKey;
            nextKey = texelFetch(lightGridSampler, ivec3(cell.x * GI_LIGHT_STRIDE + 2 + j, cell.yz), 0).r;
            vec3 p = vec3(giLampPosition(key));
            vec3 d = clamp(origin, p, p + 1.0) - origin;
            float distance2 = dot(d, d);

            if (distance2 < nearest.x) nearest = vec2(distance2, nearest.x);
            else nearest.y = min(nearest.y, distance2);
        }
    }

    return 1.0 - smoothstep(3.5 * 3.5, radius * radius, nearest.y);
}
#endif

// Far-outlier spread is only needed by a real lighting update (or a periodic
// correlated history check), never by a settled copy-only ray slot.
void giSpreadHistory(ivec2 historyBase, vec2 historyBlend, ivec2 historySize, ivec2 farSize,
    ivec2 farRead, ivec2 trackColumn, vec2 previousScale, vec3 previousView, vec3 previousNormal,
    float historyTolerance, int face, bool foliage, float checkBase,
    inout vec4 farSpread, inout float checkSum, inout float checkCount) {
    for (int i = 0; i < 8; i++) {
        ivec2 tap = historyBase + ivec2(round(historyBlend + giSpiralDirection(i) * (sqrt((float(i) + 0.5) / 8.0) * 6.0)));

        if (any(lessThan(tap, ivec2(0))) || any(greaterThanEqual(tap, historySize))) continue;
        vec4 tapSurface = texelFetch(colortex15, tap, 0);
        #ifndef END
        vec4 tapFar = imageLoad(gi_far_img, min(tap, farSize - 1) + farRead);
        #endif
        float tapCheck = checkBase > 0.0 ? imageLoad(gi_far_img, min(tap, farSize - 1) + farRead + trackColumn).b : 0.0;
        vec2 tapCoord = giDepthCoord((vec2(tap) + 0.5) / vec2(historySize)) - giJitterUV(frameCounter - 1);
        vec3 tapPos = vec3((tapCoord * 2.0 - 1.0) * previousScale * abs(tapSurface.r), -abs(tapSurface.r));

        if (abs(tapSurface.g) < 0.5 || giStoredFace(tapSurface) != face || (foliage ? distance(tapPos, previousView) : abs(dot(tapPos - previousView, previousNormal))) >= historyTolerance || any(isnan(tapSurface)) || any(isinf(tapSurface))) continue;

        #ifndef END
        if (!(any(isnan(tapFar)) || any(isinf(tapFar)))) farSpread += vec4(tapFar.rgb, 1.0);
        #endif

        if (checkBase > 0.0) {
            if (tapCheck >= checkBase && tapCheck <= checkBase + 2.0) {
                checkSum += tapCheck - checkBase;
                checkCount += 1.0;
            }
        }
    }
}

void giGatherStore(ivec2 pixel, vec4 light, vec4 surface) {
    int index = (pixel.x + pixel.y * textureSize(colortex14, 0).x) * 2;

    if (index + 1 < giGatherOut.length()) {
        giGatherOut[index] = light;
        giGatherOut[index + 1] = surface;
    }
}

void main() {
    uint lane = gl_LocalInvocationIndex & 31u, warp = gl_LocalInvocationIndex >> 5u;
    ivec2 pixel = ivec2(gl_WorkGroupID.xy * gl_WorkGroupSize.xy) + ivec2((warp & 1u) * 8u + (lane & 7u),(warp >> 1u) * 4u + (lane >> 3u));

    if (any(greaterThanEqual(pixel, textureSize(colortex14, 0)))) return;

    vec2 fragCoord = vec2(pixel) + 0.5;
    vec2 texCoord = fragCoord / vec2(textureSize(colortex14, 0));
    bool rawFrame = GI_ACCUMULATION <= 0.0 || frameCounter < 2;
    #ifdef GI_REUSE
    ivec2 variancePixel = ivec2(fragCoord.xy);
    #endif
    vec2 viewSize = vec2(textureSize(depthtex0, 0));
    vec2 coord = (floor(texCoord * viewSize - 0.5) + 0.5) / viewSize;
    float z0 = texture2D(depthtex2, coord).r;
    bool handCovered = texture2D(depthtex0, coord).r < z0;
    vec3 viewPos = giToView(vec3(coord, z0));
    vec3 worldPos = ToWorld(viewPos);
    vec3 voxelPos = worldToVoxel(worldPos);
    vec4 gi = vec4(0.0, 0.0, 0.0, 1.0);
    float blockLuminance = 0.0;
    float inverseHitDistance = 1.0 / 32.25;
    float historyLength = 0.0;
    int face = 0;
    bool cachedNormal = false;

    #if GI_DEBUG == 12
    ivec3 debugCell, debugFace;
    float debugDistance;
    uint debugWord;

    giSeed = 1u;
    gi.rgb = vec3(0.0, 0.0, 0.3);

    if (giTrace(worldToVoxel(gbufferModelViewInverse[3].xyz), normalize(worldPos - gbufferModelViewInverse[3].xyz), ivec3(-1), debugCell, debugFace, debugDistance, debugWord)) gi.rgb = pow(giVoxelAlbedo(debugWord), vec3(1.0 / 2.2)) * (0.6 + 0.4 * dot(vec3(debugFace), vec3(0.3, 0.8, 0.5)));

    #ifdef GI_REUSE
    giVarianceWrite(variancePixel, frameCounter, vec2(0.0));
    #endif
    giGatherStore(pixel, gi, vec4(-viewPos.z, 0.0, 1.0, 1.0));

    return;
    #endif

    #ifdef GI_REUSE
    ivec2 farSize = imageSize(gi_far_img) / ivec2(4, 3);
    ivec2 trackColumn = ivec2(farSize.x * 3, 0);
    #else
    ivec2 farSize = imageSize(gi_far_img) / ivec2(2, 2);
    ivec2 trackColumn = ivec2(farSize.x, 0);
    #endif
    ivec2 farWrite = ivec2(0,(frameCounter & 1) * farSize.y);
    ivec2 farRead = ivec2(0, farSize.y) - farWrite;
    bool inVolume = isInsideVoxelVolume(voxelPos);
    bool traced = z0 > 0.56 && z0 < 1.0;
    #ifdef GI_SCREEN_TRACE
    float giFade = giVolumeWeight(voxelPos);
    #else
    float giFade = float(isInsideVoxelVolume(worldToVoxel(worldPos)));

    traced = traced && inVolume;
    #endif

    // Both paths use the same staged metadata; do not fetch it twice for terrain.
    vec4 surfaceMeta = traced && !handCovered ? texture2D(colortex11, coord) : vec4(0.0);
    bool transientSurface = traced && !handCovered && giIsTransientSurface(surfaceMeta.r);

    if (traced && transientSurface) {
        // A particle occludes the background for this frame; it is never a new
        // persistent GI receiver. Keep the previous background's geometry and
        // test edits at that geometry, not at the moving particle's depth.
        ivec2 carrySize = textureSize(colortex15, 0);
        ivec2 carried = min(ivec2(fragCoord.xy), carrySize - 1);
        vec4 carriedSurface = texelFetch(colortex15, carried, 0);
        vec4 carriedClip = gbufferPreviousProjection * (gbufferPreviousModelView * vec4(ToWorld(viewPos * (abs(carriedSurface.r) / -viewPos.z)) + (cameraPosition - previousCameraPosition), 1.0));
        vec2 carriedCoord = carriedClip.xy / max(carriedClip.w, 0.00001) * 0.5 + 0.5 + giJitterUV(frameCounter - 1) + texCoord - coord;

        if (abs(carriedSurface.g) >= 0.5 && carriedClip.w > 0.0 && clamp(carriedCoord, 0.0, 1.0) == carriedCoord) carried = min(ivec2(carriedCoord * vec2(carrySize)), carrySize - 1);
        carriedSurface = texelFetch(colortex15, carried, 0);
        vec4 carriedLight = texelFetch(colortex14, carried, 0);
        bool carryValid = !rawFrame && abs(carriedSurface.g) >= 0.5 && abs(carriedSurface.r) > 0.0 && !any(isnan(carriedSurface)) && !any(isinf(carriedSurface)) && !any(isnan(carriedLight)) && !any(isinf(carriedLight));

        if (carryValid) {
            vec2 uv = giDepthCoord((vec2(carried) + 0.5) / vec2(carrySize)) - giJitterUV(frameCounter - 1);
            vec2 scale = 1.0 / vec2(gbufferPreviousProjection[0].x, gbufferPreviousProjection[1].y);
            vec3 backgroundView = vec3((uv * 2.0 - 1.0) * scale * abs(carriedSurface.r), -abs(carriedSurface.r));
            vec3 backgroundWorld = transpose(mat3(gbufferPreviousModelView)) * (backgroundView - gbufferPreviousModelView[3].xyz) + previousCameraPosition - cameraPosition;
            vec3 backgroundVoxel = worldToVoxel(backgroundWorld);
            vec2 backgroundEdit = isInsideVoxelVolume(backgroundVoxel) ? giEditState(backgroundVoxel) : vec2(0.0);
            carryValid = backgroundEdit.r <= 0.08 && backgroundEdit.g < float(frameCounter);

            // Preserve face signs while moving the stored background depth into
            // the current view. Do not write a particle depth with terrain light.
            float currentDepth = -(gbufferModelView * vec4(backgroundWorld, 1.0)).z;
            carriedSurface.r = currentDepth * (carriedSurface.r < 0.0 ? -1.0 : 1.0);
            carryValid = carryValid && currentDepth > 0.0;
        }

        ivec2 carryTarget = min(ivec2(fragCoord.xy), farSize - 1) + farWrite;
        ivec2 carrySource = min(carried, farSize - 1) + farRead;
        ivec2 guideSize = imageSize(gi_guide_img) / ivec2(1, 2);
        ivec3 cellShift = ivec3(floor(previousCameraPosition) - floor(cameraPosition));
        uvec4 guide = carryValid ? imageLoad(gi_guide_img, min(carried, guideSize - 1) + ivec2(0, (1 - (frameCounter & 1)) * guideSize.y)) : uvec4(0u);

        for (int i = 0; i < 3; i++) guide[i] = giGuidePack(giGuideCell(guide[i]) + cellShift, giGuideWeight(guide[i]), 0.5);

        imageStore(gi_guide_img, min(ivec2(fragCoord.xy), guideSize - 1) + ivec2(0, (frameCounter & 1) * guideSize.y), guide);
        vec4 carriedFar = carryValid ? imageLoad(gi_far_img, carrySource) : vec4(0.0);
        #ifdef END
        carriedFar = giFlashAccumulate(carriedFar, vec3(0.0), 0.0, 250.0);
        #endif
        imageStore(gi_far_img, carryTarget, carriedFar);
        imageStore(gi_far_img, carryTarget + trackColumn, carryValid ? imageLoad(gi_far_img, carrySource + trackColumn) : vec4(0.0, 0.0, 0.0, -1.0));

        #ifdef GI_REUSE
        vec4 carriedPoint = carryValid ? imageLoad(gi_far_img, carrySource + ivec2(farSize.x, 0)) : vec4(0.0);

        if (carriedPoint.a < 6.5) carriedPoint.xyz += vec3(cellShift);

        imageStore(gi_far_img, carryTarget + ivec2(farSize.x, 0), carriedPoint);
        imageStore(gi_far_img, carryTarget + ivec2(farSize.x * 2, 0), carryValid ? imageLoad(gi_far_img, carrySource + ivec2(farSize.x * 2, 0)) : vec4(0.0));
        giVarianceWrite(variancePixel, frameCounter, carryValid ? giVarianceRead(carried, frameCounter - 1) : vec2(0.0));
        #endif
        giGatherStore(pixel, carryValid ? carriedLight : vec4(0.0, 0.0, 0.0, 1.0), carryValid ? carriedSurface : vec4(0.0));

        return;
    }

    if (traced) {
        bool thin;
        vec4 meta = surfaceMeta;
        #ifdef GI_MATERIAL_NORMALS
        vec4 stagedNormals = texelFetch(colortex9, ivec2(coord * viewSize), 0);
        #ifdef GI_REUSE_FILTER_NORMAL
        vec3 viewNormal;
        cachedNormal = giStagedTerrainNormal(stagedNormals, meta, viewPos, viewNormal);

        if (cachedNormal) thin = false;
        else viewNormal = giViewNormal(coord, viewPos, thin);
        vec3 worldNormal = mat3(gbufferModelViewInverse) * viewNormal;
        #else
        vec3 worldNormal = mat3(gbufferModelViewInverse) * giSurfaceNormal(coord, viewPos, stagedNormals, meta, thin);
        #endif
        #else
        vec3 worldNormal = mat3(gbufferModelViewInverse) * giViewNormal(coord, viewPos, thin);
        #endif
        float marker = meta.r;
        bool foliage = thin || giIsFoliage(marker);
        bool canopy = giIsCanopy(marker);
        cachedNormal = cachedNormal && !foliage && !canopy;

        if (foliage || any(isnan(worldNormal))) worldNormal = vec3(0.0, 1.0, 0.0);

        vec3 worldShadingNormal = worldNormal;
        #ifdef GI_MATERIAL_NORMALS
        if (!foliage && !canopy) worldShadingNormal = mat3(gbufferModelViewInverse) * giShadingNormal(stagedNormals, mat3(gbufferModelView) * worldNormal);
        #endif

        giSeed = uint(fragCoord.x) * 1973u + uint(fragCoord.y) * 9277u;
        giRandom();

        float pointX = giRandom();
        float pointY = giRandom();
        vec2 point = fract(vec2(pointX, pointY) + vec2(uvec2(frameCounter) * uvec2(3242174889u, 2447445414u)) / 4294967296.0);
        #if defined GI_LAMP_MASK && defined GI_PHASE_LAMP_MASK && defined GI_REUSE
        uint sparseSeed = giSeed;
        #endif

        giSeed = uint(fragCoord.x) * 1973u + uint(fragCoord.y) * 9277u + uint(frameCounter) * 26699u;
        giRandom();

        vec3 origin = voxelPos + worldNormal * 0.05;
        #ifdef GI_REUSE
        float localFactor = !rawFrame && !foliage ? giIndependentLocal(origin) : 0.0;
        bool localIndependent = localFactor >= 1.0 || (localFactor > 0.0 && giRandom() < localFactor);
        #else
        const float localFactor = 0.0;
        const bool localIndependent = false;
        #endif
        #ifdef GI_SCREEN_TRACE
        bool farRay = giFade < 1.0 && giRandom() >= giFade;
        #else
        const bool farRay = false;
        #endif
        vec3 luminance = vec3(0.2126, 0.7152, 0.0722);
        #ifdef END
        // Visibility alone carries no radiance in the End. Do not spend
        // guided samples or temporal weights on a nonexistent sky source.
        const float skyLuminance = 0.0;
        #else
        float skyLuminance = dot(ambientCol, luminance);
        #endif

        vec4 previousView = gbufferPreviousModelView * vec4(worldPos + (cameraPosition - previousCameraPosition), 1.0);
        vec4 previousClip = gbufferPreviousProjection * previousView;
        vec2 previousCoord = previousClip.xy / max(previousClip.w, 0.00001) * 0.5 + 0.5 + giJitterUV(frameCounter - 1) + texCoord - coord;
        vec2 previousScale = 1.0 / vec2(gbufferPreviousProjection[0].x, gbufferPreviousProjection[1].y);
        vec3 previousNormal = foliage ? vec3(0.0, 0.0, 1.0) : mat3(gbufferPreviousModelView) * worldNormal;
        vec4 history = vec4(0.0);
        vec4 historyGi = vec4(0.0);
        vec4 historyFar = vec4(0.0);
        vec4 farSpread = vec4(0.0);
        vec4 historyTrack = vec4(0.0);
        ivec2 acceptedTap = ivec2(0);
        float acceptedWeight = 0.0;
        vec3 anchorPos = vec3(0.0);
        float anchorWeight = 0.0;
        float anchorFlood = 0.0;
        int anchorFace = 0;
        float floodNow = giFloodfillNearby(voxelPos + worldNormal * 0.5);
        float trackWeight = 0.0;
        float historyCut = 0.0;
        float sampleKeep = 1.0;
        float checkSum = 0.0;
        float checkCount = 0.0;
        int checkPhase = GI_RAY_RATE == 1 ? frameCounter & 15 : -1;
        float checkBase = checkPhase == 1 ? 1.0 : (checkPhase == 2 ? 4.0 : -8.0);
        bool fresh = false;
        float freshScale = 1.0;
        float historyWeight = 0.0;
        float historyTolerance = foliage ? 0.5 - previousView.z * 0.02 : 0.005 - previousView.z * 0.002;

        face = foliage ? 6 : giFace(worldNormal);
        vec2 editState = inVolume ? giEditState(voxelPos) : vec2(0.0);
        bool edited = editState.r > 0.08 || editState.g >= float(frameCounter);
        float temporalChange = editState.r * 0.65;

        #ifdef GI_REUSE
        // Preserve the established path RNG sequence; the cache no longer jitters keys.
        float keepDraw = giRandom();
        giRandom();
        giRandom();
        vec4 restorePoint = vec4(0.0);
        float restoreLight = 0.0;
        float restoreValue = -1.0;
        bool restoreTurn = false;
        int warm = 1;
        #endif

        ivec2 historySize = textureSize(colortex14, 0);
        vec2 historyPos = previousCoord * vec2(historySize) - 0.5;
        ivec2 historyBase = ivec2(floor(historyPos));
        vec2 historyBlend = historyPos - vec2(historyBase);

        #ifdef GI_REUSE
        ivec2 reuseTap = ivec2(0);
        float reuseBest = 0.0;
        #endif

        bool wideHistory = false;
        float historyPlaneConfidence = 0.0;
        int coreHistoryCount = 0;
        vec2 motionPixels = (previousCoord - texCoord) * vec2(historySize);
        bool historyAxisX = abs(motionPixels.x) >= abs(motionPixels.y);
        float historyT = historyAxisX ? historyBlend.x : historyBlend.y;
        float historyOther = historyAxisX ? historyBlend.y : historyBlend.x;
        bool reconstructDetail = !rawFrame && !foliage && !canopy && max(abs(motionPixels.x), abs(motionPixels.y)) > 0.05 && historyT > 0.05 && historyT < 0.95;
        vec4 historyLine0 = vec4(0.0), historyLine1 = vec4(0.0);
        vec4 historyLow = vec4(1e30), historyHigh = vec4(-1e30);

        if (!rawFrame && !edited && previousClip.w > 0.0 && clamp(previousCoord, 0.0, 1.0) == previousCoord) {
            for (int i = 0; i < 29; i++) {
                if ((i == 4 || i == 13) && historyWeight > 0.0) break;

                wideHistory = i >= 13;

                ivec2 offset = i < 4 ? ivec2(i & 1, i >> 1) : (i < 13 ? ivec2((i - 4) % 3,(i - 4) / 3) - 1 + ivec2(round(historyBlend)) : ivec2(round(historyBlend + giSpiralDirection(i - 13) * (2.5 + 7.5 * sqrt((float(i - 13) + 0.5) / 16.0)))));
                ivec2 tap = historyBase + offset;

                if (any(lessThan(tap, ivec2(0))) || any(greaterThanEqual(tap, historySize))) continue;
                vec2 blend = mix(1.0 - historyBlend, historyBlend, vec2(offset));
                float weight = i < 4 ? blend.x * blend.y : 1.0;

                if (weight <= 0.0) continue;
                vec4 tapSurface = texelFetch(colortex15, tap, 0);
                vec4 tapGi = texelFetch(colortex14, tap, 0);
                #ifdef END
                vec4 tapFar = getEndFlashStrength() > 0.0 && previousEndFlashIntensity > 0.0 ? imageLoad(gi_far_img, giFlashHistoryAddress(tap, farSize, frameCounter - 1)) : vec4(0.0);
                #else
                vec4 tapFar = imageLoad(gi_far_img, min(tap, farSize - 1) + farRead);
                #endif
                vec4 tapTrack = imageLoad(gi_far_img, min(tap, farSize - 1) + farRead + trackColumn);
                vec2 tapCoord = giDepthCoord((vec2(tap) + 0.5) / vec2(historySize)) - giJitterUV(frameCounter - 1);
                vec3 tapPos = vec3((tapCoord * 2.0 - 1.0) * previousScale * abs(tapSurface.r), -abs(tapSurface.r));

                bool sameFace = giStoredFace(tapSurface) == face;
                bool crossFace = !sameFace && canopy && wideHistory;

                if (weight <= 0.0 || abs(tapSurface.g) < 0.5 || (!sameFace && !crossFace) || (foliage || crossFace ? distance(tapPos, previousView.xyz) >= 0.5 - previousView.z * 0.02 : abs(dot(tapPos - previousView.xyz, previousNormal)) >= historyTolerance) || any(isnan(tapSurface)) || any(isinf(tapSurface))) continue;

                // Full confidence on the interior of the existing plane threshold; fade at its edge.
                float planeConfidence = foliage || canopy ? 1.0 : giPlaneHistoryConfidence(dot(tapPos - previousView.xyz, previousNormal), historyTolerance);
                weight *= planeConfidence;

                if (weight <= 0.0) continue;

                if (any(isnan(tapGi)) || any(isinf(tapGi))) continue;
                historyPlaneConfidence = max(historyPlaneConfidence, planeConfidence);

                if (reconstructDetail && i < 4 && planeConfidence > 0.99 && abs(tapSurface.g) >= 32.0) {
                    vec4 value = vec4(tapGi.rgb, giSurfaceLuminance(tapSurface));
                    int major = historyAxisX ? offset.x : offset.y;
                    int minor = historyAxisX ? offset.y : offset.x;
                    float otherWeight = minor == 0 ? 1.0 - historyOther : historyOther;

                    if (major == 0) historyLine0 += value * otherWeight;
                    else historyLine1 += value * otherWeight;
                    historyLow = min(historyLow, value);
                    historyHigh = max(historyHigh, value);
                    coreHistoryCount++;
                }

                if (tapTrack.b >= checkBase && tapTrack.b <= checkBase + 2.0) {
                    checkSum += tapTrack.b - checkBase;
                    checkCount += 1.0;
                }

                history += abs(tapSurface) * weight;
                historyGi += tapGi * weight;
                historyWeight += weight;

                if (weight > acceptedWeight) {
                    acceptedWeight = weight;
                    acceptedTap = tap;
                }

                if (tapTrack.a >= 0.0 && !(any(isnan(tapTrack)) || any(isinf(tapTrack)))) {
                    historyTrack += tapTrack * weight;
                    trackWeight += weight;

                    if (weight > anchorWeight) {
                        anchorWeight = weight;
                        anchorFlood = tapTrack.r;
                        anchorPos = tapPos;
                        anchorFace = giStoredFace(tapSurface);
                    }
                }

                #ifdef GI_REUSE
                if (weight > reuseBest) {
                    reuseBest = weight;
                    reuseTap = tap;
                }
                #endif

                if (!(any(isnan(tapFar)) || any(isinf(tapFar)))) historyFar += tapFar * weight;
            }

            if (checkBase > 0.0) giSpreadHistory(historyBase, historyBlend, historySize, farSize, farRead, trackColumn, previousScale, previousView.xyz, previousNormal, historyTolerance, face, foliage, checkBase, farSpread, checkSum, checkCount);
        }

        bool reprojected = historyWeight > 0.0;

        if (reprojected) sampleKeep = giFootprintKeep(worldNormal, viewPos, foliage ? vec3(0.0, 0.0, 1.0) : mat3(gbufferModelView) * worldNormal, previousView.xyz, previousNormal, gbufferProjectionInverse[1].y / previousScale.y);

        #ifdef GI_REUSE
        vec4 reuseOwnPoint = vec4(0.0), reuseOwnState = vec4(0.0);

        if (reprojected) {
            ivec2 reuseAddress = min(reuseTap, farSize - 1) + farRead;
            reuseOwnPoint = imageLoad(gi_far_img, reuseAddress + ivec2(farSize.x, 0));
            reuseOwnState = imageLoad(gi_far_img, reuseAddress + ivec2(farSize.x * 2, 0));
        }
        bool stretched = reprojected && reuseOwnState.a < -0.5 && keepDraw >= sampleKeep;

        if (stretched) {
            reprojected = false;
            historyGi = vec4(0.0);
            historyFar = vec4(0.0);
            farSpread = vec4(0.0);
            checkSum = 0.0;
            checkCount = 0.0;
            wideHistory = false;
            sampleKeep = 1.0;
        }
        #endif

        if (reprojected) {
            history /= historyWeight;

            if (wideHistory) history.g = min(history.g, 32.0);

            // Geometric confidence limits how much history we trust; do not compound
            // the same uncertainty every frame while tracking a valid surface.
            history.g = min(history.g, mix(8.0,(foliage || canopy) ? 96.0 : 250.0, historyPlaneConfidence));
            historyGi /= historyWeight;

            // Linear interpolation of a subpixel-shifted history acts as a blur
            // every frame. Reconstruct the dominant axis with four extra taps,
            // only when all eight taps lie on the same mature surface.
            if (reconstructDetail && coreHistoryCount == 4 && !wideHistory && historyWeight > 0.99 && temporalChange < 0.08) {
                vec4 outside0 = vec4(0.0), outside1 = vec4(0.0);
                bool complete = true;

                for (int i = 0; i < 4; ++i) {
                    int major = i < 2 ? -1 : 2;
                    int minor = i & 1;
                    ivec2 tap = historyBase + (historyAxisX ? ivec2(major, minor) : ivec2(minor, major));

                    if (any(lessThan(tap, ivec2(0))) || any(greaterThanEqual(tap, historySize))) {
                        complete = false;

                        break;
                    }

                    vec4 tapSurface = texelFetch(colortex15, tap, 0);
                    vec2 tapCoord = giDepthCoord((vec2(tap) + 0.5) / vec2(historySize)) - giJitterUV(frameCounter - 1);
                    vec3 tapPos = vec3((tapCoord * 2.0 - 1.0) * previousScale * abs(tapSurface.r), -abs(tapSurface.r));

                    if (any(isnan(tapSurface)) || any(isinf(tapSurface)) || abs(tapSurface.g) < 32.0 || giStoredFace(tapSurface) != face || abs(dot(tapPos - previousView.xyz, previousNormal)) > historyTolerance * 0.5) {
                        complete = false;

                        break;
                    }

                    vec4 tapGi = texelFetch(colortex14, tap, 0);

                    if (any(isnan(tapGi)) || any(isinf(tapGi))) {
                        complete = false;

                        break;
                    }

                    vec4 value = vec4(tapGi.rgb, giSurfaceLuminance(tapSurface)) * (minor == 0 ? 1.0 - historyOther : historyOther);

                    if (i < 2) outside0 += value;
                    else outside1 += value;
                }

                if (complete) {
                    vec4 detail = giBoundedHistoryReconstruct(outside0, historyLine0, historyLine1, outside1, historyT, historyLow, historyHigh);
                    historyGi.rgb = detail.rgb;
                    history.b = detail.a;
                }
            }

            historyFar /= historyWeight;
            historyTrack = trackWeight > 0.0 ? historyTrack / trackWeight : vec4(0.0, 0.0, 0.0, -1.0);

            // A small change in footprint is not an edit. Limit history on large
            // magnification changes, while keeping the stricter reservoir bound.
            history.g = min(history.g, mix(8.0,(foliage || canopy) ? 96.0 : 250.0, smoothstep(0.25, 0.9, sampleKeep)));

            if (checkPhase == 2 && checkCount > 3.5 && (checkSum < giCheckBand * checkCount || checkSum * giCheckBand > checkCount)) {
                float ratio = clamp(checkSum / checkCount, 0.0, 2.0);

                // A stored endpoint is not an independent estimate of total irradiance.
                // Never multiply converged radiance or sky visibility by its noisy gain.
                // Strong loss still triggers quick recovery, including off-screen edits.
                if (ratio < 0.25) {
                    float blockShare = clamp(history.b / max(dot(historyGi.rgb, luminance), 0.000001), 0.0, 1.0);
                    historyGi.rgb *= 1.0 - blockShare * (1.0 - ratio);
                    history.b *= ratio;
                    #ifndef END
                    historyFar.rgb *= ratio;
                    #endif
                    historyCut = max(historyCut, 1.0 - ratio);
                    history.g = min(history.g, 8.0);
                } else if (temporalChange > 0.15) {
                    history.g = min(history.g, 16.0);
                }
            }

            float floodSeen = floodNow;
            float floodKept = historyTrack.r;
            bool floodMoved = false;

            if (anchorWeight > 0.0 && floodNow >= 0.0 && (cameraPosition != previousCameraPosition || gbufferModelView != gbufferPreviousModelView)) {
                vec3 anchorNormal = worldNormal;

                if (anchorFace != face) {
                    anchorNormal = vec3(0.0);
                    anchorNormal[anchorFace < 6 ? anchorFace >> 1 : 1] = anchorFace < 6 && (anchorFace & 1) == 1 ? -1.0 : 1.0;
                }

                float floodThere = giFloodfillNearby(voxelPos + (anchorPos - previousView.xyz) * mat3(gbufferPreviousModelView) + anchorNormal * 0.5);

                if (floodThere >= 0.0) {
                    floodSeen = floodThere;
                    floodKept = anchorFlood;
                    floodMoved = true;
                }
            }

            if (floodNow >= 0.0 && historyTrack.a >= 0.0) {
                if (floodKept > giFloodFloor && floodSeen < floodKept * giFloodBand) {
                    float blockScale = floodSeen / (floodKept * giFloodBand);
                    float historyLight = dot(historyGi.rgb, luminance);
                    float blockShare = historyLight > 0.000001 ? clamp(max(history.b, 0.0) / historyLight, 0.0, 1.0) : 0.0;
                    float lightScale = 1.0 - blockShare * (1.0 - blockScale);

                    historyGi.rgb *= lightScale;
                    history.b *= blockScale;
                    #ifndef END
                    historyFar.rgb *= blockScale;
                    #endif
                    historyCut = 1.0 - lightScale;
                    historyTrack.r = floodNow / giFloodBand;

                    if (history.g > 32.0) {
                        historyCut = max(historyCut, 1.0 - 32.0 / history.g);
                        history.g = 32.0;
                    }
                } else if (floodSeen > floodKept / giFloodBand + giFloodFloor) {
                    if (history.g > 32.0) {
                        historyCut = 1.0 - 32.0 / history.g;
                        history.g = 32.0;
                    }

                    historyTrack.r = floodNow * giFloodBand;
                } else if (floodMoved) {
                    historyTrack.r = floodNow * clamp(floodKept / max(floodSeen, 0.00000000001), giFloodBand, 1.0 / giFloodBand);
                }
            }
        } else {
            #ifdef GI_REUSE
            vec4 storedGi = vec4(0.0), storedSurface = vec4(0.0), storedTag = vec4(0.0);
            bool stored = false;

            if (!rawFrame && !edited && !foliage && !canopy && temporalChange < 0.08 && frameCounter > 1) {
                float pitch = length(viewPos) * gbufferProjectionInverse[1].y * 2.0 / float(textureSize(colortex14, 0).y);
                vec3 storeJitter = vec3(giRandom(), giRandom(), giRandom());

                for (int attempt = 0; attempt < 3 && !stored; attempt++) {
                    float storeCheck;
                    ivec2 storeTexel = giWorldHistoryAddress(worldPos, face, attempt < 2 ? pitch : pitch * (fract(-log2(pitch)) < 0.5 ? 2.0 : 0.5), farSize, fract(storeJitter + 0.5 * float(attempt)), storeCheck);
                    storedTag = imageLoad(gi_far_img, storeTexel + ivec2(2, 0));

                    // No restoration across a frame reset or after a long absence.
                    if (storedTag.x == storeCheck && storedTag.z > 0.0 && float(frameCounter) > storedTag.z && float(frameCounter) - storedTag.z <= 600.0 && storedTag.w >= 32.0) {
                        storedGi = imageLoad(gi_far_img, storeTexel);
                        storedSurface = imageLoad(gi_far_img, storeTexel + ivec2(1, 0));
                        stored = storedSurface.x == storeCheck && giWorldHistoryFinite(storedGi) && giWorldHistoryFinite(storedSurface) && giWorldHistoryFinite(storedTag) &&
                            storedTag.y == giWorldHistoryChecksum(storedGi, storedSurface, storedTag.z, storedTag.w) &&
                            (!inVolume || (giEditConfidenceBank(voxelPos, 1 + (frameCounter & 1)) < 0.10 && storedTag.z >= editState.g)) &&
                            (floodNow < 0.0 ? storedSurface.a < 0.0 : storedSurface.a >= 0.0 && floodNow >= storedSurface.a * giFloodBand - giFloodFloor && floodNow <= storedSurface.a / giFloodBand + giFloodFloor);
                    }
                }
            }

            int seeds = 0;
            #else
            int seeds = rawFrame ? 0 : (clamp(previousCoord, 0.0, 1.0) == previousCoord ? 1 : 2);
            #endif

            for (int i = 0; i < seeds; i++) {
                vec3 seedDirection, seedLampDirection;
                vec2 seedWeights = giLampedDirections(origin, worldShadingNormal, seedDirection, seedLampDirection);

                giPassLight = vec3(0.0);
                giHitBlockLuminance = 0.0;

                vec4 seedRadiance = giSceneRadiance(viewPos, worldNormal, origin, seedDirection, giFade) * (seedWeights.x / float(seeds));

                #ifndef END
                if (seedWeights.x == 1.0 && giHitBlockLuminance + dot(giPassLight, luminance) > 0.0) {
                    historyFar.rgb += seedRadiance.rgb / 31.0;
                    seedRadiance.rgb = vec3(0.0);
                }
                #endif

                historyGi += seedRadiance;

                if (seedWeights.y > 0.0) historyGi += giSceneRadiance(viewPos, worldNormal, origin, seedLampDirection, giFade) * (seedWeights.y / float(seeds));
            }

            if (any(isnan(historyGi)) || any(isinf(historyGi))) historyGi = vec4(0.0, 0.0, 0.0, 1.0);

            history = vec4(0.0, 4.0, 0.0, 1.0 / 32.25);

            historyTrack = vec4(floodNow, 0.0, 0.0, floodNow >= 0.0 ? 1.0 : -1.0);

            #ifdef GI_REUSE
            if (stored) {
                historyGi = storedGi;

                // A cache bin is a spatial prior, not an exact pixel or reservoir.
                // Never freeze it while validating a reused endpoint. Fresh paths
                // immediately correct stale shadows and sub-bin illumination changes.
                history = vec4(0.0, min(storedTag.w, 64.0), storedSurface.g, storedSurface.b);
                warm = 2;

                if (storedSurface.a >= 0.0 && floodNow >= 0.0) historyTrack.r = storedSurface.a;
            } else {
                history.g = 0.0;

                #if GI_RESOLUTION > 1
                vec2 seenCoord = previousClip.xy / max(previousClip.w, 0.00001) * 0.5 + 0.5 + giJitterUV(frameCounter - 1);
                vec4 seenLight;
                float seenCount;

                if (!stretched && !rawFrame && !edited && (!inVolume || giEditConfidenceBank(voxelPos, 1 + (frameCounter & 1)) < 0.10) && previousClip.w > 0.0 && clamp(seenCoord, 0.0, 1.0) == seenCoord && giSeenFetch(seenCoord, previousView.xyz, previousNormal, face, seenLight, seenCount) && seenCount >= 1.0) {
                    historyGi = seenLight;
                    history.g = min(seenCount, 32.0);
                    history.b = dot(seenLight.rgb, luminance);
                    warm = 0;
                }
                #endif
            }
            #endif
            historyTrack.g = 0.5 * (dot(historyGi.rgb, luminance) * GI_STRENGTH + historyGi.a * skyLuminance);
            giPassLight = vec3(0.0);
            giHitBlockLuminance = 0.0;
        }

        ivec2 guideSize = imageSize(gi_guide_img) / ivec2(1, 2);
        ivec2 guideWrite = ivec2(0,(frameCounter & 1) * guideSize.y);
        ivec2 guideRead = ivec2(0, guideSize.y) - guideWrite;
        ivec2 guidePixel = min(ivec2(fragCoord.xy), guideSize - 1);
        ivec3 cellShift = ivec3(floor(previousCameraPosition) - floor(cameraPosition));
        ivec2 guidePrevious = clamp(acceptedTap, ivec2(0), guideSize - 1);
        uvec4 guide = reprojected ? imageLoad(gi_guide_img, guidePrevious + guideRead) : uvec4(0u);
        float accumulationLength = clamp(0.75 / max(frameTime, 0.001), 31.0, 250.0) * (GI_ACCUMULATION / 0.75);

        if (!reprojected && inVolume) {
            uvec3 seeded = giLampSeed(origin, worldShadingNormal);

            for (int i = 0; i < 3; i++) {
                guide[i] = giGuidePack(giGuideCell(seeded[i]) - cellShift, giGuideWeight(seeded[i]), 0.5);

                if (guide[i] != 0u) guide.a |= 1u << uint(i);
            }
        }

        if (reprojected) {
            uint emitterSlots = guide.a & 7u;
            float slotTotal = 0.0;
            float vanished = 0.0;
            vec4 slotLight0 = (emitterSlots & 1u) != 0u ? giLampLight(giGuideCell(guide.x) + cellShift) : vec4(0.0);
            vec4 slotLight1 = (emitterSlots & 2u) != 0u ? giLampLight(giGuideCell(guide.y) + cellShift) : vec4(0.0);
            vec4 slotLight2 = (emitterSlots & 4u) != 0u ? giLampLight(giGuideCell(guide.z) + cellShift) : vec4(0.0);

            for (int i = 0; i < 3; i++) {
                float slotWeight = giGuideWeight(guide[i]);

                slotTotal += slotWeight;

                if (((emitterSlots >> uint(i)) & 1u) != 0u && !giCellEmits(giGuideCell(guide[i]) + cellShift, i == 0 ? slotLight0 : (i == 1 ? slotLight1 : slotLight2))) vanished += slotWeight;
            }

            if (vanished > 0.25 * slotTotal) {
                float blockScale = 1.0 - vanished / slotTotal;
                float historyLight = dot(historyGi.rgb, luminance);
                float blockShare = historyLight > 0.000001 ? clamp(max(history.b, 0.0) / historyLight, 0.0, 1.0) : 0.0;

                historyGi.rgb *= 1.0 - blockShare * (1.0 - blockScale);
                history.b *= blockScale;
                #ifndef END
                historyFar.rgb *= blockScale;
                #endif

                if (history.g > 16.0) {
                    historyCut = max(historyCut, 1.0 - 16.0 / history.g);
                    history.g = 16.0;
                }
            }
        }

        if (temporalChange < 0.08) temporalChange = 0.0;

        // Invalidate dependent histories once, then allow real samples to accumulate.
        if (temporalChange > 0.0) {
            historyCut = max(historyCut, temporalChange);
            float oldAge = max(history.g, 0.0);
            float alpha = mix(1.0 / (oldAge + 1.0), 1.0, temporalChange);
            history.g = min(oldAge, max(1.0 / alpha - 1.0, 0.0));
            #ifdef END
            // Geometry edits invalidate transport; brightness changes do not.
            if (edited) historyFar = vec4(0.0);
            else historyFar.a *= 1.0 - temporalChange;
            #else
            historyFar *= 1.0 - temporalChange;
            farSpread *= 1.0 - temporalChange;
            historyFar.a = min(historyFar.a, history.g * 2.0);
            #endif

            if (temporalChange > 0.35 && inVolume) {
                uvec3 seeded = giLampSeed(origin, worldShadingNormal);
                guide = uvec4(0u);

                for (int i = 0; i < 3; i++) {
                    guide[i] = giGuidePack(giGuideCell(seeded[i]) - cellShift, giGuideWeight(seeded[i]), 0.5);

                    if (guide[i] != 0u) guide.a |= 1u << uint(i);
                }
            }
        }

        // Retain a short recovery window after a detected lighting change.
        float reactiveHistory = temporalChange;

        if (reprojected && historyTrack.a >= 1.0) reactiveHistory = max(reactiveHistory, clamp(historyTrack.a - 1.0, 0.0, 1.0) * 0.90);

        #ifdef GI_REUSE
        float historyCap = rawFrame ? 1.0 : 250.0;
        #else
        float historyCap = max(accumulationLength, 1.0);
        #endif

        #ifdef GI_REUSE
        ivec2 reusePixel = min(ivec2(fragCoord.xy), farSize - 1) + farWrite;
        vec4 ownPoint = vec4(0.0);
        vec4 ownState = vec4(0.0);
        vec3 ownDirection = vec3(0.0);
        float ownShare = 0.0;
        // A fresh candidate can add one to the retained count below.
        float reuseCap = clamp(accumulationLength * 0.5, 8.0, 40.0) - 1.0;

        if (reprojected) {
            ownPoint = reuseOwnPoint;
            ownState = reuseOwnState;

            if (any(isnan(ownPoint)) || any(isinf(ownPoint)) || any(isnan(ownState)) || any(isinf(ownState))) {
                ownPoint = vec4(0.0);
                ownState = vec4(0.0);
            }

            if (ownPoint.a < 6.5) ownPoint.xyz += vec3(cellShift);

            warm = ownState.a < -1.5 ? 2 : (ownState.a < -0.5 ? 1 : 0);

            if (temporalChange > 0.15 && (historyTrack.a < 1.15 || temporalChange > clamp(historyTrack.a - 1.0, 0.0, 1.0) + 0.15 || warm == 2)) {
                ownPoint = vec4(0.0);
                ownState = vec4(0.0);
                warm = 1;
            }

            if (warm != 0 && ownState.b >= reuseCap) {
                vec4 shownTap = imageLoad(gi_far_img, min(reuseTap, farSize - 1) + farSize * ivec2(3, 2));

                if (warm == 1 && GI_FILTER > 0.0 && !any(isnan(shownTap)) && !any(isinf(shownTap))) {
                    float warmLight = dot(historyGi.rgb, luminance);

                    historyGi = shownTap;
                    history.b = warmLight > 0.000001 ? clamp(max(history.b, 0.0) / warmLight, 0.0, 1.0) * dot(historyGi.rgb, luminance) : 0.0;
                }

                if (warm == 1 && GI_FILTER > 0.0) history.g = accumulationLength;

                warm = 0;
            }

            float restoreStage = GI_RAY_RATE == 1 && warm == 2 && ownState.b > 0.5 && ownState.b < 2.5 ? (ownState.b < 1.5 ? 7.0 : 10.0) : -8.0;

            if (restoreStage > 0.0) {
                float restoreSum = 0.0;
                float restoreCount = 0.0;

                for (int i = 0; i < 16; i++) {
                    ivec2 tap = clamp(reuseTap + ivec2(round(giSpiralDirection(i) * (sqrt((float(i) + 0.5) / 16.0) * (restoreStage < 8.0 ? 24.0 : 8.0)))), ivec2(0), farSize - 1);
                    float tapCheck = imageLoad(gi_far_img, tap + farRead + trackColumn).b - restoreStage;

                    if (tapCheck >= 0.0 && tapCheck <= 1.0) {
                        restoreSum += tapCheck;
                        restoreCount += 1.0;
                    }
                }

                if (restoreStage < 8.0) {
                    restoreValue = restoreCount > 3.5 ? 10.0 + restoreSum / restoreCount : 0.0;
                } else if (restoreSum < giCheckBand * restoreCount) {
                    warm = 1;
                    history = vec4(0.0, 0.0, 0.0, 1.0 / 32.25);
                    historyGi = vec4(0.0);
                    historyFar = vec4(0.0);
                }
            }

            ownState.b = min(ownState.b, reuseCap);
            ownState.b = max(ownState.b * (1.0 - historyCut) * sampleKeep, min(ownState.b, 1.0));
            ownDirection = ownState.b > 0.0 ? giReuseDirection(ownPoint, origin) : worldShadingNormal;
            ownShare = ownState.b > 0.0 ? giCosinePdf(worldShadingNormal, ownDirection) : 0.0;
        } else if (restoreLight > 0.0) {
            ownPoint = restorePoint;
            ownState = vec4(restoreLight, 1.0, 1.0, -2.0);
            ownDirection = giReuseDirection(ownPoint, origin);
            ownShare = giCosinePdf(worldShadingNormal, ownDirection);
        }

        float ownGain = 1.0 + 2.5 * fract(-ownState.a);
        float reuseGain = 1.0;
        #endif

        #if GI_RAY_RATE > 1 || defined GI_ADAPTIVE_RAYS
        ivec2 rayTile = ivec2(fragCoord.xy) >> 3;
        #if GI_RAY_RATE == 1
        bool stableRate = !rawFrame && !foliage && !canopy && localFactor < 0.25 &&
            !wideHistory && historyCut < 0.01 && sampleKeep > 0.99 && history.g > max(accumulationLength, 64.0) &&
            checkPhase > 2;
        bool stationary = max(abs(motionPixels.x), abs(motionPixels.y)) < 0.05 &&
            cameraPosition == previousCameraPosition && gbufferModelView == gbufferPreviousModelView;
        stableRate = stableRate && stationary;
        #ifdef GI_REUSE
        stableRate = stableRate && warm == 0;
        #endif
        // Balance parity over reuse phases; group coherent work when enabled.
        #ifdef GI_COHERENT_RAYS
        bool rayTurn = !stableRate || ((rayTile.x + rayTile.y + (frameCounter >> 1)) & 1) == 0;
        #else
        bool rayTurn = !stableRate || ((int(fragCoord.x) + int(fragCoord.y) + (frameCounter >> 1)) & 1) == 0;
        #endif
        #else

        #if GI_RAY_RATE == 2
        bool rayTurn = ((rayTile.x + rayTile.y + frameCounter) & 1) == 0;
        #else
        bool rayTurn = (rayTile.x & 1) + (rayTile.y & 1) * 2 == (frameCounter & 3);
        #endif

        #endif
        if (!rawFrame && reprojected && !rayTurn && reactiveHistory < 0.05 && history.g > accumulationLength * 0.5) {
            uvec4 keptGuide = uvec4(0u, 0u, 0u, guide.a & ~7u);
            vec4 keptLight0 = inVolume && guide.x != 0u ? giLampLight(giGuideCell(guide.x) + cellShift) : vec4(0.0);
            vec4 keptLight1 = inVolume && guide.y != 0u ? giLampLight(giGuideCell(guide.y) + cellShift) : vec4(0.0);
            vec4 keptLight2 = inVolume && guide.z != 0u ? giLampLight(giGuideCell(guide.z) + cellShift) : vec4(0.0);

            for (int i = 0; i < 3; i++) {
                keptGuide[i] = giGuidePack(giGuideCell(guide[i]) + cellShift, giGuideWeight(guide[i]), 0.5);

                if (inVolume && keptGuide[i] != 0u && giCellEmits(giGuideCell(keptGuide[i]), i == 0 ? keptLight0 : (i == 1 ? keptLight1 : keptLight2))) keptGuide.a |= 1u << uint(i);
            }

            imageStore(gi_guide_img, guidePixel + guideWrite, inVolume ? keptGuide : uvec4(0u));
            #ifdef END
            imageStore(gi_far_img, giFlashHistoryAddress(ivec2(fragCoord.xy), farSize, frameCounter), giFlashAccumulate(historyFar, vec3(0.0), 0.0, accumulationLength));
            #else
            imageStore(gi_far_img, min(ivec2(fragCoord.xy), farSize - 1) + farWrite, vec4(historyFar.rgb, min(historyFar.a, accumulationLength * 2.0)));
            #endif
            imageStore(gi_far_img, min(ivec2(fragCoord.xy), farSize - 1) + farWrite + trackColumn, historyTrack.a >= 0.0 ? vec4(historyTrack.r, historyTrack.g, historyTrack.b, 1.0 + reactiveHistory) : vec4(floodNow, 0.0, 0.0, floodNow >= 0.0 ? 1.0 : -1.0));

            #ifdef GI_REUSE
            imageStore(gi_far_img, reusePixel + ivec2(farSize.x, 0), ownPoint);
            imageStore(gi_far_img, reusePixel + ivec2(farSize.x * 2, 0), ownState);
            #endif

            #ifdef GI_REUSE
            giVarianceWrite(variancePixel, frameCounter, giVarianceLimit(giVarianceRead(acceptedTap, frameCounter - 1), history.g, dot(historyGi.rgb, luminance)));
            #endif
            giGatherStore(pixel, historyGi, vec4(-viewPos.z, min(history.g, historyCap), giPackSurfaceLuminance(max(history.b, 0.0), cachedNormal), clamp(history.a, 1.0 / 32.25, 4.0)) * (1.0 - 2.0 * vec4(face & 1,(face >> 1) & 1, 0, face >> 2)));

            return;
        }
        #endif

        #ifndef END
        if (checkBase <= 0.0 && !rawFrame && !edited && previousClip.w > 0.0 && clamp(previousCoord, 0.0, 1.0) == previousCoord) {
            #ifdef GI_REUSE
            if (warm != 1)
            #endif
            {
                giSpreadHistory(historyBase, historyBlend, historySize, farSize, farRead, trackColumn, previousScale, previousView.xyz, previousNormal, historyTolerance, face, foliage, checkBase, farSpread, checkSum, checkCount);
                farSpread *= 1.0 - temporalChange;
            }
        }

        #endif

        #ifdef GI_REUSE
        vec4 reusePoint = ownPoint;
        vec3 reuseDirection = ownDirection;
        float reuseRadiance = ownState.r;
        float ownWeight = ownState.r * ownShare * ownState.g * ownState.b;
        float reuseSum = 0.0;
        float reuseCount = 0.0;

        fresh = warm == 1;

        bool reuseParity = (((int(fragCoord.x) >> 3) + (int(fragCoord.y) >> 3) + (frameCounter >> (GI_RAY_RATE / 2))) & 1) == 1;
        bool reuseTurn = !foliage && reprojected && reuseParity && warm == 0 && reactiveHistory < 0.05;
        bool darkTurn = false;
        bool checkTurn = checkPhase == 0 && !foliage && reprojected && warm == 0 && inVolume && ownState.r > 0.0 && ownState.b > 0.0 && (ownPoint.a < 5.5 || ownPoint.a > 6.5) && cameraPosition == previousCameraPosition && gbufferModelView == gbufferPreviousModelView;

        restoreTurn = !reprojected && warm == 2 && restoreLight > 0.0 && inVolume;

        if (checkTurn || restoreTurn) reuseTurn = true;

        if (restoreTurn) checkTurn = true;

        if (localIndependent || farRay) {
            reuseTurn = false;
            checkTurn = false;
            restoreTurn = false;
        }

        if (reuseTurn) {
            vec4 tapPoints[giReuseTaps + 1];
            vec4 tapStates[giReuseTaps + 1];
            vec3 tapReceivers[giReuseTaps + 1];
            vec3 tapNormals[giReuseTaps + 1];
            bool tapValid[giReuseTaps + 1];
            float reusePixelSize = -viewPos.z * gbufferProjectionInverse[1].y * 2.0 / float(historySize.y);
            float reuseReach = clamp(giReuseSpread / (clamp(history.a, 1.0 / 32.25, 4.0) * reusePixelSize), 1.5, giReuseRadius);

            tapPoints[0] = ownPoint;
            tapStates[0] = ownState;
            tapStates[0].b *= giReuseOwn;
            tapReceivers[0] = origin;
            tapNormals[0] = worldShadingNormal;
            tapValid[0] = true;

            float tapGain = 0.0;
            float gainTaps = 0.0;

            for (int i = 1; i <= giReuseTaps; i++) {
                tapValid[i] = false;

                if (checkTurn) continue;
                float angle = giRandom() * 6.28318530718;
                float reach = sqrt(giRandom()) * reuseReach;
                ivec2 tap = clamp(historyBase + ivec2(round(historyBlend + vec2(cos(angle), sin(angle)) * reach)), ivec2(0), historySize - 1);
                vec4 tapSurface = texelFetch(colortex15, tap, 0);
                vec4 tapPoint = imageLoad(gi_far_img, min(tap, farSize - 1) + farRead + ivec2(farSize.x, 0));
                vec4 tapState = imageLoad(gi_far_img, min(tap, farSize - 1) + farRead + ivec2(farSize.x * 2, 0));
                vec2 tapCoord = giDepthCoord((vec2(tap) + 0.5) / vec2(historySize)) - giJitterUV(frameCounter - 1);
                vec3 tapPos = vec3((tapCoord * 2.0 - 1.0) * previousScale * abs(tapSurface.r), -abs(tapSurface.r));

                if (tap == reuseTap || giStoredFace(tapSurface) != face || (foliage ? distance(tapPos, previousView.xyz) : abs(dot(tapPos - previousView.xyz, previousNormal))) >= historyTolerance || any(isnan(tapSurface))) continue;

                if (any(isnan(tapPoint)) || any(isinf(tapPoint)) || any(isnan(tapState)) || any(isinf(tapState)) || tapState.b <= 0.0) continue;

                if (tapPoint.a < 6.5) tapPoint.xyz += vec3(cellShift);

                tapPoints[i] = tapPoint;
                tapStates[i] = tapState;
                tapReceivers[i] = worldToVoxel(transpose(mat3(gbufferPreviousModelView)) * (tapPos - gbufferPreviousModelView[3].xyz) + (previousCameraPosition - cameraPosition)) + worldNormal * 0.05;
                tapNormals[i] = giReceiverShadingNormal(tapReceivers[i], worldNormal);
                tapValid[i] = true;
                tapGain += 1.0 + 2.5 * fract(-tapState.a);
                gainTaps += 1.0;
            }

            if (gainTaps > 0.0) {
                reuseGain = tapGain / gainTaps;
                ownGain = mix(ownGain, reuseGain, 0.125);
            }

            for (int i = 0; i <= giReuseTaps; i++) {
                if (!tapValid[i]) continue;
                float densitySum = 0.0;
                float ownDensity = 0.0;
                float tapDensity = 0.0;

                for (int j = 0; j <= giReuseTaps; j++) {
                    if (!tapValid[j]) continue;
                    float density = giReuseDensity(tapPoints[i], tapReceivers[j], tapNormals[j]);

                    densitySum += tapStates[j].b * density;

                    if (j == 0) ownDensity = density;

                    if (j == i) tapDensity = density;
                }

                float tapWeight = densitySum > 0.0 ? tapStates[i].r * tapStates[i].g * giCosinePdf(tapNormals[i], giReuseDirection(tapPoints[i], tapReceivers[i])) * tapStates[i].b * min(ownDensity, tapDensity * giReuseStretch) / densitySum : 0.0;

                reuseSum += tapWeight;
                reuseCount += tapStates[i].b;

                if (tapWeight > 0.0 && giRandom() * reuseSum < tapWeight) {
                    reusePoint = tapPoints[i];
                    reuseDirection = giReuseDirection(tapPoints[i], origin);
                    reuseRadiance = tapStates[i].r;
                }
            }

            if (!(reuseSum > 0.0) || !(reuseRadiance > 0.0)) {
                reuseTurn = false;
                checkTurn = false;
                restoreTurn = false;
                darkTurn = false; // Failed reuse must fall back to the independently traced sample.
            }
        }
        #endif

        float offsetX = giRandom();

        float offsetY = giRandom();
        ivec2 neighbourPixel = clamp(guidePixel + ivec2((vec2(offsetX, offsetY) - 0.5) * (history.g > 24.0 ? 24.0 : 96.0)), ivec2(0), guideSize - 1);
        uvec4 neighbour = rawFrame || edited ? uvec4(0u) : imageLoad(gi_guide_img, neighbourPixel + guideRead);

        #ifndef END
        if (!rawFrame && !edited && !reprojected && !fresh && temporalChange < 0.15) {
            vec4 nearFar = imageLoad(gi_far_img, min(neighbourPixel, farSize - 1) + farRead);

            if (nearFar.a > 8.0 && !any(isnan(nearFar))) historyFar.rgb += historyGi.rgb * clamp(dot(nearFar.rgb, luminance) / max(dot(texelFetch(colortex14, min(neighbourPixel, textureSize(colortex14, 0) - 1), 0).rgb, luminance), 0.000001), 0.0, 0.5);
        }

        #endif
        float guideLuminance = uintBitsToFloat(guide.a);
        #ifdef GI_REUSE
        float slotScale = reuseTurn ? 1.0 : 0.98;
        #else
        const float slotScale = 0.98;
        #endif
        ivec3 slotCell0 = giGuideCell(guide.x) + cellShift;
        ivec3 slotCell1 = giGuideCell(guide.y) + cellShift;
        ivec3 slotCell2 = giGuideCell(guide.z) + cellShift;
        float slotWeight0 = giGuideWeight(guide.x) * slotScale;
        float slotWeight1 = giGuideWeight(guide.y) * slotScale;
        float slotWeight2 = giGuideWeight(guide.z) * slotScale;
        int weakest = 0;
        float weakestWeight = slotWeight0;
        uint strongestCode = neighbour.x;

        if (isnan(guideLuminance) || isinf(guideLuminance)) guideLuminance = 0.0;

        if (slotWeight1 < weakestWeight) {
            weakest = 1;
            weakestWeight = slotWeight1;
        }

        if (slotWeight2 < weakestWeight) {
            weakest = 2;
            weakestWeight = slotWeight2;
        }

        if (giGuideWeight(neighbour.y) > giGuideWeight(strongestCode)) strongestCode = neighbour.y;

        if (giGuideWeight(neighbour.z) > giGuideWeight(strongestCode)) strongestCode = neighbour.z;

        ivec3 strongestCell = giGuideCell(strongestCode) + cellShift;

        if (temporalChange < 0.15 && giGuideWeight(strongestCode) > weakestWeight * 2.0 && strongestCell != slotCell0 && strongestCell != slotCell1 && strongestCell != slotCell2) {
            float strongestWeight = giGuideWeight(strongestCode) * 0.25;

            if (weakest == 0) {
                slotCell0 = strongestCell;
                slotWeight0 = strongestWeight;
            } else if (weakest == 1) {
                slotCell1 = strongestCell;
                slotWeight1 = strongestWeight;
            } else {
                slotCell2 = strongestCell;
                slotWeight2 = strongestWeight;
            }
        }

        vec3 boxLow0 = vec3(0.0), boxLow1 = vec3(0.0), boxLow2 = vec3(0.0);
        vec3 boxHigh0 = vec3(0.0), boxHigh1 = vec3(0.0), boxHigh2 = vec3(0.0);
        float boxTotal0 = 0.0, boxTotal1 = 0.0, boxTotal2 = 0.0;
        float boxWeight0 = 0.0, boxWeight1 = 0.0, boxWeight2 = 0.0;
        float lampTarget0 = 0.0, lampTarget1 = 0.0, lampTarget2 = 0.0;
        float boxTotal = 0.0;
        float guideProbability = 0.0;

        float lampSum = 0.0;
        float lampTarget = 0.0;
        float lampBoxTotal = 0.0;
        float lampChance = 0.0;
        ivec3 lampCell = ivec3(-1);
        vec3 lampLow = vec3(0.0);
        vec3 lampHigh = vec3(0.0);
        bool exactSparse = false;
        uint exactCells[8];
        float exactWeights[8];
        int exactCount = 0;
        int exactGuides = 0;
        float exactSum = 0.0;

        #ifdef GI_REUSE
        bool lampSearch = inVolume && !reuseTurn && !farRay;
        #else
        bool lampSearch = inVolume && !farRay;
        #endif

        for (int i = 0; i < 3; i++) {
            ivec3 slotCell = i == 0 ? slotCell0 : (i == 1 ? slotCell1 : slotCell2);
            float slotWeight = i == 0 ? slotWeight0 : (i == 1 ? slotWeight1 : slotWeight2);

            if (slotWeight <= 0.0) continue;

            vec3 slotLow, slotHigh;
            uint boxWord;
            vec4 slotLight = lampSearch ? giLampLight(slotCell) : vec4(0.0);
            float slotTotal = giGuideBox(slotCell, origin, worldShadingNormal, slotLow, slotHigh, boxWord);
            float slotTarget = lampSearch && slotWeight > 0.0 ? giLampTarget(slotCell, origin, slotTotal, boxWord, slotLight) * mix(4.0, 1.0, localFactor) : 0.0;
            float slotBoxWeight = slotWeight > 0.0 && slotTotal > 0.0 && slotTarget <= 0.0 ? slotWeight : 0.0;

            boxTotal += slotBoxWeight;
            lampSum += slotTarget;

            if (i == 0) {
                boxLow0 = slotLow;
                boxHigh0 = slotHigh;
                boxTotal0 = slotTotal;
                boxWeight0 = slotBoxWeight;
                lampTarget0 = slotTarget;
            } else if (i == 1) {
                boxLow1 = slotLow;
                boxHigh1 = slotHigh;
                boxTotal1 = slotTotal;
                boxWeight1 = slotBoxWeight;
                lampTarget1 = slotTarget;
            } else {
                boxLow2 = slotLow;
                boxHigh2 = slotHigh;
                boxTotal2 = slotTotal;
                boxWeight2 = slotBoxWeight;
                lampTarget2 = slotTarget;
            }

            if (slotTarget > 0.0 && giRandom() * lampSum <= slotTarget) {
                lampCell = slotCell;
                lampLow = slotLow;
                lampHigh = slotHigh;
                lampBoxTotal = slotTotal;
                lampTarget = slotTarget;
            }
        }

        if (lampSearch && giLampsNear(origin)) {
            ivec3 gridCell = ivec3(origin) >> 4;
            ivec3 gridSize = ivec3(voxelVolumeSize) >> 4;
            ivec3 drawnCell0 = ivec3(0), drawnCell1 = ivec3(0);
            vec2 drawnShare0 = vec2(0.0), drawnShare1 = vec2(0.0);
            float cellTotal = 0.0;
            int exactBudget = 8;
            int outerTurn = (frameCounter + int(fragCoord.x) + int(fragCoord.y) * 3) % 7;

            #ifdef GI_LAMP_MASK
            bool masked = giLampMaskAvailable(gridCell);
            uint inner = masked ? giLampInnerMask(gridCell) & 0x07ffffffu : 0x07ffffffu;
            #if defined GI_PHASE_LAMP_MASK && defined GI_REUSE
            uint outerAll = 0u;

            if (masked) for (int k = 1; k <= 4; ++k) outerAll |= texelFetch(lightGridSampler, giLampMaskAddress(gridCell, k), 0).r;
            bool exactKeep = masked && outerAll == 0u;
            #else
            const bool exactKeep = false;
            #endif
            #ifdef GI_PHASE_LAMP_MASK
            uint outerBits = masked ? giLampPhaseMask(gridCell, outerTurn) : 0x3ffffu;

            while (inner != 0u || outerBits != 0u) {
                int i;

                if (inner != 0u) {
                    i = findLSB(inner);
                    inner &= inner - 1u;
                }
                else {
                    i = 27 + findLSB(outerBits);
                    outerBits &= outerBits - 1u;
                }
            #else
            uvec4 outerMask = masked ? giLampOuterMask(gridCell) : uvec4(0xffffffffu);
            int nextOuter = 27;

            while (inner != 0u || nextOuter < 45) {
                int i;

                if (inner != 0u) {
                    i = findLSB(inner);
                    inner &= inner - 1u;
                }
                else {
                    i = nextOuter++;
                }
            #endif
            #else
            const bool exactKeep = false;

            for (int i = 0; i < 45; i++) {
            #endif
                int outer = outerTurn + (i - 27) * 7;
                #if defined GI_LAMP_MASK && !defined GI_PHASE_LAMP_MASK
                if (i >= 27 && (outer > 124 || !giLampMaskContains(outerMask, outer))) continue;
                #endif
                ivec3 offset = i < 27 ? ivec3(i % 3,(i / 3) % 3, i / 9) - 1 : ivec3(outer % 5,(outer / 5) % 5, outer / 25) - 2;

                if (i >= 27 && (outer > 124 || all(lessThanEqual(abs(offset), ivec3(1))))) continue;

                ivec3 cell = gridCell + offset;
                vec3 nearest = clamp(origin, vec3(cell) * 16.0, vec3(cell) * 16.0 + 16.0) - origin;

                if (any(lessThan(cell, ivec3(0))) || any(greaterThanEqual(cell, gridSize)) || dot(nearest, nearest) >= float(giTraceSteps * giTraceSteps)) continue;

                float cellCount = float(giLampCount(cell));
                float cellWeight = cellCount / (dot(nearest, nearest) + 36.0);
                float pickWeight = i < 27 ? cellWeight : cellWeight * 7.0;

                if (cellWeight <= 0.0) continue;

                // Enumerate small inner lists instead of two noisy proposals.
                // Guided lamps are already represented; remaining/outer lists
                // retain the original weighted stochastic proposal.
                if (localFactor > 0.0 && i < 27 && cellCount <= float(exactBudget)) {
                    exactBudget -= int(cellCount);
                    uint lampData = texelFetch(lightGridSampler, ivec3(cell.x * GI_LIGHT_STRIDE + 1, cell.yz), 0).r;

                    for (int j = 0; j < int(cellCount); ++j) {
                        uint data = lampData;
                        lampData = texelFetch(lightGridSampler, ivec3(cell.x * GI_LIGHT_STRIDE + 2 + j, cell.yz), 0).r;
                        ivec3 drawnCell = ivec3(giLampPosition(data));
                        int guided = -1;

                        if (lampTarget0 > 0.0 && drawnCell == slotCell0) {
                            guided = 0;
                            exactGuides |= 1;
                        }

                        if (lampTarget1 > 0.0 && drawnCell == slotCell1) {
                            guided = 1;
                            exactGuides |= 2;
                        }

                        if (lampTarget2 > 0.0 && drawnCell == slotCell2) {
                            guided = 2;
                            exactGuides |= 4;
                        }

                        vec3 drawnLow, drawnHigh;
                        uint drawnWord;
                        vec4 drawnLight = giLampLight(drawnCell);
                        float drawnTotal = giGuideBox(drawnCell, origin, worldShadingNormal, drawnLow, drawnHigh, drawnWord);
                        float drawnTarget = giLampTarget(drawnCell, origin, drawnTotal, drawnWord, drawnLight);

                        // Stable order, weighted by receiver cosine. A positive floor
                        // keeps support for partially visible/grazing emitter faces.
                        if (exactKeep && drawnTarget > 0.0) {
                            float targetWeight = drawnTarget * max(dot(worldShadingNormal, normalize(vec3(drawnCell) + 0.5 - origin)), 0.10);
                            exactCells[exactCount] = data & 0x3fffffffu;
                            exactWeights[exactCount] = targetWeight;
                            exactCount++;
                            exactSum += targetWeight;
                        }

                        if (guided >= 0) continue;
                        lampSum += drawnTarget;

                        if (drawnTarget > 0.0 && giRandom() * lampSum <= drawnTarget) {
                            lampCell = drawnCell;
                            lampLow = drawnLow;
                            lampHigh = drawnHigh;
                            lampBoxTotal = drawnTotal;
                            lampTarget = drawnTarget;
                        }
                    }

                    continue;
                }

                cellTotal += pickWeight;

                if (giRandom() * cellTotal <= pickWeight) {
                    drawnCell0 = cell;
                    drawnShare0 = vec2(cellWeight, cellCount);
                }

                if (giRandom() * cellTotal <= pickWeight) {
                    drawnCell1 = cell;
                    drawnShare1 = vec2(cellWeight, cellCount);
                }
            }

            #if defined GI_LAMP_MASK && defined GI_PHASE_LAMP_MASK && defined GI_REUSE
            // Use the complete, phase-independent distribution only when every
            // considered lamp was enumerated and no outer-phase lamp exists.
            if (masked && exactCount > 0 && cellTotal == 0.0 && exactSum > 0.0) {
                int required = 0;

                if (lampTarget0 > 0.0) required |= 1;

                if (lampTarget1 > 0.0) required |= 2;

                if (lampTarget2 > 0.0) required |= 4;
                exactSparse = (exactGuides & required) == required && outerAll == 0u;

                if (exactSparse) {
                    uint savedSeed = giSeed;
                    giSeed = sparseSeed + uint(frameCounter >> 5) * 2246822519u;
                    float sx = giRandom(), sy = giRandom(), sz = giRandom(), sw = giRandom();
                    vec4 sparsePoint = fract(vec4(sx, sy, sz, sw) + vec4(uvec4(frameCounter & 31) * uvec4(3679390609u, 3152041523u, 2700274805u, 2313257605u)) / 4294967296.0);
                    giSeed = savedSeed;
                    float pick = sparsePoint.w * exactSum;
                    int selected = exactCount - 1;

                    for (int j = 0; j < exactCount; ++j) {
                        if (pick < exactWeights[j]) {
                            selected = j;

                            break;
                        } pick -= exactWeights[j];
                    }

                    lampCell = ivec3(giLampPosition(exactCells[selected]));
                    lampTarget = exactWeights[selected];
                    lampSum = exactSum;
                    uint word;
                    lampBoxTotal = giGuideBox(lampCell, origin, worldShadingNormal, lampLow, lampHigh, word);
                    point = sparsePoint.xy;
                }
            }
            #endif
            for (int j = 0; j < giLampDraws && cellTotal > 0.0; j++) {
                ivec3 cell = j == 0 ? drawnCell0 : drawnCell1;
                vec2 drawnShare = j == 0 ? drawnShare0 : drawnShare1;
                int stored = int(min(drawnShare.y, 15.0));
                uint data = texelFetch(lightGridSampler, ivec3(cell.x * GI_LIGHT_STRIDE + 1 + min(int(giRandom() * float(stored)), stored - 1), cell.yz), 0).r;
                ivec3 drawnCell = ivec3(data & 1023u,(data >> 10u) & 1023u,(data >> 20u) & 1023u);

                if ((lampTarget0 > 0.0 && drawnCell == slotCell0) || (lampTarget1 > 0.0 && drawnCell == slotCell1) || (lampTarget2 > 0.0 && drawnCell == slotCell2)) continue;

                vec3 drawnLow, drawnHigh;
                uint drawnWord;
                vec4 drawnLight = giLampLight(drawnCell);
                float drawnTotal = giGuideBox(drawnCell, origin, worldShadingNormal, drawnLow, drawnHigh, drawnWord);
                float drawnTarget = giLampTarget(drawnCell, origin, drawnTotal, drawnWord, drawnLight);
                float drawnWeight = drawnTarget * cellTotal * drawnShare.y / (drawnShare.x * float(giLampDraws));

                lampSum += drawnWeight;

                if (drawnWeight > 0.0 && giRandom() * lampSum <= drawnWeight) {
                    lampCell = drawnCell;
                    lampLow = drawnLow;
                    lampHigh = drawnHigh;
                    lampBoxTotal = drawnTotal;
                    lampTarget = drawnTarget;
                }
            }
        }

        float historyRadiance = dot(historyGi.rgb, luminance) * GI_STRENGTH + historyGi.a * skyLuminance;

        if (inVolume && !farRay && boxTotal > 0.0) guideProbability = clamp(guideLuminance / max(historyRadiance, 0.000001), reprojected && history.g > 32.0 ? 0.015625 : 0.5, 0.5);

        if (lampSum > 0.0) {
            float lampMax = mix(0.5, 0.85, localFactor);
            lampChance = reprojected && history.g > 32.0 && historyTrack.a >= 0.0 ? clamp(historyTrack.g / max(historyRadiance, 0.000001), 0.2, lampMax) : mix(0.5, 0.75, localFactor);

            if (exactSparse) {
                // The MIS lamp technique's contribution is not the direct-light
                // fraction. Use the existing block radiance estimate instead.
                float blockShare = clamp(history.b * GI_STRENGTH / max(historyRadiance, 1e-6), 0.0, 1.0);
                lampChance = reprojected && history.g > 16.0 ? mix(0.30, 0.875, blockShare) : 0.75;
                lampChance = clamp(round(lampChance * 8.0) / 8.0, 0.25, 0.875);
            }
        }

        vec3 direction;
        float sampleWeight = 1.0;
        bool insideBox = false;
        bool lampTurn = false;
        #ifdef GI_REUSE
        if (reuseTurn) {
            // The old proposal was overwritten below. Preserve the random stream:
            // the guide test consumes one draw and a successful pick consumes two
            // (box choice and face choice). No discarded cosine/PDF calculation.
            if (guideProbability > 0.0 && giRandom() < guideProbability) {
                giRandom();
                giRandom();
            }

            direction = reuseDirection;
            sampleWeight = reuseSum / reuseRadiance * reuseGain;
            giLeafAimed = true;
            giLeafCell = giPointCell(reusePoint);
        } else
        #endif
        {
        direction = giCosineDirection(worldShadingNormal, point);
        float lampPickRandom = lampSum > 0.0 ? giRandom() : 0.0;

        if (exactSparse) {
            // Randomized cyclic permutation of the 8-frame technique sequence.
            uint phase = uint(fragCoord.x) * 1973u + uint(fragCoord.y) * 9277u + uint(frameCounter >> 3) * 26699u;
            phase ^= phase >> 16u;
            phase *= 0x7feb352du;
            phase ^= phase >> 15u;
            lampPickRandom = (float((uint(frameCounter) + (phase & 7u)) & 7u) + 0.5) / 8.0;
        }

        lampTurn = lampSum > 0.0 && lampPickRandom < lampChance;

        if (lampTurn) {
            float lampDensity = giGuideAim(origin, lampLow, lampHigh, lampBoxTotal, point, direction);

            float cosinePdf = giCosinePdf(worldShadingNormal, direction);
            sampleWeight = cosinePdf * lampSum / (lampDensity * lampTarget * lampChance);

            if (exactSparse && cosinePdf > 0.0) {
                float boxDensity = 0.0;

                if (guideProbability > 0.0) {
                    if (boxWeight0 > 0.0) boxDensity += boxWeight0 * giGuideDensity(origin, direction, boxLow0, boxHigh0, boxTotal0);

                    if (boxWeight1 > 0.0) boxDensity += boxWeight1 * giGuideDensity(origin, direction, boxLow1, boxHigh1, boxTotal1);

                    if (boxWeight2 > 0.0) boxDensity += boxWeight2 * giGuideDensity(origin, direction, boxLow2, boxHigh2, boxTotal2);
                }

                float otherPdf = guideProbability > 0.0 ? mix(cosinePdf, boxDensity / boxTotal, guideProbability) : cosinePdf;
                sampleWeight = cosinePdf / max(lampChance * (lampTarget / lampSum) * lampDensity + (1.0 - lampChance) * otherPdf, 1e-12);
            }
        } else if (guideProbability > 0.0) {
            int chosen = -1;
            float chosenDensity = 0.0;

            if (giRandom() < guideProbability) {
                float pick = giRandom() * boxTotal;
                vec3 chosenLow = vec3(0.0);
                vec3 chosenHigh = vec3(0.0);
                float chosenTotal = 0.0;

                for (int i = 0; i < 3; i++) {
                    float slotBoxWeight = i == 0 ? boxWeight0 : (i == 1 ? boxWeight1 : boxWeight2);

                    if (slotBoxWeight <= 0.0) continue;

                    chosen = i;
                    chosenLow = i == 0 ? boxLow0 : (i == 1 ? boxLow1 : boxLow2);
                    chosenHigh = i == 0 ? boxHigh0 : (i == 1 ? boxHigh1 : boxHigh2);
                    chosenTotal = i == 0 ? boxTotal0 : (i == 1 ? boxTotal1 : boxTotal2);

                    if (pick < slotBoxWeight) break;

                    pick -= slotBoxWeight;
                }

                chosenDensity = giGuideAim(origin, chosenLow, chosenHigh, chosenTotal, point, direction);
            }

            float facing = max(dot(worldShadingNormal, direction), 0.0);
            float cosinePdf = giCosinePdf(worldShadingNormal, direction);
            float boxDensity = 0.0;

            for (int i = 0; i < 3; i++) {
                float slotBoxWeight = i == 0 ? boxWeight0 : (i == 1 ? boxWeight1 : boxWeight2);

                if (slotBoxWeight > 0.0) boxDensity += slotBoxWeight * (i == chosen ? chosenDensity : giGuideDensity(origin, direction, i == 0 ? boxLow0 : (i == 1 ? boxLow1 : boxLow2), i == 0 ? boxHigh0 : (i == 1 ? boxHigh1 : boxHigh2), i == 0 ? boxTotal0 : (i == 1 ? boxTotal1 : boxTotal2)));
            }

            insideBox = boxDensity > 0.0;
            sampleWeight = cosinePdf > 0.0 ? cosinePdf / mix(cosinePdf, boxDensity / boxTotal, guideProbability) : 0.0;
        }

        if (!lampTurn) sampleWeight /= 1.0 - lampChance;
        }

        if (isnan(sampleWeight) || isinf(sampleWeight) || sampleWeight < 0.0 || (!foliage && dot(worldNormal, direction) <= 0.0)) sampleWeight = 0.0;
        ivec3 hitCell, hitFace = ivec3(0);
        float hitDistance;
        uint hitWord;
        giPassLight = vec3(0.0);
        giPassTint = vec3(1.0);
        giHitLamp = false;
        giHitBlockLuminance = 0.0;
        #ifdef END
        giHitFlashRadiance = vec3(0.0);
        #endif
        vec3 rayViewNormal = mat3(gbufferModelView) * worldNormal, rayViewDirection = mat3(gbufferModelView) * direction;
        vec4 screenHit = sampleWeight <= 0.0 || (foliage && giFade > 0.99) ? vec4(0.0, 0.0, 0.0, -1.0) : farRay ? giFarScreenTrace(viewPos, rayViewNormal, rayViewDirection) : giScreenTrace(viewPos, rayViewNormal, rayViewDirection);
        bool hit = screenHit.a >= 0.0;
        bool ownerLamp = false;

        if (hit) {
            gi = vec4(screenHit.rgb, 0.0);
            blockLuminance = giHitBlockLuminance;
            hitDistance = screenHit.a;
            inverseHitDistance = 1.0 / (hitDistance + 0.25);
        } else if (!farRay && sampleWeight > 0.0 && giTrace(origin, direction, ivec3(-1), hitCell, hitFace, hitDistance, hitWord)) {
            hit = true;
            vec3 hitPoint = origin + direction * hitDistance;
            vec3 hitRadiance = giHitRadiance(hitCell, hitFace, hitPoint, hitWord, mat3(gbufferModelViewInverse) * lightVec, GI_SUN_BOUNCE);
            gi = vec4(giVisibleEmission(hitPoint, hitFace, hitRadiance), 0.0);
            blockLuminance = giHitBlockLuminance;
            inverseHitDistance = 1.0 / (hitDistance + 0.25);

            if (lampTurn) {
                ownerLamp = giHitOwner == lampCell;
            } else if (lampSearch && giHitLamp) {
                vec3 ownerLow, ownerHigh;

                uint ownerWord;
                vec4 ownerLight = giLampLight(giHitOwner);
                float ownerTotal = giGuideBox(giHitOwner, origin, worldShadingNormal, ownerLow, ownerHigh, ownerWord);
                ownerLamp = giLampTarget(giHitOwner, origin, ownerTotal, ownerWord, ownerLight) > 0.0;
            }
        }

        giLeafAimed = false;
        #ifdef END
        vec3 flashSample = hit ? giHitFlashRadiance : vec3(0.0);
        #endif

        #if AO_TYPE == 3
        // The visibility proxy must not be driven by high-importance lamp or reused paths.
        bool contactEligible = sampleWeight > 0.0 && !lampTurn && !insideBox && !foliage;
        #ifdef GI_REUSE
        contactEligible = contactEligible && !reuseTurn;
        #endif
        float contactSample = hit && !giHitLamp ? 1.0 / (max(hitDistance, 0.0) + 0.25) : 1.0 / 32.25;
        #endif
        // The exact sparse distribution has a known conditional PDF. Combine
        // the two techniques for a path whose first hit belongs to an enumerated
        // emitter; cosine hits on other geometry remain valid. Lamp paths to the
        // wrong owner still contribute zero. This avoids dropping useful cosine
        // hits and preserves the previous estimator for stochastic/outer lists.
        if (exactSparse && !lampTurn && hit && screenHit.a < 0.0 && sampleWeight > 0.0) {
            uint ownerKey = uint(giHitOwner.x) | (uint(giHitOwner.y) << 10u) | (uint(giHitOwner.z) << 20u);

            for (int j = 0; j < exactCount; ++j) if (exactCells[j] == ownerKey) {
                vec3 lo, hi;
                uint word;
                float total = giGuideBox(giHitOwner, origin, worldShadingNormal, lo, hi, word);
                float cosPdf = giCosinePdf(worldShadingNormal, direction);

                if (total > 0.0 && cosPdf > 0.0) {
                    float pdf = giGuideDensity(origin, direction, lo, hi, total);
                    sampleWeight = 1.0 / max(1.0 / sampleWeight + lampChance * (exactWeights[j] / exactSum) * pdf / cosPdf, 1e-12);
                }

                break;
            }
        }

        if (lampSearch && (exactSparse ? (lampTurn && !ownerLamp) : lampTurn != ownerLamp)) {
            gi = vec4(0.0);
            blockLuminance = 0.0;
            inverseHitDistance = 0.0;
            giPassLight = vec3(0.0);
            #ifdef END
            flashSample = vec3(0.0);
            #endif
        }

        gi.rgb += giPassLight;
        blockLuminance += dot(giPassLight, luminance);

        if (any(isnan(gi)) || any(isinf(gi))) {
            gi = vec4(0.0, 0.0, 0.0, 1.0);
            blockLuminance = 0.0;
            #ifdef END
            flashSample = vec3(0.0);
            #endif
        }

        #ifdef GI_REUSE
        if (reuseTurn && (reusePoint.a > 6.5 ? hit : !hit || abs(hitDistance - distance(reusePoint.xyz, origin)) > (reusePoint.a > 5.5 ? 0.15 + 0.1 * hitDistance : 0.02 + 0.01 * hitDistance) || (reusePoint.a < 5.5 && (hitFace == ivec3(0) || giFace(vec3(hitFace)) != int(reusePoint.a + 0.5))))) {
            gi = vec4(0.0);
            blockLuminance = 0.0;
            #ifdef END
            flashSample = vec3(0.0);
            #endif
        }
        #endif

        float radiance = dot(gi.rgb, luminance) * GI_STRENGTH + gi.a * skyLuminance;
        float candidateWeight = min(radiance * radiance * sampleWeight, 256.0);
        ivec3 candidateCell = clamp(hit ? ivec3(floor(origin + direction * hitDistance - vec3(hitFace) * 0.01)) : ivec3(origin + direction * 32.0), ivec3(0), ivec3(voxelVolumeSize) - 1);

        if (dot(giPassLight, luminance) * GI_STRENGTH > radiance * 0.5) candidateCell = giPassCell;

        if (lampTurn) candidateCell = lampCell;

        #ifdef GI_REUSE
        if (!reuseTurn && warm == 0 && reprojected && !localIndependent && historyRadiance > 0.0) ownGain *= 1.0 + (min(radiance * sampleWeight / historyRadiance, 256.0) - 1.0) / 256.0;

        vec4 keptPoint = hit ? vec4(origin + direction * hitDistance, hitFace == ivec3(0) ? 6.0 : float(giFace(vec3(hitFace)))) : vec4(direction, 7.0);
        vec4 keptState = vec4(0.0);
        vec4 tracedPoint = keptPoint;
        float tracedShare = giCosinePdf(worldShadingNormal, direction);
        float checkValue = checkPhase == 1 && checkCount > 0.0 ? 4.0 + checkSum / checkCount : 0.0;

        if (checkTurn && screenHit.a < 0.0 && !(hit && giVoxelLeaves(hitWord)) && !(restoreTurn && hit && (ownPoint.a > 6.5 || hitDistance < distance(ownPoint.xyz, origin) - 0.02 - 0.01 * hitDistance))) checkValue = (restoreTurn ? 7.0 : 1.0) + clamp(radiance / ownState.r, 0.0, restoreTurn ? 1.0 : 2.0);

        if (restoreTurn) {
            candidateWeight = 0.0;
            keptPoint = vec4(0.0);
            keptState.b = 1.0;
        } else if (reuseTurn) {
            if (radiance > 2.0 * reuseRadiance) sampleWeight *= 2.0 * reuseRadiance / radiance;

            candidateWeight = 0.0;
            keptPoint = ownPoint;
            keptState = ownState;

            if (reusePoint == ownPoint) {
                if (radiance > 2.0 * ownState.r) keptState.g *= 2.0 * ownState.r / radiance;

                keptState.r = radiance;

                if (!(radiance > 0.0)) keptState.b = 0.0;
            }
        } else {
            float tracedWeight = radiance * sampleWeight;
            float mergedSum = tracedWeight + ownWeight;

            keptState.b = reprojected ? ownState.b + 1.0 : 1.0;

            if (tracedWeight > 0.0 && giRandom() * mergedSum < tracedWeight) {
                if (tracedShare > 0.0) keptState.rg = vec2(radiance, mergedSum / (keptState.b * radiance * tracedShare));
            } else {
                keptPoint = ownPoint;

                if (ownState.r * ownShare > 0.0) keptState.rg = vec2(ownState.r, mergedSum / (keptState.b * ownState.r * ownShare));
            }
        }

        // Far from sparse local lights, retain 25% independent display weight.
        // Smoothly approach all-independent tracing near sparse lamps. Expected
        // weight across the two scheduled turns is always two; no extra PT rays.
        float matureWeight = reuseParity ? (localIndependent ? 1.0 : 1.5) : mix(0.5, 1.0, localFactor);
        float blendStep = foliage || reactiveHistory > 0.05 ? 1.0 : (warm == 1 ? 1.0 : (warm == 2 ? 0.0 : matureWeight));
        float traceStep = reuseTurn ? 0.0 : (foliage || reactiveHistory > 0.05 || warm != 0 ? 1.0 : 2.0 / (1.0 + localFactor));

        keptState.a = -float(warm) - 0.4 * (clamp(ownGain, 1.0, 2.0) - 1.0);

        if (any(isnan(keptPoint)) || any(isinf(keptPoint)) || any(isnan(keptState)) || any(isinf(keptState))) {
            keptPoint = vec4(0.0);
            keptState = vec4(0.0);
        }

        imageStore(gi_far_img, reusePixel + ivec2(farSize.x, 0), keptPoint);
        imageStore(gi_far_img, reusePixel + ivec2(farSize.x * 2, 0), keptState);

        if (darkTurn) {
            gi = vec4(0.0);
            blockLuminance = 0.0;
        }

        if (!localIndependent && !rawFrame && !foliage && reactiveHistory < 0.05 && fresh && radiance * sampleWeight > 0.25 * historyRadiance && (tracedPoint.a < 5.5 || tracedPoint.a > 6.5)) {
            float nearReach = clamp(giReuseSpread / (clamp(history.a, 1.0 / 32.25, 4.0) * (-viewPos.z * gbufferProjectionInverse[1].y * 2.0 / float(historySize.y))), 1.5, giReuseRadius);
            float nearAngle = giRandom() * 6.28318530718;
            ivec2 nearPixel = clamp(ivec2(fragCoord.xy) + ivec2(round(vec2(cos(nearAngle), sin(nearAngle)) * (sqrt(giRandom()) * nearReach))), ivec2(0), historySize - 1);
            vec2 nearCoord = (floor((vec2(nearPixel) + 0.5) / vec2(historySize) * viewSize - 0.5) + 0.5) / viewSize;
            float nearDepth = texture2D(depthtex2, nearCoord).r;
            vec3 nearView = giToView(vec3(nearCoord, nearDepth));

            if (nearPixel != ivec2(fragCoord.xy) && nearDepth > 0.56 && nearDepth < 1.0 && abs(dot(nearView - viewPos, foliage ? vec3(0.0, 0.0, 1.0) : mat3(gbufferModelView) * worldNormal)) < historyTolerance) {
                vec3 nearOrigin = worldToVoxel(ToWorld(nearView)) + worldNormal * 0.05;
                ivec3 nearCell, nearFace = ivec3(0);
                float nearDistance;
                uint nearWord;
                giLeafAimed = true;
                giLeafCell = giPointCell(tracedPoint);
                bool nearHit = giTrace(nearOrigin, giReuseDirection(tracedPoint, nearOrigin), ivec3(-1), nearCell, nearFace, nearDistance, nearWord);
                giLeafAimed = false;
                bool nearSeen = tracedPoint.a > 6.5 ? !nearHit : nearHit && abs(nearDistance - distance(tracedPoint.xyz, nearOrigin)) <= 0.02 + 0.01 * nearDistance && nearFace != ivec3(0) && giFace(vec3(nearFace)) == int(tracedPoint.a + 0.5);

                if (!nearSeen) {
                    float ownDensity = giReuseOwn * giReuseDensity(tracedPoint, origin, worldShadingNormal);

                    freshScale = ownDensity / max(ownDensity + float(giReuseTaps) * giReuseDensity(tracedPoint, nearOrigin, giReceiverShadingNormal(nearOrigin, worldNormal)), 0.000000000001);
                }
            }
        }
        #else
        const float blendStep = 1.0;
        const float traceStep = 1.0;
        #endif

        weakest = slotWeight1 < slotWeight0 ? 1 : 0;
        weakestWeight = weakest == 1 ? slotWeight1 : slotWeight0;

        if (slotWeight2 < weakestWeight) {
            weakest = 2;
            weakestWeight = slotWeight2;
        }

        if (candidateWeight > 0.0) {
            if (slotWeight0 > 0.0 && candidateCell == slotCell0) {
                slotWeight0 += candidateWeight;
            } else if (slotWeight1 > 0.0 && candidateCell == slotCell1) {
                slotWeight1 += candidateWeight;
            } else if (slotWeight2 > 0.0 && candidateCell == slotCell2) {
                slotWeight2 += candidateWeight;
            } else if (giRandom() * (weakestWeight + candidateWeight) < candidateWeight) {
                if (weakest == 0) {
                    slotCell0 = candidateCell;
                    slotWeight0 = candidateWeight;
                } else if (weakest == 1) {
                    slotCell1 = candidateCell;
                    slotWeight1 = candidateWeight;
                } else {
                    slotCell2 = candidateCell;
                    slotWeight2 = candidateWeight;
                }
            }
        }

        vec4 stateLight0 = inVolume && slotWeight0 > 0.0 ? giLampLight(slotCell0) : vec4(0.0);
        vec4 stateLight1 = inVolume && slotWeight1 > 0.0 ? giLampLight(slotCell1) : vec4(0.0);
        vec4 stateLight2 = inVolume && slotWeight2 > 0.0 ? giLampLight(slotCell2) : vec4(0.0);

        gi *= sampleWeight * freshScale;
        blockLuminance *= sampleWeight * freshScale;
        #if AO_TYPE == 3
        inverseHitDistance = contactEligible ? clamp(contactSample, 1.0 / 32.25, 4.0) : clamp(history.a, 1.0 / 32.25, 4.0);
        #else
        inverseHitDistance = clamp(inverseHitDistance * sampleWeight, 0.0, 4.0);
        #endif

        #ifdef END
        // The same current path estimates normalized flash transport. Applying
        // its envelope later keeps every persistent block-light sample valid.
        float flashStep = 1.0;
        #ifdef GI_REUSE
        flashStep = checkTurn || restoreTurn ? 0.0 : (warm == 2 ? 1.0 : blendStep);
        #endif
        vec4 flashHistory = giFlashAccumulate(historyFar, flashSample * sampleWeight * freshScale, flashStep, rawFrame ? 0.0 : accumulationLength);
        imageStore(gi_far_img, giFlashHistoryAddress(ivec2(fragCoord.xy), farSize, frameCounter), flashHistory);
        #else
        float farLength = min(historyFar.a, accumulationLength * 2.0);
        bool stray = !rawFrame && !fresh && reactiveHistory < 0.05 && history.g > accumulationLength && blockLuminance > 0.0 && dot(gi.rgb, luminance) > 16.0 * dot(historyGi.rgb, luminance);
        vec3 farLight = mix(historyFar.rgb, stray ? gi.rgb : vec3(0.0), min(blendStep / (history.g < accumulationLength ? min(farLength + 8.0, max(history.g, 0.0) + 1.0) : farLength + 8.0), 1.0));

        imageStore(gi_far_img, min(ivec2(fragCoord.xy), farSize - 1) + farWrite, vec4(farLight, farLength + blendStep));

        if (stray) {
            gi.rgb = vec3(0.0);
            blockLuminance = 0.0;
        }

        vec3 farShown = rawFrame || fresh ? vec3(0.0) : (farLight + farSpread.rgb) / (1.0 + farSpread.a) * (1.0 - temporalChange);

        gi.rgb += farShown;
        blockLuminance += dot(farShown, luminance);
        #endif

        float guideSample = insideBox ? radiance * sampleWeight * freshScale : 0.0;
        float lampSample = lampTurn ? radiance * sampleWeight * freshScale : 0.0;

        historyLength = clamp(history.g, 0.0, accumulationLength * (1.0 + 2.0 * (canopy ? 1.0 : smoothstep(0.05, 0.2, -viewPos.z * gbufferProjectionInverse[1].y * 2.0 / float(historySize.y)))));

        // Independent, occluded near-light paths need more samples after settling.
        // Edits retain their existing rapid history cuts. Valid reprojected
        // surfaces keep the same near-light window while the camera moves.
        if (localFactor > 0.0 && reactiveHistory < 0.05 && reprojected)
            historyLength = max(historyLength, min(history.g, min(accumulationLength * (1.0 + 3.0 * localFactor), 250.0)));
        float currentAlpha = rawFrame ? 1.0 : min(blendStep / (historyLength + 1.0), 1.0);
        #ifdef GI_REUSE
        vec2 moment = reprojected && !wideHistory && historyCut < 0.1 && reactiveHistory < 0.1 ? giVarianceRead(acceptedTap, frameCounter - 1) : vec2(0.0);
        giVarianceWrite(variancePixel, frameCounter, giVarianceUpdate(moment, max(dot(historyGi.rgb, luminance), 0.0), max(dot(gi.rgb, luminance), 0.0), currentAlpha, historyLength));
        #endif
        gi = mix(historyGi, gi, currentAlpha);
        blockLuminance = mix(max(history.b, 0.0), blockLuminance, currentAlpha);
        inverseHitDistance = mix(clamp(history.a, 1.0 / 32.25, 4.0), inverseHitDistance, min(traceStep / (historyLength + 1.0), 1.0));
        guideSample = mix(guideLuminance, guideSample, min(traceStep / (historyLength + 1.0), 1.0));

        vec4 trackState = floodNow < 0.0 ? vec4(0.0, 0.0, 0.0, -1.0) : vec4(historyTrack.a < 0.0 ? floodNow : mix(historyTrack.r, floodNow, min(blendStep / (historyLength + 1.0), 1.0)), 0.0, 0.0, 1.0);

        if (trackState.a >= 0.0 && historyTrack.a >= 0.0) trackState.g = mix(historyTrack.g, lampSample, min(traceStep / (clamp(history.g, 0.0, 250.0) + 1.0), 1.0));

        if (trackState.a >= 0.0) trackState.a = 1.0 + reactiveHistory;
        #ifdef GI_REUSE
        trackState.b = restoreValue >= 0.0 ? restoreValue : checkValue;
        #endif
        uvec4 guideState = uvec4(0u, 0u, 0u, floatBitsToUint(guideSample) & ~7u);

        for (int i = 0; i < 3; i++) {
            uint slotCode = giGuidePack(i == 0 ? slotCell0 : (i == 1 ? slotCell1 : slotCell2), i == 0 ? slotWeight0 : (i == 1 ? slotWeight1 : slotWeight2), giRandom());

            if (i == 0) guideState.x = slotCode;
            else if (i == 1) guideState.y = slotCode;
            else guideState.z = slotCode;

            if (inVolume && slotCode != 0u && giCellEmits(giGuideCell(slotCode), i == 0 ? stateLight0 : (i == 1 ? stateLight1 : stateLight2))) guideState.a |= 1u << uint(i);
        }

        imageStore(gi_guide_img, guidePixel + guideWrite, inVolume ? guideState : uvec4(0u));
        imageStore(gi_far_img, min(ivec2(fragCoord.xy), farSize - 1) + farWrite + trackColumn, trackState);

        historyLength = clamp(history.g, 0.0, historyCap) + 1.0;
    } else {
        #ifdef GI_REUSE
        giVarianceWrite(variancePixel, frameCounter, vec2(0.0));
        #endif
        bool clearHistory = true;

        if (z0 >= 1.0) {
            vec4 previous = texelFetch(colortex15, ivec2(fragCoord.xy), 0);
            ivec2 historySize = textureSize(colortex15, 0);
            ivec2 guideSize = imageSize(gi_guide_img) / ivec2(1, 2);

            // Relative image dimensions can round differently at odd render sizes.
            // Never omit writes when any two logical pixels may alias a history slot.
            bool oneToOne = all(greaterThanEqual(farSize, historySize)) && all(greaterThanEqual(guideSize, historySize));
            bool previousSky = oneToOne && frameCounter > 0 && giSkyHistoryMarker(previous);
            clearHistory = !(frameCounter > 1 && previousSky && previous.b == -2.0);

            // -1: cleared this frame; -2: cleared both banks over two frames.
            blockLuminance = previousSky ? -2.0 : -1.0;
        }

        ivec2 invalidPixel = min(ivec2(fragCoord.xy), farSize - 1) + farWrite;

        if (clearHistory) {
            imageStore(gi_guide_img, min(ivec2(fragCoord.xy), imageSize(gi_guide_img) / ivec2(1, 2) - 1) + ivec2(0,(frameCounter & 1) * (imageSize(gi_guide_img).y / 2)), uvec4(0u));
            imageStore(gi_far_img, invalidPixel, vec4(0.0));
            imageStore(gi_far_img, invalidPixel + trackColumn, vec4(0.0, 0.0, 0.0, -1.0));
            #ifdef GI_REUSE
            imageStore(gi_far_img, invalidPixel + ivec2(farSize.x * 2, 0), vec4(0.0));
            #endif
        }
        #ifdef GI_REUSE
        // The previous point bank is also display scratch, so always clear it.
        imageStore(gi_far_img, invalidPixel + ivec2(farSize.x, 0), vec4(0.0));
        #endif
    }

    giGatherStore(pixel, gi, vec4(-viewPos.z, historyLength,(traced ? giPackSurfaceLuminance(blockLuminance, cachedNormal) : blockLuminance), max(inverseHitDistance, 0.001)) * (1.0 - 2.0 * vec4(face & 1,(face >> 1) & 1, 0, face >> 2)));
}
