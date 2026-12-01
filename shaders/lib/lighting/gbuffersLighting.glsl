#ifdef VC_SHADOWS
#if defined OVERWORLD && defined VOLUMETRIC_CLOUDS && (defined GBUFFERS_TERRAIN || defined GBUFFERS_BLOCK || defined GBUFFERS_ENTITIES || defined GBUFFERS_TEXTURED || defined GBUFFERS_WATER)
#include "/lib/lighting/cloudShadows.glsl"
#endif
#endif

#if defined GENERATED_SPECULAR && defined GENERATED_MATERIAL_DATA
#include "/lib/pbr/generatedMaterialData.glsl"
#endif

vec3 directLighting = vec3(0.0);
vec3 occludableLighting = vec3(0.0);

#ifdef GI
#include "/lib/vx/giEmission.glsl"
vec3 giEmission = vec3(0.0);
vec3 giReceptor = vec3(0.0);
vec2 giSurface = vec2(0.0);
float giFarBlockIntensity = 0.0;
#endif

void gbuffersLighting(inout vec4 albedo, in vec3 screenPos, in vec3 viewPos, in vec3 worldPos, in vec3 newNormal, inout vec3 shadow, in vec2 lightmap, 
                      in float NoU, in float NoL, in float NoE,
                      in float subsurface, in float emission, in float smoothness, in float parallaxShadow, in float metalness, in float f0) {
    //Variables
    float lAlbedo = length(albedo.rgb);

    #if defined GI_PARTICLE_PASS
    float vanillaAo = 1.0; // Particle vertex alpha is opacity, not ambient occlusion.
    #elif defined GBUFFERS_TERRAIN && AO_TYPE == 0 && defined VX_SUPPORT
    float vanillaAo = pow2(getAoLattice(worldPos));
    #else
    float vanillaAo = color.a * color.a;
    #endif
    float emissionMask = clamp(emission, 0.0, 1.0);
    vec3 worldNormal = normalize(mat3(gbufferModelViewInverse) * newNormal);

    //Vanilla Directional Lighting
    float vanillaDiffuse = (0.25 * NoU + 0.75) + (0.667 - abs(NoE)) * (1.0 - abs(NoU)) * 0.15;
          vanillaDiffuse *= vanillaDiffuse;

    #ifdef GBUFFERS_TERRAIN
    NoL = pow(NoL, 1.0 + float(subsurface > 0.5) * 0.5);
    #endif

    //Block Lighting
    float blockLightMap = pow6(lightmap.x * lightmap.x) * 2.0 + max(lightmap.x - 0.05, 0.0);
          blockLightMap *= blockLightMap * 0.5;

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

        #ifdef GBUFFERS_ENTITIES
        voxelLighting += pow16(lightmap.x) * blockLightCol;
        #endif

        float mixFactor = 1.0 - floodfillFade * floodfillFade;

        blockLighting = mix(blockLighting, voxelLighting * FLOODFILL_BRIGHTNESS, mixFactor * 0.95);
    }
    #endif

    #ifdef GI
    giFarBlockIntensity = sqrt(clamp(blockLightMap * vanillaDiffuse
    #ifdef OVERWORLD
        * (1.0 - pow4(lightmap.y) * 0.75)
    #endif
        / 4.5, 0.0, 1.0));
    #ifdef GBUFFERS_HAND
    blockLighting *= 0.2;
    #elif defined GI_PARTICLE_PASS
    #ifdef GI_PARTICLE_LIGHTING
    blockLighting = giParticleBlockLight(worldPos, screenPos.xy, -viewPos.z, blockLighting);
    #endif
    // If particle GI is disabled, retain vanilla lightmap rather than blacking out sprites.
    #elif defined GBUFFERS_WATER
    if (isInsideVoxelVolume(worldToVoxel(worldPos))) blockLighting *= 0.0;
    #ifdef GI_FAR_COLOR_BLUR
    else blockLighting = giFarTint(blockLighting, screenPos.xy, -viewPos.z);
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
    float sss = 0.0;

    if (subsurface > 0.0) {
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
                vec3 geometryNormal = normalize(mat3(gbufferModelViewInverse) * normal);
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
                    vec3 edgeNormal = subsurface <= 0.0 ? normalize(mat3(gbufferModelViewInverse) * normal) : worldNormal;
                    vec3 edgeFactor = 0.2 * (0.5 - fract(worldPosM + cameraPosition + edgeNormal * 0.01));

                    #ifdef GBUFFERS_WATER
                        bias *= 0.7;
                        worldPosM += (1.0 - lightmapS) * edgeFactor;
                    #endif

                    worldPosM += (1.0 - pow2(pow2(max(color.a, lightmapS)))) * edgeFactor;
                #endif
            }

            worldPosM += bias;
        #endif

        vec3 shadowPos = ToShadow(worldPosM);
             shadowPos.z -= shadowDepthBias;
        float fade = clamp(length(viewPos.xz) * 0.01, 0.0, 1.0);
        float offset = max(0.00075 - shadowMapResolution * 0.0000001, 0.5 / float(shadowMapResolution));
              offset *= 1.0 + subsurface * (3.0 - 3.5 * fade);

        shadow = computeShadow(shadowPos, offset, subsurface, lightmap.y, 1.0 - fade, shadowDepthGradient);
    }
    vec3 realShadow = shadow;

    shadow = min(mix(fakeShadow, shadow, vec3(shadowVisibility)), mix(fakeShadow, shadow, vec3(shadowRange))) * clamp(NoL * 1.01 - 0.01, 0.0, 1.0);

    #ifdef VC_SHADOWS
    #if defined OVERWORLD && defined VOLUMETRIC_CLOUDS && (defined GBUFFERS_TERRAIN || defined GBUFFERS_BLOCK || defined GBUFFERS_ENTITIES || defined GBUFFERS_TEXTURED || defined GBUFFERS_WATER)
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
    skyLight = mix(pow(skyLight, 4.5), skyLight, giVolumeFade(worldPos));
    #endif

    vec3 ambientLighting = ambientCol * skyLight * (1.0 - VoL * 0.5);
    #if AO_TYPE == 3
    // Vertex AO corrects ambient only; direct emitters and sun remain governed by visibility.
    float ambientAO = mix(1.0, vanillaAo, clamp(AO_STRENGTH * 0.65 * (1.0 - subsurface), 0.0, 0.7));
    ambientLighting *= ambientAO;
    #endif
    vec3 sceneLighting = mix(ambientLighting, lightCol * (0.15 + lightmap.y * 0.85), shadow * rainFactor * shadowFade);
         sceneLighting *= 1.0 + sss * shadow;
    vec3 directSceneLighting = sceneLighting - ambientLighting;

    #ifdef GI
    giSurface = vec2(vanillaDiffuse * skyLight
    #if AO_TYPE == 3
        * ambientAO
    #endif
        , clamp(maxOf(shadow * rainFactor * shadowFade), 0.0, 1.0));
    #endif
    #elif defined END
    vec3 sceneLighting = mix(endAmbientCol, endLightCol, shadow) * 0.25;
    vec3 directSceneLighting = sceneLighting - endAmbientCol * 0.25;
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

    #if (defined GBUFFERS_TERRAIN || defined GBUFFERS_ENTITIES || defined GBUFFERS_BLOCK || defined GBUFFERS_HAND || defined VOXY_OPAQUE) && !defined NETHER && defined SPECULAR_HIGHLIGHTS
    if (emission < 0.01) {
        float smoothnessF = 0.15 + lAlbedo * 0.25;
        #ifdef END
              smoothness -= 0.10;
        #endif
              smoothnessF = smoothness > 0.01 ? smoothness : smoothnessF;

        float effectiveF0 = (f0 > 0.0) ? f0 : 0.02;

        #ifdef OVERWORLD
        specularHighlight = getSpecularHighlight(
            newNormal, viewPos, smoothnessF, metalness, albedo.rgb,
            effectiveF0, lightColSqrt, shadow / max(NoL + 0.001, 0.001), color.a
        );
        #else
        specularHighlight = getSpecularHighlight(
            newNormal, viewPos, smoothnessF, metalness, albedo.rgb,
            effectiveF0, endLightColSqrt * 0.125, shadow / max(NoL + 0.001, 0.001), color.a
        );
        #endif

        // Preserve the original non-PBR highlight curve.
        if (smoothness <= 0.01) {
            specularHighlight = max(specularHighlight * 1.1, vec3(0.0)) * albedo.rgb;
        } else {
            specularHighlight = max(specularHighlight, vec3(0.0));
        }
    }
    #endif

    //Minimal Lighting
    #if defined OVERWORLD || defined END
    sceneLighting += minLightCol * (1.0 - lightmap.y);
    #endif

    //Night vision
    // sceneLighting += nightVision * vec3(0.2, 0.3, 0.2);

    //Vanilla AO
    #if AO_TYPE == 0
    float aoMixer = (1.0 - vanillaAo) * (1.0 - blockLightMap) * (1.0 - emissionMask) * (1.0 - subsurface);
    #if defined OVERWORLD || defined END
          aoMixer *= 1.0 - clamp(maxOf(shadow), 0.0, 1.0) * 0.5;
    #endif

    albedo.rgb = fmix(albedo.rgb, albedo.rgb * pow(vanillaAo, 1.0 + lightmap.y), aoMixer);
    #endif

    albedo.rgb = pow(albedo.rgb, vec3(2.2));

    vec3 diffuseMaterial = albedo.rgb * (1.0 - metalness);
    #if defined GENERATED_SPECULAR && defined WORLD_SPACE_REFLECTIONS && (defined GBUFFERS_TERRAIN || defined GBUFFERS_ENTITIES || defined GBUFFERS_HAND)
    if (smoothness > 0.01) {
        vec3 fresnel = mix(mix(vec3(0.04), clamp(albedo.rgb * 0.86, vec3(0.0), vec3(0.88)), metalness), vec3(1.0), pow5(clamp(1.0 + dot(newNormal, normalize(viewPos)), 0.0, 1.0)));
        vec3 reflectionWeight = clamp(fresnel * pbrLobe(smoothness) * SPECULAR_STRENGTH, 0.0, 1.0);
        diffuseMaterial *= 1.0 - reflectionWeight * smoothstep(0.004, 0.018, maxOf(reflectionWeight));
    }
    #endif
    #ifdef GI
    giReceptor = sqrt(diffuseMaterial);
    giEmission = albedo.rgb * clamp(emission, 0.0, 1.0) * EMISSION_STRENGTH;

    #endif

    vec3 diffuseAlbedo = (diffuseMaterial * (sceneLighting + blockLighting + lightningFlash) + albedo.rgb * emission * EMISSION_STRENGTH) * vanillaDiffuse;
    vec3 finalColor = diffuseAlbedo + specularHighlight * SPECULAR_HIGHLIGHT_BRIGHTNESS * vanillaDiffuse;
    directLighting = diffuseMaterial * directSceneLighting * vanillaDiffuse + specularHighlight * SPECULAR_HIGHLIGHT_BRIGHTNESS * vanillaDiffuse;
    occludableLighting = diffuseMaterial * (sceneLighting - directSceneLighting + blockLighting) * vanillaDiffuse;

    albedo.rgb = pow(max(finalColor, vec3(0.0)), vec3(1.0 / 2.2));
}