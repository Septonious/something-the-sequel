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

uniform float frameTimeCounter;
#ifdef OVERWORLD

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

// Use the atlas sampler's canonical name on both the legacy textured fallback
// and Iris' dedicated particle programs. It always follows the current draw's
// atlas (block debris and particle sprites do not share one fixed texture).
uniform sampler2D gtexture, noisetex;
#if defined GI && defined GI_PARTICLE_PASS && defined GI_PARTICLE_LIGHTING
uniform sampler3D floodfillSampler, floodfillSamplerCopy, giCacheSampler;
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
#include "/lib/vx/giMovingSeen.glsl"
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
    vec4 rawParticle = texture2D(gtexture, texCoord);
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
    float particleEmission = giParticleEmission(rawParticle, color, lightmap, textureSize(gtexture, 0).x);

    if (particleEmission > 0.0) {
        emission = particleEmission;
    }
    #endif

    float NoU = clamp(dot(newNormal, upVec), -1.0, 1.0);
    float NoL = clamp(dot(newNormal, lightVec), 0.0, 1.0);
    float NoE = clamp(dot(newNormal, eastVec), -1.0, 1.0);
    #ifdef GI_PARTICLE_PASS
    // Isotropic sprite response: no light flicker as its billboard turns with the camera.
    NoU = 0.0;
    NoE = 0.0;
    NoL = 0.5;
    #endif

    vec3 shadow = vec3(0.0);
    gbuffersLighting(albedo, screenPos, viewPos, worldPos, newNormal, shadow, lightmap, NoU, NoL, NoE, subsurface, emission, 0.0, 0.0, 0.0);

    //Fog
    #if defined OVERWORLD
    float atmosphereHardMixFactor = 0.0;
    vec3 atmosphereColor = getAtmosphere(viewPos, worldPos, atmosphereHardMixFactor);
	#elif defined NETHER
    vec3 atmosphereColor = netherColSqrt.rgb * 0.25;
	#elif defined END
    vec3 atmosphereColor = endAmbientColSqrt * 0.175;
	#endif

    Fog(albedo.rgb, viewPos, atmosphereColor, 0.0);

    gl_FragData[0] = albedo;
    // Opaque particles can be submitted before deferred even with
    // particles.ordering=after (the current Iris 26.3 feature renderer does so).
    // Every covered sprite owns both the forward colour and the material tag:
    // leaving the floor's negative normal tag would light this RGB a second
    // time as terrain. Clearing the staging records is safe after deferred too.
    #ifdef GENERATED_MATERIAL_DATA
    /* RENDERTARGETS: 0,9,10,11,13,7,4 */
    gl_FragData[5] = vec4(0.0);
    #else
    /* RENDERTARGETS: 0,9,10,11,13,4 */
    #endif
    gl_FragData[1] = vec4(0.0);
    gl_FragData[2] = vec4(0.0);
    #ifdef GI_PARTICLE_LATE
    #if defined GI && defined GI_DYNAMIC_LIGHTS && defined GI_FIREWORK_LIGHTS
    float movingEmission = giPackMovingEmission(giEmission * albedo.a);

    if (movingEmission > 0.0 && giMovingSeen == 0u) giMovingSeen = 1u;
    gl_FragData[3] = vec4(1.0, giPackMovingDepth(gl_FragCoord.z), movingEmission);
    #else
    gl_FragData[3] = vec4(1.0, 0.0, 0.0, 0.0);
    #endif
    #else
    // Textured fallback draws can include early opaque particles. Preserve the
    // transient tag even when the dedicated late particle program is bypassed.
    gl_FragData[3] = vec4(0.45, 0.0, 0.0, 0.0);
    #endif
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
