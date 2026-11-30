#include "/lib/common.glsl"

#ifdef FSH

in vec2 texCoord;

uniform int frameCounter;

uniform sampler2D depthtex0;
uniform sampler2D colortex11;
uniform sampler2D colortex14;
uniform sampler2D colortex15;
uniform sampler2D noisetex;
#ifdef GI_ASVGF
uniform sampler2D giFarSampler;
#endif

uniform mat4 gbufferProjectionInverse;

#include "/lib/util/ToView.glsl"
#include "/lib/vx/giNormal.glsl"

void main() {
    vec2 viewSize = vec2(textureSize(depthtex0, 0));
    vec2 coord = (floor(texCoord * viewSize - 0.5) + 0.5) / viewSize;
    float z0 = texture2D(depthtex0, coord).r;
    vec4 gi = texture2D(colortex14, texCoord);
    vec4 surface = texture2D(colortex15, texCoord);

    #if GI_DEBUG == 12
    z0 = 1.0;
    #endif

    if (GI_FILTER > 0.0 && z0 > 0.56 && z0 < 1.0) {
        vec3 viewPos = giToView(vec3(coord, z0));
        bool foliage = giIsFoliage(texture2D(colortex11, coord).r);
        vec3 normal = foliage ? vec3(0.0, 0.0, 1.0) : giViewNormal(coord, viewPos);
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
        #ifdef GI_ASVGF
        #ifdef GI_COMPACT_HISTORY
        ivec2 trackSize = textureSize(giFarSampler, 0) / ivec2(2, 3);
        ivec2 trackOffset = ivec2(trackSize.x, (frameCounter & 1) * trackSize.y);
        #elif defined GI_REUSE
        ivec2 trackSize = textureSize(giFarSampler, 0) / ivec2(4, 3);
        ivec2 trackOffset = ivec2(trackSize.x * 3, (frameCounter & 1) * trackSize.y);
        #else
        ivec2 trackSize = textureSize(giFarSampler, 0) / ivec2(2, 2);
        ivec2 trackOffset = ivec2(trackSize.x, (frameCounter & 1) * trackSize.y);
        #endif
        ivec2 centerPixel = clamp(ivec2(texCoord * giSize), ivec2(0), trackSize - 1);
        vec4 track = texelFetch(giFarSampler, centerPixel + trackOffset, 0);
        const vec3 lum = vec3(0.2126, 0.7152, 0.0722);
        float centerLum = dot(gi.rgb, lum);
        float variance = max(track.b - centerLum * centerLum, 0.0);
        float sigma = sqrt(variance) + max(0.03, centerLum * 0.15);
        float change = clamp(track.a - 1.0, 0.0, 1.0);
        #endif
        int taps = foliage ? 24 : 12;

        for (int i = 0; i < taps; i++) {
            float angle = rotation + float(i) * 2.39996323;
            vec3 tapView = viewPos + (tangent * cos(angle) + bitangent * sin(angle)) * (sqrt((float(i) + 0.5) / float(taps)) * radius);
            vec2 tapCoord = (floor((tapView.xy / (-tapView.z * viewScale) * 0.5 + 0.5 + giJitterUV(frameCounter) + texCoord - coord) * giSize) + 0.5) / giSize;
            #ifdef GI_ASVGF
            if (any(lessThan(tapCoord, vec2(0.0))) || any(greaterThanEqual(tapCoord, vec2(1.0)))) continue;
            #endif
            vec4 tapSurface = texture2D(colortex15, tapCoord);

            if (abs(tapSurface.g) < 0.5 || giStoredFace(tapSurface) != face || any(isnan(tapSurface)) || any(isinf(tapSurface))) continue;

            vec3 tapPos = vec3(((giDepthCoord(tapCoord) - giJitterUV(frameCounter)) * 2.0 - 1.0) * viewScale * abs(tapSurface.r), -abs(tapSurface.r));
            float offset = foliage ? distance(tapPos, viewPos) / (0.75 + abs(tapSurface.r) * 0.025) : abs(dot(tapPos - viewPos, normal)) / (0.005 + abs(tapSurface.r) * 0.002);
            float weight = clamp(1.0 - offset, 0.0, 1.0) * blur * min(abs(tapSurface.g) / max(abs(surface.g), 1.0), 1.0);

            if (weight <= 0.0) continue;

            vec4 tapGi = texture2D(colortex14, tapCoord);
            if (any(isnan(tapGi)) || any(isinf(tapGi))) continue;

            #ifdef GI_ASVGF
            ivec2 tapPixel = ivec2(tapCoord * giSize);
            if (any(greaterThanEqual(tapPixel, trackSize))) continue;
            if (track.a >= 0.0 && abs(surface.g) > 4.0 && !foliage) {
                vec4 tapTrack = texelFetch(giFarSampler, tapPixel + trackOffset, 0);
                if (tapTrack.a >= 0.0) weight *= exp(-abs(dot(tapGi.rgb, lum) - centerLum) / (3.0 * sigma));
            }
            // Avoid a second age penalty that isolates freshly reset receivers.
            if (change > 0.15) weight = mix(weight, max(weight, clamp(1.0 - offset, 0.0, 1.0) * blur * 0.5), change);
            #endif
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
