#include "/lib/common.glsl"

#if defined FSH || defined SOLAS_REFLECTION_PREPASS

#ifdef SOLAS_REFLECTION_PREPASS
layout(local_size_x = 16, local_size_y = 16) in;
const vec2 workGroupsRender = vec2(0.25, 0.5);

layout(rgba16f) writeonly uniform image2D colorimg9;
layout(r11f_g11f_b10f) writeonly uniform image2D colorimg10;

ivec2 pbrPixel = ivec2(0);
#define PBR_FRAG_COORD (vec2(pbrPixel) + 0.5)
#else
in vec2 texCoord;
#define PBR_FRAG_COORD gl_FragCoord.xy
#endif

uniform int isEyeInWater;
uniform int frameCounter;

uniform float far, viewHeight;
uniform float frameTimeCounter, rainStrength;
#ifdef END
const float timeAngle = 0.0, timeBrightness = 1.0, wetness = 0.0;
#else
uniform float timeAngle, timeBrightness, wetness;
#endif
uniform float isRainyBiome;
uniform float blindFactor;
#if MC_VERSION >= 11900
uniform float darknessFactor;
#endif

#if MC_VERSION >= 12104
uniform float isPaleGarden;
#endif

uniform ivec2 eyeBrightnessSmooth;

uniform vec3 cameraPosition;
uniform vec3 skyColor;

uniform sampler2D colortex0, colortex7;
#ifdef GI
uniform sampler2D colortex11;
#include "/lib/vx/giParticleReactive.glsl"
#endif
#ifdef SOLAS_REFLECTION_PREPASS
uniform vec3 previousCameraPosition;
uniform mat4 gbufferPreviousModelView, gbufferPreviousProjection;
#else
uniform sampler2D colortex9, colortex10;
#endif
#ifdef TAA
#include "/lib/antialiasing/jitterPattern.glsl"
#ifndef GI
#endif
#endif
uniform sampler2D depthtex0, depthtex1;
uniform sampler2D noisetex;

uniform mat4 gbufferProjection, gbufferProjectionInverse;
uniform mat4 gbufferModelView, gbufferModelViewInverse;

#ifdef WORLD_SPACE_REFLECTIONS
uniform float near;
#ifdef END
const float shadowFade = 1.0;
#else
uniform float shadowFade;
#endif

uniform sampler2D shadowtex1, colortex12, reflectionAtlas;
uniform usampler3D voxelGiSampler, quadPoolSampler, quadHashSampler, lightGridSampler;
uniform sampler3D floodfillSampler, floodfillSamplerCopy;
uniform sampler3D giCacheSampler;

uniform mat4 shadowProjection, shadowModelView;
#endif

const vec2 sunRotationData = vec2(cos(sunPathRotation * 0.01745329251994), -sin(sunPathRotation * 0.01745329251994));
float fractTimeAngle = fract(timeAngle - 0.25);
float ang = (fractTimeAngle + (cos(fractTimeAngle * 3.14159265358979) * -0.5 + 0.5 - fractTimeAngle) / 3.0) * 6.28318530717959;
#ifdef END
vec3 sunVec = getEndFlashViewDirection();
#else
vec3 sunVec = normalize((gbufferModelView * vec4(vec3(-sin(ang), cos(ang) * sunRotationData) * 2000.0, 1.0)).xyz);
#endif

vec3 upVec = normalize(gbufferModelView[1].xyz);

float eBS = eyeBrightnessSmooth.y / 240.0;
#ifdef END
const float caveFactor = 1.0;
#else
float caveFactor = mix(clamp((cameraPosition.y - 56.0) / 16.0, float(sign(isEyeInWater)), 1.0), 1.0, eBS);
#endif
float sunVisibility = clamp((dot(sunVec, upVec) + 0.15) * 3.0, 0.0, 1.0);
float moonVisibility = clamp((dot(-sunVec, upVec) + 0.15) * 3.0, 0.0, 1.0);

#ifdef WORLD_SPACE_REFLECTIONS
#ifdef END
vec3 lightVec = sunVec;
#else
vec3 lightVec = sunVec * ((timeAngle < 0.5325 || timeAngle > 0.9675) ? 1.0 : -1.0);
#endif
#endif

#include "/lib/util/bayerDithering.glsl"
#include "/lib/util/ToView.glsl"
#include "/lib/util/ToWorld.glsl"
#include "/lib/color/lightColor.glsl"
#ifndef END
#include "/lib/atmosphere/sky.glsl"
#endif
#include "/lib/atmosphere/skyCapture.glsl"
#include "/lib/atmosphere/fog.glsl"
#include "/lib/pbr/generatedMaterialData.glsl"
vec2 pbrJitterUV() {
    #ifdef TAA
    return jitterOffsets8[0] * 0.5 / vec2(textureSize(depthtex0, 0));
    #else
    return vec2(0.0);
    #endif
}

#ifdef WORLD_SPACE_REFLECTIONS
#include "/lib/util/transformMacros.glsl"
#include "/lib/util/ToShadow.glsl"
#include "/lib/vx/voxelization.glsl"
#include "/lib/vx/giVoxel.glsl"
#include "/lib/vx/giReactive.glsl"

#include "/lib/vx/giWanted.glsl"
vec4 giCacheFetch(ivec3 cell) {
    if (any(lessThan(cell, ivec3(0))) || any(greaterThanEqual(cell, ivec3(voxelVolumeSize)))) return vec4(0.0, 0.0, 0.0, -1.0);

    vec4 cached = texelFetch(giCacheSampler, giCacheAddressAt(cell, frameCounter), 0);

    // Wanted bits persist across 32-frame banks; stagger refreshes of valid hits.
    if (cached.a < 0.0 || (ivec2(PBR_FRAG_COORD) & 1) == ivec2(frameCounter & 1,(frameCounter >> 1) & 1)) giWantedMark(cell);

    return cached;
}

#define GENERATED_REFLECTION_TRACE
#include "/lib/vx/giTrace.glsl"
#include "/lib/util/ToScreen.glsl"
#include "/lib/vx/reflectionTrace.glsl"
#include "/lib/vx/reflectionAlbedo.glsl"
// World hit texture and current cache are the authoritative reflection shading.
#define SOLAS_LATE_REFLECTION
#include "/lib/pbr/generatedReflection.glsl"
#endif

vec2 getRainRipples(vec2 pos) {
    vec2 cell = floor(pos);
    vec2 slope = vec2(0.0);

    for (int i = 0; i < 9; i++) {
        vec2 dropCell = cell + vec2(i % 3 - 1, i / 3 - 1);
        vec2 hashCell = mod(dropCell, 256.0);
        vec3 random = fract(sin(vec3(dot(hashCell, vec2(127.1, 311.7)), dot(hashCell, vec2(269.5, 183.3)), dot(hashCell, vec2(419.2, 371.9)))) * 43758.5453);
        float age = fract(frameTimeCounter * 1.2 + random.z);
        vec2 offset = pos - dropCell - random.xy;
        float dist = length(offset);
        float front = dist - age * 0.8;
        float ring = max(1.0 - abs(front) * 5.0, 0.0);

        slope += offset / max(dist, 0.0001) * sin(front * 31.4) * ring * ring * (1.0 - age);
    }

    return slope;
}

vec3 pbrSkyRadiance(vec3 direction, float sky) {
    #ifdef END
    if (isEyeInWater != 0) return vec3(0.0);
    vec4 capture = texture2D(colortex8, skyCaptureCoord(direction));
    vec3 environment = capture.a > 0.5 && !any(isnan(capture)) && !any(isinf(capture)) ? capture.rgb : endAmbientColSqrt * 0.175;
    return pow(max(environment, vec3(0.0)), vec3(2.2));
    #else
    if (sky <= 0.125 || isEyeInWater != 0) return vec3(0.0);

    // The persistent sky capture already evaluates the atmosphere. Avoid
    // evaluating it again when the sampled capture is valid.
    if (direction.y > 0.0) {
        vec4 capture = texture2D(colortex8, skyCaptureCoord(direction));

        if (capture.a > 0.5 && !any(isnan(capture)) && !any(isinf(capture)))
            return pow(max(capture.rgb, vec3(0.0)), vec3(2.2)) * pow4(sky);
    }

    float hardMix = 0.0;
    vec3 atmosphere = getAtmosphere(mat3(gbufferModelView) * direction, direction, hardMix);
    return pow(max(atmosphere, vec3(0.0)), vec3(2.2)) * pow4(sky);
    #endif
}

#if defined PBR_SPECULAR || defined RAIN_PUDDLES
layout(std430, binding = 5) buffer pbrReflectionHistory {
    uvec4 pbrHistory[];
};

struct PbrPixel {
    vec3 viewPos;
    vec3 worldPos;
    vec3 normal;
    vec3 geometryNormal;
    vec3 weight;
    float smoothness;
    float puddle;
    float traceFade;
};

float pbrReflectionFootprint(float alpha, float distance, float viewDistance) {
    // At long reflected distances the receiver's angular footprint also
    // grows. Dividing by view depth alone made sky misses (1024) demand the
    // maximum blur even on nearly polished metal.
    float projectedDistance = distance / max(distance + max(viewDistance, 0.5), 0.5);
    return alpha * projectedDistance * gbufferProjection[1][1] * viewHeight * 0.5;
}

bool pbrPixelSetup(vec2 uv, vec4 material, float depth, out PbrPixel p) {
    p.smoothness = pbrSmoothness(material);
    p.puddle = pbrPuddle(material);
    bool metal = pbrMetal(material);
    #ifndef PBR_SPECULAR
    p.smoothness = 0.0;
    metal = false;
    #endif
    #ifndef RAIN_PUDDLES
    p.puddle = 0.0;
    #endif
    if (!(p.smoothness > 0.10 || metal || p.puddle > 0.0) || depth <= 0.56 || depth >= 1.0) return false;
    #ifdef GI
    // Late particles can keep the opaque depth (translucent sprites commonly
    // disable depth writes). Depth equality therefore does not imply that this
    // pixel still belongs to the underlying packed opaque material.
    ivec2 metaSize = textureSize(colortex11, 0);
    ivec2 metaPixel = clamp(ivec2(uv * vec2(metaSize)), ivec2(0), metaSize - 1);
    if (giParticleReactive(texelFetch(colortex11, metaPixel, 0).r)) return false;
    #endif
    p.viewPos = ToView(vec3(uv - pbrJitterUV(), depth));
    p.worldPos = ToWorld(p.viewPos);
    p.normal = pbrDecodeNormal(material);
    vec3 incident = normalize(p.viewPos);
    p.weight = pbrReflectionWeight(pbrDecodeF0(material), p.normal, p.viewPos, p.smoothness, metal);
    p.traceFade = p.puddle > 0.0 ? 1.0 : smoothstep(0.004, 0.018, maxOf(p.weight));

    if (p.traceFade <= 0.0) return false;
    p.geometryNormal = p.normal;
    #ifdef WORLD_SPACE_REFLECTIONS
    vec3 faceNormal = pbrGeometryNormal(material);

    if (faceNormal != vec3(0.0)) p.geometryNormal = normalize(mat3(gbufferModelView) * faceNormal);
    else {
    // Fallback for non-axis-aligned geometry and entities.
    vec2 stepUV = 1.0 / vec2(textureSize(depthtex0, 0));
    vec2 left = uv - vec2(stepUV.x, 0.0), right = uv + vec2(stepUV.x, 0.0);
    vec2 down = uv - vec2(0.0, stepUV.y), up = uv + vec2(0.0, stepUV.y);
    vec3 dx0 = p.viewPos - ToView(vec3(left - pbrJitterUV(), texture2D(depthtex0, left).r));
    vec3 dx1 = ToView(vec3(right - pbrJitterUV(), texture2D(depthtex0, right).r)) - p.viewPos;
    vec3 dy0 = p.viewPos - ToView(vec3(down - pbrJitterUV(), texture2D(depthtex0, down).r));
    vec3 dy1 = ToView(vec3(up - pbrJitterUV(), texture2D(depthtex0, up).r)) - p.viewPos;
    vec3 geo = cross(dot(dx0, dx0) < dot(dx1, dx1) ? dx0 : dx1, dot(dy0, dy0) < dot(dy1, dy1) ? dy0 : dy1);

    if (dot(geo, geo) > 0.000000000001) {
        geo = normalize(geo);

        if (dot(geo, incident) > 0.0) geo = -geo;

        if (dot(geo, p.normal) > 0.65) p.geometryNormal = geo;
    }
    }
    #endif
    if (p.puddle > 0.0) {
        vec2 ripples = getRainRipples((p.worldPos.xz + cameraPosition.xz) * 4.0) * rainStrength * (1.0 - smoothstep(16.0, 40.0, length(p.worldPos)));
        p.normal = normalize(mat3(gbufferModelView) * vec3(-ripples.x * 0.15, 1.0, -ripples.y * 0.15));
        p.geometryNormal = upVec;
        p.weight = clamp(pbrFresnel(pbrDecodeF0(material), p.normal, p.viewPos) * SPECULAR_STRENGTH, 0.0, 1.0);
    }

    return true;
}

#endif

#ifdef SOLAS_REFLECTION_PREPASS
#if defined PBR_SPECULAR || defined RAIN_PUDDLES
vec4 pbrReflectionLamp(vec3 worldPos, vec3 incident, vec3 normal, float smoothness) {
    #ifdef WORLD_SPACE_REFLECTIONS
    vec3 origin = worldToVoxel(worldPos);
    if (!isInsideVoxelVolume(origin) || !giLampsNear(origin)) return vec4(0.0);
    ivec3 cell = ivec3(floor(origin / 16.0));
    ivec3 step = ivec3(greaterThan(fract(origin / 16.0), vec3(0.5))) * 2 - 1;
    ivec3 size = ivec3(voxelVolumeSize) >> 4;
    ivec3 selected = ivec3(-1);
    float best = 0.0;

    // At most four entries in each of the eight nearest grid cells. This
    // bounded proposal is shared by the work tile; the GGX component of the
    // mixture still covers every other emitter and all ordinary surfaces.
    for (int i = 0; i < 8; i++) {
        ivec3 tap = cell + ivec3(i & 1, (i >> 1) & 1, i >> 2) * step;
        if (any(lessThan(tap, ivec3(0))) || any(greaterThanEqual(tap, size))) continue;
        uint count = min(giLampCount(tap), 4u);
        for (uint j = 0u; j < count; j++) {
            uint data = texelFetch(lightGridSampler, ivec3(tap.x * GI_LIGHT_STRIDE + 1 + int(j), tap.yz), 0).r;
            ivec3 candidate = ivec3(giLampPosition(data));
            vec3 delta = vec3(candidate) + 0.5 - origin;
            float distance2 = dot(delta, delta);
            if (distance2 < 0.16 || distance2 >= 256.0) continue;
            vec3 direction = delta * inversesqrt(distance2);
            float level = float(data >> 30u);
            float score = pbrRoughPdf(incident, normal, direction, smoothness)
                        * level * level / (distance2 + 0.5);
            if (score > best) {
                best = score;
                selected = candidate;
            }
        }
    }
    if (selected.x < 0) return vec4(0.0);
    vec3 centre;
    float radius2 = giCellSphere(selected, centre);
    return vec4(voxelToWorld(centre), radius2);
    #else
    return vec4(0.0);
    #endif
}

vec3 pbrImportanceDirection(vec3 worldPos, vec3 incident, vec3 normal, vec3 geometry,
                            float smoothness, vec2 u, vec4 lamp,
                            out float visibility, out float proposalWeight) {
    proposalWeight = 1.0;
    if (lamp.w <= 0.0)
        return pbrRoughDirection(incident, normal, geometry, smoothness, u, visibility);
    vec3 delta = lamp.xyz - worldPos;
    float distance2 = dot(delta, delta);
    vec3 axis = delta * inversesqrt(max(distance2, 0.000001));
    if (dot(axis, normal) <= 0.0)
        return pbrRoughDirection(incident, normal, geometry, smoothness, u, visibility);
    float sine2 = clamp(lamp.w / max(distance2, 0.000001), 0.000001, 1.0);
    float size = sine2 / (1.0 + sqrt(1.0 - sine2));
    float alpha = max(pow2(1.0 - smoothness), 0.002);
    // Broad emitters already fill the specular lobe; a uniform cone would
    // waste samples around their outside. Guide only the compact ones.
    float mixture = 0.6 * (1.0 - smoothstep(alpha, alpha * 3.0, sqrt(sine2)));
    // A distant off-lobe lamp should not replace useful environment samples.
    // Widen the smooth overlap gate at grazing views; its probability is used
    // by both proposal selection and the exact mixture PDF below.
    vec3 mirror = pbrReflectionDirection(incident, normal, geometry);
    float spread = alpha * inversesqrt(max(-dot(incident, normal), 0.15));
    float separation2 = max(2.0 * (1.0 - dot(axis, mirror)), 0.0);
    mixture *= 1.0 - smoothstep(pow2(sqrt(sine2) + 3.0 * spread),
                                pow2(sqrt(sine2) + 6.0 * spread), separation2);
    if (mixture <= 0.0)
        return pbrRoughDirection(incident, normal, geometry, smoothness, u, visibility);
    vec3 direction;
    if (u.x < mixture) {
        vec3 tangent = normalize(cross(axis, abs(axis.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
        float cosine = 1.0 - (u.x / mixture) * size;
        float angle = u.y * 6.28318530718;
        direction = axis * cosine + (tangent * cos(angle) + cross(axis, tangent) * sin(angle))
                  * sqrt(max(1.0 - cosine * cosine, 0.0));
        float noL = dot(normal, direction);
        float alpha2 = pow2(max(pow2(1.0 - smoothness), 0.002));
        visibility = noL > 0.001 && dot(geometry, direction) > 0.001 ?
            2.0 * noL / (noL + sqrt(alpha2 + (1.0 - alpha2) * noL * noL)) : 0.0;
    } else {
        u.x = (u.x - mixture) / (1.0 - mixture);
        direction = pbrRoughDirection(incident, normal, geometry, smoothness, u, visibility);
    }
    float ggx = pbrRoughPdf(incident, normal, direction, smoothness);
    float cone = dot(direction, axis) >= 1.0 - size ? 1.0 / (6.28318530718 * size) : 0.0;
    proposalWeight = ggx / max((1.0 - mixture) * ggx + mixture * cone, 0.000000000001);
    return direction;
}

struct PbrReflectionGuide {
    bool ready;
    vec3 receiver;
    vec3 geometry;
    vec3 shading;
    vec3 hit;
    vec3 normal;
    float distance;
};

float pbrGuideDistance(PbrPixel p, vec3 worldIncident, vec3 worldShading, vec3 worldGeometry,
                       inout PbrReflectionGuide guide) {
    #ifdef WORLD_SPACE_REFLECTIONS
    vec3 direction = pbrReflectionDirection(worldIncident, worldShading, worldGeometry);
    vec3 start = p.worldPos + worldGeometry * 0.035;
    bool compatible = guide.ready && dot(guide.geometry, worldGeometry) > 0.9999
                    && dot(guide.shading, worldShading) > 0.995
                    && abs(dot(start - guide.receiver, worldGeometry)) < 0.02;
    if (compatible) {
        float facing = dot(direction, guide.normal);
        float distance = dot(guide.hit - start, guide.normal) / min(facing, -0.0001);
        vec3 point = start + direction * distance;
        // A shared guide covers this small receiver tile only while its
        // reflected point stays on the same local patch of the hit surface.
        if (guide.distance < 512.0 && facing < -0.05 && distance > 0.0 &&
            length(point - guide.hit) < 0.35 &&
            ivec3(floor(worldToVoxel(point - guide.normal * 0.001))) ==
            ivec3(floor(worldToVoxel(guide.hit - guide.normal * 0.001))))
            return distance;
    }

    // A miss has no finite hit patch to validate a neighbouring ray. Recheck
    // it per pixel so thin reflected silhouettes cannot hide inside a tile.
    guide.ready = false;
    guide.receiver = start;
    guide.geometry = worldGeometry;
    guide.shading = worldShading;
    guide.distance = 1024.0;
    guide.hit = direction;
    guide.normal = vec3(0.0);
    vec3 origin = worldToVoxel(start);
    if (!isInsideVoxelVolume(origin)) return guide.distance;
    uint startWord = texelFetch(voxelGiSampler, ivec3(floor(origin)), 0).r;
    if (startWord != 0u && !giVoxelNonFull(startWord) && !giVoxelSeeThrough(startWord) && !giVoxelPlant(startWord))
        return guide.distance;
    ivec3 cell, face;
    uint word;
    float distance;
    // This unshaded mirror query supplies geometry validation only. It is
    // shared by compatible pixels in the existing 4 by 2 work tile; it is
    // never added to the sampled GGX radiance or used as an extra bounce.
    if (voxelReflectionHit(origin, direction, cell, face, distance, word)) {
        guide.distance = distance;
        guide.hit = start + direction * distance;
        guide.normal = giHitNormal;
        // A sub-block quad has a finite silhouette inside this voxel. Its
        // plane cannot validate neighbouring rays through the empty part.
        guide.ready = !giVoxelNonFull(word);
    }
    return guide.distance;
    #else
    return 1024.0;
    #endif
}

float pbrHistoryLength(float alpha, float hitDistance, int shift) {
    float motion = length(cameraPosition - previousCameraPosition);
    // Bound the raw estimate to four display frames at rest, less during
    // camera motion. Display reconstruction never feeds this history back.
    return max(min(4.0, 1.0 + alpha * min(hitDistance, 32.0) / max(motion, 0.0001)) / float(1 << shift), 1.0);
}

float pbrReflectedMotion(vec3 worldPos, vec3 worldIncident, float hitDistance) {
    // Surface reprojection alone accepts a reflection while the camera moves
    // across the mirror. Compare its virtual reflected point with the surface
    // in the previous view; their separation estimates that specular motion.
    vec3 surface = mat3(gbufferPreviousModelView) * (worldPos + cameraPosition - previousCameraPosition)
                 + gbufferPreviousModelView[3].xyz;
    vec3 reflected = surface + mat3(gbufferPreviousModelView) * worldIncident * hitDistance;
    vec4 a = gbufferPreviousProjection * vec4(surface, 1.0);
    vec4 b = gbufferPreviousProjection * vec4(reflected, 1.0);
    if (a.w <= 0.0 || b.w <= 0.0) return 16.0;
    return length((a.xy / a.w - b.xy / b.w) * vec2(textureSize(depthtex0, 0)) * 0.5);
}

float pbrDistanceHistoryKeep(float previousDistance, float currentDistance, float alpha) {
    if ((previousDistance >= 512.0) != (currentDistance >= 512.0)) return 0.0;
    float relative = abs(previousDistance - currentDistance) / max(min(previousDistance, currentDistance), 1.0);
    // Packed guide distance has finite precision and spans slightly different
    // points on a rough receiver. Reject a changed reflected layer.
    float tolerance = 0.20 + alpha * 3.0;
    return 1.0 - smoothstep(tolerance, tolerance * 3.0, relative);
}

bool pbrHistoryFetch(vec3 worldPos, vec3 worldGeometry, float smoothness, out vec3 radiance, out float frames, out float hitDistance) {
    #if defined WORLD_SPACE_REFLECTIONS && defined GI_EDIT_RECOVERY
    vec3 receiverVoxel = worldToVoxel(worldPos);
    if (frameCounter < 2 || (isInsideVoxelVolume(receiverVoxel) && giEditConfidence(receiverVoxel) > 0.08)) return false;
    #endif
    vec3 previousView = mat3(gbufferPreviousModelView) * (worldPos + (cameraPosition - previousCameraPosition)) + gbufferPreviousModelView[3].xyz;
    vec4 clip = gbufferPreviousProjection * vec4(previousView, 1.0);

    if (clip.w <= 0.0) return false;
    ivec2 size = textureSize(depthtex0, 0);
    // History is stored in raster pixel coordinates. ToView removes the
    // pack's raster jitter, so put that offset back for the previous gather.
    // Omitting it recursively shifted and blurred even stationary history.
    vec2 coord = (clip.xy / clip.w * 0.5 + 0.5 + pbrJitterUV()) * vec2(size) - 0.5;
    ivec2 base = ivec2(floor(coord));
    vec2 blend = coord - vec2(base);
    vec3 planeNormal = mat3(gbufferPreviousModelView) * worldGeometry;
    vec2 scale = vec2(gbufferPreviousProjection[0][0], gbufferPreviousProjection[1][1]);
    vec2 shift = vec2(gbufferPreviousProjection[2][0], gbufferPreviousProjection[2][1]);
    vec4 sum = vec4(0.0);
    float distanceSum = 0.0;
    float total = 0.0;
    // Bilinear reprojection must not average a fresh sky miss with the old
    // reflected object beside it. Keep the nearest reflected layer as the
    // support for this gather, then validate it against the fresh guide below.
    ivec2 nearest = ivec2(floor(coord + 0.5));
    if (any(lessThan(nearest, ivec2(0))) || any(greaterThanEqual(nearest, size))) return false;
    int nearestIndex = nearest.y * size.x + nearest.x;
    if (nearestIndex >= pbrHistory.length()) return false;
    uvec4 nearestEntry = pbrHistory[nearestIndex];
    if (unpackHalf2x16(nearestEntry.y).y <= 0.0) return false;
    float referenceDistance = exp2(unpackUnorm4x8(nearestEntry.w).w * 11.0) - 1.0;
    float alpha = pow2(1.0 - smoothness);

    for (int i = 0; i < 4; i++) {
        ivec2 offset = ivec2(i & 1, i >> 1);
        ivec2 tap = base + offset;

        if (any(lessThan(tap, ivec2(0))) || any(greaterThanEqual(tap, size))) continue;
        int index = tap.y * size.x + tap.x;

        if (index >= pbrHistory.length()) continue;
        uvec4 entry = pbrHistory[index];
        vec2 blueFrames = unpackHalf2x16(entry.y);

        if (blueFrames.y <= 0.0) continue;
        vec4 meta = unpackUnorm4x8(entry.w);

        if (dot(pbrOctDecode(meta.xy), worldGeometry) < 0.9 || abs(meta.z - smoothness) > 0.1) continue;
        float depth = uintBitsToFloat(entry.z);
        vec2 ndc = ((vec2(tap) + 0.5) / vec2(size) - pbrJitterUV()) * 2.0 - 1.0;
        vec3 tapView = vec3((ndc + shift) * depth / scale, -depth);

        if (abs(dot(tapView - previousView, planeNormal)) > max(0.02, depth * 0.005)) continue;
        vec2 w = mix(1.0 - blend, blend, vec2(offset));
        float tapDistance = exp2(meta.w * 11.0) - 1.0;
        float weight = w.x * w.y * pbrDistanceHistoryKeep(referenceDistance, tapDistance, alpha);
        sum += vec4(unpackHalf2x16(entry.x), blueFrames) * weight;
        distanceSum += tapDistance * weight;
        total += weight;
    }

    if (total < 0.01) return false;
    sum /= total;
    radiance = sum.rgb;
    frames = sum.a;
    hitDistance = distanceSum / total;

    return true;
}
#endif

void main() {
    uint lane = gl_LocalInvocationIndex & 31u, warp = gl_LocalInvocationIndex >> 5u;
    ivec2 block = ivec2(gl_WorkGroupID.xy) * 16 + ivec2((warp & 3u) * 4u + (lane & 3u),(warp >> 2u) * 8u + (lane >> 2u));
    ivec2 screenSize = textureSize(depthtex0, 0);
    #if defined PBR_SPECULAR || defined RAIN_PUDDLES
    PbrReflectionGuide guide;
    guide.ready = false;
    bool lampReady = false;
    vec4 lamp = vec4(0.0);
    #endif

    for (int slot = 0; slot < 8; slot++) {
    pbrPixel = block * ivec2(4, 2) + ivec2(slot & 3, slot >> 2);

    if (any(greaterThanEqual(pbrPixel, screenSize))) continue;
    vec2 texCoord = (vec2(pbrPixel) + 0.5) / vec2(screenSize);
    vec4 result = vec4(0.0);
    float hitDistance = 0.0;
    #if defined PBR_SPECULAR || defined RAIN_PUDDLES
    ivec2 pixel = pbrPixel;
    vec4 material = texelFetch(colortex7, pixel, 0);
    float depth = texelFetch(depthtex0, pixel, 0).r;
    PbrPixel p;

    if (!(depth > 0.56 && depth < texelFetch(depthtex1, pixel, 0).r) && pbrPixelSetup(texCoord, material, depth, p)) {
        vec3 worldIncident = normalize(mat3(gbufferModelViewInverse) * normalize(p.viewPos));
        vec3 worldShading = normalize(mat3(gbufferModelViewInverse) * p.normal);
        vec3 worldGeometry = normalize(mat3(gbufferModelViewInverse) * p.geometryNormal);
        float alpha = p.puddle > 0.0 ? 0.0 : pow2(1.0 - p.smoothness);
        bool guideEmitter = pbrMetal(material) && alpha >= 0.01 && p.puddle <= 0.0;
        if (guideEmitter && !lampReady) {
            lamp = pbrReflectionLamp(p.worldPos, worldIncident, worldShading, p.smoothness);
            lampReady = true;
        }
        float guideDistance = alpha > 0.005 ? pbrGuideDistance(p, worldIncident, worldShading, worldGeometry, guide) : 1024.0;
        vec3 radiance = vec3(0.0);
        float frames = 1.0;
        #ifdef END
        float flashChange = endFlashLightingChange();
        #else
        const float flashChange = 0.0;
        #endif
        bool reuse = alpha > 0.005 && flashChange < 0.5 && pbrHistoryFetch(p.worldPos, worldGeometry, p.smoothness, radiance, frames, hitDistance);
        float geometryKeep = reuse ? pbrDistanceHistoryKeep(hitDistance, guideDistance, alpha) : 0.0;
        if (reuse && geometryKeep <= 0.0) reuse = false;
        float footprint = pbrReflectionFootprint(alpha, hitDistance, -p.viewPos.z);
        float reflectedMotion = reuse ? pbrReflectedMotion(p.worldPos, worldIncident, hitDistance) : 0.0;
        float motionKeep = 1.0 - smoothstep(0.35, 2.0 + footprint * 0.15, reflectedMotion);
        if (reuse && motionKeep <= 0.0) reuse = false;
        bool wide = reuse && footprint >= 1.0;
        // Refresh on the actual ignition step; retain normal staggered work
        // throughout the smooth decay instead of tracing every glossy pixel.
        int shift = flashChange > 0.03 ? 0 : (alpha >= 0.05 ? 2 : (alpha >= 0.01 && wide ? 1 : 0));
        // One fresh sample per half-frame cohort keeps polished conductors
        // responsive within the short history window. Honour the selected
        // sample budget; no conductor path silently forces three full rays.
        if (pbrMetal(material) && p.smoothness > 0.60) shift = min(shift, 1);
        if (reflectedMotion > 0.35) shift = 0;
        int xBits = shift - shift / 2;
        int phase = shift == 1 ? ((pixel.x + pixel.y) & 1) : ((pixel.x & ((1 << xBits) - 1)) | ((pixel.y & ((1 << (shift / 2)) - 1)) << xBits));

        if (!reuse || phase == (frameCounter & ((1 << shift) - 1))) {
            int rays = p.smoothness > 0.88 || p.puddle > 0.0 || maxOf(p.weight) < 0.035 ? 1 : PBR_REFLECTION_SAMPLES;
            vec2 noise = pbrSampleNoise(pixel, frameCounter >> shift, noisetex);
            vec3 traced = vec3(0.0);
            vec3 f0 = pbrDecodeF0(material);

            for (int i = 0; i < rays; i++) {
                float visibility = 1.0;
                float proposalWeight = 1.0;
                vec2 u = fract(noise + vec2(float(i) / float(rays), float(i) * 0.618034));
                vec3 direction = p.puddle > 0.0 ? pbrReflectionDirection(worldIncident, worldShading, worldGeometry) :
                    pbrImportanceDirection(p.worldPos, worldIncident, worldShading, worldGeometry, p.smoothness, u,
                                           guideEmitter ? lamp : vec4(0.0), visibility, proposalWeight);
                if (visibility <= 0.0) continue;
                vec3 response = p.puddle > 0.0 ? vec3(1.0) :
                    pbrSampleResponse(f0, worldIncident, direction, visibility, p.smoothness, pbrMetal(material)) * proposalWeight / max(p.weight, vec3(0.0001));
                #ifdef WORLD_SPACE_REFLECTIONS
                traced += pbrWorldRay(p.worldPos, worldGeometry, direction, pbrSky(material), p.puddle > 0.0 ? 0.0 : 1.0 - p.smoothness) * response;
                #else
                traced += pbrSkyRadiance(direction, pbrSky(material)) * response;
                #endif
            }

            traced /= float(rays);
            float limit = mix(pbrHistoryLength(alpha, guideDistance, shift), 2.0, smoothstep(0.005, 0.05, flashChange));
            float keep = reuse ? motionKeep * geometryKeep : 0.0;
            frames = 1.0 + max(min(frames + 1.0, limit) - 1.0, 0.0) * keep;

            radiance = mix(radiance, traced, 1.0 / frames);
        }
        // A rough ray may legitimately alternate between a lamp and sky.
        // Such samples belong in one estimate; they are not disocclusions.
        hitDistance = guideDistance;

        if (!any(isnan(radiance)) && !any(isinf(radiance)))
            result = vec4(clamp(radiance, vec3(0.0), vec3(65504.0)), frames);
    }
    #endif
    imageStore(colorimg9, pbrPixel, result);
    imageStore(colorimg10, pbrPixel, vec4(hitDistance, 0.0, 0.0, 1.0));
    }
}
#else
#if defined PBR_SPECULAR || defined RAIN_PUDDLES
vec3 pbrSpatialFilter(ivec2 pixel, PbrPixel p, vec4 material, vec4 center, float hitDistance) {
    float alpha = p.puddle > 0.0 ? 0.0 : pow2(1.0 - p.smoothness);
    float footprint = pbrReflectionFootprint(alpha, hitDistance, -p.viewPos.z);
    // GGX already broadens the reflection. This is reconstruction support,
    // not a second roughness convolution of the reflected scene.
    float reconstruction = footprint * inversesqrt(max(center.a, 1.0));
    float radius = clamp(reconstruction * 0.16, 0.60, 1.15);

    if (center.a <= 0.0 || alpha <= 0.005 || reconstruction * 0.22 < 1.0) return center.rgb;
    ivec2 size = textureSize(depthtex0, 0);
    vec3 face = pbrGeometryNormal(material);
    float tolerance = max(0.02, -p.viewPos.z * 0.005);
    // One-pixel reconstruction only. Fixed neighbours remove the repeated
    // taps, trigonometry and grain from a randomly rotated disk; no growing
    // roughness blur is applied to an already sampled specular lobe.
    vec3 sum = center.rgb;
    float total = 1.0;

    for (int i = 0; i < 9; i++) {
        if (i == 4) continue;
        ivec2 offset = ivec2(i % 3 - 1, i / 3 - 1);
        ivec2 tap = pixel + offset;

        if (any(lessThan(tap, ivec2(0))) || any(greaterThanEqual(tap, size))) continue;
        vec4 tapColor = texelFetch(colortex9, tap, 0);

        if (tapColor.a <= 0.0) continue;
        vec4 tapMaterial = texelFetch(colortex7, tap, 0);

        float roughnessDifference = abs(pbrSmoothness(tapMaterial) - p.smoothness);
        float normalAgreement = dot(pbrDecodeNormal(tapMaterial), p.normal);
        if (roughnessDifference > 0.12 || pbrPuddle(tapMaterial) > 0.0 || pbrMetal(tapMaterial) != pbrMetal(material) ||
            pbrGeometryNormal(tapMaterial) != face || normalAgreement < 0.9) continue;
        vec3 tapView = ToView(vec3((vec2(tap) + 0.5) / vec2(size) - pbrJitterUV(), texelFetch(depthtex0, tap, 0).r));

        if (abs(dot(tapView - p.viewPos, p.geometryNormal)) > tolerance) continue;
        float tapDistance = texelFetch(colortex10, tap, 0).r;
        if ((hitDistance >= 512.0) != (tapDistance >= 512.0)) continue;
        float relativeDistance = abs(tapDistance - hitDistance) / max(min(tapDistance, hitDistance), 1.0);
        float depthWeight = 1.0 - smoothstep(0.15 + alpha, 0.45 + alpha * 3.0, relativeDistance);
        float weight = (1.0 - roughnessDifference / 0.12) * pow8(max(normalAgreement, 0.0)) * depthWeight;
        weight *= exp2(-dot(vec2(offset), vec2(offset)) / (radius * radius));
        sum += tapColor.rgb * weight;
        total += weight;

    }

    return sum / total;
}
#endif

void main() {
    ivec2 pixel = ivec2(gl_FragCoord.xy);
    vec3 color = texelFetch(colortex0, pixel, 0).rgb;
    vec4 material = texelFetch(colortex7, pixel, 0);
    #if defined PBR_SPECULAR || defined RAIN_PUDDLES
    ivec2 size = textureSize(depthtex0, 0);
    int index = pixel.y * size.x + pixel.x;
    bool stored = index < pbrHistory.length();
    #endif
    // Water/glass has already been rasterized. Preserve its refraction metadata,
    // never interpret it as packed opaque material properties.
    float frontDepth = texelFetch(depthtex0, pixel, 0).r;
    float opaqueDepth = texelFetch(depthtex1, pixel, 0).r;
    bool translucent = frontDepth > 0.56 && frontDepth < opaqueDepth;

    #ifdef GI
    if (giParticleReactive(texelFetch(colortex11, pixel, 0).r)) {
        #if defined PBR_SPECULAR || defined RAIN_PUDDLES
        if (stored) pbrHistory[index].y = 0u;
        #endif
        // Keep the already shaded sprite and retire the obscured material.
        // The next pass must not reinterpret it as a water refraction normal.
        gl_FragData[0] = vec4(color, 1.0);
        gl_FragData[1] = vec4(0.0);
        return;
    }
    #endif

    if (translucent) {
        #if defined PBR_SPECULAR || defined RAIN_PUDDLES
        if (stored) pbrHistory[index].y = 0u;
        #endif
        gl_FragData[0] = vec4(color, 1.0);
        gl_FragData[1] = material;

        return;
    }
    #if defined PBR_SPECULAR || defined RAIN_PUDDLES
    PbrPixel p;

    if (pbrPixelSetup(texCoord, material, frontDepth, p)) {
        vec4 center = texelFetch(colortex9, pixel, 0);
        float hitDistance = texelFetch(colortex10, pixel, 0).r;
        vec3 filtered = pbrSpatialFilter(pixel, p, material, center, hitDistance);
        vec3 reflection = filtered * p.traceFade;
        vec3 incident = normalize(p.viewPos);
        vec3 sceneLinear = pow(max(color, vec3(0.0)), vec3(2.2));
        vec3 drySurface = sceneLinear + reflection * p.weight;
        float wetFresnel = 0.0204 + 0.9796 * pow5(clamp(1.0 + dot(p.normal, incident), 0.0, 1.0));
        vec3 wetSurface = mix(sceneLinear, reflection, wetFresnel);
        vec3 combined = pow(max(mix(drySurface, wetSurface, p.puddle), vec3(0.0)), vec3(1.0 / 2.2));

        // Fog is affine in the incoming colour. Its transmission does not depend on sky colour.
        vec3 dummy = vec3(0.0);
        float transmission = Fog(dummy, p.viewPos, vec3(0.0), frontDepth);
        color = mix(color, combined, clamp(transmission, 0.0, 1.0));

        // Persistent history contains only the temporal ray estimate. The
        // display gather must never feed back: recursive spatial filtering
        // broadens reflection detail further on every subsequent refresh.
        vec3 historyRadiance = center.rgb;
        if (stored) pbrHistory[index] = uvec4(packHalf2x16(historyRadiance.rg), packHalf2x16(vec2(historyRadiance.b, center.a)), floatBitsToUint(-p.viewPos.z),
            packUnorm4x8(vec4(pbrOctEncode(normalize(mat3(gbufferModelViewInverse) * p.geometryNormal)), p.smoothness, log2(1.0 + min(hitDistance, 2047.0)) / 11.0)));
    } else if (stored) pbrHistory[index].y = 0u;
    #endif
    /* RENDERTARGETS: 0,7 */
    gl_FragData[0] = vec4(color, 1.0);
    gl_FragData[1] = vec4(0.0);
}
#endif // SOLAS_REFLECTION_PREPASS

#endif

#ifdef VSH

out vec2 texCoord;

void main() {
    texCoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;

    gl_Position = ftransform();
}

#endif
