#define COMPOSITE_1

// Settings //
#include "/lib/common.glsl"

#ifdef FSH

// Varyings //
in vec2 texCoord;

// Uniforms //
uniform sampler2D colortex0;

#ifdef REFRACTION
uniform float aspectRatio;
uniform sampler2D colortex7;
uniform sampler2D depthtex1;
uniform mat4 gbufferProjection;
#endif

#if defined WATER_FOG || defined VL || defined REFRACTION || (defined LPV_FOG && defined VX_SUPPORT)
uniform sampler2D depthtex0;
uniform int isEyeInWater;
uniform float blindFactor;
#if MC_VERSION >= 11900
uniform float darknessFactor;
#endif
uniform mat4 gbufferProjectionInverse;
uniform ivec2 eyeBrightnessSmooth;
uniform float timeBrightness, wetness;
#endif

#if defined VL || (defined LPV_FOG && defined VX_SUPPORT)
uniform sampler2D colortex5;
uniform int frameCounter;
#endif

#ifdef WATER_FOG
uniform float timeAngle, shadowFade;
uniform mat4 gbufferModelView;
uniform float eyeAltitude;
#endif

// Global Variables //
#ifdef WATER_FOG
const vec2 sunRotationData = vec2(cos(sunPathRotation * 0.01745329251994), -sin(sunPathRotation * 0.01745329251994));
float fractTimeAngle = fract(timeAngle - 0.25);
float ang = (fractTimeAngle + (cos(fractTimeAngle * 3.14159265358979) * -0.5 + 0.5 - fractTimeAngle) / 3.0) * 6.28318530717959;
vec3 sunVec = normalize((gbufferModelView * vec4(vec3(-sin(ang), cos(ang) * sunRotationData) * 2000.0, 1.0)).xyz);
vec3 upVec = normalize(gbufferModelView[1].xyz);
float waterEyeBrightness = eyeBrightnessSmooth.y / 240.0;
float waterCaveFactor = mix(clamp((eyeAltitude - 56.0) / 16.0, float(sign(isEyeInWater)), 1.0), 1.0, sqrt(waterEyeBrightness));
float waterSunVisibility = clamp(dot(sunVec, upVec) + 0.1, 0.0, 0.25) * 4.0;
#endif

// Includes //
#if defined WATER_FOG || defined REFRACTION
#include "/lib/util/ToView.glsl"
#endif

#ifdef REFRACTION
#include "/lib/util/encode.glsl"
#endif

#ifdef WATER_FOG
#define eBS waterEyeBrightness
#define caveFactor waterCaveFactor
#define sunVisibility waterSunVisibility
#include "/lib/water/waterFog.glsl"
#undef eBS
#undef caveFactor
#undef sunVisibility
#endif

#if defined VL || (defined LPV_FOG && defined VX_SUPPORT)
#include "/lib/atmosphere/volumetricResolution.glsl"
#endif

// Main //
void main() {
    vec2 sceneCoord = texCoord;

    #ifdef REFRACTION
    float refractionZ0 = texture2D(depthtex0, texCoord).r;

    if (texture2D(depthtex1, texCoord).r > refractionZ0) {
        vec3 distort = texture2D(colortex7, texCoord).rgb;

        if (distort.xy != vec2(0.0)) {
            vec3 refractionViewPos = ToView(vec3(texCoord, refractionZ0));
            float fovScale = gbufferProjection[1][1] / 1.37;

            distort = decodeNormal(distort.xy) * REFRACTION_STRENGTH * (1.0 + length(refractionViewPos.y) * float(isEyeInWater == 1));
            distort.xy *= vec2(1.0 / aspectRatio, 1.0) * fovScale / max(length(refractionViewPos.xyz), 8.0);

            vec2 newCoord = clamp(texCoord + distort.xy, 0.0, 1.0);
            float distortMask = texture2D(colortex7, newCoord).b;

            if (distortMask > 0.79 && distortMask < 0.81 && refractionZ0 > 0.56) sceneCoord = newCoord;
        }
    }
    #endif

    vec3 color = texture2D(colortex0, sceneCoord).rgb;
    #ifdef GI
         color = max(color, vec3(0.0));
    #endif
         color = pow(color, vec3(2.2));

    #ifdef WATER_FOG
    if (isEyeInWater == 1) {
        float z0 = texture2D(depthtex0, texCoord).r;
        vec3 viewPos = ToView(vec3(texCoord, z0));

        vec3 colorMult = vec3(1.0);
        vec4 waterFog = getWaterFog(colorMult, viewPos);
        color *= colorMult;
        color = mix(sqrt(color), sqrt(waterFog.rgb), waterFog.a);
        color *= color;
    }
    #endif

    #if defined VL || (defined LPV_FOG && defined VX_SUPPORT)
    if (isEyeInWater != 2) {
        ivec2 pixel = ivec2(gl_FragCoord.xy);

        #if VOLUMETRICS_RESOLUTION == 1
        vec4 volumetrics = texelFetch(colortex5, pixel, 0);
        #else
        ivec2 cell;
        vec4 tapWeights = getVolumetricTapWeights(pixel, texelFetch(depthtex0, pixel, 0).r, 512.0, true, cell);
        vec4 volumetrics = vec4(0.0);

        for (int i = 0; i < 4; i++) {
            volumetrics += texelFetch(colortex5, getVolumetricTapCell(cell, i), 0) * tapWeights[i];
        }
        #endif

        color = color * volumetrics.a + volumetrics.rgb;
    }
    #endif

    /* DRAWBUFFERS:0 */
    gl_FragData[0] = vec4(color, 1.0);
}

#endif

//**//**//**//**//**//**//**//**//**//**//**//**//**//**//

#ifdef VSH

// Varyings //
out vec2 texCoord;

// Main //
void main() {
    texCoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
    gl_Position = ftransform();
}

#endif
