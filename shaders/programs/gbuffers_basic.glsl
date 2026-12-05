#define GBUFFERS_BASIC

#include "/lib/common.glsl"

#ifdef FSH

// VSH Data //
in vec4 color;
in vec3 normal;
in vec2 lmCoord;

// Uniforms //
uniform int isEyeInWater;
uniform int frameCounter;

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

uniform sampler2D noisetex;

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
#include "/lib/lighting/gbuffersLighting.glsl"

// Main //
void main() {
    vec4 albedo = color;

    vec2 lightmap = clamp(lmCoord, vec2(0.0), vec2(1.0));
    vec3 newNormal = normal;
    vec3 screenPos = vec3(gl_FragCoord.xy / vec2(viewWidth, viewHeight), gl_FragCoord.z);
    vec3 viewPos = ToNDC(screenPos);
    vec3 worldPos = ToWorld(viewPos);

    float NoU = clamp(dot(newNormal, upVec), -1.0, 1.0);
    float NoL = clamp(dot(newNormal, lightVec), 0.0, 1.0);
    float NoE = clamp(dot(newNormal, eastVec), -1.0, 1.0);

    vec3 shadow = vec3(0.0);
    gbuffersLighting(albedo, screenPos, viewPos, worldPos, newNormal, shadow, lightmap, NoU, NoL, NoE, 0.0, 0.0, 0.0, 0.0, 0.0);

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
out vec2 lmCoord;

// Attributes //
attribute vec4 mc_Entity;

// Main //
void main() {
    lmCoord = (gl_TextureMatrix[1] * gl_MultiTexCoord1).xy;
    lmCoord = clamp((lmCoord - 0.03125) * 1.06667, vec2(0.0), vec2(0.9333, 1.0));

    color = gl_Color;

    normal = normalize(gl_NormalMatrix * gl_Normal);

    gl_Position = ftransform();
}

#endif
