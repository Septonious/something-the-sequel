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
vec3 sunVec = normalize(mat3(gbufferModelView) * endLightDirection);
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

float pbrPixelNoise() {
    return fract(52.9829189 * fract(dot(PBR_FRAG_COORD, vec2(0.06711056, 0.00583715))));
}
#endif

#ifdef SOLAS_REFLECTION_PREPASS
#if defined PBR_SPECULAR || defined RAIN_PUDDLES
float pbrHistoryLength(float alpha, float hitDistance, int shift) {
    float motion = length(cameraPosition - previousCameraPosition);
    return max(min(32.0, 1.0 + alpha * min(hitDistance, 64.0) / max(motion, 0.0001)) / float(1 << shift), 1.0);
}

bool pbrHistoryFetch(vec3 worldPos, vec3 worldGeometry, float smoothness, out vec3 radiance, out float frames, out float hitDistance) {
    vec3 previousView = mat3(gbufferPreviousModelView) * (worldPos + (cameraPosition - previousCameraPosition)) + gbufferPreviousModelView[3].xyz;
    vec4 clip = gbufferPreviousProjection * vec4(previousView, 1.0);

    if (clip.w <= 0.0) return false;
    ivec2 size = textureSize(depthtex0, 0);
    vec2 coord = (clip.xy / clip.w * 0.5 + 0.5) * vec2(size) - 0.5;
    ivec2 base = ivec2(floor(coord));
    vec2 blend = coord - vec2(base);
    vec3 planeNormal = mat3(gbufferPreviousModelView) * worldGeometry;
    vec2 scale = vec2(gbufferPreviousProjection[0][0], gbufferPreviousProjection[1][1]);
    vec2 shift = vec2(gbufferPreviousProjection[2][0], gbufferPreviousProjection[2][1]);
    vec4 sum = vec4(0.0);
    float distanceSum = 0.0;
    float total = 0.0;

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
        vec2 ndc = (vec2(tap) + 0.5) / vec2(size) * 2.0 - 1.0;
        vec3 tapView = vec3((ndc + shift) * depth / scale, -depth);

        if (abs(dot(tapView - previousView, planeNormal)) > max(0.02, depth * 0.005)) continue;
        vec2 w = mix(1.0 - blend, blend, vec2(offset));
        float weight = w.x * w.y;
        sum += vec4(unpackHalf2x16(entry.x), blueFrames) * weight;
        distanceSum += (exp2(meta.w * 11.0) - 1.0) * weight;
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
        vec3 radiance = vec3(0.0);
        float frames = 1.0;
        bool reuse = alpha > 0.005 && pbrHistoryFetch(p.worldPos, worldGeometry, p.smoothness, radiance, frames, hitDistance);
        float footprint = alpha * hitDistance / max(-p.viewPos.z, 0.5) * gbufferProjection[1][1] * viewHeight * 0.5;
        bool wide = reuse && footprint >= 1.0;
        int shift = alpha >= 0.25 ? 3 : (alpha >= 0.05 ? 2 : (alpha >= 0.01 && wide ? 1 : 0));
        int xBits = shift - shift / 2;
        int phase = shift == 1 ? ((pixel.x + pixel.y) & 1) : ((pixel.x & ((1 << xBits) - 1)) | ((pixel.y & ((1 << (shift / 2)) - 1)) << xBits));

        if (!reuse || phase == (frameCounter & ((1 << shift) - 1))) {
            int rays = p.smoothness > 0.88 || p.puddle > 0.0 || maxOf(p.weight) < 0.035 ? 1 : PBR_REFLECTION_SAMPLES;
            vec2 noise = fract(vec2(pbrPixelNoise(), Bayer16(PBR_FRAG_COORD)) + vec2(0.7548776662, 0.5698402910) * float((frameCounter >> shift) & 4095));
            vec3 traced = vec3(0.0);
            float traceDistance = 0.0;

            for (int i = 0; i < rays; i++) {
                float visibility;
                vec2 u = fract(noise + vec2(float(i) / float(rays), float(i) * 0.618034));
                vec3 direction = p.puddle > 0.0 ? pbrReflectionDirection(worldIncident, worldShading, worldGeometry) : pbrRoughDirection(worldIncident, worldShading, worldGeometry, p.smoothness, vec2(u.x * 0.8, u.y), visibility);
                #ifdef WORLD_SPACE_REFLECTIONS
                traced += pbrWorldRay(p.worldPos, worldGeometry, direction, pbrSky(material), p.puddle > 0.0 ? 0.0 : 1.0 - p.smoothness);
                traceDistance += pbrRayDistance;
                #else
                traced += pbrSkyRadiance(direction, pbrSky(material));
                traceDistance += 1024.0;
                #endif
            }

            traced /= float(rays);
            traceDistance /= float(rays);
            float limit = pbrHistoryLength(alpha, traceDistance, shift);
            frames = reuse ? min(frames + 1.0, limit) : 1.0;

            if (reuse) traced *= min(1.0,(dot(radiance, vec3(0.2126, 0.7152, 0.0722)) + 0.01) * (1.0 + 16.0 * frames) / max(dot(traced, vec3(0.2126, 0.7152, 0.0722)), 0.000001));
            radiance = reuse ? mix(radiance, traced, 1.0 / frames) : traced;
            hitDistance = traceDistance;
        }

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
    float footprint = alpha * hitDistance / max(-p.viewPos.z, 0.5) * gbufferProjection[1][1] * viewHeight * 0.5;
    float radius = min(footprint * inversesqrt(max(center.a, 1.0)), 24.0);

    if (radius < 1.0) return center.rgb;
    ivec2 size = textureSize(depthtex0, 0);
    vec3 face = pbrGeometryNormal(material);
    float tolerance = max(0.02, -p.viewPos.z * 0.005);
    float angle = 6.28318531 * fract(pbrPixelNoise() + 0.618034 * float(frameCounter & 4095));
    vec3 sum = center.rgb;
    float total = 1.0;

    for (int i = 0; i < 8; i++) {
        float r = radius * sqrt((float(i) + 0.5) / 8.0);
        float a = angle + float(i) * 2.39996323;

        for (int attempt = 0; attempt < 3; attempt++) {
        ivec2 tap = pixel + ivec2(round(r * vec2(cos(a), sin(a))));
        r *= 0.4;

        if (tap == pixel) break;

        if (any(lessThan(tap, ivec2(0))) || any(greaterThanEqual(tap, size))) continue;
        vec4 tapColor = texelFetch(colortex9, tap, 0);

        if (tapColor.a <= 0.0) continue;
        vec4 tapMaterial = texelFetch(colortex7, tap, 0);

        if (abs(pbrSmoothness(tapMaterial) - p.smoothness) > 0.1 || pbrPuddle(tapMaterial) > 0.0 ||
            pbrGeometryNormal(tapMaterial) != face || dot(pbrDecodeNormal(tapMaterial), p.normal) < 0.8) continue;
        vec3 tapView = ToView(vec3((vec2(tap) + 0.5) / vec2(size) - pbrJitterUV(), texelFetch(depthtex0, tap, 0).r));

        if (abs(dot(tapView - p.viewPos, p.geometryNormal)) > tolerance) continue;
        sum += tapColor.rgb;
        total += 1.0;

        break;
        }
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
        vec3 combined = pow(max(pow(max(color, vec3(0.0)), vec3(2.2)) + reflection * p.weight, vec3(0.0)), vec3(1.0 / 2.2));
        float wetFresnel = 0.15 + 0.85 * pow3(clamp(1.0 + dot(p.normal, incident), 0.0, 1.0));
        combined = mix(combined, pow(max(reflection, vec3(0.0)), vec3(1.0 / 2.2)), wetFresnel * p.puddle);

        // Fog is affine in the incoming colour. Its transmission does not depend on sky colour.
        vec3 dummy = vec3(0.0);
        float transmission = Fog(dummy, p.viewPos, vec3(0.0), frontDepth);
        color = mix(color, combined, clamp(transmission, 0.0, 1.0));

        if (stored) pbrHistory[index] = uvec4(packHalf2x16(filtered.rg), packHalf2x16(vec2(filtered.b, center.a)), floatBitsToUint(-p.viewPos.z),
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
