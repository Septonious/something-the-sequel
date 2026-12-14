#define GBUFFERS_HAND

#include "/lib/common.glsl"

#ifdef FSH

// VSH Data //
in vec4 color;
in vec3 normal;
in vec3 handViewPos;
in vec2 texCoord, lmCoord;
#ifdef LABPBR_NORMALS
in vec3 tangent, binormal;
#endif

// Uniforms //
uniform int isEyeInWater;
uniform int frameCounter;
#ifdef IS_IRIS
uniform int currentRenderedItemId;
#endif

uniform float frameTimeCounter;
uniform float viewWidth, viewHeight;
uniform float blindFactor, nightVision;
#if MC_VERSION >= 11900
uniform float darknessFactor;
#endif

#ifdef OVERWORLD
uniform float wetness;
uniform float shadowFade;
uniform float timeAngle, timeBrightness;
#endif

uniform ivec2 eyeBrightnessSmooth;
uniform vec3 cameraPosition;
uniform vec4 lightningBoltPosition;

uniform sampler2D texture, noisetex;
#if defined LABPBR_SPECULAR || defined LABPBR_NORMALS
uniform sampler2D specular;
#endif
#ifdef LABPBR_NORMALS
uniform sampler2D normals;
#endif

#ifdef VX_SUPPORT
uniform sampler3D floodfillSampler, floodfillSamplerCopy;
uniform usampler3D voxelSampler;
#endif

uniform mat4 gbufferProjectionInverse;
uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;
uniform mat4 shadowProjection;
uniform mat4 shadowModelView;

// Global Variables //
#include "/lib/lighting/frameLighting.glsl"

// Includes //
#include "/lib/util/bayerDithering.glsl"
#include "/lib/util/transformMacros.glsl"
#include "/lib/util/ToNDC.glsl"
#include "/lib/util/ToWorld.glsl"
#include "/lib/util/ToShadow.glsl"
#include "/lib/color/lightColor.glsl"

#ifdef VX_SUPPORT
#include "/lib/vx/blocklightColor.glsl"
#include "/lib/vx/voxelization.glsl"
#endif

#include "/lib/pbr/ggx.glsl"
#include "/lib/lighting/lightning.glsl"
#include "/lib/lighting/shadows.glsl"
#include "/lib/lighting/gbuffersLighting.glsl"
#if (defined GENERATED_EMISSION || defined GENERATED_SPECULAR) && defined IS_IRIS
#include "/lib/pbr/generatedPBR.glsl"
#endif
#if defined LABPBR_SPECULAR || defined LABPBR_NORMALS
#include "/lib/pbr/labPBR.glsl"
#endif
#ifdef GENERATED_MATERIAL_DATA
#include "/lib/pbr/generatedMaterialData.glsl"
#endif
#if defined PBR_SPECULAR && defined WORLD_SPACE_REFLECTIONS
uniform float near;
uniform sampler2D reflectionAtlas;
uniform mat4 gbufferProjection;
uniform usampler3D voxelGiSampler, quadPoolSampler, quadHashSampler, lightGridSampler;
uniform sampler3D giCacheSampler;
#if !defined SHADOW_COLOR && !defined VPS
uniform sampler2D shadowtex1;
#endif
#include "/lib/vx/giVoxel.glsl"
#include "/lib/vx/giWanted.glsl"
vec4 giCacheFetch(ivec3 cell) {
    if (any(lessThan(cell, ivec3(0))) || any(greaterThanEqual(cell, ivec3(voxelVolumeSize)))) return vec4(0.0, 0.0, 0.0, -1.0);
    vec4 cached = texelFetch(giCacheSampler, giCacheAddressAt(cell, frameCounter), 0);

    // Wanted bits persist across 32-frame banks; stagger refreshes of valid hits.
    if (cached.a < 0.0 || (ivec2(gl_FragCoord.xy) & 1) == ivec2(frameCounter & 1,(frameCounter >> 1) & 1)) giWantedMark(cell);

    return cached;
}
#define GENERATED_REFLECTION_TRACE
#include "/lib/vx/giTrace.glsl"
#include "/lib/util/ToView.glsl"
#include "/lib/util/ToScreen.glsl"
#include "/lib/vx/reflectionTrace.glsl"
#include "/lib/vx/reflectionAlbedo.glsl"
#include "/lib/pbr/generatedReflection.glsl"
#include "/lib/atmosphere/skyCapture.glsl"
vec3 pbrSkyRadiance(vec3 direction, float sky) {
    #ifdef END
    sky = 1.0;
    #endif
    return pow(max(getSkyCapture(direction), vec3(0.0)), vec3(2.2)) * pow4(sky) * float(isEyeInWater == 0);
}
#endif


// Main //
void main() {
    vec4 albedo = texture2D(texture, texCoord) * color;

    if (albedo.a <= 0.005) discard;

    vec2 lightmap = clamp(lmCoord, vec2(0.0), vec2(1.0));
    vec3 newNormal = normal;
    #if defined LABPBR_SPECULAR || defined LABPBR_NORMALS
    vec4 specularMap = texture2D(specular, texCoord);
    #endif
    #ifdef LABPBR_NORMALS
    vec4 normalMap = texture2D(normals, texCoord);

    if (labPBRMaterial(specularMap, normalMap)) newNormal = labPBRNormal(normalMap, normal, tangent, binormal);
    #endif
    vec3 screenPos = vec3(gl_FragCoord.xy / vec2(viewWidth, viewHeight), gl_FragCoord.z + 0.38);
    vec3 viewPos = handViewPos;
    vec3 worldPos = ToWorld(viewPos);

    float subsurface = 0.0;
    float emission = 0.0, smoothness = 0.0, metalness = 0.0, f0 = 0.04;
    #if (defined GENERATED_EMISSION || defined GENERATED_SPECULAR) && defined IS_IRIS
    generateIPBR(albedo, worldPos, viewPos, lightmap, emission, smoothness, metalness, subsurface);
    smoothness = clamp(smoothness, 0.0, 0.95) * (1.0 - emission);
    metalness = clamp(metalness, 0.0, 1.0) * (1.0 - emission);
    #endif
    #ifdef LABPBR_SPECULAR
    if (specularMap != vec4(0.0)) labPBRSpecular(specularMap, smoothness, metalness, f0);
    #endif
    #ifdef GENERATED_MATERIAL_DATA
    vec3 reflectance = pbrF0(albedo.rgb, metalness, f0);
    #endif
    #ifndef WORLD_SPACE_REFLECTIONS
    metalness = 0.0;
    #endif

    float NoU = clamp(dot(newNormal, upVec), -1.0, 1.0);
    float NoL = clamp(dot(newNormal, lightVec), 0.0, 1.0);
    float NoE = clamp(dot(newNormal, eastVec), -1.0, 1.0);

    vec3 shadow = vec3(0.0);

    // Reduce only visible hand emission, not the held light cast on the world.
    emission *= 0.5;
    gbuffersLighting(albedo, screenPos, viewPos, worldPos, newNormal, shadow, lightmap, NoU, NoL, NoE, subsurface, emission, smoothness, metalness, smoothness > 0.0 ? f0 : 0.0);

    #if defined PBR_SPECULAR && defined WORLD_SPACE_REFLECTIONS
    vec3 weight = pbrReflectionWeight(reflectance, newNormal, viewPos, smoothness, metalness > 0.5);
    float traceFade = smoothstep(0.004, 0.018, maxOf(weight));

    if ((smoothness > 0.01 || metalness > 0.5) && traceFade > 0.0) {
        vec3 geometry = normalize(mat3(gbufferModelViewInverse) * normal);
        vec3 incident = normalize(mat3(gbufferModelViewInverse) * normalize(viewPos));
        vec3 shading = normalize(mat3(gbufferModelViewInverse) * newNormal);
        vec3 reflection = vec3(0.0);
        int rays = smoothness > 0.88 || maxOf(weight) < 0.035 ? 1 : PBR_REFLECTION_SAMPLES;

        for (int i = 0; i < rays; i++) {
            float rayVisibility = 1.0;

            // Stable quadrature for the forward hand path. Even the one-ray
            // preset uses the rough lobe and its atlas footprint; sample count
            // must not silently turn every held material into a mirror.
            vec3 ray = pbrRoughDirection(incident, shading, geometry, smoothness,
                vec2((float(i) + 0.5) / float(rays), fract((float(i) + 0.5) * 0.381966011)), rayVisibility);

            if (rayVisibility > 0.0) reflection += pbrWorldRay(worldPos, geometry, ray, lightmap.y, 1.0 - smoothness) *
                pbrSampleResponse(reflectance, incident, ray, rayVisibility, smoothness, metalness > 0.5);
        }

        reflection /= float(rays);
        albedo.rgb = pow(max(pow(albedo.rgb, vec3(2.2)) + reflection * traceFade, vec3(0.0)), vec3(1.0 / 2.2));
    }
    #endif
    #ifdef GENERATED_MATERIAL_DATA
    /* RENDERTARGETS: 0,9,10,11,13,7,4 */
    gl_FragData[5] = vec4(0.0);
    #else
    /* RENDERTARGETS: 0,9,10,11,13,4 */
    #endif
    gl_FragData[0] = albedo;
    gl_FragData[1] = vec4(0.0);
    gl_FragData[2] = vec4(0.0);
    gl_FragData[3] = vec4(0.0);
    gl_FragData[4] = vec4(0.0);
    #ifdef GENERATED_MATERIAL_DATA
    gl_FragData[6] = vec4(0.0);
    #else
    gl_FragData[5] = vec4(0.0);
    #endif
}

#endif


//**//**//**//**//**//**//**//**//**//**//**//**//**//**//


#ifdef VSH

// VSH Data //
out vec4 color;
out vec3 normal;
out vec3 handViewPos;
out vec2 texCoord, lmCoord;
#ifdef LABPBR_NORMALS
out vec3 tangent, binormal;
attribute vec4 at_tangent;
#endif

// Main //
void main() {
    texCoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;

    lmCoord = (gl_TextureMatrix[1] * gl_MultiTexCoord1).xy;
    lmCoord = clamp((lmCoord - 0.03125) * 1.06667, vec2(0.0), vec2(0.9333, 1.0));

    color = gl_Color;

    normal = normalize(gl_NormalMatrix * gl_Normal);
    #ifdef LABPBR_NORMALS
    tangent = normalize(gl_NormalMatrix * at_tangent.xyz);
    binormal = normalize(gl_NormalMatrix * cross(at_tangent.xyz, gl_Normal.xyz) * at_tangent.w);
    #endif

    handViewPos = (gl_ModelViewMatrix * gl_Vertex).xyz;
    gl_Position = ftransform();
}

#endif
