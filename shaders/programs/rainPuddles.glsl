#include "/lib/common.glsl"

#if defined FSH || defined SOLAS_REFLECTION_PREPASS

#ifdef SOLAS_REFLECTION_PREPASS
layout(local_size_x = 8, local_size_y = 8) in;
// Iris parses both dispatch dimensions as explicit numeric literals.
const vec2 workGroupsRender = vec2(1.0, 1.0);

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
#ifndef SOLAS_REFLECTION_PREPASS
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

float pbrFilterRadius(float smoothness, float puddle, bool metal, float hitDistance, float viewDepth) {
    float alpha = puddle > 0.0 ? 0.0 : pow2(1.0 - smoothness);
    float footprint = pbrReflectionFootprint(alpha, hitDistance, viewDepth);
    float limit = metal ? mix(1.45, 0.35, smoothstep(0.45, 0.88, smoothness)) : 2.0;
    return min(footprint * (metal ? 0.045 : 0.060), limit);
}

bool pbrFilterActive(float smoothness, float radius) {
    if (smoothness >= 0.88 || radius < 0.35) return false;
    // If even the nearest neighbor fails the unchanged kernel cutoff, the
    // original resolve returns the center exactly. Do not enter the gather.
    return exp2(-2.0 / (radius * radius)) >= 0.001;
}

vec3 pbrGeometryAt(vec2 uv, vec4 material, vec3 viewPos, vec3 normal) {
    vec3 geometry = normal;
    #ifdef WORLD_SPACE_REFLECTIONS
    vec3 faceNormal = pbrGeometryNormal(material);

    if (faceNormal != vec3(0.0)) geometry = normalize(mat3(gbufferModelView) * faceNormal);
    else {
        vec2 stepUV = 1.0 / vec2(textureSize(depthtex0, 0));
        vec2 left = uv - vec2(stepUV.x, 0.0), right = uv + vec2(stepUV.x, 0.0);
        vec2 down = uv - vec2(0.0, stepUV.y), up = uv + vec2(0.0, stepUV.y);
        vec3 dx0 = viewPos - ToView(vec3(left - pbrJitterUV(), texture2D(depthtex0, left).r));
        vec3 dx1 = ToView(vec3(right - pbrJitterUV(), texture2D(depthtex0, right).r)) - viewPos;
        vec3 dy0 = viewPos - ToView(vec3(down - pbrJitterUV(), texture2D(depthtex0, down).r));
        vec3 dy1 = ToView(vec3(up - pbrJitterUV(), texture2D(depthtex0, up).r)) - viewPos;
        vec3 geo = cross(dot(dx0, dx0) < dot(dx1, dx1) ? dx0 : dx1, dot(dy0, dy0) < dot(dy1, dy1) ? dy0 : dy1);

        if (dot(geo, geo) > 0.000000000001) {
            geo = normalize(geo);
            if (dot(geo, normalize(viewPos)) > 0.0) geo = -geo;
            if (dot(geo, normal) > 0.65) geometry = geo;
        }
    }
    #endif
    return geometry;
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
    p.weight = pbrReflectionWeight(pbrDecodeF0(material), p.normal, p.viewPos, p.smoothness, metal);
    p.traceFade = p.puddle > 0.0 ? 1.0 : smoothstep(0.004, 0.018, maxOf(p.weight));

    if (p.traceFade <= 0.0) return false;
    p.geometryNormal = pbrGeometryAt(uv, material, p.viewPos, p.normal);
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
void main() {
    pbrPixel = ivec2(gl_GlobalInvocationID.xy);
    ivec2 screenSize = textureSize(depthtex0, 0);

    if (any(greaterThanEqual(pbrPixel, screenSize))) return;
    vec2 uv = (vec2(pbrPixel) + 0.5) / vec2(screenSize);
    vec4 result = vec4(0.0);
    float hitDistance = 0.0;
    #if defined PBR_SPECULAR || defined RAIN_PUDDLES
    vec4 material = texelFetch(colortex7, pbrPixel, 0);
    float depth = texelFetch(depthtex0, pbrPixel, 0).r;
    PbrPixel p;

    if (!(depth > 0.56 && depth < texelFetch(depthtex1, pbrPixel, 0).r) && pbrPixelSetup(uv, material, depth, p)) {
        vec3 worldIncident = normalize(mat3(gbufferModelViewInverse) * normalize(p.viewPos));
        vec3 worldShading = normalize(mat3(gbufferModelViewInverse) * p.normal);
        vec3 worldGeometry = normalize(mat3(gbufferModelViewInverse) * p.geometryNormal);
        vec3 direction = pbrReflectionDirection(worldIncident, worldShading, worldGeometry);

        // Trace the stable reflected image once using the already generated
        // shading normal. Roughness is applied only by the bounded resolve
        // filter below; random ray directions made small lamps sparkle.
        // Every pixel reads current radiance, so there is no stale reflected
        // light, reprojection blur, or accumulated reflection trail.
        vec3 radiance;
        #ifdef WORLD_SPACE_REFLECTIONS
        radiance = pbrWorldRay(p.worldPos, worldGeometry, direction, pbrSky(material), p.puddle > 0.0 ? 0.0 : 1.0 - p.smoothness);
        hitDistance = pbrRayDistance;
        #else
        radiance = pbrSkyRadiance(direction, pbrSky(material));
        hitDistance = 1024.0;
        #endif

        if (!any(isnan(radiance)) && !any(isinf(radiance)))
            result = vec4(clamp(radiance, vec3(0.0), vec3(65504.0)), 1.0);
    }
    #endif
    imageStore(colorimg9, pbrPixel, result);
    imageStore(colorimg10, pbrPixel, vec4(hitDistance, 0.0, 0.0, 1.0));
}

#else
#if defined PBR_SPECULAR || defined RAIN_PUDDLES
vec3 pbrSpatialFilter(ivec2 pixel, PbrPixel p, vec4 material, vec4 center, float hitDistance) {
    float radius = pbrFilterRadius(p.smoothness, p.puddle, pbrMetal(material), hitDistance, -p.viewPos.z);
    if (center.a <= 0.0 || !pbrFilterActive(p.smoothness, radius)) return center.rgb;

    float alpha = p.puddle > 0.0 ? 0.0 : pow2(1.0 - p.smoothness);
    ivec2 size = textureSize(depthtex0, 0);
    vec3 face = pbrGeometryNormal(material);
    vec3 centerF0 = pbrDecodeF0(material);
    uint centerProperties = pbrProperties(material);
    uint centerReflectance = pbrReflectance(material);
    float sameNormalAgreement = dot(p.normal, p.normal);
    float tolerance = max(0.02, -p.viewPos.z * 0.005);

    // There are only five distinct weights in the original bounded kernel.
    vec4 kernels = exp2(vec4(-2.0, -4.0, -8.0, -10.0) / (radius * radius));
    float cornerKernel = exp2(-16.0 / (radius * radius));
    int support = radius > 0.8 ? 2 : 1;
    vec3 sum = center.rgb;
    float total = 1.0;

    for (int y = -2; y <= 2; y++) {
        if (abs(y) > support) continue;
        for (int x = -2; x <= 2; x++) {
            if (abs(x) > support || (x == 0 && y == 0)) continue;
            int distance2 = x * x + y * y;
            float kernel = distance2 == 1 ? kernels.x :
                          (distance2 == 2 ? kernels.y :
                          (distance2 == 4 ? kernels.z :
                          (distance2 == 5 ? kernels.w : cornerKernel)));
            if (kernel < 0.001) continue;
            ivec2 tap = pixel + ivec2(x, y);
            if (any(lessThan(tap, ivec2(0))) || any(greaterThanEqual(tap, size))) continue;
            // Reject packed, incompatible materials before fetching radiance,
            // depth or hit distance. No accepted original tap is removed.
            vec4 tapMaterial = texelFetch(colortex7, tap, 0);
            uint tapProperties = pbrProperties(tapMaterial);
            float roughnessDifference = abs(pbrSmoothness(tapMaterial) - p.smoothness);
            if (roughnessDifference > 0.08 || (tapProperties & 57344u) != 0u ||
                (tapProperties & 128u) != (centerProperties & 128u)) continue;

            uint tapReflectance = pbrReflectance(tapMaterial);
            bool sameNormal = tapMaterial.gb == material.gb &&
                (tapReflectance & 32768u) == (centerReflectance & 32768u);
            float normalAgreement = sameNormal ? sameNormalAgreement : dot(pbrDecodeNormal(tapMaterial), p.normal);
            if (normalAgreement < 0.97 || (!sameNormal && pbrGeometryNormal(tapMaterial) != face)) continue;

            // Matching packed channels let us reuse the center normal and F0.
            if ((tapReflectance & 32767u) != (centerReflectance & 32767u) &&
                maxOf(abs(pbrDecodeF0(tapMaterial) - centerF0)) > 0.06) continue;

            vec4 tapColor = texelFetch(colortex9, tap, 0);
            if (tapColor.a <= 0.0) continue;

            vec3 tapView = ToView(vec3((vec2(tap) + 0.5) / vec2(size) - pbrJitterUV(), texelFetch(depthtex0, tap, 0).r));
            if (abs(dot(tapView - p.viewPos, p.geometryNormal)) > tolerance) continue;

            float tapDistance = texelFetch(colortex10, tap, 0).r;
            if ((hitDistance >= 512.0) != (tapDistance >= 512.0)) continue;
            float relativeDistance = abs(tapDistance - hitDistance) / max(min(tapDistance, hitDistance), 1.0);
            float depthWeight = 1.0 - smoothstep(0.15 + alpha, 0.45 + alpha * 3.0, relativeDistance);
            float weight = kernel * (1.0 - roughnessDifference / 0.08)
                         * pow16(max(normalAgreement, 0.0)) * depthWeight;
            sum += tapColor.rgb * weight;
            total += weight;
        }
    }

    vec3 filtered = sum / total;

    // Retain half-float reconstruction precision without a full-frame scratch
    // write, dispatch, synchronization barrier and texture read. Texture-format
    // conversion can use a different rounding mode from packHalf2x16.
    return vec3(unpackHalf2x16(packHalf2x16(filtered.rg)),
        unpackHalf2x16(packHalf2x16(vec2(filtered.b, 0.0))).x);
}
#endif

void main() {
    ivec2 pixel = ivec2(gl_FragCoord.xy);
    vec3 color = texelFetch(colortex0, pixel, 0).rgb;
    vec4 material = texelFetch(colortex7, pixel, 0);
    // Water/glass has already been rasterized. Preserve its refraction metadata,
    // never interpret it as packed opaque material properties.
    float frontDepth = texelFetch(depthtex0, pixel, 0).r;
    float opaqueDepth = texelFetch(depthtex1, pixel, 0).r;
    bool translucent = frontDepth > 0.56 && frontDepth < opaqueDepth;

    #ifdef GI
    if (giParticleReactive(texelFetch(colortex11, pixel, 0).r)) {
        // Keep the already shaded sprite and retire the obscured material.
        // The next pass must not reinterpret it as a water refraction normal.
        gl_FragData[0] = vec4(color, 1.0);
        gl_FragData[1] = vec4(0.0);
        return;
    }
    #endif

    if (translucent) {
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

    }
    #endif
    /* RENDERTARGETS: 0,7 */
    gl_FragData[0] = vec4(color, 1.0);
    gl_FragData[1] = vec4(0.0);
}
#endif // Reflection trace or composition

#endif

#ifdef VSH

out vec2 texCoord;

void main() {
    texCoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;

    gl_Position = ftransform();
}

#endif
