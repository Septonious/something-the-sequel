#ifndef SOLAS_GI_UPSAMPLE
#define SOLAS_GI_UPSAMPLE
#include "/lib/vx/giFlashHistory.glsl"

vec3 giUpsampleFlash = vec3(0.0);
#ifdef END
vec4 giFlashDisplayFetch(ivec2 pixel) {
    if (!(getEndFlashStrength() > 0.0)) return vec4(0.0);
    #ifdef GI_REUSE
    ivec2 size = textureSize(giFarSampler, 0) / ivec2(4, 3);
    #else
    ivec2 size = textureSize(giFarSampler, 0) / ivec2(2, 2);
    #endif
    vec4 light = texelFetch(giFarSampler, giFlashDisplayAddress(pixel, size, frameCounter), 0);
    return light.a > 0.0 && !any(isnan(light)) && !any(isinf(light)) ? light : vec4(0.0);
}
#endif

// Reconstruction operates on the display radiance, never on reservoir history.
vec4 giDisplayFetchRaw(ivec2 pixel) {
    #ifdef GI_REUSE
    ivec2 shownSize = textureSize(giFarSampler, 0) / ivec2(4, 3);
    return texelFetch(giFarSampler, min(pixel, shownSize - 1) + shownSize * ivec2(3, 2), 0);
    #else
    return texelFetch(colortex14, pixel, 0);
    #endif
}

vec3 giUpsampleTapView(ivec2 pixel, vec4 surface, vec2 giSize, vec2 viewScale) {
    vec2 tapUV = giDepthCoord((vec2(pixel) + 0.5) / giSize) - giJitterUV(frameCounter);
    return vec3((tapUV * 2.0 - 1.0) * viewScale * abs(surface.r), -abs(surface.r));
}

bool giUpsampleSurfaceValid(vec4 surface) {
    return abs(surface.g) >= 0.5 && !any(isnan(surface)) && !any(isinf(surface));
}

int giUpsampleTapFace(vec4 surface, vec4 light) {
    if (any(isnan(light)) || any(isinf(light))) return -1;
    #ifdef GI_FAST_UPSAMPLE
    return giStoredFace(surface) | (abs(surface.g) >= 32.0 ? 8 : 0) | (int(min(abs(surface.g), 31.0)) << 4);
    #else
    return giStoredFace(surface) | (int(min(abs(surface.g), 31.0)) << 4);
    #endif
}
#ifdef GI_UPSAMPLE_TILE
const int giTileSize = (16 + GI_RESOLUTION - 1) / GI_RESOLUTION + 4;
shared vec4 giUpsampleLight[giTileSize * giTileSize];
shared vec4 giUpsampleView[giTileSize * giTileSize];
shared int giUpsampleFace[giTileSize * giTileSize];
#ifdef GI_MATERIAL_NORMALS
// Decode once per source. The hemisphere test still belongs to each receiver.
shared vec3 giUpsampleMaterialNormals[giTileSize * giTileSize];
#endif
#ifdef END
shared vec4 giUpsampleFlashLight[giTileSize * giTileSize];
#endif
ivec2 giTileBase;

int giUpsampleTileIndex(ivec2 p) {
    ivec2 q = p - giTileBase;

    if (any(lessThan(q, ivec2(0))) || any(greaterThanEqual(q, ivec2(giTileSize)))) return -1;

    return q.x + q.y * giTileSize;
}

void giUpsampleLoadTile(ivec2 screenSize, ivec2 size) {
    vec2 scale = vec2(screenSize) / vec2(size);
    vec2 offset = floor(scale * 0.5 - 0.5) + 0.5;
    vec2 viewScale = vec2(gbufferProjectionInverse[0].x, gbufferProjectionInverse[1].y);
    giTileBase = ivec2(floor((vec2(gl_WorkGroupID.xy * gl_WorkGroupSize.xy) + 0.5 - offset) / scale)) - 1;

    for (int i = int(gl_LocalInvocationIndex); i < giTileSize * giTileSize; i += 256) {
        ivec2 p = clamp(giTileBase + ivec2(i % giTileSize, i / giTileSize), ivec2(0), size - 1);
        vec4 surface = texelFetch(colortex15, p, 0);
        // Rejected surfaces never contribute to reconstruction. Avoid their
        // radiance fetch and view reconstruction, including sky/history holes.
        vec4 light = vec4(0.0);
        vec4 view = vec4(0.0);
        int face = -1;

        if (giUpsampleSurfaceValid(surface)) {
            light = giDisplayFetchRaw(p);
            face = giUpsampleTapFace(surface, light);

            if (face >= 0) view = vec4(giUpsampleTapView(p, surface, vec2(size), viewScale), abs(surface.a));
        }

        giUpsampleLight[i] = light;
        giUpsampleView[i] = view;
        giUpsampleFace[i] = face;
        #ifdef GI_MATERIAL_NORMALS
        vec2 normalUV = giDepthCoord((vec2(p) + 0.5) / vec2(size));
        ivec2 normalPixel = clamp(ivec2(normalUV * vec2(screenSize)), ivec2(0), screenSize - 1);
        giUpsampleMaterialNormals[i] = face >= 0 ? giDecodeShading(texelFetch(colortex9, normalPixel, 0)) : vec3(0.0);
        #endif
        #ifdef END
        giUpsampleFlashLight[i] = face >= 0 ? giFlashDisplayFetch(p) : vec4(0.0);
        #endif
    }

    barrier();
}
#endif

vec4 giUpsampleTap(ivec2 pixel, vec2 giSize, vec2 viewScale, out vec4 view, out int face, out vec4 flash, out vec3 materialNormals) {
    flash = vec4(0.0);
    materialNormals = vec3(0.0);
    #ifdef GI_UPSAMPLE_TILE
    int i = giUpsampleTileIndex(pixel);

    if (i >= 0) {
        view = giUpsampleView[i];
        face = giUpsampleFace[i];
        #ifdef GI_MATERIAL_NORMALS
        materialNormals = giUpsampleMaterialNormals[i];
        #endif
        #ifdef END
        flash = giUpsampleFlashLight[i];
        #endif

        return giUpsampleLight[i];
    }
    #endif
    vec4 surface = texelFetch(colortex15, pixel, 0);
    view = vec4(0.0);
    face = -1;

    if (!giUpsampleSurfaceValid(surface)) return vec4(0.0);

    vec4 light = giDisplayFetchRaw(pixel);
    face = giUpsampleTapFace(surface, light);

    if (face >= 0) {
        view = vec4(giUpsampleTapView(pixel, surface, giSize, viewScale), abs(surface.a));
        #ifdef GI_MATERIAL_NORMALS
        vec2 normalUV = giDepthCoord((vec2(pixel) + 0.5) / giSize);
        ivec2 normalPixel = clamp(ivec2(normalUV * vec2(textureSize(colortex9, 0))), ivec2(0), textureSize(colortex9, 0) - 1);
        materialNormals = giDecodeShading(texelFetch(colortex9, normalPixel, 0));
        #endif
        #ifdef END
        flash = giFlashDisplayFetch(pixel);
        #endif
    }

    return light;
}

float giUpsampleTrust = 1.0;
vec4 giReconstructLighting(vec2 uv, vec3 view, vec3 plane, int face, bool foliage, bool canopy, vec4 receiverNormals, out float contact) {
    ivec2 size = textureSize(colortex14, 0);
    vec2 giSize = vec2(size), fullSize = vec2(textureSize(depthtex0, 0));
    vec2 viewScale = vec2(gbufferProjectionInverse[0].x, gbufferProjectionInverse[1].y);

    if (GI_FILTER <= 0.0 && GI_RESOLUTION == 1) {
        ivec2 p = clamp(ivec2(uv * fullSize), ivec2(0), size - 1);
        // Point display preserves the raw sample even when its history marker
        // is invalid. No shared tile, face decode or view position is needed.
        vec4 pointLight = giDisplayFetchRaw(p);
        contact = abs(texelFetch(colortex15, p, 0).a);
        #ifdef END
        giUpsampleFlash = giFlashDisplayFetch(p).rgb;
        #endif

        return pointLight;
    }

    // Real attachment sizes also handle odd render dimensions and 1/3 scale.
    vec2 scale = fullSize / giSize;
    vec2 sampleOffset = floor(scale * 0.5 - 0.5) + 0.5;
    vec2 pos = (uv * fullSize - sampleOffset) / scale;
    vec2 base = floor(pos) - 1.0;
    vec4 result = vec4(0.0), fallback = vec4(0.0);
    float resultWeight = 0.0, fallbackWeight = 0.0, resultContact = 0.0, fallbackContact = 0.0, nearest = 0.0;
    float resultTrust = 0.0;
    vec3 resultFlash = vec3(0.0), fallbackFlash = vec3(0.0);
    float resultFlashWeight = 0.0, fallbackFlashWeight = 0.0;
    float pixelSize = -view.z * viewScale.y * 2.0 / giSize.y;
    float tolerance = foliage ? max(0.35, pixelSize * 3.0) : max(0.012, pixelSize * 0.75);
    vec3 shadingNormal = plane;
    #ifdef GI_MATERIAL_NORMALS
    if (!foliage) shadingNormal = giShadingNormal(receiverNormals, plane);
    #endif
    #ifdef GI_FAST_UPSAMPLE
    const int order[16] = int[16](5, 6, 9, 10, 0, 1, 2, 3, 4, 7, 8, 11, 12, 13, 14, 15);
    bool fastAllowed = !foliage && !canopy && GI_FILTER > 0.0;
    vec4 fastSum = vec4(0.0);
    float fastWeight = 0.0, fastContact = 0.0;
    int fastCount = 0;
    vec3 fastFlash = vec3(0.0);
    float fastFlashWeight = 0.0;
    #endif
    for (int step = 0; step < 40; ++step) {
        #ifdef GI_FAST_UPSAMPLE
        if (step == 4 && fastAllowed) {
            if (fastCount == 4 && fastWeight > 0.0) {
                contact = fastContact / fastWeight;
                giUpsampleFlash = fastFlashWeight > 0.0 ? fastFlash / fastFlashWeight : vec3(0.0);

                return fastSum / fastWeight;
            }
        }

        int i = step < 16 ? order[step] : step;
        #else
        int i = step;
        #endif
        if (step == 16 && nearest >= 5.0) break;
        int wide = max(i < 28 ? i - 16 : i - 15, 0);
        vec2 tap = i < 16 ? base + vec2(i % 4, i / 4) : base + 1.0 + vec2(wide % 5 - 2, wide / 5 - 2) * 3.0;
        ivec2 pixel = ivec2(clamp(tap, vec2(0.0), giSize - 1.0));
        vec2 tent = max(1.0 - abs(tap - pos) * (i < 16 ? 0.5 : 0.125), 0.0);

        if (tent.x <= 0.0 || tent.y <= 0.0) continue;
        vec4 tapData, tapFlash;
        vec3 tapNormals;
        int tapFace;
        vec4 sampleGi = giUpsampleTap(pixel, giSize, viewScale, tapData, tapFace, tapFlash, tapNormals);

        if (tapFace < 0) continue;
        vec3 tapView = tapData.xyz;
        float dz = foliage ? distance(tapView, view) : abs(dot(tapView - view, plane));
        float depthWeight = exp(-dz / (foliage ? tolerance : max(0.04, pixelSize * 2.0))) / (0.01 + dz / -view.z);
        #ifdef GI_MATERIAL_NORMALS
        if (!foliage && (tapFace & 7) == face) depthWeight *= giShadingAgreement(tapNormals, plane, shadingNormal);
        #endif
        float weight = tent.x * tent.y * depthWeight;
        float hit = tapData.w;
        float trust = foliage ? 1.0 : float(tapFace >> 4) / 31.0;
        fallback += sampleGi * weight;
        fallbackContact += hit * weight;
        fallbackWeight += weight;
        if (tapFlash.a > 0.0) {
            fallbackFlash += tapFlash.rgb * weight;
            fallbackFlashWeight += weight;
        }
        if ((tapFace & 7) != face) continue;
        if (!foliage) weight *= 1.0 - smoothstep(tolerance * 0.75, tolerance * 2.0, dz);
        #ifdef GI_FAST_UPSAMPLE
        if (fastAllowed && step < 4 && (tapFace & 8) != 0 && dz <= tolerance * 0.15 && weight > 0.0 && all(equal(vec2(pixel), tap))) {
            // Correct bilinear kernel, not the normalized subset of a 4x4 tent.
            // On a planar linear radiance gradient this reconstructs the exact signal.
            vec2 bilinear = max(1.0 - abs(tap - pos), 0.0);
            float w = bilinear.x * bilinear.y * depthWeight;
            fastCount++;
            fastSum += sampleGi * w;
            fastContact += hit * w;
            fastWeight += w;
            if (tapFlash.a > 0.0) {
                fastFlash += tapFlash.rgb * w;
                fastFlashWeight += w;
            }
        }
        #endif
        weight *= max(trust, 0.03);
        result += sampleGi * weight;
        resultContact += hit * weight;
        resultWeight += weight;
        resultTrust += weight * trust;
        if (tapFlash.a > 0.0) {
            resultFlash += tapFlash.rgb * weight;
            resultFlashWeight += weight;
        }

        if (i < 16) nearest = max(nearest, weight);
    }

    float match = foliage ? smoothstep(0.03, 0.45, resultWeight / max(fallbackWeight, 0.000001)) : float(resultWeight > 0.00001);
    giUpsampleTrust = foliage ? 1.0 : (resultWeight > 0.00001 ? clamp(resultTrust / resultWeight, 0.0, 1.0) : 0.0);
    vec4 safeFallback = fallbackWeight > 0.00001 ? fallback / fallbackWeight : vec4(0.0, 0.0, 0.0, 1.0);
    vec4 resolved = mix(safeFallback, result / max(resultWeight, 0.000001), match);
    contact = mix(fallbackContact / max(fallbackWeight, 0.000001), resultContact / max(resultWeight, 0.000001), match);
    giUpsampleFlash = mix(fallbackFlash / max(fallbackFlashWeight, 0.000001), resultFlash / max(resultFlashWeight, 0.000001), match);

    return resolved;
}
#endif
