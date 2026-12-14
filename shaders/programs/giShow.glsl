#include "/lib/common.glsl"

layout(local_size_x = 8, local_size_y = 8) in;

#if GI_RESOLUTION == 1
const vec2 workGroupsRender = vec2(1.0, 1.0);
#elif GI_RESOLUTION == 2
const vec2 workGroupsRender = vec2(0.5, 0.5);
#elif GI_RESOLUTION == 3
const vec2 workGroupsRender = vec2(0.33333334, 0.33333334);
#else
const vec2 workGroupsRender = vec2(0.25, 0.25);
#endif

#if defined GI && defined GI_REUSE
uniform int frameCounter;

uniform float frameTime;

uniform sampler2D depthtex0;
uniform sampler2D depthtex2;
#define GI_SCENE_DEPTH depthtex2
uniform sampler2D colortex11;
#ifdef GI_MATERIAL_NORMALS
uniform sampler2D colortex9;
#endif
uniform sampler2D colortex14;
uniform sampler2D colortex15;
uniform sampler2D noisetex;

uniform usampler3D voxelGiSampler;

layout(rgba32f) uniform image2D gi_far_img;

uniform mat4 gbufferProjectionInverse;
uniform mat4 gbufferModelViewInverse;

uniform vec3 cameraPosition, previousCameraPosition;
uniform mat4 gbufferModelView, gbufferPreviousModelView;

#include "/lib/util/ToView.glsl"
#include "/lib/vx/voxelization.glsl"
#include "/lib/vx/giVoxel.glsl"
#define GI_VOXEL_NORMALS
#include "/lib/vx/giNormal.glsl"
#include "/lib/vx/giWorldHistory.glsl"
#include "/lib/vx/giFlashHistory.glsl"
#include "/lib/vx/giSpiral.glsl"
#if GI_SHOW_PASS == 1
#include "/lib/vx/giVariance.glsl"
#endif

const int giShowTaps = 32;
#if GI_SHOW_PASS == 1
#include "/lib/vx/giShowTile.glsl"
#endif

#if defined END && GI_SHOW_PASS == 1
void giShowFlash(ivec2 pixel, ivec2 size, vec4 surface) {
    if (!(getEndFlashStrength() > 0.0)) return;

    vec4 result = vec4(0.0);
    if (abs(surface.g) >= 0.5 && !any(isnan(surface)) && !any(isinf(surface))) {
        if (GI_FILTER <= 0.0) {
            result = imageLoad(gi_far_img, giFlashHistoryAddress(pixel, size, frameCounter));
        } else {
            // A small shared geometry filter hides the first few flash samples.
            // This is display-only: the raw normalized mean remains untouched.
            vec2 scale = vec2(gbufferProjectionInverse[0].x, gbufferProjectionInverse[1].y);
            vec2 jitter = giJitterUV(frameCounter);
            vec2 uv = giDepthCoord((vec2(pixel) + 0.5) / vec2(textureSize(colortex14, 0))) - jitter;
            vec3 center = vec3((uv * 2.0 - 1.0) * scale * abs(surface.r), -abs(surface.r));
            int face = giStoredFace(surface);
            vec3 worldNormal = face < 6 ? vec3(equal(ivec3(face >> 1), ivec3(0, 1, 2))) * (1.0 - 2.0 * float(face & 1)) : vec3(0.0, 1.0, 0.0);
            vec3 normal = mat3(gbufferModelView) * worldNormal;
            vec3 total = vec3(0.0);
            float weights = 0.0, samples = 0.0;

            for (int i = 0; i < 9; i++) {
                ivec2 offset = ivec2(i % 3, i / 3) - 1;
                ivec2 tap = pixel + offset;
                if (any(lessThan(tap, ivec2(0))) || any(greaterThanEqual(tap, size))) continue;

                int index = giTileIndex(ivec2(gl_LocalInvocationID.xy) + offset);
                vec4 geometry = giTileSurface[index];
                vec4 light = giTileFlash[index];
                if (abs(geometry.g) < 0.5 || giStoredFace(geometry) != face || !(light.a > 0.0) || any(isnan(light)) || any(isinf(light))) continue;

                vec2 tapUV = giDepthCoord((vec2(tap) + 0.5) / vec2(textureSize(colortex14, 0))) - jitter;
                vec3 view = vec3((tapUV * 2.0 - 1.0) * scale * abs(geometry.r), -abs(geometry.r));
                float difference = face == 6 ? length(view - center) : abs(dot(view - center, normal));
                float tolerance = face == 6 ? 0.5 - center.z * 0.02 : 0.005 - center.z * 0.002;
                float weight = float((2 - abs(offset.x)) * (2 - abs(offset.y))) * (1.0 - smoothstep(tolerance * 0.5, tolerance, difference));
                total += max(light.rgb, vec3(0.0)) * weight;
                weights += weight;
                samples = max(samples, light.a);
            }

            if (weights > 0.0) result = vec4(total / weights, samples);
        }
    }
    imageStore(gi_far_img, giFlashDisplayAddress(pixel, size, frameCounter), result);
}
#endif
#endif

void main() {
    #if defined GI && defined GI_REUSE
    ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
    ivec2 giPixels = textureSize(colortex14, 0);
    ivec2 shownSize = imageSize(gi_far_img) / ivec2(4, 3);
    ivec2 scratch = ivec2(shownSize.x,(1 - (frameCounter & 1)) * shownSize.y);
    ivec2 shownOffset = shownSize * ivec2(3, 2);

    ivec2 validSize = min(giPixels, shownSize);
    #if GI_SHOW_PASS == 1
    // GI_FILTER is a compile-time uniform condition. Never return before barrier.
    if (GI_FILTER > 0.0) giLoadShowTile(validSize, scratch);
    #endif
    if (any(greaterThanEqual(pixel, validSize))) return;

    #if GI_SHOW_PASS == 1
    // Iris wraps frameCounter. Clearing tags at reset also rejects records
    // from an earlier counter epoch whose small stamp would otherwise match.
    if (frameCounter < 2) {
        int stride = validSize.x * validSize.y;
        for (int slot = pixel.x + pixel.y * validSize.x; slot < shownSize.x * shownSize.y; slot += stride) {
            ivec2 address = ivec2((slot % shownSize.x) * 3, shownSize.y * 2 + slot / shownSize.x);
            imageStore(gi_far_img, address + ivec2(2, 0), vec4(0.0));
        }
    }
    #endif

    #if GI_SHOW_PASS == 0
    if (GI_FILTER <= 0.0) {
        imageStore(gi_far_img, pixel + scratch, texelFetch(colortex14, pixel, 0));

        return;
    }
    #endif

    #if GI_SHOW_PASS == 1
    int centerIndex = giTileIndex(ivec2(gl_LocalInvocationID.xy));
    vec4 surface = GI_FILTER > 0.0 ? giTileSurface[centerIndex] : texelFetch(colortex15, pixel, 0);
    #else
    vec4 surface = texelFetch(colortex15, pixel, 0);
    #endif
    #if defined END && GI_SHOW_PASS == 1
    giShowFlash(pixel, shownSize, surface);
    #endif
    if (giSkyHistoryMarker(surface)) {
        #if GI_SHOW_PASS == 0
        imageStore(gi_far_img, pixel + scratch, texelFetch(colortex14, pixel, 0));
        #else
        vec4 sky = GI_FILTER > 0.0 ? giTileLight[centerIndex] : imageLoad(gi_far_img, pixel + scratch);
        imageStore(gi_far_img, pixel + shownOffset, sky);
        #endif
        return;
    }

    ivec2 stateRow = ivec2(shownSize.x * 2,(frameCounter & 1) * shownSize.y);
    float warm = imageLoad(gi_far_img, pixel + stateRow).a;
    #if GI_SHOW_PASS == 0
    float minPitch = abs(surface.r) * gbufferProjectionInverse[1].y * 2.0 / float(giPixels.y);

    if (warm >= -0.5 && minPitch <= 0.01) {
        imageStore(gi_far_img, pixel + scratch, texelFetch(colortex14, pixel, 0));

        return;
    }
    #endif
    float age = abs(surface.g);
    float accumulationLength = clamp(0.75 / max(frameTime, 0.001), 31.0, 250.0) * (GI_ACCUMULATION / 0.75);
    vec2 giSize = vec2(giPixels);
    vec2 texCoord = (vec2(pixel) + 0.5) / giSize;
    vec2 viewSize = vec2(textureSize(depthtex0, 0));
    vec2 coord = (floor(texCoord * viewSize - 0.5) + 0.5) / viewSize;
    float z0 = texture2D(depthtex2, coord).r;
    vec4 meta = texture2D(depthtex0, coord).r < z0 ? vec4(0.0) : texture2D(colortex11, coord);
    float marker = meta.r;
    bool canopy = giIsCanopy(marker);
    float texelBlocks = abs(surface.r) * gbufferProjectionInverse[1].y * 2.0 / float(giPixels.y);
    float far = canopy ? smoothstep(0.01, 0.04, texelBlocks) : smoothstep(0.05, 0.2, texelBlocks);
    float widePixels = warm < -1.5 ? 6.0 : (warm < -0.5 ? min(96.0 / sqrt(clamp(age, 4.0, max(accumulationLength * 0.5, 4.0))), 16.0) : far * 4.0);
    widePixels *= min(1.0, GI_FILTER * 2.0);

    // Do not increase the settled opaque kernel with distance. The display
    // pass can remove local noise without discarding history or tiny shadows.
    if (!canopy && !giIsFoliage(marker)) {
        if (warm >= -0.5) widePixels = 0.0;
    }

    // The existing second display pass also resolves local settled noise.
    // This never modifies the temporal history or reservoir banks.
    bool settledLocal = warm >= -0.5 && !canopy && !giIsFoliage(marker) && GI_FILTER > 0.0;

    #if GI_SHOW_PASS == 0
    vec4 shown = texelFetch(colortex14, pixel, 0);
    #else
    vec4 shown = GI_FILTER > 0.0 ? giTileLight[centerIndex] : imageLoad(gi_far_img, pixel + scratch);
    #endif

    if (!giIsTransientSurface(marker) && (widePixels > 0.0 || (GI_SHOW_PASS == 1 && settledLocal))) {
        if (z0 > 0.56 && z0 < 1.0) {
            age = max(age, 1.0);
            vec3 viewPos = giToView(vec3(coord, z0));
            bool foliage = true;
            vec3 normal = vec3(0.0, 0.0, 1.0);

            if ((warm < -0.5 || (GI_SHOW_PASS == 1 && settledLocal)) && !canopy) {
                bool thin;

                #if defined GI_MATERIAL_NORMALS && defined GI_REUSE_FILTER_NORMAL
                normal = giFilterNormal(colortex9, coord, viewPos, meta, surface, thin);
                #elif defined GI_MATERIAL_NORMALS
                normal = giSurfaceNormal(coord, viewPos, texture2D(colortex9, coord), meta, thin);
                #else
                normal = giViewNormal(coord, viewPos, thin);
                #endif
                foliage = thin || giIsFoliage(marker);

                if (foliage) normal = vec3(0.0, 0.0, 1.0);
            }

            vec3 shadingNormal = normal;
            #ifdef GI_MATERIAL_NORMALS
            #if GI_SHOW_PASS == 1
            if (!foliage) shadingNormal = giShadingNormal(giTileMaterialNormals[centerIndex], normal);
            #else
            if (!foliage) shadingNormal = giShadingNormal(texelFetch(colortex9, ivec2(coord * viewSize), 0), normal);
            #endif
            #endif

            vec2 viewScale = vec2(gbufferProjectionInverse[0].x, gbufferProjectionInverse[1].y);
            int face = giStoredFace(surface);
            vec4 wideGi = shown * min(age, 64.0);
            float wideSum = min(age, 64.0);
            vec4 localSum = vec4(0.0);
            float localWeight = 0.0;
            float localMoment = 0.0;
            float localColorMoment = 0.0;
            float localNoise = 0.0;
            float meanNoise = 0.0;
            vec2 offsetSum = vec2(0.0), offsetMoment = vec2(0.0);
            vec3 colorX = vec3(0.0), colorY = vec3(0.0);
            vec2 jitter = giJitterUV(frameCounter);

            #if GI_SHOW_PASS == 0
            float pixelSize = -viewPos.z * viewScale.y * 2.0 / giSize.y;
            vec3 viewDirection = normalize(viewPos);
            vec3 tangent = foliage ? vec3(1.0, 0.0, 0.0) : normalize(cross(normal, viewDirection + vec3(0.0, 0.001, 0.0)));
            vec3 bitangent = foliage ? vec3(0.0, 1.0, 0.0) : cross(normal, tangent) / max(abs(dot(normal, viewDirection)), 0.15);

            int taps = warm < -0.5 ? giShowTaps : 12;

            for (int i = 0; i < taps; i++) {
                vec2 direction = giSpiralDirection(i);
                vec3 tapView = viewPos + (tangent * direction.x + bitangent * direction.y) * (sqrt((float(i) + 0.5) / float(taps)) * widePixels * pixelSize);

                if (tapView.z > -0.05) continue;

                ivec2 tap = ivec2(floor((tapView.xy / (-tapView.z * viewScale) * 0.5 + 0.5 + jitter + texCoord - coord) * giSize));
                float tapShare = 1.0;
            #else
            const int filterOrder[25] = int[25](6, 7, 8, 11, 12, 13, 16, 17, 18, 0, 1, 2, 3, 4, 5, 9, 10, 14, 15, 19, 20, 21, 22, 23, 24);
            int filterSteps = settledLocal && !foliage ? 9 : 25;

            for (int step = 0; step < filterSteps; step++) {
                int i = filterOrder[step];
                ivec2 tapOffset = ivec2(i % 5, i / 5) - 2;
                ivec2 tap = pixel + tapOffset;
                float tapShare = (3.0 - float(abs(tapOffset.x))) * (3.0 - float(abs(tapOffset.y)));

                if (tapOffset == ivec2(0)) continue;
            #endif

                if (any(lessThan(tap, ivec2(0))) || any(greaterThanEqual(tap, validSize))) continue;

                #if GI_SHOW_PASS == 1
                ivec2 localTap = ivec2(gl_LocalInvocationID.xy) + tapOffset;
                bool sharedTap = giTileContains(localTap);
                int tapIndex = giTileIndex(localTap);
                vec4 tapSurface = sharedTap ? giTileSurface[tapIndex] : texelFetch(colortex15, tap, 0);
                #else
                vec4 tapSurface = texelFetch(colortex15, tap, 0);
                #endif

                bool sameFace = giStoredFace(tapSurface) == face;

                float faceShare = sameFace ? 1.0 : ((GI_SHOW_PASS == 1 && settledLocal) ? 0.0 : far);

                if (abs(tapSurface.g) < 0.5 || faceShare <= 0.0 || any(isnan(tapSurface)) || any(isinf(tapSurface))) continue;

                vec2 tapCoord = (vec2(tap) + 0.5) / giSize;
                vec3 tapPos = vec3(((giDepthCoord(tapCoord) - jitter) * 2.0 - 1.0) * viewScale * abs(tapSurface.r), -abs(tapSurface.r));
                float offset = foliage || !sameFace ? distance(tapPos, viewPos) / ((canopy ? 1.5 : 0.5) + abs(tapSurface.r) * 0.02) : abs(dot(tapPos - viewPos, normal)) / (0.005 + abs(tapSurface.r) * 0.002);
                float weight = clamp(1.0 - offset, 0.0, 1.0) * min(abs(tapSurface.g), 64.0) * tapShare * faceShare;

                #ifdef GI_MATERIAL_NORMALS
                if (!foliage && sameFace) {
                    ivec2 normalPixel = ivec2(giDepthCoord(tapCoord) * viewSize);
                    #if GI_SHOW_PASS == 1
                    vec4 tapNormals = sharedTap ? giTileMaterialNormals[tapIndex] : texelFetch(colortex9, normalPixel, 0);
                    #else
                    vec4 tapNormals = texelFetch(colortex9, normalPixel, 0);
                    #endif
                    weight *= giShadingAgreement(tapNormals, normal, shadingNormal);
                }
                #endif

                if (offset >= 1.0) continue;
                #if GI_SHOW_PASS == 0
                vec4 tapGi = texelFetch(colortex14, tap, 0);
                #else
                vec4 tapGi = sharedTap ? giTileLight[tapIndex] : imageLoad(gi_far_img, tap + scratch);
                #endif
                if (any(isnan(tapGi)) || any(isinf(tapGi))) continue;

                if (GI_SHOW_PASS == 1 && settledLocal) {
                    // Measure local variance without forcing every color to match a noisy center.
                    localSum += tapGi * weight;
                    localWeight += weight;
                    float l = dot(tapGi.rgb, vec3(0.2126, 0.7152, 0.0722));
                    localMoment += l * l * weight;
                    #if GI_SHOW_PASS == 1
                    vec2 tapVariance = sharedTap ? giTileVariance[tapIndex] : giVarianceRead(tap, frameCounter);
                    float noise = giVarianceNoise(tapVariance, abs(tapSurface.g), max(l, 0.0));
                    localNoise += noise * weight;
                    meanNoise += noise * weight * weight;
                    #endif
                    vec2 offset = vec2(tap - pixel);
                    localColorMoment += dot(tapGi.rgb, tapGi.rgb) * weight;
                    offsetSum += offset * weight;
                    offsetMoment += offset * offset * weight;
                    colorX += tapGi.rgb * (offset.x * weight);
                    colorY += tapGi.rgb * (offset.y * weight);
                }

                wideGi += tapGi * weight;
                wideSum += weight;
            }

            #if GI_SHOW_PASS == 1
            float centerWeight = min(age, 64.0) * 9.0;
            wideGi += shown * centerWeight;
            wideSum += centerWeight;
            #endif

            if (settledLocal && GI_SHOW_PASS == 1 && localWeight > 0.0) {
                vec4 local = localSum / localWeight;
                vec3 luma = vec3(0.2126, 0.7152, 0.0722);
                float mean = dot(local.rgb, luma);
                float sigma = sqrt(max(localMoment / localWeight - mean * mean, 0.0));
                float center = dot(shown.rgb, luma);
                #if GI_SHOW_PASS == 1
                // Compare spatial variation with the measured Monte Carlo uncertainty.
                // A statistically significant gradient/edge is not a noise outlier.
                float centerNoise = giVarianceNoise(giTileVariance[centerIndex], age, max(center, 0.0));
                float neighborNoise = localNoise / localWeight;
                float meanVariance = meanNoise / (localWeight * localWeight);
                float signal = max(sigma * sigma - neighborNoise + meanVariance, 0.0);
                vec2 offsetMean = offsetSum / localWeight;
                vec2 offsetVar = max(offsetMoment / localWeight - offsetMean * offsetMean, vec2(0.001));
                vec3 covX = colorX / localWeight - local.rgb * offsetMean.x;
                vec3 covY = colorY / localWeight - local.rgb * offsetMean.y;
                vec3 slopeX = covX / offsetVar.x, slopeY = covY / offsetVar.y;
                float gradient = dot(slopeX, luma) * dot(slopeX, luma) * offsetVar.x + dot(slopeY, luma) * dot(slopeY, luma) * offsetVar.y;
                float coherenceGate = smoothstep(0.5, 2.0, gradient / max(neighborNoise, 1e-8));
                vec3 predicted = max(local.rgb - (slopeX * offsetMean.x + slopeY * offsetMean.y) * coherenceGate, vec3(0.0));

                if (cameraPosition != previousCameraPosition || gbufferModelView != gbufferPreviousModelView) {
                    vec3 ringSum = vec3(0.0);
                    float ringLum = 0.0, ringLum2 = 0.0, ringCount = 0.0;

                    for (int i = 0; i < 8; i++) {
                        ivec2 ringOffset = i < 4 ? ivec2(i == 0 ? 3 : (i == 1 ? -3 : 0), i == 2 ? 3 : (i == 3 ? -3 : 0)) : ivec2((i & 1) == 0 ? 2 : -2,(i & 2) == 0 ? 2 : -2);
                        ivec2 ringTap = pixel + ringOffset;

                        if (any(lessThan(ringTap, ivec2(0))) || any(greaterThanEqual(ringTap, validSize))) continue;
                        ivec2 ringLocal = ivec2(gl_LocalInvocationID.xy) + ringOffset;
                        bool ringShared = giTileContains(ringLocal);
                        int ringIndex = giTileIndex(ringLocal);
                        vec4 ringSurface = ringShared ? giTileSurface[ringIndex] : texelFetch(colortex15, ringTap, 0);

                        if (abs(ringSurface.g) < 0.5 || giStoredFace(ringSurface) != face || any(isnan(ringSurface)) || any(isinf(ringSurface))) continue;
                        vec2 ringCoord = (vec2(ringTap) + 0.5) / giSize;
                        vec3 ringPos = vec3(((giDepthCoord(ringCoord) - jitter) * 2.0 - 1.0) * viewScale * abs(ringSurface.r), -abs(ringSurface.r));

                        if (abs(dot(ringPos - viewPos, normal)) >= 0.005 + abs(ringSurface.r) * 0.002) continue;
                        vec4 ringGi = ringShared ? giTileLight[ringIndex] : imageLoad(gi_far_img, ringTap + scratch);

                        if (any(isnan(ringGi)) || any(isinf(ringGi))) continue;
                        float ringWeight = 1.0;
                        #ifdef GI_MATERIAL_NORMALS
                        if (!foliage) {
                            vec4 ringNormals = ringShared ? giTileMaterialNormals[ringIndex] : texelFetch(colortex9, ivec2(giDepthCoord(ringCoord) * viewSize), 0);
                            ringWeight = giShadingAgreement(ringNormals, normal, shadingNormal);
                        }
                        #endif
                        float ringL = dot(ringGi.rgb, luma);
                        ringSum += ringGi.rgb * ringWeight;
                        ringLum += ringL * ringWeight;
                        ringLum2 += ringL * ringL * ringWeight;
                        ringCount += ringWeight;
                    }

                    if (ringCount >= 6.0) {
                        float ringMean = ringLum / ringCount;
                        float ringSigma = sqrt(max(ringLum2 / ringCount - ringMean * ringMean, 0.0));
                        float rise = mean - ringMean;
                        float blob = smoothstep(0.03, 0.08, rise / max(ringMean, 1e-6)) * smoothstep(1.0, 2.0, rise / max(ringSigma, 1e-6)) * (1.0 - smoothstep(2.0, 4.0, rise / sqrt(max(centerNoise + meanVariance, 1e-8))));
                        predicted = mix(predicted, ringSum / ringCount, blob);
                    }
                }

                float deviation = abs(center - dot(predicted, luma));
                float significant = smoothstep(2.0, 4.0, deviation / sqrt(max(centerNoise + meanVariance, 1e-8)));
                float shrink = centerNoise / max(centerNoise + signal * 1.5 + meanVariance, 1e-8);
                float strength = clamp(GI_FILTER * 1.85 * shrink * (1.0 - significant * 0.85), 0.0, 0.95);
                shown.rgb = mix(shown.rgb, predicted, strength);
                #endif
            } else {
                shown = mix(shown, wideGi / wideSum,(warm < -0.5 ? 1.0 : far) * min(1.0, GI_FILTER * 2.0));
            }
        }
    }

    #if GI_SHOW_PASS == 0
    imageStore(gi_far_img, pixel + scratch, shown);
    #else
    imageStore(gi_far_img, pixel + shownOffset, shown);

    // Publish raw converged radiance after all gather reads have finished.
    // Stagger writes; repeated pixels in a stable world bin refresh one entry.
    int cacheFace = giStoredFace(surface);
    if (GI_ACCUMULATION > 0.0 && frameCounter > 1 && age >= 32.0 && warm >= -0.5 && cacheFace < 6 && !canopy && !giIsFoliage(marker) && !giIsTransientSurface(marker) && ((pixel.x + pixel.y + frameCounter) & 7) == 0) {
        float depth = texelFetch(depthtex2, ivec2(coord * viewSize), 0).r;

        if (depth > 0.56 && depth < 1.0) {
            vec4 tracking = imageLoad(gi_far_img, pixel + ivec2(shownSize.x * 3,(frameCounter & 1) * shownSize.y));
            vec4 light = texelFetch(colortex14, pixel, 0);

            if ((tracking.a < 0.0 || (tracking.a >= 1.0 && tracking.a < 1.05)) && giWorldHistoryFinite(light) && giWorldHistoryFinite(surface) && giWorldHistoryFinite(tracking)) {
                vec3 v = giToView(vec3(coord, depth));
                vec3 world = mat3(gbufferModelViewInverse) * v + gbufferModelViewInverse[3].xyz;
                float key;
                uint jitterBits = giWorldHistoryMix(uint(pixel.x) * 1973u + uint(pixel.y) * 9277u + uint(frameCounter) * 26699u);
                ivec2 address = giWorldHistoryAddress(world, cacheFace, length(v) * gbufferProjectionInverse[1].y * 2.0 / float(giPixels.y), shownSize, vec3(uvec3(jitterBits, jitterBits >> 10u, jitterBits >> 20u) & 1023u) / 1024.0, key);
                vec4 data = vec4(key, giSurfaceLuminance(surface), abs(surface.a), tracking.a < 0.0 ? -1.0 : tracking.r);
                float stamp = float(frameCounter);

                // Protect a mature, recently visible bin against a short excursion.
                // A stale or weaker incumbent is replaceable; same-key updates refresh it.
                vec4 incumbent = imageLoad(gi_far_img, address + ivec2(2, 0));

                if (incumbent.x != key && incumbent.x > 0.0 && incumbent.z > 0.0 && incumbent.z <= stamp && stamp - incumbent.z <= 240.0 && incumbent.w >= max(age - 16.0, 32.0) && giWorldHistoryFinite(incumbent)) return;
                imageStore(gi_far_img, address, light);
                imageStore(gi_far_img, address + ivec2(1, 0), data);
                imageStore(gi_far_img, address + ivec2(2, 0), vec4(key, giWorldHistoryChecksum(light, data, stamp, age), stamp, age));
            }
        }
    }
    #endif
    #endif
}
