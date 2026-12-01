#define GBUFFERS_TEXTURED

#include "/lib/common.glsl"

#ifdef FSH

// VSH Data //
in vec4 color;
in vec3 normal;
in vec2 texCoord, lmCoord;
#ifdef GI_PARTICLE_PASS
in vec3 particleViewPos;
#endif

// Uniforms //
uniform int isEyeInWater;
uniform int frameCounter;

uniform float far, near;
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

#if MC_VERSION >= 12104
uniform float isPaleGarden;
#endif

uniform vec3 skyColor;
#endif

uniform ivec2 eyeBrightnessSmooth;
uniform vec3 cameraPosition;
uniform vec4 lightningBoltPosition;

uniform sampler2D texture, noisetex;
#if defined GI && defined GI_PARTICLE_PASS && defined GI_PARTICLE_LIGHTING
uniform sampler3D floodfillSampler, floodfillSamplerCopy, giCacheSampler;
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
#include "/lib/lighting/lightning.glsl"
#include "/lib/lighting/shadows.glsl"
#if defined GI && defined GI_PARTICLE_PASS && defined GI_PARTICLE_LIGHTING
#include "/lib/vx/voxelization.glsl"
#ifdef GI_FAR_COLOR_BLUR
#include "/lib/vx/giFarColor.glsl"
#endif
#include "/lib/vx/giParticle.glsl"
#endif
#if defined GI && defined GI_DYNAMIC_LIGHTS && defined GI_FIREWORK_LIGHTS && defined GI_PARTICLE_LATE
#include "/lib/vx/giMovingEmission.glsl"
#endif
#if defined GI && defined GI_FIREWORK_LIGHTS && defined GI_PARTICLE_LATE
#include "/lib/vx/giParticleEmission.glsl"
#endif
#include "/lib/lighting/gbuffersLighting.glsl"

#ifdef OVERWORLD
#include "/lib/atmosphere/sky.glsl"
#endif

#include "/lib/atmosphere/fog.glsl"

// Main //
void main() {
    vec4 rawParticle = texture2D(texture, texCoord);
    vec4 albedo = rawParticle * color;

    if (albedo.a <= 0.02) discard;
    #ifndef GI_PARTICLE_PASS
    if (albedo.r < 0.29 && albedo.g < 0.45 && albedo.b > 0.75) discard; // Legacy splash filter, not colored sparks
    #endif

    vec2 lightmap = clamp(lmCoord, vec2(0.0), vec2(1.0));
    vec3 newNormal = normal;
    vec3 screenPos = vec3(gl_FragCoord.xy / vec2(viewWidth, viewHeight), gl_FragCoord.z);
    #ifdef GI_PARTICLE_PASS
    vec3 viewPos = particleViewPos;
    newNormal = upVec; // The billboard has no reliable surface normal.
    #else
    vec3 viewPos = ToNDC(screenPos);
    #endif
    vec3 worldPos = ToWorld(viewPos);

	float subsurface = 0.0;
    float emission = 0.0;
    #if defined GI && defined GI_FIREWORK_LIGHTS && defined GI_PARTICLE_LATE
    float particleEmission = giParticleEmission(rawParticle,color,lightmap,textureSize(texture,0).x);
    if(particleEmission>0.0) {
        emission=particleEmission;
    }
    #endif

	float NoU = clamp(dot(newNormal, upVec), -1.0, 1.0);
	float NoL = clamp(dot(newNormal, lightVec), 0.0, 1.0);
	float NoE = clamp(dot(newNormal, eastVec), -1.0, 1.0);
    #ifdef GI_PARTICLE_PASS
    // Isotropic sprite response: no light flicker as its billboard turns with the camera.
    NoU = 0.0; NoE = 0.0; NoL = 0.5;
    #endif

    vec3 shadow = vec3(0.0);
    gbuffersLighting(albedo, screenPos, viewPos, worldPos, newNormal, shadow, lightmap, NoU, NoL, NoE, subsurface, emission, 0.0, 0.0, 0.0, 0.0);

    //Fog
    #if defined OVERWORLD
    float atmosphereHardMixFactor = 0.0;
    vec3 atmosphereColor = getAtmosphere(viewPos, worldPos, atmosphereHardMixFactor);
	#elif defined NETHER
	vec3 atmosphereColor = netherColSqrt.rgb * 0.25;
	#elif defined END
	vec3 atmosphereColor = endLightCol * 0.15;
	#endif

    Fog(albedo.rgb, viewPos, atmosphereColor, 0.0);

    /* DRAWBUFFERS:0 */
    gl_FragData[0] = albedo;
    #if defined GI && defined GI_PARTICLE_LATE
    /* RENDERTARGETS: 0,11 */
    // Reserved marker: written only after all static GI/reflection passes.
    #if defined GI_DYNAMIC_LIGHTS && defined GI_FIREWORK_LIGHTS
    gl_FragData[1] = vec4(1.0, giPackMovingDepth(gl_FragCoord.z), giPackMovingEmission(giEmission * albedo.a));
    #else
    gl_FragData[1] = vec4(1.0, 0.0, 0.0, 0.0);
    #endif
    #endif

    #if defined SCREEN_SPACE_SHADOWS && !defined GI_PARTICLE_LATE
    /* DRAWBUFFERS:09 */
    gl_FragData[1] = vec4(0.0, 0.0, 0.0, albedo.a);
    #endif

    #if (AO_TYPE == 1 || AO_TYPE == 2) && !defined GI_PARTICLE_LATE
    #ifdef SCREEN_SPACE_SHADOWS
    /* RENDERTARGETS: 0,9,10,11 */
    gl_FragData[2] = vec4(0.0, 0.0, 0.0, albedo.a);
    gl_FragData[3] = vec4(0.0, 0.0, 0.0, albedo.a);
    #else
    /* RENDERTARGETS: 0,10,11 */
    gl_FragData[1] = vec4(0.0, 0.0, 0.0, albedo.a);
    gl_FragData[2] = vec4(0.0, 0.0, 0.0, albedo.a);
    #endif
    #endif

    #if defined GI && !defined GI_PARTICLE_LATE
    /* RENDERTARGETS: 0,9,10,11,13 */
    gl_FragData[1] = vec4(0.0, 0.0, 0.0, albedo.a);
    gl_FragData[2] = vec4(0.0, 0.0, 0.0, albedo.a);
    gl_FragData[3] = vec4(0.0);
    gl_FragData[4] = vec4(0.0);
    #endif
    #if defined GENERATED_MATERIAL_DATA && !defined GI_PARTICLE_LATE
    vec4 puddleData = vec4(0.0);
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
#ifdef GI_PARTICLE_PASS
out vec3 particleViewPos;
#endif

// Attributes //
attribute vec4 mc_Entity;

// Main //
void main() {
	texCoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
    
	lmCoord = (gl_TextureMatrix[1] * gl_MultiTexCoord1).xy;
	lmCoord = clamp((lmCoord - 0.03125) * 1.06667, vec2(0.0), vec2(0.9333, 1.0));
	
    color = gl_Color;

    normal = normalize(gl_NormalMatrix * gl_Normal);

    #ifdef GI_PARTICLE_PASS
    particleViewPos = (gl_ModelViewMatrix * gl_Vertex).xyz;
    #endif
	gl_Position = ftransform();
}

#endif
