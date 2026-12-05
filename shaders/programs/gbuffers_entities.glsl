#define GBUFFERS_ENTITIES

#include "/lib/common.glsl"

#if defined SOLAS_FORWARD_TRANSLUCENT || !defined DEFERRED_ENTITIES || !defined IRIS_FEATURE_ENTITY_TRANSLUCENT
#define SOLAS_FORWARD_ENTITY
#endif

#ifdef FSH

// VSH Data //
in vec4 color;
in vec3 normal;
in vec2 texCoord, lmCoord;
#if defined GI && defined GI_DYNAMIC_LIGHTS
in vec3 dynamicEntityViewPos;
#endif
#ifdef LABPBR_NORMALS
in vec3 tangent, binormal;
#endif

// Uniforms //
uniform int isEyeInWater;
uniform int frameCounter;
#ifdef IS_IRIS
uniform int currentRenderedItemId;
uniform int entityId;
#endif

uniform float viewWidth, viewHeight;
uniform float blindFactor, nightVision;
#if MC_VERSION >= 11900
uniform float darknessFactor;
#endif

uniform float frameTimeCounter;
#ifdef OVERWORLD

uniform float wetness;
uniform float shadowFade;
uniform float timeAngle, timeBrightness;
#endif

uniform ivec2 eyeBrightnessSmooth;
uniform vec3 cameraPosition;
uniform vec4 lightningBoltPosition;
uniform vec4 entityColor;

uniform sampler2D texture, noisetex;
#if defined GI_LABPBR_EMISSION || defined LABPBR_SPECULAR || defined LABPBR_NORMALS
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
#include "/lib/color/lightColor.glsl"
#ifdef SOLAS_FORWARD_ENTITY
#include "/lib/util/ToShadow.glsl"
#include "/lib/pbr/ggx.glsl"
#endif

#ifdef VX_SUPPORT
#include "/lib/vx/blocklightColor.glsl"
#include "/lib/vx/giSource.glsl"
#include "/lib/vx/voxelization.glsl"
#endif

#ifdef SOLAS_FORWARD_ENTITY
#include "/lib/lighting/lightning.glsl"
#include "/lib/lighting/shadows.glsl"
#include "/lib/lighting/gbuffersLighting.glsl"
#else
#include "/lib/lighting/opaqueOutput.glsl"
#endif
#if defined GI && defined GI_DYNAMIC_LIGHTS
#include "/lib/vx/giMovingEmission.glsl"
#endif
#if (defined GENERATED_EMISSION || defined GENERATED_SPECULAR) && defined IS_IRIS
#include "/lib/pbr/generatedPBR.glsl"
#endif
#if defined LABPBR_SPECULAR || defined LABPBR_NORMALS
#include "/lib/pbr/labPBR.glsl"
#endif
#ifdef GENERATED_MATERIAL_DATA
#include "/lib/pbr/generatedMaterialData.glsl"
#endif

// Main //
void main() {
    vec4 albedo = texture2D(texture, texCoord);

    if (albedo.a < 0.00001) discard;
    albedo *= color;
    albedo.rgb = mix(albedo.rgb, entityColor.rgb * entityColor.rgb * 2.0, entityColor.a);

    vec2 lightmap = clamp(lmCoord, vec2(0.0), vec2(1.0));
    vec3 newNormal = normal;
    #if defined LABPBR_SPECULAR || defined LABPBR_NORMALS
    vec4 specularMap = texture2D(specular, texCoord);
    #endif
    #ifdef LABPBR_NORMALS
    vec4 normalMap = texture2D(normals, texCoord);

    if (labPBRMaterial(specularMap, normalMap)) newNormal = labPBRNormal(normalMap, normal, tangent, binormal);
    #endif
    vec3 screenPos = vec3(gl_FragCoord.xy / vec2(viewWidth, viewHeight), gl_FragCoord.z);
    #if defined GI && defined GI_DYNAMIC_LIGHTS
    vec3 viewPos = dynamicEntityViewPos;
    #else
    vec3 viewPos = ToNDC(screenPos);
    #endif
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

	#ifdef SOLAS_FORWARD_ENTITY
    float NoU = clamp(dot(newNormal, upVec), -1.0, 1.0);
    float NoL = clamp(dot(newNormal, lightVec), 0.0, 1.0);
    float NoE = clamp(dot(newNormal, eastVec), -1.0, 1.0);
	#endif

    #ifdef GI_LABPBR_EMISSION
    // LabPBR alpha 255 is reserved; 0..254 is linear emission.
    float labEmission = texture2D(specular, texCoord).a * 255.0;
    emission = max(emission, labEmission < 254.5 ? labEmission / 254.0 : 0.0);
    #endif
    #ifdef SOLAS_FORWARD_ENTITY
    vec3 shadow = vec3(0.0);
    gbuffersLighting(albedo, screenPos, viewPos, worldPos, newNormal, shadow, lightmap, NoU, NoL, NoE, subsurface, emission, smoothness, metalness, smoothness > 0.0 ? f0 : 0.0);

    #if defined GI && defined GI_DYNAMIC_LIGHTS
    // Tag the complete rendered model; zero-emission pixels are not sampled as lights.
    bool movingModel = (entityId == 112
        #ifdef GI_FIREWORK_LIGHTS
        || entityId == 113
        #endif
        ) && isInsideVoxelVolume(worldToVoxel(worldPos));
    #endif
    #if defined GI && defined IS_IRIS
    int sourceId = currentRenderedItemId >= 10000 && currentRenderedItemId < 10200 ? currentRenderedItemId - 10000 : currentRenderedItemId;

    if (emission > 0.0 && isInsideVoxelVolume(worldToVoxel(worldPos)) && giCalibratedSource(sourceId)
        #ifdef GI_DYNAMIC_LIGHTS
        && !movingModel
        #endif
        ) giEmission = giSourcePixel(sourceId, getBlocklightColor(sourceId), giEmission / EMISSION_STRENGTH);
    #endif
    #ifdef SOLAS_FORWARD_TRANSLUCENT
    // Late transparent geometry blends into the already resolved opaque scene.
    // Do not write opaque material or receptor data over that background.
    #if defined GI && defined GI_DYNAMIC_LIGHTS
    /* RENDERTARGETS: 0,11 */
    gl_FragData[1] = vec4(1.0, giPackMovingDepth(gl_FragCoord.z), movingModel ? giPackMovingEmission(giEmission * albedo.a) : 0.0);
    #else
    /* RENDERTARGETS: 0 */
    #endif
    gl_FragData[0] = albedo;
    #else
    #ifdef GENERATED_MATERIAL_DATA
    /* RENDERTARGETS: 0,9,10,11,13,7,4 */
    gl_FragData[5] = pbrEncode(normalize(newNormal), smoothness, lightmap.y, reflectance, 0.0, false, metalness > 0.5);
    #else
    /* RENDERTARGETS: 0,9,10,11,13,4 */
    #endif
    gl_FragData[0] = albedo;
    gl_FragData[1] = vec4(directLighting, albedo.a);
    gl_FragData[2] = vec4(occludableLighting, albedo.a);
    #ifdef GI
    #ifdef GI_DYNAMIC_LIGHTS
    gl_FragData[3] = movingModel ? vec4(giMovingMarker, giSurface, giPackMovingEmission(giEmission)) : vec4(0.0, giSurface, giPackEmission(giEmission));
    #else
    gl_FragData[3] = vec4(0.0, giSurface, giPackEmission(giEmission));
    #endif
    gl_FragData[4] = vec4(giReceptor, giFarBlockIntensity);
    #else
    gl_FragData[3] = vec4(0.0);
    gl_FragData[4] = vec4(0.0);
    #endif
    #ifdef GENERATED_MATERIAL_DATA
    gl_FragData[6] = vec4(0.0);
    #else
    gl_FragData[5] = vec4(0.0);
    #endif
    #endif
    #else
    float marker = 0.0;
    float packedEmission = 0.0;
    #ifdef GI
    vec3 emitted = opaqueEmission(albedo.rgb, emission);
    bool movingModel = false;
    #ifdef GI_DYNAMIC_LIGHTS
    movingModel = (entityId == 112
        #ifdef GI_FIREWORK_LIGHTS
        || entityId == 113
        #endif
        ) && isInsideVoxelVolume(worldToVoxel(worldPos));
    #endif
    #ifdef IS_IRIS
    int sourceId = currentRenderedItemId >= 10000 && currentRenderedItemId < 10200 ? currentRenderedItemId - 10000 : currentRenderedItemId;

    if (!movingModel && emission > 0.0 && isInsideVoxelVolume(worldToVoxel(worldPos)) && giCalibratedSource(sourceId))
        emitted = giSourcePixel(sourceId, getBlocklightColor(sourceId), emitted / EMISSION_STRENGTH);
    #endif
    marker = movingModel ? giMovingMarker : 0.0;
    packedEmission = movingModel ? giPackMovingEmission(emitted) : giPackEmission(emitted);
    #endif
    vec4 reflectionData = vec4(0.0);
    #ifdef GENERATED_MATERIAL_DATA
    reflectionData = pbrEncode(materialSafeNormal(newNormal), smoothness, lightmap.y, reflectance, 0.0, false, metalness > 0.5);

    /* RENDERTARGETS: 0,9,10,11,13,7,4 */
    #else
    /* RENDERTARGETS: 0,9,10,11,13,4 */
    #endif
    int flags = MATERIAL_ENTITY | (smoothness > 0.0 ? MATERIAL_F0 : 0);
    writeOpaqueMaterial(albedo, newNormal, normal, lightmap, color.a, pow2(color.a), emission, smoothness, metalness, f0, subsurface, flags, marker, packedEmission, 0.0, reflectionData);
    #endif
}

#endif


//**//**//**//**//**//**//**//**//**//**//**//**//**//**//


#ifdef VSH

// VSH Data //
out vec4 color;
out vec3 normal;
out vec2 texCoord, lmCoord;
#if defined GI && defined GI_DYNAMIC_LIGHTS
out vec3 dynamicEntityViewPos;
#endif
#ifdef LABPBR_NORMALS
out vec3 tangent, binormal;
attribute vec4 at_tangent;
#endif

// Uniforms //
#ifdef TAA
uniform float viewWidth, viewHeight;
#endif

uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;

// Attributes //
attribute vec4 mc_Entity;

// Includes //
#ifdef TAA
#include "/lib/antialiasing/jitter.glsl"
#endif
#if defined GI && defined GI_DYNAMIC_LIGHTS
uniform int entityId;
#include "/lib/vx/giMovingSeen.glsl"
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

	//Position
    vec4 position = gbufferModelViewInverse * gl_ModelViewMatrix * gl_Vertex;
    #if defined GI && defined GI_DYNAMIC_LIGHTS
    dynamicEntityViewPos = (gl_ModelViewMatrix * gl_Vertex).xyz;

    if ((entityId == 112
        #ifdef GI_FIREWORK_LIGHTS
        || entityId == 113
        #endif
        ) && giMovingSeen == 0u) giMovingSeen = 1u;
    #endif

    gl_Position = gl_ProjectionMatrix * gbufferModelView * position;

	//TAA jittering
    #ifdef TAA
    gl_Position.xy = TAAJitter(gl_Position.xy, gl_Position.w);
    #endif
}

#endif