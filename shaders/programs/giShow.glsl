#include "/lib/common.glsl"

layout (local_size_x = 8, local_size_y = 8) in;

#if GI_RESOLUTION == 1
const vec2 workGroupsRender = vec2(1.0, 1.0);
#elif GI_RESOLUTION == 2
const vec2 workGroupsRender = vec2(0.5, 0.5);
#else
const vec2 workGroupsRender = vec2(0.25, 0.25);
#endif

#if defined GI && defined GI_REUSE
uniform int frameCounter;

uniform float frameTime;

uniform sampler2D depthtex0;
uniform sampler2D colortex11;
uniform sampler2D colortex14;
uniform sampler2D colortex15;
uniform sampler2D noisetex;

uniform usampler3D voxelGiSampler;

layout(rgba32f) uniform image2D gi_far_img;

uniform mat4 gbufferProjectionInverse;
uniform mat4 gbufferModelViewInverse;

uniform vec3 cameraPosition;

#include "/lib/util/ToView.glsl"
#include "/lib/vx/voxelization.glsl"
#include "/lib/vx/giVoxel.glsl"
#define GI_VOXEL_NORMALS
#include "/lib/vx/giNormal.glsl"

const int giShowTaps = 32;
#if GI_SHOW_PASS == 1 && defined GI_TILED_FILTER
#include "/lib/vx/giShowTile.glsl"
#endif
#endif

void main() {
    #if defined GI && defined GI_REUSE
    ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
    ivec2 giPixels = textureSize(colortex14, 0);
    ivec2 shownSize = imageSize(gi_far_img) / ivec2(4, 3);
    ivec2 scratch = ivec2(shownSize.x, (1 - (frameCounter & 1)) * shownSize.y);
    ivec2 shownOffset = shownSize * ivec2(3, 2);

    ivec2 validSize = min(giPixels, shownSize);
    #if GI_SHOW_PASS == 1 && defined GI_TILED_FILTER
    // GI_FILTER is a compile-time uniform condition. Never return before barrier.
    if (GI_FILTER > 0.0) giLoadShowTile(validSize, scratch);
    #endif
    if (any(greaterThanEqual(pixel, validSize))) return;

    #if GI_SHOW_PASS == 1 && defined GI_TILED_FILTER
    int centerIndex = giTileIndex(ivec2(gl_LocalInvocationID.xy));
    vec4 surface = GI_FILTER > 0.0 ? giTileSurface[centerIndex] : texelFetch(colortex15, pixel, 0);
    #else
    vec4 surface = texelFetch(colortex15, pixel, 0);
    #endif
    ivec2 stateRow = ivec2(shownSize.x * 2, (frameCounter & 1) * shownSize.y);
    float warm = imageLoad(gi_far_img, pixel + stateRow).a;
    float age = abs(surface.g);
    float accumulationLength = clamp(0.75 / max(frameTime, 0.001), 31.0, 250.0) * (GI_ACCUMULATION / 0.75);
    vec2 giSize = vec2(giPixels);
    vec2 texCoord = (vec2(pixel) + 0.5) / giSize;
    vec2 viewSize = vec2(textureSize(depthtex0, 0));
    vec2 coord = (floor(texCoord * viewSize - 0.5) + 0.5) / viewSize;
    float marker = texture2D(colortex11, coord).r;
    bool canopy = giIsCanopy(marker);
    float texelBlocks = abs(surface.r) * gbufferProjectionInverse[1].y * 2.0 / float(giPixels.y);
    float far = canopy ? smoothstep(0.01, 0.04, texelBlocks) : smoothstep(0.05, 0.2, texelBlocks);
    float widePixels = warm < -1.5 ? 6.0 : (warm < -0.5 ? min(96.0 / sqrt(clamp(age, 4.0, max(accumulationLength * 0.5, 4.0))), 16.0) : far * 4.0);
    widePixels *= min(1.0, GI_FILTER * 2.0);
    // The existing second display pass also resolves local settled noise.
    // This never modifies the temporal history or reservoir banks.
    bool settledLocal = warm >= -0.5 && !canopy && !giIsFoliage(marker) && GI_FILTER > 0.0;

    #if GI_SHOW_PASS == 0
    vec4 shown = texelFetch(colortex14, pixel, 0);
    #else
    #ifdef GI_TILED_FILTER
    vec4 shown = GI_FILTER > 0.0 ? giTileLight[centerIndex] : imageLoad(gi_far_img, pixel + scratch);
    #else
    vec4 shown = imageLoad(gi_far_img, pixel + scratch);
    #endif
    #endif

    if (!giIsTransientSurface(marker) && (widePixels > 0.0 || (GI_SHOW_PASS == 1 && settledLocal))) {
        float z0 = texture2D(depthtex0, coord).r;

        if (z0 > 0.56 && z0 < 1.0) {
            age = max(age, 1.0);
            vec3 viewPos = giToView(vec3(coord, z0));
            bool foliage = true;
            vec3 normal = vec3(0.0, 0.0, 1.0);

            if ((warm < -0.5 || (GI_SHOW_PASS == 1 && settledLocal)) && !canopy) {
                bool thin;

                normal = giViewNormal(coord, viewPos, thin);
                foliage = thin || giIsFoliage(marker);

                if (foliage) normal = vec3(0.0, 0.0, 1.0);
            }

            vec2 viewScale = vec2(gbufferProjectionInverse[0].x, gbufferProjectionInverse[1].y);
            int face = giStoredFace(surface);
            vec4 wideGi = shown * min(age, 64.0);
            float wideSum = min(age, 64.0);
            vec4 localSum = vec4(0.0);
            float localWeight = 0.0;
            float localMoment = 0.0;
            float localColorMoment = 0.0;
            vec2 offsetSum = vec2(0.0), offsetMoment = vec2(0.0);
            vec3 colorX = vec3(0.0), colorY = vec3(0.0);

            #if GI_SHOW_PASS == 0
            float pixelSize = -viewPos.z * viewScale.y * 2.0 / giSize.y;
            float rotation = 0.0;
            vec3 viewDirection = normalize(viewPos);
            vec3 tangent = foliage ? vec3(1.0, 0.0, 0.0) : normalize(cross(normal, viewDirection + vec3(0.0, 0.001, 0.0)));
            vec3 bitangent = foliage ? vec3(0.0, 1.0, 0.0) : cross(normal, tangent) / max(abs(dot(normal, viewDirection)), 0.15);

            int taps = warm < -0.5 ? giShowTaps : 12;

            for (int i = 0; i < taps; i++) {
                float angle = (foliage ? 0.0 : rotation) + float(i) * 2.39996323;
                vec3 tapView = viewPos + (tangent * cos(angle) + bitangent * sin(angle)) * (sqrt((float(i) + 0.5) / float(taps)) * widePixels * pixelSize);

                if (tapView.z > -0.05) continue;

                ivec2 tap = ivec2(floor((tapView.xy / (-tapView.z * viewScale) * 0.5 + 0.5 + giJitterUV(frameCounter) + texCoord - coord) * giSize));
                float tapShare = 1.0;
            #else
            for (int i = 0; i < 25; i++) {
                ivec2 tapOffset = ivec2(i % 5, i / 5) - 2;
                ivec2 tap = pixel + tapOffset;
                float tapShare = (3.0 - float(abs(tapOffset.x))) * (3.0 - float(abs(tapOffset.y)));

                if (tapOffset == ivec2(0)) continue;
            #endif

                if (any(lessThan(tap, ivec2(0))) || any(greaterThanEqual(tap, validSize))) continue;

                #if GI_SHOW_PASS == 1 && defined GI_TILED_FILTER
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
                vec3 tapPos = vec3(((giDepthCoord(tapCoord) - giJitterUV(frameCounter)) * 2.0 - 1.0) * viewScale * abs(tapSurface.r), -abs(tapSurface.r));
                float offset = foliage || !sameFace ? distance(tapPos, viewPos) / ((canopy ? 1.5 : 0.5) + abs(tapSurface.r) * 0.02) : abs(dot(tapPos - viewPos, normal)) / (0.005 + abs(tapSurface.r) * 0.002);
                float weight = clamp(1.0 - offset, 0.0, 1.0) * min(abs(tapSurface.g), 64.0) * tapShare * faceShare;
                if (offset >= 1.0) continue;
                #if GI_SHOW_PASS == 0
                vec4 tapGi = texelFetch(colortex14, tap, 0);
                #else
                #ifdef GI_TILED_FILTER
                vec4 tapGi = sharedTap ? giTileLight[tapIndex] : imageLoad(gi_far_img, tap + scratch);
                #else
                vec4 tapGi = imageLoad(gi_far_img, tap + scratch);
                #endif
                #endif
                if (any(isnan(tapGi)) || any(isinf(tapGi))) continue;

                if (GI_SHOW_PASS == 1 && settledLocal) {
                    // Measure local variance without forcing every color to match a noisy center.
                    localSum += tapGi * weight;
                    localWeight += weight;
                    float l = dot(tapGi.rgb, vec3(0.2126, 0.7152, 0.0722));
                    localMoment += l*l*weight;
                    vec2 offset = vec2(tap - pixel);
                    localColorMoment += dot(tapGi.rgb,tapGi.rgb)*weight;
                    offsetSum += offset*weight;
                    offsetMoment += offset*offset*weight;
                    colorX += tapGi.rgb*(offset.x*weight);
                    colorY += tapGi.rgb*(offset.y*weight);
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
                float sigma = sqrt(max(localMoment / localWeight - mean*mean, 0.0));
                float center = dot(shown.rgb, luma);
                // Blend only a compact same-surface neighborhood. Reject genuine
                // strong boundaries rather than indiscriminately spreading light.
                float deviation = abs(center - mean);
                float relative = deviation / max(mean + center, 0.001);
                float edge = 1.0 - smoothstep(0.12, 0.40, relative);
                float outlier = smoothstep(2.5, 4.0, (center - mean) / max(sigma, 0.02 * mean + 0.001));
                // A coherent color gradient is signal, not independent noise.
                vec2 offsetMean = offsetSum / localWeight;
                vec2 offsetVar = max(offsetMoment / localWeight - offsetMean*offsetMean, vec2(0.001));
                vec3 covX = colorX / localWeight - local.rgb*offsetMean.x;
                vec3 covY = colorY / localWeight - local.rgb*offsetMean.y;
                float colorVar = max(localColorMoment / localWeight - dot(local.rgb,local.rgb), 0.0);
                float coherence = (dot(covX,covX)/offsetVar.x + dot(covY,covY)/offsetVar.y) / max(colorVar, 1e-8);
                float detail = 1.0 - smoothstep(0.20, 0.55, coherence);
                float strength = max(GI_FILTER * 1.3 * edge * detail, min(2.0 * GI_FILTER, 1.0) * outlier * detail);
                shown.rgb = mix(shown.rgb, local.rgb, strength);
            } else {
                shown = mix(shown, wideGi / wideSum, (warm < -0.5 ? 1.0 : far) * min(1.0, GI_FILTER * 2.0));
            }
        }
    }

    #if GI_SHOW_PASS == 0
    imageStore(gi_far_img, pixel + scratch, shown);
    #else
    imageStore(gi_far_img, pixel + shownOffset, shown);
    #endif
    #endif
}
