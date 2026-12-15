#ifndef SOLAS_SURFACE_LIGHTING
#define SOLAS_SURFACE_LIGHTING
#include "/lib/lighting/blockLightmap.glsl"

#ifdef VC_SHADOWS
#if defined OVERWORLD && defined VOLUMETRIC_CLOUDS && (defined GBUFFERS_TERRAIN || defined GBUFFERS_BLOCK || defined GBUFFERS_ENTITIES || defined GBUFFERS_TEXTURED || defined GBUFFERS_WATER || defined SOLAS_DEFERRED_LIGHTING)
#include "/lib/lighting/cloudShadows.glsl"
#endif
#endif

#if defined PBR_SPECULAR && defined GENERATED_MATERIAL_DATA
#include "/lib/pbr/generatedMaterialData.glsl"
#endif

#ifdef GI
#include "/lib/vx/giEmission.glsl"
#endif

// Linear radiance and the auxiliary terms consumed by the resolve/forward adapter.
struct SurfaceLightingResult {
    vec3 radiance;
    vec3 direct;
    vec3 occludable;
    #ifdef GI
    vec3 emission;
    vec3 receptor;
    vec2 surface;
    float farIntensity;
    #endif
};

// Surface types are shared by the opaque G-buffer and the forward wrapper.
// 0 = specialized forward geometry, 1 = terrain, 2 = entity, 3 = block entity.
SurfaceLightingResult evaluateSurfaceLighting(vec3 albedoRGB, vec3 screenPos, vec3 viewPos, vec3 worldPos,
                            vec3 newNormal, vec3 geometryNormalView, inout vec3 shadow,
                            vec2 lightmap, float NoU, float NoL, float NoE,
                            float subsurface, float emission, float smoothness,
                            float metalness, float f0, float vertexAlpha, float vanillaAo,
                            int surfaceKind) {
    SurfaceLightingResult result;
    #ifdef GI
    result.surface = vec2(0.0);
    #endif
    #ifdef END
    lightmap.y = 1.0;
    #endif
    vec3 albedo = albedoRGB;
    float lAlbedo = length(albedo);
    float emissionMask = clamp(emission, 0.0, 1.0);
    vec3 worldNormal = normalize(mat3(gbufferModelViewInverse) * newNormal);

    //Vanilla Directional Lighting
    float vanillaDiffuse = (0.25 * NoU + 0.75) + (0.667 - abs(NoE)) * (1.0 - abs(NoU)) * 0.15;
          vanillaDiffuse *= vanillaDiffuse;
    #ifdef END
    // There is no top-lit atmosphere in the End. Directional sources already
    // use their shading-normal cosine; a second world-axis multiplier would
    // also make an otherwise uniform sky darker on sides and undersides.
    vanillaDiffuse = 1.0;
    #endif

    if (surfaceKind == 1) NoL = pow(NoL, 1.0 + float(subsurface > 0.5) * 0.5);

    //Block Lighting
    float blockLightFalloff = vanillaBlockLightFalloff(lightmap.x);
    float blockLightMap = 1.15 * blockLightFalloff;

    vec3 blockLighting = blockLightCol * blockLightMap;
    #ifdef OVERWORLD
         blockLighting *= 1.0 - pow4(lightmap.y) * 0.75;
    #endif

    //Floodfill Lighting. Works only on Iris
    #if (!defined GI || defined GBUFFERS_HAND) && !defined GBUFFERS_BASIC && !defined GBUFFERS_WATER && !defined GBUFFERS_TEXTURED && !defined DH_TERRAIN && !defined DH_WATER && defined VX_SUPPORT
    vec3 voxelPos = worldToVoxel(worldPos);

    float floodfillFade = maxOf(abs(worldPos) / (voxelVolumeSize * 0.5));
          floodfillFade = clamp(floodfillFade, 0.0, 1.0);

    vec3 voxelLighting = vec3(0.0);

    if (isInsideVoxelVolume(voxelPos) && emissionMask < 0.001) {
        vec3 voxelSamplePos = voxelPos + worldNormal;
             voxelSamplePos /= voxelVolumeSize;
             voxelSamplePos = clamp(voxelSamplePos, 0.0, 1.0);

        vec3 lightVolume = vec3(0.0);

        if ((frameCounter & 1) == 0) {
            lightVolume = texture3D(floodfillSamplerCopy, voxelSamplePos).rgb;
        } else {
            lightVolume = texture3D(floodfillSampler, voxelSamplePos).rgb;
        }

        voxelLighting = pow(lightVolume, vec3(1.0 / FLOODFILL_RADIUS));

        //voxelLighting *= sqrt(length(max(vec3(0.0), voxelLighting - vec3(0.02)))) * 2.0;

        if (surfaceKind == 2) voxelLighting += pow16(lightmap.x) * blockLightCol;

        float mixFactor = 1.0 - floodfillFade * floodfillFade;

        blockLighting = mix(blockLighting, voxelLighting * FLOODFILL_BRIGHTNESS, mixFactor * 0.95);
    }
    #endif

    #if defined END && (AO_TYPE == 0 || AO_TYPE == 3)
    // Retain Minecraft's vertex contact AO throughout the voxel volume. GI
    // supplies large-scale visibility, not the sub-voxel corner interpolation.
    float ambientAO = mix(1.0, clamp(vanillaAo, 0.0, 1.0), clamp(AO_STRENGTH * (1.0 - subsurface), 0.0, 1.0));
    #elif AO_TYPE == 3
    float ambientAO = mix(1.0, vanillaAo, clamp(AO_STRENGTH * 0.65 * (1.0 - subsurface), 0.0, 0.7)
    #ifdef GI
        * (1.0 - giVolumeFade(worldPos, cameraPosition))
    #endif
    );
    #endif

    #ifdef GI
    // Keep the far fallback's lower calibration while sharing the same
    // falloff as forward receivers. Square-root encoding preserves dim light
    // in the existing UNORM8 field; the resolve only squares it back to linear.
    result.farIntensity = sqrt(clamp(0.20 * blockLightFalloff * vanillaDiffuse
    #if AO_TYPE == 3
        * ambientAO
    #endif
        , 0.0, 1.0));
    #ifdef GBUFFERS_HAND
    blockLighting *= 0.2;
    #elif defined GI_PARTICLE_PASS
    #ifdef GI_PARTICLE_LIGHTING
    blockLighting = giParticleBlockLight(worldPos, screenPos.xy, -viewPos.z, blockLighting);
    #endif
    // If particle GI is disabled, retain vanilla lightmap rather than blacking out sprites.
    #elif defined SOLAS_FORWARD_TRANSLUCENT || defined GBUFFERS_TEXTURED
    // These surfaces are shaded after the opaque resolve. Retain vanilla light.
    #elif defined GBUFFERS_WATER
    float farWeight = 1.0 - giVolumeWeight(worldToVoxel(worldPos));
    blockLighting *= farWeight * GI_FALLBACK_STRENGTH;
    #ifdef GI_FAR_COLOR_BLUR
    if (farWeight > 0.0) blockLighting = giFarTint(blockLighting, screenPos.xy, -viewPos.z);
    #endif
    #else
    blockLighting *= 0.0;
    #endif
    #endif

    //Shadow Calculations
    //Some code made by Emin and gri573
    float shadowVisibility = maxOf(abs(worldPos) / (vec3(shadowDistance, shadowDistance + 64.0, shadowDistance)));
          shadowVisibility = clamp(shadowVisibility, 0.0, 1.0);
          shadowVisibility = 1.0 - pow3(shadowVisibility);

    float shadowRange = shadowVisibility;

          #ifdef OVERWORLD
          shadowVisibility *= caveFactor;
          #endif

    //Subsurface scattering
    float VoL = clamp(dot(normalize(viewPos), lightVec), 0.0, 1.0);
    #ifdef END
    // No shadow or subsurface work is needed between flashes.
    if (getEndFlashStrength() <= 0.0) NoL = 0.0;
    #endif
    float sss = 0.0;

    if (subsurface > 0.0
    #ifdef END
        && getEndFlashStrength() > 0.0
    #endif
    ) {
        sss = pow8(VoL) * shadowFade * (1.0 - wetness * 0.5);
        NoL += subsurface * shadowVisibility * (1.0 + sss) * 0.5;
    }

    //Scene Lighting
    #ifndef NETHER
    vec3 fakeShadow = getFakeShadow(lightmap.y);

    if (NoL > 0.0001 && (shadowVisibility > 0.0 || shadowRange * fakeShadow.x > 0.0)) {
        float lightmapS = lightmap.y * lightmap.y * (3.0 - 2.0 * lightmap.y);

        vec3 worldPosM = worldPos;
        vec2 shadowDepthGradient = vec2(0.0);
        float shadowDepthBias = 0.0;

        #ifdef GBUFFERS_TEXTURED
            vec3 centerWorldPos = floor(worldPos + cameraPosition) - cameraPosition + 0.5;
            worldPosM = mix(centerWorldPos, worldPosM + vec3(0.0, 0.02, 0.0), lightmapS);
        #else
            //Shadow bias without peter-panning
            vec3 bias = worldNormal * 0.1 * (2.0 - 0.95 * max(NoL, 0.0));

            if (subsurface <= 0.0) {
                vec3 shadowClip = projMAD(shadowProjection, mat3(shadowModelView) * worldPos + shadowModelView[3].xyz);
                float shadowClipDistance = length(shadowClip.xy);
                float distortFactor = shadowClipDistance * shadowMapBias + (1.0 - shadowMapBias);
                vec3 geometryNormal = normalize(mat3(gbufferModelViewInverse) * geometryNormalView);
                vec3 shadowNormal = mat3(shadowModelView) * geometryNormal;
                float shadowNormalZ = shadowNormal.z < 0.0 ? min(shadowNormal.z, -0.1) : max(shadowNormal.z, 0.1);
                vec2 depthSlope = -diagonal3(shadowProjection).z * shadowNormal.xy / (diagonal3(shadowProjection).xy * shadowNormalZ);
                vec2 clipDirection = shadowClip.xy / max(shadowClipDistance, 0.000001);
                shadowDepthGradient = 0.2 * distortFactor * (depthSlope + shadowMapBias * shadowClipDistance / (1.0 - shadowMapBias) * dot(depthSlope, clipDirection) * clipDirection);
                shadowDepthBias = (0.0512 + length(shadowDepthGradient) * 1.5) / float(shadowMapResolution) + 2.0 / 65536.0;
                bias = geometryNormal * 2.0 * shadowDistance / float(shadowMapResolution) * distortFactor;
            }

            //Fix light leaking in caves
            if (lightmapS < 0.999) {
                #ifdef GBUFFERS_HAND
                    worldPosM = mix(vec3(0.0), worldPosM, 0.2 + 0.8 * lightmapS);
                #else
                    vec3 edgeNormal = subsurface <= 0.0 ? normalize(mat3(gbufferModelViewInverse) * geometryNormalView) : worldNormal;
                    vec3 edgeFactor = 0.2 * (0.5 - fract(worldPosM + cameraPosition + edgeNormal * 0.01));

                    #ifdef GBUFFERS_WATER
                        bias *= 0.7;
                        worldPosM += (1.0 - lightmapS) * edgeFactor;
                    #endif

                    worldPosM += (1.0 - pow2(pow2(max(vertexAlpha, lightmapS)))) * edgeFactor;
                #endif
            }

            worldPosM += bias;
        #endif

        vec3 shadowPos = ToShadow(worldPosM);
             shadowPos.z -= shadowDepthBias;
        float fade = clamp(length(viewPos.xz) * 0.01, 0.0, 1.0);
        float offset = max(0.00075 - shadowMapResolution * 0.0000001, 0.5 / float(shadowMapResolution));
              offset *= 1.0 + subsurface * (3.0 - 3.5 * fade);

        shadow = computeShadow(shadowPos, offset, subsurface, lightmap.y, surfaceKind == 1 ? 1.0 - fade : 0.0, shadowDepthGradient);
    }

    shadow = min(mix(fakeShadow, shadow, vec3(shadowVisibility)), mix(fakeShadow, shadow, vec3(shadowRange))) * clamp(NoL * 1.01 - 0.01, 0.0, 1.0);

    #ifdef VC_SHADOWS
    #if defined OVERWORLD && defined VOLUMETRIC_CLOUDS && (defined GBUFFERS_TERRAIN || defined GBUFFERS_BLOCK || defined GBUFFERS_ENTITIES || defined GBUFFERS_TEXTURED || defined GBUFFERS_WATER || defined SOLAS_DEFERRED_LIGHTING)
    if (shadowVisibility > 0.0 && NoL > 0.0) {
        vec3 lightDirection = normalize(mat3(gbufferModelViewInverse) * lightVec);
        shadow *= getCloudShadow(worldPos + cameraPosition, lightDirection);
    }
    #endif
    #endif
    #endif

    #ifdef OVERWORLD
    float rainFactor = 1.0 - wetness * 0.5;
    float skyLight = lightmap.y;

    #ifdef GI
    skyLight = mix(pow(skyLight, 4.5), skyLight, giVolumeFade(worldPos, cameraPosition));
    #endif

    vec3 ambientLighting = ambientCol * skyLight * (1.0 - VoL * 0.5);
    #if AO_TYPE == 3
    // Vertex AO corrects ambient only; direct emitters and sun remain governed by visibility.
    ambientLighting *= ambientAO;
    #endif
    vec3 sceneLighting = mix(ambientLighting, lightCol * (0.15 + lightmap.y * 0.85), shadow * rainFactor * shadowFade);
         sceneLighting *= 1.0 + sss * shadow;
    vec3 directSceneLighting = sceneLighting - ambientLighting;

    #ifdef GI
    result.surface = vec2(vanillaDiffuse * skyLight
    #if AO_TYPE == 3
        * ambientAO
    #endif
        , clamp(maxOf(shadow * rainFactor * shadowFade), 0.0, 1.0));
    #endif
    #elif defined END
    vec3 endAmbient = endSkyAmbient;
    #if AO_TYPE == 0 || AO_TYPE == 3
    endAmbient *= ambientAO;
    #endif
    vec3 directSceneLighting = lightCol * shadow;
    vec3 sceneLighting = endAmbient + directSceneLighting;
    #ifdef GI
    result.surface = vec2(vanillaDiffuse
    #if AO_TYPE == 0 || AO_TYPE == 3
        * ambientAO
    #endif
        , 0.0); // Sky visibility replaces ambient; flash visibility stays direct.
    #endif
    #elif defined NETHER
    vec3 sceneLighting = pow(netherColSqrt, vec3(0.75)) * 0.035;
    vec3 directSceneLighting = vec3(0.0);
    #endif

    //Lightning Flash
    vec3 lightningFlash = vec3(0.0);

    if (lightningBoltPosition.w != 0.0) {
        float lightning = min(lightningFlashEffect(worldPos, lightningBoltPosition.xyz, 256.0) * lightningBoltPosition.w * 4.0, 1.0);
        lightningFlash = vec3(lightning) * (clamp(dot(lightningBoltPosition.xyz, worldNormal), 0.0, 1.0) * 0.9 + 0.1) * lightmap.y;
    }

    //Specular Highlight
    vec3 specularHighlight = vec3(0.0);

    #if (defined GBUFFERS_TERRAIN || defined GBUFFERS_ENTITIES || defined GBUFFERS_BLOCK || defined GBUFFERS_HAND || defined VOXY_OPAQUE || defined SOLAS_DEFERRED_LIGHTING) && !defined NETHER && defined SPECULAR_HIGHLIGHTS
    if (emission < 0.01) {
        float smoothnessF = 0.15 + lAlbedo * 0.25;
              smoothnessF = smoothness > 0.01 ? smoothness : smoothnessF;

        float effectiveF0 = (f0 > 0.0) ? f0 : 0.02;

        #ifdef OVERWORLD
        specularHighlight = getSpecularHighlight(
            newNormal, viewPos, smoothnessF, metalness, albedo,
            effectiveF0, lightColSqrt, shadow / max(NoL + 0.001, 0.001), vertexAlpha
        );
        #else
        specularHighlight = getSpecularHighlight(
            newNormal, viewPos, smoothnessF, metalness, albedo,
            effectiveF0, endFlashColSqrt * (getEndFlashStrength() * 0.125), shadow / max(NoL + 0.001, 0.001), vertexAlpha
        );
        #endif

        // Preserve the original non-PBR highlight curve.
        if (smoothness <= 0.01) {
            specularHighlight = max(specularHighlight * 1.1, vec3(0.0)) * albedo;
        } else {
            specularHighlight = max(specularHighlight, vec3(0.0));
        }
    }
    #endif

    //Minimal Lighting
    #ifdef OVERWORLD
    sceneLighting += minLightCol * (1.0 - lightmap.y);
    #endif

    //Vanilla AO
    #if AO_TYPE == 0 && !defined END
    float aoMixer = (1.0 - vanillaAo) * (1.0 - clamp(blockLightMap, 0.0, 1.0)) * (1.0 - emissionMask) * (1.0 - subsurface);
    #if defined OVERWORLD || defined END
          aoMixer *= 1.0 - clamp(maxOf(shadow), 0.0, 1.0) * 0.5;
    #endif
    #ifdef GI
          aoMixer *= 1.0 - giVolumeFade(worldPos, cameraPosition);
    #endif

    albedo = fmix(albedo, albedo * pow(vanillaAo, 1.0 + lightmap.y), aoMixer);
    #endif

    albedo = pow(albedo, vec3(2.2));

    vec3 diffuseMaterial = albedo * (1.0 - metalness);
    #if defined PBR_SPECULAR && defined WORLD_SPACE_REFLECTIONS && (defined GBUFFERS_TERRAIN || defined GBUFFERS_ENTITIES || defined GBUFFERS_HAND || defined SOLAS_DEFERRED_LIGHTING)
    if (smoothness > 0.01 && surfaceKind != 3) {
        vec3 reflectionWeight = pbrReflectionWeight(mix(vec3(max(f0, 0.04)), clamp(albedo * 0.86, vec3(0.0), vec3(0.88)), metalness), newNormal, viewPos, smoothness, metalness > 0.5);
        diffuseMaterial *= 1.0 - reflectionWeight * smoothstep(0.004, 0.018, maxOf(reflectionWeight));
    }
    #endif
    #ifdef GI
    result.receptor = sqrt(diffuseMaterial);
    result.emission = albedo * clamp(emission, 0.0, 1.0) * EMISSION_STRENGTH;

    #endif

    vec3 diffuseAlbedo = (diffuseMaterial * (sceneLighting + blockLighting + lightningFlash) + albedo * emission * EMISSION_STRENGTH) * vanillaDiffuse;
    vec3 finalColor = diffuseAlbedo + specularHighlight * SPECULAR_HIGHLIGHT_BRIGHTNESS * vanillaDiffuse;
    result.direct = diffuseMaterial * directSceneLighting * vanillaDiffuse + specularHighlight * SPECULAR_HIGHLIGHT_BRIGHTNESS * vanillaDiffuse;
    result.occludable = diffuseMaterial * (sceneLighting - directSceneLighting + blockLighting) * vanillaDiffuse;

    result.radiance = max(finalColor, vec3(0.0));

    return result;
}
#endif
