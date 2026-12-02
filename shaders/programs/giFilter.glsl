#include "/lib/common.glsl"

#ifdef FSH

in vec2 texCoord;

uniform int frameCounter;

uniform sampler2D depthtex0;
uniform sampler2D colortex11;
uniform sampler2D colortex14;
uniform sampler2D colortex15;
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

void main() {
    vec2 viewSize = vec2(textureSize(depthtex0, 0));
    vec2 coord = (floor(texCoord * viewSize - 0.5) + 0.5) / viewSize;
    float z0 = texture2D(depthtex0, coord).r;
    vec4 gi = texelFetch(colortex14, ivec2(gl_FragCoord.xy), 0);
    vec4 surface = texelFetch(colortex15, ivec2(gl_FragCoord.xy), 0);

    #if GI_DEBUG == 12
    z0 = 1.0;
    #endif

    float marker = texture2D(colortex11, coord).r;

    if (GI_FILTER > 0.0 && z0 > 0.56 && z0 < 1.0 && !giIsTransientSurface(marker)) {
        vec3 viewPos = giToView(vec3(coord, z0));
        bool thin;
        vec3 normal = giViewNormal(coord, viewPos, thin);
        bool foliage = thin || giIsFoliage(marker);
        if (foliage) normal = vec3(0.0, 0.0, 1.0);
        vec2 viewScale = vec2(gbufferProjectionInverse[0].x, gbufferProjectionInverse[1].y);
        vec2 giSize = vec2(textureSize(colortex14, 0));
        float pixelSize = -viewPos.z * viewScale.y * 2.0 / giSize.y;
        int face = giStoredFace(surface);
        float minRadius = 1.7320508 * mix(3.0, 1.0, clamp(abs(surface.g) / 16.0, 0.0, 1.0)) * pixelSize;
        float radius = clamp(0.02 / clamp(abs(surface.a), 1.0 / 32.25, 4.0), minRadius, 16.0 * pixelSize);
        float rotation = 0.0;
        vec3 viewDirection = normalize(viewPos);
        vec3 tangent = foliage ? vec3(1.0, 0.0, 0.0) : normalize(cross(normal, viewDirection + vec3(0.0, 0.001, 0.0)));
        vec3 bitangent = foliage ? vec3(0.0, 1.0, 0.0) : cross(normal, tangent) * max(1.0, minRadius / (radius * max(abs(dot(normal, viewDirection)), 0.1)));
        float blur = clamp(4.0 / max(abs(surface.g), 1.0), 0.05, 1.0) * mix(1.0, 0.25, smoothstep(16.0, 64.0, abs(surface.g))) * GI_FILTER;
        if (foliage) {
            radius = clamp(radius, 3.0 * pixelSize, 6.0 * pixelSize);
            blur = max(blur, GI_FILTER);
        }
        float blockLuminance = surface.b;
        float inverseHitDistance = abs(surface.a);
        float weightSum = 1.0;
        int taps = foliage ? 24 : 12;

        for (int i = 0; i < taps; i++) {
            float angle = rotation + float(i) * 2.39996323;
            vec3 tapView = viewPos + (tangent * cos(angle) + bitangent * sin(angle)) * (sqrt((float(i) + 0.5) / float(taps)) * radius);
            if (tapView.z >= -0.05) continue;
            vec2 tapUV = tapView.xy / (-tapView.z * viewScale) * 0.5 + 0.5 + giJitterUV(frameCounter) + texCoord - coord;
            if (any(lessThan(tapUV, vec2(0.0))) || any(greaterThanEqual(tapUV, vec2(1.0)))) continue;
            vec2 tapCoord = (floor(tapUV * giSize) + 0.5) / giSize;
            ivec2 tapTexel = ivec2(floor(tapUV * giSize));
            vec4 tapSurface = texelFetch(colortex15, tapTexel, 0);

            if (abs(tapSurface.g) < 0.5 || giStoredFace(tapSurface) != face || any(isnan(tapSurface)) || any(isinf(tapSurface))) continue;

            vec3 tapPos = vec3(((giDepthCoord(tapCoord) - giJitterUV(frameCounter)) * 2.0 - 1.0) * viewScale * abs(tapSurface.r), -abs(tapSurface.r));
            float offset = foliage ? distance(tapPos, viewPos) / (0.75 + abs(tapSurface.r) * 0.025) : abs(dot(tapPos - viewPos, normal)) / (0.005 + abs(tapSurface.r) * 0.002);
            float weight = clamp(1.0 - offset, 0.0, 1.0) * blur * min(abs(tapSurface.g) / max(abs(surface.g), 1.0), 1.0);

            if (weight <= 0.0) continue;

            vec4 tapGi = texelFetch(colortex14, tapTexel, 0);
            if (any(isnan(tapGi)) || any(isinf(tapGi))) continue;

            gi += tapGi * weight;
            blockLuminance += tapSurface.b * weight;
            inverseHitDistance += abs(tapSurface.a) * weight;
            weightSum += weight;
        }

        gi /= weightSum;
        surface.b = blockLuminance / weightSum;
        surface.a = sign(surface.a) * inverseHitDistance / weightSum;
    }

    /* RENDERTARGETS: 14,15 */
    gl_FragData[0] = gi;
    gl_FragData[1] = surface;
}

#endif

#ifdef VSH

out vec2 texCoord;

void main() {
    texCoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;

    gl_Position = ftransform();
}

#endif
