#ifndef CLOUD_PASS
#define SOLAS_DEFERRED_LIGHTING
#endif
#include "/lib/common.glsl"

#ifdef FSH

// VSH Data
in vec2 texCoord;

// Uniforms
uniform int isEyeInWater;
uniform int frameCounter;

#ifdef OVERWORLD
uniform int worldDay;
uniform int moonPhase;

#ifdef VOLUMETRIC_CLOUDS
uniform int worldTime;
#endif

#if defined VOLUMETRIC_CLOUDS || defined CIRRUS_CLOUDS || defined SOLAS_DEFERRED_LIGHTING
uniform float shadowFade;
#endif

uniform float timeAngle, timeBrightness, wetness;

#if MC_VERSION >= 12104
uniform float isPaleGarden;
#endif

uniform vec3 skyColor;
#endif

uniform float far, near;

uniform float blindFactor, nightVision;
#if MC_VERSION >= 11900
uniform float darknessFactor;
#endif

uniform float frameTimeCounter;

uniform ivec2 eyeBrightnessSmooth;

uniform vec3 cameraPosition;

uniform sampler2D colortex0;
uniform sampler2D depthtex0;
uniform sampler2D noisetex;

#if defined VOLUMETRIC_CLOUDS || defined CIRRUS_CLOUDS
uniform sampler2D cloudNoiseSampler;
#endif
#if defined VOLUMETRIC_CLOUDS || defined CIRRUS_CLOUDS
uniform float cloudRain;
#endif

#ifdef VOLUMETRIC_CLOUDS
uniform sampler2D colortex5;
uniform sampler2D colortex6;
#endif

#ifdef SOLAS_DEFERRED_LIGHTING
uniform sampler2D colortex4, colortex9, colortex10, colortex11, colortex13;
#if defined GENERATED_MATERIAL_DATA && !defined GI
uniform sampler2D colortex7;
#endif
uniform vec4 lightningBoltPosition;
uniform mat4 shadowProjection, shadowModelView;
#if defined VX_SUPPORT && !defined GI
uniform sampler3D floodfillSampler, floodfillSamplerCopy;
#endif
#endif
#ifdef SCREEN_SPACE_SHADOWS
uniform mat4 gbufferProjection;
#endif

#if AO_TYPE == 1 || AO_TYPE == 2
uniform sampler2D colortex12;
#endif

#ifdef GI
#if defined GI_FAR_COLOR_BLUR && GI_DEBUG == 13
#include "/lib/vx/giFarSource.glsl"
#endif
#ifndef SOLAS_DEFERRED_LIGHTING
uniform sampler2D colortex11, colortex13;
#endif
#ifdef GENERATED_MATERIAL_DATA
uniform sampler2D colortex7;
#endif
uniform sampler2D colortex1;
uniform sampler2D colortex14;

uniform usampler3D voxelGiSampler;
uniform sampler3D floodfillSampler, floodfillSamplerCopy;
uniform sampler3D giCacheSampler;
#endif

uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;
uniform mat4 gbufferProjectionInverse;

// Pipeline Options //

// Global Variables //
#include "/lib/lighting/frameLighting.glsl"

// Includes
#include "/lib/util/bayerDithering.glsl"
#include "/lib/util/ToView.glsl"
#include "/lib/util/ToWorld.glsl"

#ifdef OVERWORLD
#include "/lib/color/lightColor.glsl"
#include "/lib/atmosphere/sky.glsl"

#ifdef ROUND_SUN_MOON
#include "/lib/atmosphere/sunMoon.glsl"
#endif

#if defined VOLUMETRIC_CLOUDS || defined CIRRUS_CLOUDS
#include "/lib/atmosphere/volumetricClouds.glsl"
#endif

#ifdef VOLUMETRIC_CLOUDS
#include "/lib/atmosphere/volumetricResolution.glsl"
#endif

#ifdef CIRRUS_CLOUDS
#include "/lib/atmosphere/cirrusClouds.glsl"
#endif

#ifdef STARS
#include "/lib/atmosphere/stars.glsl"
#endif

#ifdef OVERWORLD_NEBULA
#include "/lib/atmosphere/overworldNebula.glsl"
#endif
#endif

#ifdef END
#include "/lib/color/lightColor.glsl"
#include "/lib/atmosphere/endSky.glsl"
#endif
#include "/lib/atmosphere/fog.glsl"

#ifdef SCREEN_SPACE_SHADOWS
#include "/lib/lighting/screenSpaceShadows.glsl"
#endif

#if defined GI && defined SOLAS_DEFERRED_LIGHTING && AO_TYPE == 1
#include "/lib/lighting/ssao.glsl"
#elif defined GI && defined SOLAS_DEFERRED_LIGHTING && AO_TYPE == 2
#include "/lib/lighting/gtao.glsl"
#endif

#if defined GI || (defined VX_SUPPORT && defined SOLAS_DEFERRED_LIGHTING)
#include "/lib/vx/voxelization.glsl"
#endif
#ifdef GI
#include "/lib/vx/giVoxel.glsl"
#define GI_VOXEL_NORMALS
#include "/lib/vx/giNormal.glsl"
#include "/lib/vx/giApply.glsl"
#ifdef GI_FAR_COLOR_BLUR
#include "/lib/vx/giFarColor.glsl"
#endif
#endif

#ifdef SOLAS_DEFERRED_LIGHTING
#ifdef GENERATED_MATERIAL_DATA
#include "/lib/pbr/generatedMaterialData.glsl"
#endif
#include "/lib/lighting/opaqueMaterial.glsl"
#include "/lib/util/transformMacros.glsl"
#include "/lib/util/ToShadow.glsl"
#include "/lib/pbr/ggx.glsl"
#include "/lib/lighting/lightning.glsl"
#include "/lib/lighting/shadows.glsl"
#include "/lib/lighting/surfaceLighting.glsl"
#ifdef TAA
#ifndef GI
#include "/lib/antialiasing/jitterPattern.glsl"
#endif
#endif
#include "/lib/lighting/opaqueResolve.glsl"
#endif

// Main //
#ifdef CLOUD_PASS
void main() {
    #ifdef VOLUMETRIC_CLOUDS
    ivec2 pixel = getVolumetricPixel();
    vec2 coord = (vec2(pixel) + 0.5) / vec2(textureSize(depthtex0, 0));
    float z0 = texelFetch(depthtex0, pixel, 0).r;
    vec3 viewPos = ToView(vec3(coord, z0));
    float atmosphereHardMixFactor = 0.0;
    vec3 atmosphereColor = getAtmosphere(viewPos, ToWorld(viewPos), atmosphereHardMixFactor);
    vec4 vc = vec4(0.0);
    vec2 cloudRange = vec2(VC_DISTANCE);

    float blueNoiseDither = texture2D(noisetex, gl_FragCoord.xy / 512.0).b;
    #ifdef TAA
          blueNoiseDither = fract(blueNoiseDither + 1.61803398875 * mod(float(frameCounter), 3600.0));
    #endif

    computeVolumetricClouds(vc, atmosphereColor, coord, z0, blueNoiseDither, cloudRange);

    /* RENDERTARGETS: 5,6 */
    gl_FragData[0] = vec4(vc.rgb * vc.a, vc.a);
    gl_FragData[1].rg = cloudRange * vc.a;
    #else
    /* RENDERTARGETS: 5,6 */
    gl_FragData[0] = vec4(0.0);
    gl_FragData[1] = vec4(0.0);
    #endif
}

#else
void main() {
    ivec2 pixel = ivec2(gl_FragCoord.xy);
    vec3 color = texelFetch(colortex0, pixel, 0).rgb;
    vec4 resolvedSurface = vec4(0.0), resolvedReceptor = vec4(0.0);
    #ifdef GENERATED_MATERIAL_DATA
    vec4 reflectionOut = texelFetch(colortex7, pixel, 0);
    #endif
    #ifdef GI
         color = max(color, vec3(0.0));
    #endif

    float z0 = texture2D(depthtex0, texCoord).r;
    vec3 viewPos = ToView(vec3(texCoord, z0));
    vec3 worldPos = ToWorld(viewPos);

    #if defined OVERWORLD
    float atmosphereHardMixFactor = 0.0;
    vec3 atmosphereColor = getAtmosphere(viewPos, worldPos, atmosphereHardMixFactor);
    #elif defined NETHER
    vec3 atmosphereColor = netherColSqrt.rgb * 0.25;
    #elif defined END
    vec3 atmosphereColor = endAmbientColSqrt * 0.175;
    #endif

    //Volumetric Clouds
    vec4 vc = vec4(0.0);
    vec2 cloudRange = vec2(VC_DISTANCE);

    float blueNoiseDither = texture2D(noisetex, gl_FragCoord.xy / 512.0).b;
    #ifdef TAA
          blueNoiseDither = fract(blueNoiseDither + 1.61803398875 * mod(float(frameCounter), 3600.0));
    #endif

    #ifdef VOLUMETRIC_CLOUDS
    vec2 cloudRangeSum = vec2(0.0);

    #if VOLUMETRICS_RESOLUTION == 1
    vc = texelFetch(colortex5, ivec2(gl_FragCoord.xy), 0);
    cloudRangeSum = texelFetch(colortex6, ivec2(gl_FragCoord.xy), 0).rg;
    #else
    ivec2 cloudCell;
    vec4 cloudWeights = getVolumetricTapWeights(ivec2(gl_FragCoord.xy), z0, VC_CLOUD_MAX_DISTANCE, false, cloudCell);

    for (int i = 0; i < 4; i++) {
        vc += texelFetch(colortex5, getVolumetricTapCell(cloudCell, i), 0) * cloudWeights[i];
        cloudRangeSum += texelFetch(colortex6, getVolumetricTapCell(cloudCell, i), 0).rg * cloudWeights[i];
    }
    #endif

    if (vc.a > 0.0001) {
        vc.rgb /= vc.a;
        cloudRange = cloudRangeSum / vc.a;
    } else {
        vc = vec4(0.0);
    }
    #endif

    //Sky
    if (z0 == 1.0) {
    #if defined OVERWORLD || defined END
    vec3 nViewPos = normalize(viewPos);

    float VoU = dot(nViewPos, upVec);
    float VoS = clamp(dot(nViewPos, sunVec), 0.0, 1.0);
    float VoM = clamp(dot(nViewPos, -sunVec), 0.0, 1.0);
    #endif
        #ifdef END
        color = getEndSky(worldPos, 0.0);
        #else
        color = atmosphereColor * (1.0 + Bayer8(gl_FragCoord.xy) / 32.0);
        #endif

        float occlusion = vc.a;

        #ifdef CIRRUS_CLOUDS
        vec4 cirrus = vec4(0.0);
        drawCirrusClouds(cirrus, atmosphereColor, worldPos, nViewPos, caveFactor, occlusion);
        #endif

        #ifdef OVERWORLD
        #ifdef OVERWORLD_NEBULA
        drawOverworldNebula(color, worldPos, VoU, VoM, caveFactor);
        #endif
        #endif

        #ifdef ROUND_SUN_MOON
        drawSunMoon(color, worldPos, nViewPos, VoU, VoS, VoM, caveFactor, occlusion);
        #endif

        #ifdef STARS
        drawStars(color, worldPos, sunVec, VoU, VoS, caveFactor, atmosphereHardMixFactor, occlusion, 0.6, 0.0);
        #endif

        #ifdef CIRRUS_CLOUDS
        color = fmix(color, cirrus.rgb, cirrus.a);
        #endif

        color *= 1.0 - blindFactor;
        #if MC_VERSION >= 11900
        color *= 1.0 - darknessFactor;
        #endif
    }

    if (z0 < 1.0) {
        vec4 stagedNormal = texelFetch(colortex9, pixel, 0);
        vec4 stagedMeta = texelFetch(colortex11, pixel, 0);
        vec4 stagedLight = texelFetch(colortex13, pixel, 0);
        vec3 directContribution = vec3(0.0), occludableContribution = vec3(0.0);
        vec3 surfaceView = opaqueViewPosition(texCoord, z0);
        vec3 surfaceWorld = ToWorld(surfaceView);
        vec3 linearColor;

        if (materialIsOpaque(stagedNormal)) {
            OpaqueMaterial surface = materialDecode(stagedNormal, texelFetch(colortex10, pixel, 0).rgb, stagedMeta, stagedLight);
            #ifdef GENERATED_MATERIAL_DATA
            if ((surface.flags & 3) == MATERIAL_TERRAIN) {
                reflectionOut = pbrEncodeTerrain(materialSafeNormal(surface.shadingNormal), materialSafeNormal(mat3(gbufferModelViewInverse) * surface.geometryNormal), surface.smoothness, surface.lightmap.y, pbrF0(color, surface.metalness, surface.f0), surface.puddle, surface.metalness > 0.5);
                #ifndef WORLD_SPACE_REFLECTIONS
                surface.metalness = 0.0;
                #endif
            }
            #endif
            linearColor = resolveOpaqueSurface(color, texCoord, z0, surfaceView, surfaceWorld, surface, stagedMeta,
                resolvedSurface, resolvedReceptor, directContribution, occludableContribution);
        } else {
            // Specialized forward surfaces are already lit. Do not reinterpret their RGB as albedo.
            linearColor = pow(max(color, vec3(0.0)), vec3(2.2));
            resolvedSurface = stagedMeta;
            resolvedReceptor = stagedLight;
            #ifdef SCREEN_SPACE_SHADOWS
            directContribution = max(stagedNormal.rgb, vec3(0.0));
            #endif
            #if AO_TYPE == 1 || AO_TYPE == 2
            occludableContribution = texelFetch(colortex10, pixel, 0).rgb;
            #endif
        }
        #ifdef GI
        float giScreenShadow = 1.0;
        float giOcclusion = 0.0;
        #endif

        #ifdef SCREEN_SPACE_SHADOWS
        vec3 directLight = directContribution;

        if (z0 > 0.56 && maxOf(directLight) > 0.0) {
            float screenSpaceShadow = getScreenSpaceShadow(viewPos, blueNoiseDither);
            #ifdef GI
            giScreenShadow = screenSpaceShadow;
            #endif
            if (screenSpaceShadow < 1.0) linearColor = max(linearColor - directLight * (1.0 - screenSpaceShadow), vec3(0.0));
        }
        #endif

        #if AO_TYPE == 1 || AO_TYPE == 2
        vec3 occludableLight = occludableContribution;
        #ifdef GI
        float aoOutside = 1.0 - giVolumeWeight(worldToVoxel(surfaceWorld));

        if (z0 > 0.56 && aoOutside > 0.0) {
            float sliceDither = Bayer4(gl_FragCoord.xy);
            float stepDither = texture2D(noisetex, gl_FragCoord.xy / 512.0).b;
            #ifdef TAA
            sliceDither = fract(sliceDither + 1.61803398875 * mod(float(frameCounter), 3600.0));
            stepDither = fract(stepDither + 0.7548776662 * mod(float(frameCounter), 3600.0));
            #endif
            #if AO_TYPE == 1
            giOcclusion = (1.0 - getSSAO(viewPos, texCoord, sliceDither, stepDither)) * aoOutside;
            #else
            giOcclusion = (1.0 - getGTAO(viewPos, texCoord, sliceDither, stepDither)) * aoOutside;
            #endif
            linearColor = max(linearColor - occludableLight * giOcclusion, vec3(0.0));
        }
        #else
        if (z0 > 0.56 && maxOf(occludableLight) > 0.0) {
            vec2 aoSize = vec2(textureSize(colortex12, 0));
            vec2 aoPos = (texCoord * vec2(textureSize(depthtex0, 0)) - 0.5) * 0.5;
            vec2 aoBase = floor(aoPos) - 1.0;
            float occlusion = 0.0;
            float occlusionWeight = 0.0;

            for (int i = 0; i < 16; i++) {
                vec2 aoTap = aoBase + vec2(i % 4, i / 4);
                vec2 aoData = texture2D(colortex12,(clamp(aoTap, vec2(0.0), aoSize - 1.0) + 0.5) / aoSize).rg;
                vec2 tent = max(1.0 - abs(aoTap - aoPos) * 0.5, 0.0);
                float weight = tent.x * tent.y / (0.01 + abs(aoData.g + viewPos.z) / -viewPos.z);
                occlusion += aoData.r * weight;
                occlusionWeight += weight;
            }

            linearColor = max(linearColor - occludableLight * (occlusion / max(occlusionWeight, 1e-8)), vec3(0.0));
        }
        #endif
        #endif

        #ifdef GI
        vec3 receptor = resolvedReceptor.rgb;
             receptor *= receptor;
        float giFade = giVolumeWeight(worldToVoxel(surfaceWorld));
        #ifdef GI_SCREEN_TRACE
        bool giInside = true;
        float giWeight = 1.0;
        float giSkyFade = giFade;
        #else
        bool giInside = giFade > 0.0;
        float giWeight = giFade;
        float giSkyFade = 1.0;
        #endif

        #if GI_DEBUG == 7
        if (texCoord.x > 0.5) receptor = vec3(0.0);
        #endif

        if (z0 > 0.56 && maxOf(receptor) > 0.0 && giFade < 1.0) {
            float level = resolvedReceptor.a;
            vec3 farLight = blockLightCol * (level * level * GI_FALLBACK_STRENGTH);
            #ifdef GI_FAR_COLOR_BLUR
            farLight = giFarTint(farLight, texCoord, -surfaceView.z);
            #endif
            linearColor = max(linearColor + receptor * farLight * (1.0 - giFade) * (1.0 - giOcclusion), vec3(0.0));
        }

        if (z0 > 0.56 && maxOf(receptor) > 0.0 && giInside) {
            vec3 surfaceMeta = resolvedSurface.rgb;
            vec4 gi = texelFetch(colortex1, pixel, 0);

            float receptorWeight = max(1.0 - surfaceMeta.b * giScreenShadow - (1.0 - float(surfaceMeta.r > 0.5) * 0.35) * giOcclusion, 0.0);
            float lightWeight = max(1.0 - (1.0 - float(surfaceMeta.r > 0.5) * 0.35) * giOcclusion, 0.0);
            vec3 giDelta = giAmbientDelta(gi, surfaceMeta.g, giSkyFade, viewPos);

            #if GI_DEBUG == 8
            linearColor = pow(max(vec3(gi.a), vec3(0.0)), vec3(2.2));
            #elif GI_DEBUG == 9
            linearColor = max(gi.rgb, vec3(0.0));
            #else
            linearColor = max(linearColor + giWeight * (receptor * receptorWeight * giDelta + receptor * (lightWeight - receptorWeight) * gi.rgb * GI_STRENGTH), vec3(0.0));
            #endif
        }
        #endif

        color = pow(max(linearColor, vec3(0.0)), vec3(1.0 / 2.2));

        if (materialIsOpaque(stagedNormal)) color += texelFetch(colortex4, pixel, 0).rgb;
        Fog(color, viewPos, atmosphereColor, z0);
    }

    //Volumetric Clouds
    #if defined VOLUMETRIC_CLOUDS || defined END_CLOUDY_FOG
    vc.rgb = pow(max(vc.rgb, vec3(0.0)), vec3(1.0 / 2.2));

    color = mix(color, vc.rgb, vc.a);
    #endif

    #ifdef GI
    #if GI_DEBUG == 1
    if (z0 < 1.0) color = resolvedReceptor.rgb;
    #elif GI_DEBUG == 2
    if (z0 < 1.0) color = vec3(resolvedSurface.g);
    #elif GI_DEBUG == 3
    if (z0 < 1.0) color = vec3(resolvedSurface.b);
    #elif GI_DEBUG == 13 && defined GI_FAR_COLOR_BLUR
    color = vec3(0.0, float(giFarVanillaSource(texelFetch(colortex11, pixel, 0).r)), 0.0);
    #elif GI_DEBUG == 14 && defined GI_FAR_COLOR_BLUR
    vec3 field = giFarField(colortex3, texCoord);
    color = clamp(field * 64.0, vec3(0.0), vec3(1.0));
    #elif GI_DEBUG == 15
    color = vec3(1.0 - giVolumeWeight(worldToVoxel(worldPos)), giVolumeWeight(worldToVoxel(worldPos)), 0.0);
    #elif GI_DEBUG == 12
    if (z0 < 1.0) color = texture2D(colortex14, texCoord).rgb;
    #elif GI_DEBUG == 11
    if (z0 < 1.0) {
        ivec3 giCacheCell = ivec3(worldToVoxel(worldPos) + mat3(gbufferModelViewInverse) * giViewNormal(texCoord, giToView(vec3(texCoord, z0))) * 0.5);
        vec4 giCache = any(lessThan(giCacheCell, ivec3(0))) || any(greaterThanEqual(giCacheCell, ivec3(voxelVolumeSize))) ? vec4(0.0, 0.0, 0.0, -1.0) : texelFetch(giCacheSampler, giCacheAddressAt(giCacheCell, frameCounter), 0);

        color = giCache.a < 0.0 ? vec3(1.0, 0.0, 1.0) : vec3(giCache.a);
    }
    #elif GI_DEBUG == 5 || GI_DEBUG == 6
    if (z0 < 1.0) {
        vec3 giVoxelPos = worldToVoxel(worldPos + normalize(worldPos) * 0.05);
        color = vec3(0.0);

        if (all(greaterThanEqual(giVoxelPos, vec3(0.0))) && all(lessThan(giVoxelPos, voxelVolumeSize))) {
            uint giWord = texelFetch(voxelGiSampler, ivec3(giVoxelPos), 0).r;

            #if GI_DEBUG == 5
            color = pow(giVoxelAlbedo(giWord), vec3(1.0 / 2.2));
            #else
            color = vec3(giVoxelNonFull(giWord), giVoxelSeeThrough(giWord), giVoxelPlant(giWord));
            #endif
        }
    }
    #endif
    #endif

    // Marker/emission in colortex11 already have the final representation.
    // Only the moving-light pass needs the full-resolution diffuse receptor later.
    #if defined GI && defined GI_DYNAMIC_LIGHTS
    #ifdef GENERATED_MATERIAL_DATA
    /* RENDERTARGETS: 0,4,5,6,13,9,7 */
    gl_FragData[6] = reflectionOut;
    #else
    /* RENDERTARGETS: 0,4,5,6,13,9 */
    #endif
    gl_FragData[4] = resolvedReceptor;
    gl_FragData[5] = vec4(0.0);
    #else
    #ifdef GENERATED_MATERIAL_DATA
    /* RENDERTARGETS: 0,4,5,6,9,7 */
    gl_FragData[5] = reflectionOut;
    #else
    /* RENDERTARGETS: 0,4,5,6,9 */
    #endif
    gl_FragData[4] = vec4(0.0);
    #endif
    gl_FragData[0].rgb = color;
    // The opaque capture is floating-point HDR. Keep display-space radiance
    // directly; the legacy eighth-root packing wastes its colour precision.
    gl_FragData[1].rgb = max(color.rgb, vec3(0.0));
    gl_FragData[2] = vc;
    gl_FragData[3].rg = cloudRange;
}
#endif

#endif

//**//**//**//**//**//**//**//**//**//**//**//**//**//**//

#ifdef VSH

// VSH Data
out vec2 texCoord;

// Main //
void main() {
    //Coords
    texCoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;

    //Position
    gl_Position = ftransform();
}

#endif
