#include "/lib/common.glsl"

#ifdef FSH

uniform sampler2D depthtex0;
uniform sampler2D noisetex;
uniform int isEyeInWater;
uniform int frameCounter;
uniform float viewWidth, viewHeight;
uniform float blindFactor;
#if MC_VERSION >= 11900
uniform float darknessFactor;
#endif
uniform vec3 cameraPosition;
uniform mat4 gbufferProjectionInverse;
uniform mat4 gbufferModelViewInverse;
#ifndef END
uniform ivec2 eyeBrightnessSmooth;
uniform float frameTimeCounter;
uniform float timeBrightness, wetness;
float eBS = clamp(float(eyeBrightnessSmooth.y) / 240.0, 0.0, 1.0);
float caveFactor = mix(clamp((cameraPosition.y - 56.0) / 16.0, float(sign(isEyeInWater)), 1.0), 1.0, eBS);
#else
const float wetness = 0.0;
#endif

#ifdef VL
uniform vec3 fogColor;
#ifdef END
const float shadowFade = 1.0;
#else
uniform float timeAngle, shadowFade;
uniform mat4 gbufferModelView;
uniform vec3 skyColor;
#endif
uniform mat4 shadowModelView, shadowProjection;
uniform sampler2DShadow shadowtex0;
uniform sampler2D shadowtex1; // opaque depth: separates water crossings from solid blockers

#if defined SHADOW_COLOR && (defined VL_COLOR_SHADOWS || defined WATER_CAUSTICS)
uniform sampler2D shadowcolor0; // RGB material transmission, A water-only caustic strength
#endif

#endif

#if defined LPV_FOG && defined VX_SUPPORT
uniform sampler3D floodfillSampler, floodfillSamplerCopy;

#ifdef GI
uniform sampler3D fogVisibilitySampler;
#endif
#endif

#ifdef VL
#ifdef END
vec3 lightVec = getEndFlashViewDirection();
#else
const vec2 sunRotationData = vec2(cos(sunPathRotation * 0.01745329251994), -sin(sunPathRotation * 0.01745329251994));
float fractTimeAngle = fract(timeAngle - 0.25);
float ang = (fractTimeAngle + (cos(fractTimeAngle * 3.14159265358979) * -0.5 + 0.5 - fractTimeAngle) / 3.0) * 6.28318530717959;
vec3 sunVec = normalize((gbufferModelView * vec4(vec3(-sin(ang), cos(ang) * sunRotationData) * 2000.0, 1.0)).xyz);
vec3 upVec = normalize(gbufferModelView[1].xyz);
float sunVisibility = clamp((dot(sunVec, upVec) + 0.15) * 3.0, 0.0, 1.0);
vec3 lightVec = sunVec * ((timeAngle < 0.5325 || timeAngle > 0.9675) ? 1.0 : -1.0);
#endif
#endif

#include "/lib/util/transformMacros.glsl"
#include "/lib/util/ToView.glsl"
#include "/lib/atmosphere/volumetricResolution.glsl"

#ifdef VL
#include "/lib/color/lightColor.glsl"
#include "/lib/water/waterFog.glsl"
#if defined VC_SHADOWS && defined VOLUMETRIC_CLOUDS
#include "/lib/lighting/cloudShadows.glsl"
#endif
#endif

#if defined LPV_FOG && defined VX_SUPPORT
#include "/lib/vx/voxelization.glsl"
#endif

#include "/lib/atmosphere/volumetrics.glsl"

void main() {
    vec4 volumetrics = vec4(0.0, 0.0, 0.0, 1.0);

    #if defined VL || (defined LPV_FOG && defined VX_SUPPORT)
    if (isEyeInWater != 2
        #if defined END && !(defined LPV_FOG && defined VX_SUPPORT)
        && getEndFlashStrength() > 0.0
        #endif
    ) {
        ivec2 pixel = getVolumetricPixel();
        float dither = texture2D(noisetex, gl_FragCoord.xy / 512.0).b;
        #ifdef TAA
        dither = fract(dither + 1.61803398875 * mod(float(frameCounter), 3600.0));
        #endif

        volumetrics = computeVolumetricLight((vec2(pixel) + 0.5) / vec2(viewWidth, viewHeight), texelFetch(depthtex0, pixel, 0).r, dither);
    }
    #endif

    /* DRAWBUFFERS:5 */
    gl_FragData[0] = volumetrics;
}

#endif

#ifdef VSH

void main() {
    #if defined END && !(defined LPV_FOG && defined VX_SUPPORT)
    // composite1 uses the same condition before reading this transient
    // buffer. Positive pulses draw every pixel again, including their start.
    if (getEndFlashStrength() <= 0.0) {
        gl_Position = vec4(-10.0, -10.0, -10.0, 1.0);
        return;
    }
    #endif
    gl_Position = ftransform();
}

#endif
