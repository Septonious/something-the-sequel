#define GBUFFERS_ENTITIES

#include "/lib/common.glsl"

#ifdef FSH

// VSH Data //
in vec4 color;
in vec3 normal;
in vec2 texCoord, lmCoord;
#if defined GI && defined GI_DYNAMIC_LIGHTS
in vec3 dynamicEntityViewPos;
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

#ifdef OVERWORLD
uniform float frameTimeCounter;

uniform float wetness;
uniform float shadowFade;
uniform float timeAngle, timeBrightness;
#endif

uniform ivec2 eyeBrightnessSmooth;
uniform vec3 cameraPosition;
uniform vec4 lightningBoltPosition;
uniform vec4 entityColor;

uniform sampler2D texture, noisetex;
#if defined GI && defined GI_LABPBR_EMISSION
uniform sampler2D specular;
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
#if defined OVERWORLD
const vec2 sunRotationData = vec2(cos(sunPathRotation * 0.01745329251994), -sin(sunPathRotation * 0.01745329251994));
float fractTimeAngle = fract(timeAngle - 0.25);
float ang = (fractTimeAngle + (cos(fractTimeAngle * 3.14159265358979) * -0.5 + 0.5 - fractTimeAngle) / 3.0) * 6.28318530717959;
vec3 sunVec = normalize((gbufferModelView * vec4(vec3(-sin(ang), cos(ang) * sunRotationData) * 2000.0, 1.0)).xyz);
#elif defined END
const vec2 sunRotationData = vec2(cos(sunPathRotation * 0.01745329251994), -sin(sunPathRotation * 0.01745329251994));
vec3 sunVec = normalize((gbufferModelView * vec4(1.0, sunRotationData * 2000.0, 1.0)).xyz);
#else
vec3 sunVec = vec3(0.0);
#endif

vec3 upVec = normalize(gbufferModelView[1].xyz);
vec3 eastVec = normalize(gbufferModelView[0].xyz);

#ifdef OVERWORLD
float eBS = eyeBrightnessSmooth.y / 240.0;
float caveFactor = mix(clamp((cameraPosition.y - 56.0) / 16.0, float(sign(isEyeInWater)), 1.0), 1.0, eBS);
float sunVisibility = clamp((dot( sunVec, upVec) + 0.15) * 3.0, 0.0, 1.0);
float moonVisibility = clamp((dot(-sunVec, upVec) + 0.15) * 3.0, 0.0, 1.0);
vec3 lightVec = sunVec * ((timeAngle < 0.5325 || timeAngle > 0.9675) ? 1.0 : -1.0);
#endif

// Includes //
#include "/lib/util/bayerDithering.glsl"
#include "/lib/util/transformMacros.glsl"
#include "/lib/util/ToNDC.glsl"
#include "/lib/util/ToWorld.glsl"
#include "/lib/util/ToShadow.glsl"
#include "/lib/color/lightColor.glsl"
#include "/lib/pbr/ggx.glsl"

#ifdef VX_SUPPORT
#include "/lib/vx/blocklightColor.glsl"
#include "/lib/vx/giSource.glsl"
#include "/lib/vx/voxelization.glsl"
#endif

#include "/lib/lighting/lightning.glsl"
#include "/lib/lighting/shadows.glsl"
#include "/lib/lighting/gbuffersLighting.glsl"
#if defined GI && defined GI_DYNAMIC_LIGHTS
#include "/lib/vx/giMovingEmission.glsl"
#endif
#if (defined GENERATED_EMISSION || defined GENERATED_SPECULAR) && defined IS_IRIS
#include "/lib/pbr/generatedPBR.glsl"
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
    vec3 screenPos = vec3(gl_FragCoord.xy / vec2(viewWidth, viewHeight), gl_FragCoord.z);
    #if defined GI && defined GI_DYNAMIC_LIGHTS
    vec3 viewPos = dynamicEntityViewPos;
    #else
    vec3 viewPos = ToNDC(screenPos);
    #endif
    vec3 worldPos = ToWorld(viewPos);

	float subsurface = 0.0;
    float emission = 0.0, smoothness = 0.0, metalness = 0.0;
    #if (defined GENERATED_EMISSION || defined GENERATED_SPECULAR) && defined IS_IRIS
    generateIPBR(albedo, worldPos, viewPos, lightmap, emission, smoothness, metalness, subsurface);
    smoothness = clamp(smoothness, 0.0, 0.95) * (1.0 - emission);
    metalness = clamp(metalness, 0.0, 1.0) * (1.0 - emission);
    #endif
    #ifdef GENERATED_MATERIAL_DATA
    vec3 reflectance = pbrF0(albedo.rgb, metalness);
    #endif
    #ifndef WORLD_SPACE_REFLECTIONS
    metalness = 0.0;
    #endif

	float NoU = clamp(dot(newNormal, upVec), -1.0, 1.0);
	float NoL = clamp(dot(newNormal, lightVec), 0.0, 1.0);
	float NoE = clamp(dot(newNormal, eastVec), -1.0, 1.0);

    #if defined GI && defined GI_LABPBR_EMISSION
    // LabPBR alpha 255 is reserved; 0..254 is linear emission.
    float labEmission = texture2D(specular, texCoord).a * 255.0;
    emission = max(emission, labEmission < 254.5 ? labEmission / 254.0 : 0.0);
    #endif
    vec3 shadow = vec3(0.0);
    gbuffersLighting(albedo, screenPos, viewPos, worldPos, newNormal, shadow, lightmap, NoU, NoL, NoE, subsurface, emission, smoothness, 0.0, metalness, smoothness > 0.0 ? 0.04 : 0.0);

    #if defined GI && defined GI_DYNAMIC_LIGHTS
    bool movingEmitter = (entityId == 112
        #ifdef GI_FIREWORK_LIGHTS
        || entityId == 113
        #endif
        ) && maxOf(giEmission) > 0.0 && isInsideVoxelVolume(worldToVoxel(worldPos));
    #endif
    #if defined GI && defined IS_IRIS
    int sourceId = currentRenderedItemId >= 10000 && currentRenderedItemId < 10200 ? currentRenderedItemId - 10000 : currentRenderedItemId;
    if (emission > 0.0 && isInsideVoxelVolume(worldToVoxel(worldPos)) && giCalibratedSource(sourceId)
        #ifdef GI_DYNAMIC_LIGHTS
        && !movingEmitter
        #endif
        ) giEmission = giSourcePixel(sourceId, getBlocklightColor(sourceId), giEmission / EMISSION_STRENGTH);
    #endif
    /* DRAWBUFFERS:0 */
    gl_FragData[0] = albedo;

    #ifdef SCREEN_SPACE_SHADOWS
    /* DRAWBUFFERS:09 */
    gl_FragData[1] = vec4(directLighting, albedo.a);
    #endif

    #if AO_TYPE == 1 || AO_TYPE == 2
    #ifdef SCREEN_SPACE_SHADOWS
    /* RENDERTARGETS: 0,9,10,11 */
    gl_FragData[2] = vec4(occludableLighting, albedo.a);
    gl_FragData[3] = vec4(0.0, 0.0, 0.0, albedo.a);
    #else
    /* RENDERTARGETS: 0,10,11 */
    gl_FragData[1] = vec4(occludableLighting, albedo.a);
    gl_FragData[2] = vec4(0.0, 0.0, 0.0, albedo.a);
    #endif
    #endif

    #ifdef GI
    /* RENDERTARGETS: 0,9,10,11,13 */
    gl_FragData[1] = vec4(directLighting, albedo.a);
    gl_FragData[2] = vec4(occludableLighting, albedo.a);
    #ifdef GI_DYNAMIC_LIGHTS
    gl_FragData[3] = movingEmitter ? vec4(giMovingMarker, giSurface, giPackMovingEmission(giEmission)) : vec4(0.0, giSurface, giPackEmission(giEmission));
    #else
    gl_FragData[3] = vec4(0.0, giSurface, giPackEmission(giEmission));
    #endif
    gl_FragData[4] = vec4(giReceptor, giFarBlockIntensity);
    #endif

    #ifdef GENERATED_MATERIAL_DATA
    vec4 puddleData = pbrEncode(normalize(newNormal), smoothness, lightmap.y, reflectance, 0.0, false);
    #include "/lib/pbr/puddleTarget.glsl"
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

// Main //
void main() {
	texCoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
    
	lmCoord = (gl_TextureMatrix[1] * gl_MultiTexCoord1).xy;
	lmCoord = clamp((lmCoord - 0.03125) * 1.06667, vec2(0.0), vec2(0.9333, 1.0));
	
    color = gl_Color;

    normal = normalize(gl_NormalMatrix * gl_Normal);

	//Position
	vec4 position = gbufferModelViewInverse * gl_ModelViewMatrix * gl_Vertex;
    #if defined GI && defined GI_DYNAMIC_LIGHTS
    dynamicEntityViewPos = (gl_ModelViewMatrix*gl_Vertex).xyz;
    #endif

	gl_Position = gl_ProjectionMatrix * gbufferModelView * position;

	//TAA jittering
    #ifdef TAA
	gl_Position.xy = TAAJitter(gl_Position.xy, gl_Position.w);
    #endif
}

#endif