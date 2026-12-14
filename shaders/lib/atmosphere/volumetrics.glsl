// One depth-clipped, front-to-back raymarch for directional shafts and voxel fog.
// Both sample grids are independent of scene depth; geometry only clips their intervals.
#if defined VL || (defined LPV_FOG && defined VX_SUPPORT)

#if VOLUMETRICS_RESOLUTION == 1
#define VL_STEPS VL_SAMPLES
#else
#define VL_STEPS (VL_SAMPLES * 2)
#endif

#ifdef VL
#ifdef END
float getEndVolumetricPhase(float viewLightCosine) {
    // Keep flash scattering local to its source. A molecular/isotropic floor
    // lifts the whole dark sky purple after integrating the full sky column.
    // A narrow forward lobe and a weaker broad shoulder preserve the peak
    // while extending the visible haze. The soft envelope spans 20 to 85
    // degrees, avoiding the old fast 40-degree cutoff around the source.
    // The compact angular envelope is an artistic localization, not a
    // globally energy-normalized atmospheric phase function.
    float mu = clamp(viewLightCosine, -1.0, 1.0);
    float inverseRoot = inversesqrt(max(1.64 - 1.60 * mu, 0.04));
    float forwardLobe = 0.008 * inverseRoot * inverseRoot * inverseRoot;
    float shoulderRoot = inversesqrt(max(1.25 - mu, 0.25));
    float shoulder = 0.125 * shoulderRoot * shoulderRoot * shoulderRoot;
    float sourceEnvelope = smoothstep(0.08715574, 0.93969262, mu);
    return 9.87857143 * mix(forwardLobe, shoulder, 0.20) * sourceEnvelope;
}
#endif

vec3 getVolumetricShadowPosition(vec3 shadowRayStart, vec3 shadowRayDirection, float sampleDistance) {
    vec3 shadowPos = shadowRayStart + shadowRayDirection * sampleDistance;
    float dist = length(shadowPos.xy);
    float distortion = dist * shadowMapBias + (1.0 - shadowMapBias);

    shadowPos.xy /= distortion;
    shadowPos.z *= 0.2;
    shadowPos = shadowPos * 0.5 + 0.5;
    shadowPos.z += 0.0512 / shadowMapResolution;

    return shadowPos;
}

float getVolumetricShadow(vec3 shadowPos) {
    if (shadowPos.x <= 0.0 || shadowPos.x >= 1.0 || shadowPos.y <= 0.0 || shadowPos.y >= 1.0 || shadowPos.z <= 0.0 || shadowPos.z >= 1.0) return 0.0;
    return shadow2D(shadowtex0, shadowPos).r;
}

float getUnderwaterVolumetricShadow(vec3 shadowPos, float allVisibility) {
    #if defined SHADOW_COLOR && defined WATER_CAUSTICS
    if (any(lessThanEqual(shadowPos, vec3(0.0))) || any(greaterThanEqual(shadowPos, vec3(1.0)))) return 0.0;
    if (allVisibility >= 0.999) return 0.0;

    // shadowtex1 excludes translucent surfaces. Recover light behind water,
    // but do not recover light behind an opaque terrain blocker.
    float opaqueVisibility = clamp((texture2D(shadowtex1, shadowPos.xy).r - shadowPos.z) * 65536.0, 0.0, 1.0);
    float waterVisibility = max(opaqueVisibility - allVisibility, 0.0);
    if (waterVisibility <= 0.0) return 0.0;

    // The shadow pass separates focused water light from the nonzero RGB
    // seafloor baseline. Squaring its bounded scalar strengthens the bright
    // caustic cores without integrating that baseline into a uniform veil.
    // This is the magnitude of the neutral focusing field, without its floor;
    // glass/leaves carry zero alpha and cannot masquerade as water caustics.
    float causticLight = texture2D(shadowcolor0, shadowPos.xy).a;
    return waterVisibility * (8.0 * causticLight * causticLight);
    #else
    return 0.0;
    #endif
}
#endif

vec4 computeVolumetricLight(vec2 coord, float depth, float dither) {
    float visibility = 1.0 - blindFactor;
    #if MC_VERSION >= 11900
          visibility *= 1.0 - darknessFactor;
    #endif
    if (visibility <= 0.001) return vec4(0.0, 0.0, 0.0, 1.0);

    //Ray direction is identical for sky and geometry at the same screen position.
    vec3 nViewPos = normalize(ToView(vec3(coord, 1.0)));
    vec3 nWorldPos = normalize(mat3(gbufferModelViewInverse) * nViewPos);
    float sceneDistance = depth >= 0.999999 ? 1.0e10 : length(ToView(vec3(coord, depth)));

    if (sceneDistance <= 0.01) return vec4(0.0, 0.0, 0.0, 1.0);

    #if defined LPV_FOG && defined VX_SUPPORT
    //Keep the exact G-buffers voxel volume and sample it with its own fixed grid.
    vec3 voxelHalfSize = voxelVolumeSize * 0.5;
    vec3 voxelExit = (voxelHalfSize - sign(nWorldPos) * fract(cameraPosition)) / max(abs(nWorldPos), vec3(0.0001));
    float voxelMaxDistance = max(minOf(voxelExit), 0.0);
    float fogRatio = exp2(log2(voxelMaxDistance + 1.0) / VL_STEPS);
    float fogSegmentStart = 0.0;
    float fogSegmentEnd = 0.0;
    vec3 scatteredFog = vec3(0.0);
    float fogTransmittance = 1.0;
    #ifdef END
    float lpvFogIntensity = LPV_FOG_STRENGTH;
    #else
    // Keep the existing cave/eye-light response without probing screen geometry.
    float skyOcclusion = 1.0 - smoothstep(0.25, 0.85, eBS);
    float lpvEnclosure = max((1.0 - caveFactor) * (0.50 + 0.50 * skyOcclusion), skyOcclusion * 0.35);
    float lpvFogIntensity = LPV_FOG_STRENGTH * mix(1.0, clamp(3.0 - eBS * sqrt(timeBrightness) - caveFactor * 2.0 + wetness * eBS, 0.75, 2.0), lpvEnclosure);
    #endif
    #endif

    #ifdef VL
    #if defined VC_SHADOWS && defined VOLUMETRIC_CLOUDS
    vec3 worldLightVec = normalize(mat3(gbufferModelViewInverse) * lightVec);
    #endif
    float viewLightCosine = dot(nViewPos, lightVec);
    float VoL = clamp(viewLightCosine, 0.0, 1.0);
    #ifdef END
    // endLightCol already contains the current pulse exactly once. The phase
    // keeps shadow-map shafts around the source without a full-sky purple veil.
    float vlIntensity = VL_STRENGTH * shadowFade
                      * getEndVolumetricPhase(viewLightCosine);
    vec3 vlColor = endLightCol * (vlIntensity * 0.10);
    #else
    float vlIntensity = fmix((VoL * VoL * VL_STRENGTH_RATIO + (1.0 - VL_STRENGTH_RATIO)) * (1.0 - timeBrightness), 1.0 + sunVisibility, wetness);
          vlIntensity += pow(VoL, 1.5) * timeBrightness;
          vlIntensity *= 1.0 + pow8(VoL) * (2.0 + pow16(VoL) * 3.0);
          vlIntensity *= fmix(VL_NIGHT * 4.0, fmix(VL_MORNING_EVENING, VL_DAY, timeBrightness), sunVisibility);
          vlIntensity *= VL_STRENGTH * shadowFade * caveFactor;

    vec3 nSkyColor = normalize(skyColor + vec3(0.000001)) * fmix(vec3(1.0), biomeColor, sunVisibility * isSpecificBiome);
    vec3 vlColor = fmix(lightCol, nSkyColor, timeBrightness * 0.75) * vlIntensity * 0.10;
    #endif
    // Water uses the same RGB extinction and source term as its surface and
    // underwater resolve. Only the visibility is integrated by this raymarch.
    bool underwater = isEyeInWater == 1;
    #ifdef END
    // The local End haze gives nearby pillar shadows a useful optical depth.
    // Its source is still exactly current-pulse weighted; it has no emission
    // or stored radiance after the flash has finished.
    float vlDensity = 0.012;
    #else
    float vlDensity = 0.0075;
    #endif
    WaterMedium waterMedium = getWaterMedium(getWaterTint(fogColor));
    vec3 waterTransmittance = vec3(1.0);

    if (underwater) {
        #ifdef END
        vlColor = getWaterDirectionalLight(lightCol, viewLightCosine);
        #else
        vlColor = getWaterDirectionalLight(lightCol, viewLightCosine) * (shadowFade * (1.0 - wetness * 0.5))
                * getWaterDirectionalTimeResponse(sunVisibility, timeBrightness);
        #endif
        if (maxOf(waterMedium.scatteringAlbedo) <= 0.0) vlColor = vec3(0.0);
        #if !defined SHADOW_COLOR || !defined WATER_CAUSTICS || WATER_NORMALS == 0
        vlColor = vec3(0.0);
        #endif
    }

    bool doVolumetricLight = maxOf(vlColor) > 0.0001;

    #if !defined LPV_FOG || !defined VX_SUPPORT
    if (!doVolumetricLight) return vec4(0.0, 0.0, 0.0, 1.0);
    #endif

    float vlMaxDistance = underwater ? min(float(shadowDistance), 64.0) : float(shadowDistance);
    float vlRatio = exp2(log2(vlMaxDistance + 1.0) / VL_STEPS);
    float vlSegmentStart = 0.0;
    float vlSegmentEnd = 0.0;
    float vlTransmittance = 1.0;
    vec3 scatteredLight = vec3(0.0);

    vec3 shadowRayStart = diagonal3(shadowProjection) * shadowModelView[3].xyz + shadowProjection[3].xyz;
    vec3 shadowRayDirection = diagonal3(shadowProjection) * (mat3(shadowModelView) * nWorldPos);
    float shadowDistanceScale = maxOf(abs(nWorldPos) / vec3(shadowDistance, shadowDistance + 64.0, shadowDistance));

    #if defined VC_SHADOWS && defined VOLUMETRIC_CLOUDS
    float cloudHeight = VC_CLOUD_HEIGHT + VC_CLOUD_THICKNESS * VC_CLOUD_BODY_SCALE * 0.35;
    float cloudProjection = 1.0 / max(worldLightVec.y, 0.015);
    float cloudScale = VC_SOURCE_DEPTH / VC_CLOUD_THICKNESS / max(VC_CLOUD_SIZE, 0.1) * VC_SOURCE_SCALE;
    vec2 windDirection = vec2(cos(radians(VC_WIND_ANGLE)), sin(radians(VC_WIND_ANGLE)));
    vec2 cloudRayStart = (cameraPosition.xz + worldLightVec.xz * ((cloudHeight - cameraPosition.y) * cloudProjection)) * cloudScale;
         cloudRayStart += windDirection * frameTimeCounter * VC_CLOUD_SPEED * 0.02;
    vec2 cloudRayDirection = (nWorldPos.xz - worldLightVec.xz * nWorldPos.y * cloudProjection) * cloudScale;
    #endif
    #endif

    //The same fixed iteration budget covers the voxel box and directional light.
    //There is no geometry-dependent remapping and no second LPV march.
    for (int i = 0; i < VL_STEPS; i++) {
        float sampleJitter = clamp(fract(dither + float(i) * 0.61803398875), 0.05, 0.95);

        #ifdef VL
        vlSegmentEnd = (vlSegmentEnd + 1.0) * vlRatio - 1.0;
        float vlEnd = min(vlSegmentEnd, sceneDistance);
        float vlStepLength = max(vlEnd - vlSegmentStart, 0.0);

        if (doVolumetricLight && vlStepLength > 0.0) {
            float sampleDistance = mix(vlSegmentStart, vlEnd, sampleJitter);
            vec3 sampleWorldPos = nWorldPos * sampleDistance;
            #if defined VC_SHADOWS && defined VOLUMETRIC_CLOUDS
            vec3 samplePosition = sampleWorldPos + cameraPosition;
            #endif
            vec3 vlStepWeight;
            if (underwater) {
                vlStepWeight = getWaterScatteringWeight(waterMedium, waterTransmittance, vlStepLength);
            } else {
                float vlStepTransmittance = exp(-vlDensity * vlStepLength);
                vlStepWeight = vec3(vlTransmittance * (1.0 - vlStepTransmittance));
                vlTransmittance *= vlStepTransmittance;
            }

            #if defined VC_SHADOWS && defined VOLUMETRIC_CLOUDS
            if (underwater || samplePosition.y < cloudHeight) {
            #endif
                // This smooth range envelope belongs to the integration cell,
                // not its random shadow lookup. Jittering it made a uniformly
                // lit column pulse even when neither the scene nor light moved.
                float shadowDistanceFade = shadowDistanceScale * (vlSegmentStart + vlEnd) * 0.5;
                      shadowDistanceFade = 1.0 - smoothstep(0.75, 1.0, shadowDistanceFade);
                vec3 directVisibility = vec3(0.0);
                #if defined SHADOW_COLOR && defined VL_COLOR_SHADOWS
                vec3 coloredLight = vec3(0.0);
                #endif

                if (shadowDistanceFade > 0.001) {
                    vec3 shadowPos = getVolumetricShadowPosition(shadowRayStart, shadowRayDirection, sampleDistance);
                    float terrainVisibility = getVolumetricShadow(shadowPos);

                    if (underwater) terrainVisibility = getUnderwaterVolumetricShadow(shadowPos, terrainVisibility);
                    directVisibility = vec3(terrainVisibility * shadowDistanceFade);

                    #if defined SHADOW_COLOR && defined VL_COLOR_SHADOWS
                    if (!underwater && terrainVisibility < 1.0 && wetness < 0.5 && shadowPos.x > 0.0 && shadowPos.x < 1.0 && shadowPos.y > 0.0 && shadowPos.y < 1.0 && shadowPos.z > 0.0 && shadowPos.z < 1.0) {
                        float translucentDepth = texture2D(shadowtex1, shadowPos.xy).r;

                        if (translucentDepth > shadowPos.z) {
                            vec3 shadowColor = texture2D(shadowcolor0, shadowPos.xy).rgb;
                            #ifdef END
                            // Translucent blockers may attenuate the shafts, but never recolor them.
                            float transmission = dot(shadowColor * shadowColor, vec3(0.2126, 0.7152, 0.0722));
                            coloredLight += vlColor * transmission * (1.0 - terrainVisibility) * shadowDistanceFade;
                            #else
                            coloredLight += shadowColor * shadowColor * vlIntensity * 0.25 * (1.0 - terrainVisibility) * shadowDistanceFade * (1.0 - wetness);
                            #endif
                        }
                    }
                    #endif
                }

                vec3 vlSample = directVisibility * vlColor;
                #if defined SHADOW_COLOR && defined VL_COLOR_SHADOWS
                      vlSample += coloredLight;
                #endif

                #if defined VC_SHADOWS && defined VOLUMETRIC_CLOUDS
                if (shadowFade > 0.0) {
                    float cloudShadow = getCloudShadowCoverage(cloudRayStart + cloudRayDirection * sampleDistance);
                    vlSample *= 1.0 - pow4(cloudShadow) * shadowFade;
                }

                if (!underwater) vlSample *= 1.0 - clamp(samplePosition.y / cloudHeight, 0.0, 1.0);
                #endif

                scatteredLight += vlSample * vlStepWeight;
            #if defined VC_SHADOWS && defined VOLUMETRIC_CLOUDS
            }
            #endif
        }

        vlSegmentStart = vlSegmentEnd;
        #endif

        #if defined LPV_FOG && defined VX_SUPPORT
        fogSegmentEnd = (fogSegmentEnd + 1.0) * fogRatio - 1.0;
        float fogEnd = min(fogSegmentEnd, min(sceneDistance, voxelMaxDistance));
        float fogStepLength = max(fogEnd - fogSegmentStart, 0.0);

        if (fogStepLength > 0.0) {
            float fogSampleDistance = mix(fogSegmentStart, fogEnd, sampleJitter);
            vec3 fogWorldPos = nWorldPos * fogSampleDistance;
            vec3 voxelPos = worldToVoxel(fogWorldPos) / voxelVolumeSize;

            if (all(greaterThan(voxelPos, vec3(0.001))) && all(lessThan(voxelPos, vec3(0.999)))) {
                vec3 lightVolume = vec3(0.0);

                if ((frameCounter & 1) == 0) lightVolume = texture3D(floodfillSamplerCopy, voxelPos).rgb;
                else lightVolume = texture3D(floodfillSampler, voxelPos).rgb;

                if (pow(maxOf(max(lightVolume, vec3(0.0))), 1.0 / FLOODFILL_RADIUS) > 0.005) {
                    #ifdef GI
                    float lampVisibility = texelFetch(fogVisibilitySampler, ivec3(mod(floor(worldToVoxel(fogWorldPos) + fract(sampleJitter * vec3(7.0, 13.0, 29.0)) - 0.5) + floor(cameraPosition), voxelVolumeSize)), 0).r;

                    if (lampVisibility >= 0.0 && lampVisibility <= 1.0) lightVolume *= lampVisibility;
                    #endif

                    float volumeFade = maxOf(abs(fogWorldPos) / voxelHalfSize);
                          volumeFade = clamp(volumeFade, 0.0, 1.0);
                          volumeFade = 1.0 - volumeFade * volumeFade;

                    vec3 lpv = pow(max(lightVolume, vec3(0.0)), vec3(1.0 / FLOODFILL_RADIUS));
                    float localDensity = 0.01 * volumeFade * smoothstep(0.005, 0.10, maxOf(lpv));
                    float fogStepTransmittance = exp(-localDensity * fogStepLength);

                    scatteredFog += fogTransmittance * (1.0 - fogStepTransmittance) * lpv * lpvFogIntensity;
                    fogTransmittance *= fogStepTransmittance;
                }
            }
        }

        fogSegmentStart = fogSegmentEnd;
        #endif
    }

    vec4 volumetrics = vec4(0.0, 0.0, 0.0, 1.0);
    #if defined LPV_FOG && defined VX_SUPPORT
    volumetrics = vec4(scatteredFog * visibility, mix(1.0, fogTransmittance, visibility));
    #endif
    #ifdef VL
    volumetrics.rgb += scatteredLight * visibility;
    #endif
    return volumetrics;
}

#endif
