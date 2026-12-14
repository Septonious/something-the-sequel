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

uniform int frameCounter;

uniform sampler2D depthtex0;
uniform sampler2D depthtex2;
#define GI_SCENE_DEPTH depthtex2
uniform sampler2D colortex11;
#ifdef GI_MATERIAL_NORMALS
uniform sampler2D colortex9;
#endif
layout(rgba32f) writeonly uniform image2D colorimg14;
layout(rgba32f) writeonly uniform image2D colorimg15;

layout(std430, binding = 2) buffer giGatherBuffer {
    vec4 giGatherOut[];
};
uniform sampler2D noisetex;

uniform usampler3D voxelGiSampler;

uniform mat4 gbufferProjectionInverse;
uniform mat4 gbufferModelViewInverse;

uniform vec3 cameraPosition;

#include "/lib/util/ToView.glsl"
#include "/lib/vx/voxelization.glsl"
#include "/lib/vx/giVoxel.glsl"
#define GI_VOXEL_NORMALS
#include "/lib/vx/giNormal.glsl"
#include "/lib/vx/giSpiral.glsl"

void main() {
    ivec2 center = ivec2(gl_GlobalInvocationID.xy);
    ivec2 giPixels = imageSize(colorimg14);

    if (any(greaterThanEqual(center, giPixels))) return;

    int centerIndex = (center.x + center.y * giPixels.x) * 2;
    vec4 gi = giGatherOut[centerIndex];
    vec4 surface = giGatherOut[centerIndex + 1];

    if (GI_FILTER <= 0.0) {
        imageStore(colorimg14, center, gi);
        imageStore(colorimg15, center, surface);

        return;
    }

    vec2 texCoord = (vec2(center) + 0.5) / vec2(giPixels);
    vec2 viewSize = vec2(textureSize(depthtex0, 0));
    vec2 coord = (floor(texCoord * viewSize - 0.5) + 0.5) / viewSize;
    #if GI_DEBUG == 12
    float z0 = 1.0;
    #else
    float z0 = texture2D(depthtex2, coord).r;
    #endif

    if (!(z0 > 0.56 && z0 < 1.0)) {
        /* Same unfiltered outputs as the ordinary path. */
        imageStore(colorimg14, center, gi);
        imageStore(colorimg15, center, surface);

        return;
    }

    vec4 meta = texture2D(depthtex0, coord).r < z0 ? vec4(0.0) : texture2D(colortex11, coord);
    float marker = meta.r;

    if (!giIsTransientSurface(marker)) {
        vec3 viewPos = giToView(vec3(coord, z0));
        bool thin;
        #if defined GI_MATERIAL_NORMALS && defined GI_REUSE_FILTER_NORMAL
        vec3 normal = giFilterNormal(colortex9, coord, viewPos, meta, surface, thin);
        #elif defined GI_MATERIAL_NORMALS
        vec3 normal = giSurfaceNormal(coord, viewPos, texture2D(colortex9, coord), meta, thin);
        #else
        vec3 normal = giViewNormal(coord, viewPos, thin);
        #endif
        bool foliage = thin || giIsFoliage(marker);

        if (foliage) normal = vec3(0.0, 0.0, 1.0);
        vec2 viewScale = vec2(gbufferProjectionInverse[0].x, gbufferProjectionInverse[1].y);
        vec2 giSize = vec2(giPixels);
        float pixelSize = -viewPos.z * viewScale.y * 2.0 / giSize.y;
        int face = giStoredFace(surface);
        float minRadius = 1.7320508 * mix(3.0, 1.0, clamp(abs(surface.g) / 16.0, 0.0, 1.0)) * pixelSize;
        float radius = clamp(0.02 / clamp(abs(surface.a), 1.0 / 32.25, 4.0), minRadius, 16.0 * pixelSize);
        vec3 viewDirection = normalize(viewPos);
        vec3 tangent = foliage ? vec3(1.0, 0.0, 0.0) : normalize(cross(normal, viewDirection + vec3(0.0, 0.001, 0.0)));
        vec3 bitangent = foliage ? vec3(0.0, 1.0, 0.0) : cross(normal, tangent) * max(1.0, minRadius / (radius * max(abs(dot(normal, viewDirection)), 0.1)));
        float blur = clamp(4.0 / max(abs(surface.g), 1.0), 0.05, 1.0) * mix(1.0, 0.25, smoothstep(16.0, 64.0, abs(surface.g))) * GI_FILTER;
        #ifdef GI_REUSE
        if (!foliage && !giIsCanopy(marker)) {
            blur *= mix(1.0, GI_SHADOW_BLUR, smoothstep(16.0, 64.0, abs(surface.g)));
        }
        #endif
        if (foliage) {
            radius = clamp(radius, 3.0 * pixelSize, 6.0 * pixelSize);
            blur = max(blur, GI_FILTER);
        }

        bool cachedNormal = surface.b < 0.0;
        float blockLuminance = giSurfaceLuminance(surface);
        float inverseHitDistance = abs(surface.a);
        float weightSum = 1.0;
        int taps = foliage ? 24 : 12;
        vec2 jitter = giJitterUV(frameCounter);

        for (int i = 0; i < taps; i++) {
            vec2 direction = giSpiralDirection(i);
            vec3 tapView = viewPos + (tangent * direction.x + bitangent * direction.y) * (sqrt((float(i) + 0.5) / float(taps)) * radius);

            if (tapView.z >= -0.05) continue;
            vec2 tapUV = tapView.xy / (-tapView.z * viewScale) * 0.5 + 0.5 + jitter + texCoord - coord;

            if (any(lessThan(tapUV, vec2(0.0))) || any(greaterThanEqual(tapUV, vec2(1.0)))) continue;
            ivec2 tapPixel = ivec2(floor(tapUV * giSize));
            vec2 tapCoord = (vec2(tapPixel) + 0.5) / giSize;
            int tapIndex = (tapPixel.x + tapPixel.y * giPixels.x) * 2;
            vec4 tapSurface = giGatherOut[tapIndex + 1];

            if (abs(tapSurface.g) < 0.5 || giStoredFace(tapSurface) != face || any(isnan(tapSurface)) || any(isinf(tapSurface))) continue;

            vec3 tapPos = vec3(((giDepthCoord(tapCoord) - jitter) * 2.0 - 1.0) * viewScale * abs(tapSurface.r), -abs(tapSurface.r));
            float offset = foliage ? distance(tapPos, viewPos) / (0.75 + abs(tapSurface.r) * 0.025) : abs(dot(tapPos - viewPos, normal)) / (0.005 + abs(tapSurface.r) * 0.002);
            float weight = clamp(1.0 - offset, 0.0, 1.0) * blur * min(abs(tapSurface.g) / max(abs(surface.g), 1.0), 1.0);

            if (weight <= 0.0) continue;

            vec4 tapGi = giGatherOut[tapIndex];

            if (any(isnan(tapGi)) || any(isinf(tapGi))) continue;

            gi += tapGi * weight;
            blockLuminance += giSurfaceLuminance(tapSurface) * weight;
            inverseHitDistance += abs(tapSurface.a) * weight;
            weightSum += weight;
        }

        gi /= weightSum;
        surface.b = giPackSurfaceLuminance(blockLuminance / weightSum, cachedNormal);
        surface.a = sign(surface.a) * inverseHitDistance / weightSum;
    }

    imageStore(colorimg14, center, gi);
    imageStore(colorimg15, center, surface);
}
