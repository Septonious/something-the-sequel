#include "/lib/common.glsl"

#ifdef FSH

in vec2 texCoord;

uniform int isEyeInWater;
uniform int frameCounter;

uniform float timeAngle, timeBrightness, wetness;
uniform float shadowFade;
uniform float blindFactor;
#if MC_VERSION >= 11900
uniform float darknessFactor;
#endif
uniform float frameTimeCounter;

uniform ivec2 eyeBrightnessSmooth;

uniform vec3 cameraPosition;
uniform vec3 skyColor;

uniform sampler2D noisetex;

#if defined VOLUMETRIC_CLOUDS || defined CIRRUS_CLOUDS
uniform sampler2D cloudNoiseSampler;
#endif
#if defined VOLUMETRIC_CLOUDS || defined CIRRUS_CLOUDS
uniform float cloudRain;
#endif

uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;
uniform mat4 gbufferProjectionInverse;

const bool colortex8Clear = false;

const vec2 sunRotationData = vec2(cos(sunPathRotation * 0.01745329251994), -sin(sunPathRotation * 0.01745329251994));
float fractTimeAngle = fract(timeAngle - 0.25);
float ang = (fractTimeAngle + (cos(fractTimeAngle * 3.14159265358979) * -0.5 + 0.5 - fractTimeAngle) / 3.0) * 6.28318530717959;
vec3 sunVec = normalize((gbufferModelView * vec4(vec3(-sin(ang), cos(ang) * sunRotationData) * 2000.0, 1.0)).xyz);
vec3 upVec = normalize(gbufferModelView[1].xyz);

float eBS = eyeBrightnessSmooth.y / 240.0;
float caveFactor = mix(clamp((cameraPosition.y - 56.0) / 16.0, float(sign(isEyeInWater)), 1.0), 1.0, eBS);
float sunVisibility = clamp((dot(sunVec, upVec) + 0.15) * 3.0, 0.0, 1.0);
float moonVisibility = clamp((dot(-sunVec, upVec) + 0.15) * 3.0, 0.0, 1.0);
vec3 lightVec = sunVec * ((timeAngle < 0.5325 || timeAngle > 0.9675) ? 1.0 : -1.0);

#include "/lib/util/ToView.glsl"
#include "/lib/color/lightColor.glsl"
#ifdef END
#include "/lib/atmosphere/endSky.glsl"
#else
#include "/lib/atmosphere/sky.glsl"
#endif
#include "/lib/atmosphere/skyCapture.glsl"

#if defined VOLUMETRIC_CLOUDS || defined CIRRUS_CLOUDS
#include "/lib/atmosphere/volumetricClouds.glsl"
#endif

#ifdef CIRRUS_CLOUDS
#define SKY_CAPTURE_PASS
#include "/lib/atmosphere/cirrusClouds.glsl"
#endif

#ifdef OVERWORLD_NEBULA
#include "/lib/atmosphere/overworldNebula.glsl"
#endif
#ifdef STARS
#include "/lib/atmosphere/stars.glsl"
#endif

void main() {
    /* RENDERTARGETS: 8 */
    #ifdef END
    // No cloud tile in the End. Use the actual capture dimensions, even when the global buffer is tall.
    gl_FragData[0] = vec4(getEndSky(skyCaptureDirection(texCoord), 3.6 / (3.14159265359 * skyCaptureSize)), 1.0);
    #else
    ivec2 texel = ivec2(gl_FragCoord.xy);
    #if defined VX_SUPPORT && defined CIRRUS_CLOUDS && defined VOLUMETRIC_CLOUDS
    const ivec2 volumeOffset = ivec2(0, REFLECTION_CAPTURE_RESOLUTION);
    bool volumeTile = texel.y >= REFLECTION_CAPTURE_RESOLUTION;
    #ifdef SKY_VOLUME_PASS
    // Preserve the combined capture while updating only the upper tile.
    if (!volumeTile) {
        gl_FragData[0] = texelFetch(colortex8, texel, 0);

        return;
    }

    ivec2 local = texel - volumeOffset;
    vec4 oldVolume = texelFetch(colortex8, texel, 0);
    vec4 oldCapture = texelFetch(colortex8, local, 0);

    if (any(isnan(oldCapture)) || any(isinf(oldCapture))) oldCapture = vec4(0.0);
    bool valid = !any(isnan(oldVolume)) && !any(isinf(oldVolume)) && oldVolume.a >= 0.0 && oldVolume.a <= 1.0;
    bool update = ((local.x + local.y * 3) & 7) == (frameCounter & 7) || oldCapture.a < 0.5 || frameCounter < 2 || !valid;

    if (update) {
        vec2 pixel = vec2(local) + 0.5;
        vec3 worldPos = skyCaptureDirection(pixel / skyCaptureSize);
        vec3 viewPos = mat3(gbufferModelView) * worldPos;
        float atmosphereHardMixFactor = 0.0;
        vec3 atmosphereColor = getAtmosphere(viewPos, worldPos, atmosphereHardMixFactor);
        float dither = fract(texture2D(noisetex, pixel / 512.0).b + 1.61803398875 * mod(float(frameCounter), 3600.0));
        vec4 vc = vec4(0.0);
        vec2 cloudRange = vec2(VC_DISTANCE);
        computeVolumetricClouds(vc, atmosphereColor, worldPos, VC_CLOUD_MAX_DISTANCE, dither, cloudRange);

        if (oldCapture.a >= 0.5 && frameCounter >= 2 && valid) vc = mix(vc, oldVolume, 0.5);
        oldVolume = vc;
    }

    gl_FragData[0] = oldVolume;

    return;
    #else
    // Preserve the updated volumetric tile in the second ping-pong pass.
    if (volumeTile) {
        gl_FragData[0] = texelFetch(colortex8, texel, 0);

        return;
    }
    #endif
    #endif
    vec4 capture = texelFetch(colortex8, texel, 0);

    if (any(isnan(capture)) || any(isinf(capture))) capture = vec4(0.0);

    bool updateVolume = ((texel.x + texel.y * 3) & 7) == (frameCounter & 7) || capture.a < 0.5 || frameCounter < 2;
    #ifdef CIRRUS_CLOUDS
    // Planar clouds must be evaluated coherently across the complete capture.
    if (true) {
    #else
    if (updateVolume) {
    #endif
        vec3 worldPos = skyCaptureDirection(gl_FragCoord.xy / skyCaptureSize);
        vec3 viewPos = mat3(gbufferModelView) * worldPos;
        float atmosphereHardMixFactor = 0.0;
        vec3 atmosphereColor = getAtmosphere(viewPos, worldPos, atmosphereHardMixFactor);
        vec3 color = atmosphereColor;
        float dither = fract(texture2D(noisetex, gl_FragCoord.xy / 512.0).b + 1.61803398875 * mod(float(frameCounter), 3600.0));
        vec4 vc = vec4(0.0);
        vec2 cloudRange = vec2(VC_DISTANCE);

        #ifdef VOLUMETRIC_CLOUDS
        #if defined CIRRUS_CLOUDS && defined VX_SUPPORT
        vc = texelFetch(colortex8, texel + volumeOffset, 0);
        #else
        computeVolumetricClouds(vc, atmosphereColor, worldPos, VC_CLOUD_MAX_DISTANCE, dither, cloudRange);
        #endif
        #endif

        #ifdef CIRRUS_CLOUDS
        float occlusion = vc.a;
        vec4 cirrus = vec4(0.0);
        drawCirrusClouds(cirrus, atmosphereColor, worldPos, viewPos, caveFactor, occlusion);
        #endif

        #ifdef OVERWORLD_NEBULA
        if (worldPos.y > 0.0) drawOverworldNebula(color, worldPos, worldPos.y, clamp(dot(viewPos, -sunVec), 0.0, 1.0), caveFactor);
        #endif

        #ifdef STARS
        drawStars(color, worldPos, sunVec, worldPos.y, clamp(dot(viewPos, sunVec), 0.0, 1.0), caveFactor, atmosphereHardMixFactor, 0.0, 0.6, 3.6 / (3.14159265359 * skyCaptureSize));
        #endif

        #ifdef CIRRUS_CLOUDS
        color = fmix(color, cirrus.rgb, cirrus.a);
        #endif

        #ifdef VOLUMETRIC_CLOUDS
        color = mix(color, pow(max(vc.rgb, vec3(0.0)), vec3(1.0 / 2.2)), vc.a);
        #endif

        #ifdef CIRRUS_CLOUDS
        capture = vec4(color, 1.0);
        #else
        capture = vec4(mix(color, capture.rgb, capture.a * 0.5), 1.0);
        #endif
    }

    gl_FragData[0] = capture;
    #endif
}

#endif

#ifdef VSH

out vec2 texCoord;

void main() {
    texCoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;

    gl_Position = ftransform();
}

#endif
