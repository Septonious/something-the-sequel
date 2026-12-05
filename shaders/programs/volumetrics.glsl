#include "/lib/common.glsl"

#ifdef FSH

flat in float closedSpaceFactor;

uniform sampler2D depthtex0;
uniform sampler2D noisetex;
uniform int isEyeInWater;
uniform int frameCounter;
uniform float viewWidth, viewHeight;
uniform float frameTimeCounter;
uniform float blindFactor;
#if MC_VERSION >= 11900
uniform float darknessFactor;
#endif
uniform vec3 cameraPosition;
uniform mat4 gbufferProjectionInverse;
uniform mat4 gbufferModelViewInverse;
uniform ivec2 eyeBrightnessSmooth;
#ifdef END
const float timeBrightness = 1.0, wetness = 0.0;
#else
uniform float timeBrightness, wetness;
#endif

float eBS = clamp(float(eyeBrightnessSmooth.y) / 240.0, 0.0, 1.0);
#ifdef END
const float caveFactor = 1.0;
#else
float caveFactor = mix(clamp((cameraPosition.y - 56.0) / 16.0, float(sign(isEyeInWater)), 1.0), 1.0, eBS);
#endif

#ifdef VL
#ifdef END
const float timeAngle = 0.0, shadowFade = 1.0;
#else
uniform float timeAngle, shadowFade;
#endif
uniform mat4 gbufferModelView;
uniform mat4 gbufferProjection;
uniform mat4 shadowModelView, shadowProjection;
uniform sampler2DShadow shadowtex0;
uniform sampler2D shadowtex1; // opaque depth: water must not extinguish sunlight
uniform vec3 skyColor;

#if defined SHADOW_COLOR && (defined VL_COLOR_SHADOWS || defined WATER_CAUSTICS)
uniform sampler2D shadowcolor0;
#endif

#endif

#if defined LPV_FOG && defined VX_SUPPORT
uniform sampler3D floodfillSampler, floodfillSamplerCopy;

#ifdef GI
uniform sampler3D fogVisibilitySampler;
#endif
#endif

#ifdef VL
const vec2 sunRotationData = vec2(cos(sunPathRotation * 0.01745329251994), -sin(sunPathRotation * 0.01745329251994));
float fractTimeAngle = fract(timeAngle - 0.25);
float ang = (fractTimeAngle + (cos(fractTimeAngle * 3.14159265358979) * -0.5 + 0.5 - fractTimeAngle) / 3.0) * 6.28318530717959;
#ifdef END
vec3 sunVec = normalize(mat3(gbufferModelView) * endLightDirection);
#else
vec3 sunVec = normalize((gbufferModelView * vec4(vec3(-sin(ang), cos(ang) * sunRotationData) * 2000.0, 1.0)).xyz);
#endif
vec3 upVec = normalize(gbufferModelView[1].xyz);
float sunVisibility = clamp((dot(sunVec, upVec) + 0.15) * 3.0, 0.0, 1.0);
#ifdef END
vec3 lightVec = sunVec;
#else
vec3 lightVec = sunVec * ((timeAngle < 0.5325 || timeAngle > 0.9675) ? 1.0 : -1.0);
#endif
#endif

#include "/lib/util/transformMacros.glsl"
#include "/lib/util/ToView.glsl"
#include "/lib/atmosphere/volumetricResolution.glsl"

#ifdef VL
#include "/lib/color/lightColor.glsl"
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
    if (isEyeInWater != 2) {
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

flat out float closedSpaceFactor;

uniform sampler2D depthtex0;
uniform int isEyeInWater;
uniform float far, near;
uniform vec3 cameraPosition;
uniform ivec2 eyeBrightnessSmooth;

float eBS = clamp(float(eyeBrightnessSmooth.y) / 240.0, 0.0, 1.0);
#ifdef END
const float caveFactor = 1.0;
#else
float caveFactor = mix(clamp((cameraPosition.y - 56.0) / 16.0, float(sign(isEyeInWater)), 1.0), 1.0, eBS);
#endif

//Five fixed screen-space probes detect a roof or nearby walls without
//changing the fog multiplier at individual sky/geometry pixel boundaries.
float getEnclosedDepth(vec2 uv) {
    float depth = texture2D(depthtex0, uv).r;
    float linearDepth = near * far / max(far - depth * (far - near), 0.0001);

    return 1.0 - smoothstep(12.0, 72.0, linearDepth);
}

float getClosedSpaceFactor() {
    float depthEnclosure = getEnclosedDepth(vec2(0.50, 0.78)) * 0.30;
          depthEnclosure += getEnclosedDepth(vec2(0.25, 0.63)) * 0.19;
          depthEnclosure += getEnclosedDepth(vec2(0.75, 0.63)) * 0.19;
          depthEnclosure += getEnclosedDepth(vec2(0.32, 0.40)) * 0.16;
          depthEnclosure += getEnclosedDepth(vec2(0.68, 0.40)) * 0.16;

    float skyOcclusion = 1.0 - smoothstep(0.25, 0.85, eBS);
    float roofEnclosure = smoothstep(0.30, 0.75, depthEnclosure) * (0.25 + 0.75 * skyOcclusion);
    float caveEnclosure = (1.0 - caveFactor) * (0.50 + 0.50 * skyOcclusion);
    float ambientEnclosure = skyOcclusion * 0.35;
    return clamp(max(max(roofEnclosure, caveEnclosure), ambientEnclosure), 0.0, 1.0);
}

void main() {
    gl_Position = ftransform();

    closedSpaceFactor = getClosedSpaceFactor();
}

#endif
