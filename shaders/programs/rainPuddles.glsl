#include "/lib/common.glsl"

#ifdef FSH

in vec2 texCoord;

uniform int isEyeInWater;
uniform int frameCounter;

uniform float far, viewHeight;
uniform float frameTimeCounter, rainStrength;
uniform float timeAngle, timeBrightness, wetness;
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
uniform float shadowFade;

uniform sampler2D shadowtex1, colortex12, reflectionAtlas;
uniform usampler3D voxelGiSampler, quadPoolSampler, quadHashSampler, lightGridSampler;
uniform sampler3D floodfillSampler, floodfillSamplerCopy;
uniform sampler3D giCacheSampler;

uniform mat4 shadowProjection, shadowModelView;
#endif

const vec2 sunRotationData = vec2(cos(sunPathRotation * 0.01745329251994), -sin(sunPathRotation * 0.01745329251994));
float fractTimeAngle = fract(timeAngle - 0.25);
float ang = (fractTimeAngle + (cos(fractTimeAngle * 3.14159265358979) * -0.5 + 0.5 - fractTimeAngle) / 3.0) * 6.28318530717959;
vec3 sunVec = normalize((gbufferModelView * vec4(vec3(-sin(ang), cos(ang) * sunRotationData) * 2000.0, 1.0)).xyz);

vec3 upVec = normalize(gbufferModelView[1].xyz);

float eBS = eyeBrightnessSmooth.y / 240.0;
float caveFactor = mix(clamp((cameraPosition.y - 56.0) / 16.0, float(sign(isEyeInWater)), 1.0), 1.0, eBS);
float sunVisibility = clamp((dot( sunVec, upVec) + 0.15) * 3.0, 0.0, 1.0);
float moonVisibility = clamp((dot(-sunVec, upVec) + 0.15) * 3.0, 0.0, 1.0);

#ifdef WORLD_SPACE_REFLECTIONS
vec3 lightVec = sunVec * ((timeAngle < 0.5325 || timeAngle > 0.9675) ? 1.0 : -1.0);
#endif

#include "/lib/util/bayerDithering.glsl"
#include "/lib/util/ToView.glsl"
#include "/lib/util/ToWorld.glsl"
#include "/lib/color/lightColor.glsl"
#include "/lib/atmosphere/sky.glsl"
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
    if (cached.a < 0.0 || (ivec2(gl_FragCoord.xy) & 1) == ivec2(frameCounter & 1, (frameCounter >> 1) & 1)) giWantedMark(cell);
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
}

#ifdef GI_SHARED_REFLECTIONS_ACTIVE
#include "/lib/pbr/sharedReflection.glsl"
#endif

#ifdef SOLAS_REFLECTION_PREPASS
void main() {
    /* RENDERTARGETS: 9 */
    gl_FragData[0] = vec4(0.0);
    #ifdef GI_SHARED_REFLECTIONS_ACTIVE
    ivec2 pixel = ivec2(gl_FragCoord.xy) * 2;
    ivec2 size = textureSize(depthtex0, 0);
    if (any(greaterThanEqual(pixel, size))) return;
    vec4 material = texelFetch(colortex7, pixel, 0);
    if (!pbrSharedEligible(material)) return;
    float depth = texelFetch(depthtex0, pixel, 0).r;
    if (depth <= 0.56 || depth >= 1.0 || depth < texelFetch(depthtex1, pixel, 0).r) return;
    vec3 viewPos = ToView(vec3((vec2(pixel) + 0.5) / vec2(size) - pbrJitterUV(), depth));
    vec3 normal = pbrDecodeNormal(material);
    float smoothness = pbrSmoothness(material);
    if (maxOf(pbrReflectionWeight(pbrDecodeF0(material), normal, viewPos, smoothness)) <= 0.004) return;
    vec3 geometry = pbrGeometryNormal(material);
    vec3 worldPos = ToWorld(viewPos);
    vec3 incident = normalize(mat3(gbufferModelViewInverse) * normalize(viewPos));
    vec3 shading = normalize(mat3(gbufferModelViewInverse) * normal);
    vec3 direction = pbrReflectionDirection(incident, shading, geometry);
    vec3 reflection = pbrWorldRay(worldPos, geometry, direction, pbrSky(material), 1.0 - smoothness);
    if (!any(isnan(reflection)) && !any(isinf(reflection)))
        gl_FragData[0] = vec4(clamp(reflection, vec3(0.0), vec3(65504.0)), 1.0);
    #endif
}
#else
void main() {
    ivec2 pixel = ivec2(gl_FragCoord.xy);
    vec3 color = texelFetch(colortex0, pixel, 0).rgb;
    vec4 material = texelFetch(colortex7, pixel, 0);
    // Water/glass has already been rasterized. Preserve its refraction metadata,
    // never interpret it as packed opaque material properties.
    float frontDepth = texelFetch(depthtex0,pixel,0).r;
    float opaqueDepth = texelFetch(depthtex1,pixel,0).r;
    bool translucent = frontDepth > 0.56 && frontDepth < opaqueDepth;
    if (translucent) {
        gl_FragData[0]=vec4(color,1.0);
        gl_FragData[1]=material;
        return;
    }
    float smoothness = pbrSmoothness(material);
    float puddle = pbrPuddle(material);
    #ifndef GENERATED_SPECULAR
    smoothness = 0.0;
    #endif
    #ifndef RAIN_PUDDLES
    puddle = 0.0;
    #endif
    if (smoothness > 0.10 || puddle > 0.0) {
        float z0 = frontDepth;
        if (z0 > 0.56 && z0 < 1.0) {
            vec3 viewPos = ToView(vec3(texCoord - pbrJitterUV(), z0));
            vec3 worldPos = ToWorld(viewPos);
            vec3 normal = pbrDecodeNormal(material);
            vec3 incident = normalize(viewPos);
            vec3 weight = pbrReflectionWeight(pbrDecodeF0(material), normal, viewPos, smoothness);
            float traceFade = puddle > 0.0 ? 1.0 : smoothstep(0.004, 0.018, maxOf(weight));
            if (traceFade > 0.0) {
                vec3 geometryNormal = normal;
                #ifdef WORLD_SPACE_REFLECTIONS
                vec3 faceNormal = pbrGeometryNormal(material);
                if (faceNormal != vec3(0.0)) geometryNormal = normalize(mat3(gbufferModelView) * faceNormal);
                else {
                // Fallback for non-axis-aligned geometry and entities.
                vec2 stepUV = 1.0 / vec2(textureSize(depthtex0, 0));
                vec2 left = texCoord - vec2(stepUV.x, 0.0), right = texCoord + vec2(stepUV.x, 0.0);
                vec2 down = texCoord - vec2(0.0, stepUV.y), up = texCoord + vec2(0.0, stepUV.y);
                vec3 dx0 = viewPos - ToView(vec3(left - pbrJitterUV(), texture2D(depthtex0, left).r));
                vec3 dx1 = ToView(vec3(right - pbrJitterUV(), texture2D(depthtex0, right).r)) - viewPos;
                vec3 dy0 = viewPos - ToView(vec3(down - pbrJitterUV(), texture2D(depthtex0, down).r));
                vec3 dy1 = ToView(vec3(up - pbrJitterUV(), texture2D(depthtex0, up).r)) - viewPos;
                vec3 geo = cross(dot(dx0, dx0) < dot(dx1, dx1) ? dx0 : dx1, dot(dy0, dy0) < dot(dy1, dy1) ? dy0 : dy1);
                if (dot(geo, geo) > 0.000000000001) {
                    geo = normalize(geo);
                    if (dot(geo, incident) > 0.0) geo = -geo;
                    if (dot(geo, normal) > 0.65) geometryNormal = geo;
                }
                }
                #endif
                if (puddle > 0.0) {
                    vec2 ripples = getRainRipples((worldPos.xz + cameraPosition.xz) * 4.0) * rainStrength * (1.0 - smoothstep(16.0, 40.0, length(worldPos)));
                    normal = normalize(mat3(gbufferModelView) * vec3(-ripples.x * 0.15, 1.0, -ripples.y * 0.15));
                    geometryNormal = upVec;
                }
                vec3 worldGeometry = normalize(mat3(gbufferModelViewInverse) * geometryNormal);
                vec3 worldDirection = normalize(mat3(gbufferModelViewInverse) * reflect(incident, normal));
                #ifdef WORLD_SPACE_REFLECTIONS
                worldDirection = normalize(mat3(gbufferModelViewInverse) * pbrReflectionDirection(incident, normal, geometryNormal));
                #endif
                if (puddle > 0.0) weight = clamp(pbrFresnel(pbrDecodeF0(material), normal, viewPos) * SPECULAR_STRENGTH, 0.0, 1.0);
                vec3 reflection = vec3(0.0);
                #ifdef WORLD_SPACE_REFLECTIONS
                int rays = smoothness > 0.88 || puddle > 0.0 || maxOf(weight) < 0.035 ? 1 : PBR_REFLECTION_SAMPLES;
                vec3 worldIncident = normalize(mat3(gbufferModelViewInverse) * incident);
                vec3 worldShading = normalize(mat3(gbufferModelViewInverse) * normal);
                bool sharedHit = false;
                #ifdef GI_SHARED_REFLECTIONS_ACTIVE
                sharedHit = pbrSharedEligible(material) && pbrSharedResolve(pixel, material, viewPos, normal, geometryNormal, reflection);
                #endif
                if (!sharedHit) for (int i = 0; i < rays; i++) {
                    float rayVisibility;
                    vec3 direction = pbrRoughDirection(worldIncident, worldShading, worldGeometry, smoothness, i, rays, rayVisibility);
                    if (rayVisibility > 0.0) reflection += pbrWorldRay(worldPos, worldGeometry, direction, pbrSky(material), puddle > 0.0 ? 0.0 : 1.0 - smoothness) * rayVisibility;
                }
                reflection *= traceFade / float(rays);
                #else
                reflection = pbrSkyRadiance(worldDirection, pbrSky(material)) * traceFade;
                #endif
                vec3 combined = pow(max(pow(max(color, vec3(0.0)), vec3(2.2)) + reflection * weight, vec3(0.0)), vec3(1.0 / 2.2));
                float wetFresnel = 0.15 + 0.85 * pow3(clamp(1.0 + dot(normal, incident), 0.0, 1.0));
                combined = mix(combined, pow(max(reflection, vec3(0.0)), vec3(1.0 / 2.2)), wetFresnel * puddle);
                // Fog is affine in the incoming colour. Its transmission does not depend on sky colour.
                vec3 dummy = vec3(0.0);
                float transmission = Fog(dummy, viewPos, vec3(0.0), z0);
                color = mix(color, combined, clamp(transmission, 0.0, 1.0));
            }
        }
    }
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
