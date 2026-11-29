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

layout(rgba32f) uniform image2D gi_far_img;

uniform mat4 gbufferProjectionInverse;

#include "/lib/util/ToView.glsl"
#include "/lib/vx/giNormal.glsl"

const int giShowTaps = 32;
#endif

void main() {
    #if defined GI && defined GI_REUSE
    ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
    ivec2 giPixels = textureSize(colortex14, 0);
    ivec2 shownSize = imageSize(gi_far_img) / ivec2(4, 3);

    if (any(greaterThanEqual(pixel, min(giPixels, shownSize)))) return;

    ivec2 stateRow = ivec2(shownSize.x * 2, (frameCounter & 1) * shownSize.y);
    ivec2 scratch = ivec2(shownSize.x, (1 - (frameCounter & 1)) * shownSize.y);
    vec4 surface = texelFetch(colortex15, pixel, 0);
    float warm = imageLoad(gi_far_img, pixel + stateRow).a;
    float age = abs(surface.g);
    float accumulationLength = clamp(0.75 / max(frameTime, 0.001), 31.0, 250.0) * (GI_ACCUMULATION / 0.75);
    float widePixels = warm < -1.5 ? 6.0 : (warm < -0.5 ? min(96.0 / sqrt(clamp(age, 4.0, max(accumulationLength * 0.5, 4.0))), 48.0) : 0.0);

    #if GI_SHOW_PASS == 0
    vec4 shown = texelFetch(colortex14, pixel, 0);
    #else
    vec4 shown = imageLoad(gi_far_img, pixel + scratch);
    #endif

    if (widePixels > 0.0) {
        vec2 giSize = vec2(giPixels);
        vec2 texCoord = (vec2(pixel) + 0.5) / giSize;
        vec2 viewSize = vec2(textureSize(depthtex0, 0));
        vec2 coord = (floor(texCoord * viewSize - 0.5) + 0.5) / viewSize;
        float z0 = texture2D(depthtex0, coord).r;

        if (z0 > 0.56 && z0 < 1.0) {
            vec3 viewPos = ToView(vec3(coord, z0));
            vec3 normal = giViewNormal(coord, viewPos);
            vec2 viewScale = vec2(gbufferProjectionInverse[0].x, gbufferProjectionInverse[1].y);
            int face = giStoredFace(surface);
            bool foliage = texture2D(colortex11, coord).r > 0.5;
            vec4 wideGi = shown * min(age, 64.0);
            float wideSum = min(age, 64.0);

            #if GI_SHOW_PASS == 0
            float pixelSize = -viewPos.z * viewScale.y * 2.0 / giSize.y;
            float rotation = fract(texelFetch(noisetex, pixel & 511, 0).b + 1.61803398875 * mod(float(frameCounter), 3600.0)) * 6.28318530718;
            vec3 viewDirection = normalize(viewPos);
            vec3 tangent = normalize(cross(normal, viewDirection + vec3(0.0, 0.001, 0.0)));
            vec3 bitangent = cross(normal, tangent) / max(abs(dot(normal, viewDirection)), 0.15);

            for (int i = 0; i < giShowTaps; i++) {
                float angle = rotation + float(i) * 2.39996323;
                vec3 tapView = viewPos + (tangent * cos(angle) + bitangent * sin(angle)) * (sqrt((float(i) + 0.5) / float(giShowTaps)) * widePixels * pixelSize);

                if (tapView.z > -0.05) continue;

                ivec2 tap = ivec2(floor((tapView.xy / (-tapView.z * viewScale) * 0.5 + 0.5 + texCoord - coord) * giSize));
                float tapShare = 1.0;
            #else
            for (int i = 0; i < 25; i++) {
                ivec2 tapOffset = ivec2(i % 5, i / 5) - 2;
                ivec2 tap = pixel + tapOffset;
                float tapShare = (3.0 - float(abs(tapOffset.x))) * (3.0 - float(abs(tapOffset.y)));

                if (tapOffset == ivec2(0)) continue;
            #endif

                if (any(lessThan(tap, ivec2(0))) || any(greaterThanEqual(tap, giPixels))) continue;

                vec4 tapSurface = texelFetch(colortex15, tap, 0);

                #if GI_SHOW_PASS == 0
                vec4 tapGi = texelFetch(colortex14, tap, 0);
                #else
                vec4 tapGi = imageLoad(gi_far_img, tap + scratch);
                #endif

                if (giStoredFace(tapSurface) != face || any(isnan(tapSurface)) || any(isinf(tapSurface)) || any(isnan(tapGi)) || any(isinf(tapGi))) continue;

                vec2 tapCoord = (vec2(tap) + 0.5) / giSize;
                vec3 tapPos = vec3(((tapCoord - texCoord + coord) * 2.0 - 1.0) * viewScale * abs(tapSurface.r), -abs(tapSurface.r));
                float offset = foliage ? distance(tapPos, viewPos) / (0.5 + abs(tapSurface.r) * 0.02) : abs(dot(tapPos - viewPos, normal)) / (0.005 + abs(tapSurface.r) * 0.002);
                float weight = clamp(1.0 - offset, 0.0, 1.0) * min(abs(tapSurface.g), 64.0) * tapShare;

                wideGi += tapGi * weight;
                wideSum += weight;
            }

            #if GI_SHOW_PASS == 1
            wideGi += shown * min(age, 64.0) * 9.0;
            wideSum += min(age, 64.0) * 9.0;
            #endif

            shown = wideGi / wideSum;
        }
    }

    #if GI_SHOW_PASS == 0
    imageStore(gi_far_img, pixel + scratch, shown);
    #else
    imageStore(gi_far_img, pixel + shownSize * ivec2(3, 2), shown);
    #endif
    #endif
}
