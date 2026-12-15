#define COMPOSITE_1

// Settings //
#include "/lib/common.glsl"

#ifdef FSH

// Varyings //
in vec2 texCoord;

// Uniforms
uniform sampler2D colortex0;
#ifdef GI
uniform sampler2D colortex11;
#include "/lib/vx/giParticleReactive.glsl"
#endif

#ifdef REFRACTION
uniform float aspectRatio;
uniform sampler2D colortex7;
uniform sampler2D depthtex1;
uniform mat4 gbufferProjection;
#endif

#if defined WATER_FOG || defined VL || defined REFRACTION || (defined LPV_FOG && defined VX_SUPPORT) || (defined GI && defined GI_DYNAMIC_LIGHTS)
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
#endif
#if defined VL || (defined LPV_FOG && defined VX_SUPPORT) || (defined GI && defined GI_DYNAMIC_LIGHTS)
uniform int frameCounter;
#endif
#if defined GI && defined GI_DYNAMIC_LIGHTS
uniform vec3 cameraPosition;
uniform float viewHeight;
uniform mat4 gbufferModelViewInverse;
#ifndef WATER_FOG
uniform mat4 gbufferModelView;
#endif
#ifndef REFRACTION
uniform sampler2D depthtex1;
#ifdef GENERATED_MATERIAL_DATA
uniform sampler2D colortex7;
#endif
#endif
uniform sampler2D colortex13;
#endif

#ifdef WATER_FOG
uniform float timeAngle, shadowFade;
uniform mat4 gbufferModelView;
uniform vec3 fogColor;
#endif

// Global Variables //
#ifdef WATER_FOG
const vec2 sunRotationData = vec2(cos(sunPathRotation * 0.01745329251994), -sin(sunPathRotation * 0.01745329251994));
float fractTimeAngle = fract(timeAngle - 0.25);
float ang = (fractTimeAngle + (cos(fractTimeAngle * 3.14159265358979) * -0.5 + 0.5 - fractTimeAngle) / 3.0) * 6.28318530717959;
vec3 sunVec = normalize((gbufferModelView * vec4(vec3(-sin(ang), cos(ang) * sunRotationData) * 2000.0, 1.0)).xyz);
vec3 upVec = normalize(gbufferModelView[1].xyz);
float waterEyeBrightness = eyeBrightnessSmooth.y / 240.0;
float waterSunVisibility = clamp((dot(sunVec, upVec) + 0.15) * 3.0, 0.0, 1.0);
#endif

// Includes
#if defined WATER_FOG || defined REFRACTION || (defined GI && defined GI_DYNAMIC_LIGHTS)
#include "/lib/util/ToView.glsl"
#endif

#ifdef REFRACTION
#include "/lib/util/encode.glsl"
#endif

#ifdef WATER_FOG
#define sunVisibility waterSunVisibility
#include "/lib/color/lightColor.glsl"
#include "/lib/water/waterFog.glsl"
#undef sunVisibility
#endif

#if defined VL || (defined LPV_FOG && defined VX_SUPPORT)
#include "/lib/atmosphere/volumetricResolution.glsl"
#endif

#if defined GI && defined GI_DYNAMIC_LIGHTS
#include "/lib/util/ToWorld.glsl"
#include "/lib/vx/voxelization.glsl"
#include "/lib/vx/giNormal.glsl"
#if defined GI_MATERIAL_NORMALS && defined GENERATED_MATERIAL_DATA
#include "/lib/pbr/generatedMaterialData.glsl"
#endif
#include "/lib/vx/giMovingEmission.glsl"
#include "/lib/vx/giMovingPT.glsl"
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
    ivec2 maskSize = textureSize(colortex11, 0);
    ivec2 maskPixel = clamp(ivec2(sceneCoord * vec2(maskSize)), ivec2(0), maskSize - 1);
    bool particle = giParticleReactive(texelFetch(colortex11, maskPixel, 0).r);
    bool reactive = particle || (GI_ACCUMULATION <= 0.0 && GI_FILTER <= 0.0);
    #ifdef GI_DYNAMIC_LIGHTS
    reactive = reactive || giIsMovingEmitter(texelFetch(colortex11, maskPixel, 0).r);
    #endif
    #endif
    #ifdef GI
         color = max(color, vec3(0.0));
    #endif
         color = pow(color, vec3(2.2));
    #if defined GI && defined GI_DYNAMIC_LIGHTS
    vec3 transientLight = vec3(0.0);

    // One buffer header lookup when there are no dynamic emitters. No static-GI ray count increase.
    if (!particle && giMovingActive()) {
        float d = texture2D(depthtex0, sceneCoord).r;
        float opaque = texture2D(depthtex1, sceneCoord).r;

        if (d > 0.56 && d < 1.0 && abs(d - opaque) < 0.000001) {
            vec3 material = texture2D(colortex13, sceneCoord).rgb;

            if (maxOf(material) > 0.0) {
                vec3 view = giToView(vec3(sceneCoord, d));
                vec3 n = giViewNormal(sceneCoord, view);

                if (!any(isnan(n))) {
                    vec3 shading = n;
                    #if defined GI_MATERIAL_NORMALS && defined GENERATED_MATERIAL_DATA
                    // The opaque staging buffer has been reused by this point,
                    // but the reflection material still holds its shading normal.
                    ivec2 materialSize = textureSize(colortex7, 0);
                    vec4 data = texelFetch(colortex7, clamp(ivec2(sceneCoord * vec2(materialSize)), ivec2(0), materialSize - 1), 0);
                    // Packed terrain's upper normal/face word is below 0.5;
                    // translucent water/glass use a separate ~0.8 marker here.
                    if (!any(isnan(data)) && !any(isinf(data)) && all(greaterThanEqual(data, vec4(0.0))) && all(lessThanEqual(data, vec4(1.0))) && data.b < 0.5 && pbrTerrain(data)) {
                        vec3 candidate = pbrDecodeNormal(data);
                        if (dot(candidate, n) > 0.02) shading = candidate;
                    }
                    #endif
                    transientLight = material * material * giMovingPathLight(view, n, shading);
                }
            }
        }
    }
    #endif

    #ifdef WATER_FOG
    if (isEyeInWater == 1) {
        float z0 = texture2D(depthtex0, sceneCoord).r;
        vec3 viewPos = ToView(vec3(sceneCoord, z0));
        vec2 eyeLightmap = vec2(eyeBrightnessSmooth) / 240.0;
        vec3 waterIllumination = getWaterAmbientLight(eyeLightmap);
        #ifndef VL
        // With the shadowed volume disabled, keep the same medium and source
        // energy. Skylight supplies the visibility approximation in this path.
        #ifdef OVERWORLD
        vec3 waterLightVec = sunVec * ((timeAngle < 0.5325 || timeAngle > 0.9675) ? 1.0 : -1.0);
        waterIllumination += getWaterDirectionalLight(lightCol, dot(normalize(viewPos), waterLightVec))
                           * (shadowFade * (1.0 - wetness * 0.5) * clamp(eyeLightmap.y * eyeLightmap.y, 0.0, 1.0))
                           * getWaterDirectionalTimeResponse(waterSunVisibility, timeBrightness);
        #elif defined END
        waterIllumination += getWaterDirectionalLight(lightCol, dot(normalize(viewPos), getEndFlashViewDirection()));
        #endif
        #endif
        WaterOptics optics = getWaterOptics(length(viewPos), getWaterTint(fogColor), waterIllumination);
        #if defined GI && defined GI_DYNAMIC_LIGHTS
        transientLight *= optics.transmittance;
        #endif
        color = color * optics.transmittance + optics.scattering;
    }
    #endif

    #if defined VL || (defined LPV_FOG && defined VX_SUPPORT)
    if (isEyeInWater != 2
        #if defined END && !(defined LPV_FOG && defined VX_SUPPORT)
        && getEndFlashStrength() > 0.0
        #endif
    ) {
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
        #if defined GI && defined GI_DYNAMIC_LIGHTS
        transientLight *= volumetrics.a;
        #endif
    }
    #endif

    /* DRAWBUFFERS:0 */
    gl_FragData[0] = vec4(color, 1.0);
    #if defined GI && defined GI_DYNAMIC_LIGHTS
    /* RENDERTARGETS: 0,11,9 */
    gl_FragData[1] = vec4(float(reactive), 0.0, 0.0, 1.0);

    // colortex9's opaque material role has finished. Do not accumulate transient radiance in TAA.
    gl_FragData[2] = vec4(transientLight, 1.0);
    #elif defined GI && defined TAA
    /* RENDERTARGETS: 0,11 */
    gl_FragData[1] = vec4(float(reactive), 0.0, 0.0, 1.0);
    #endif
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
