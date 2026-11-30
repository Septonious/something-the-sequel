#include "/lib/common.glsl"

layout(local_size_x = 8, local_size_y = 8) in;

#if GI_RESOLUTION == 1
const vec2 workGroupsRender = vec2(0.334, 0.334);
#elif GI_RESOLUTION == 2
const vec2 workGroupsRender = vec2(0.167, 0.167);
#else
const vec2 workGroupsRender = vec2(0.084, 0.084);
#endif

#if defined GI && defined GI_ASVGF
uniform int frameCounter;
uniform sampler2D colortex14;
uniform mat4 gbufferModelView;
uniform mat4 gbufferProjectionInverse;
#include "/lib/vx/giGradient.glsl"

vec4 giGradientInput(ivec2 tile, ivec2 size) {
#if GI_GRAD_PASS == 0
    return imageLoad(gi_gradient_img, giGradAddress(tile, frameCounter & 1, 4));
#else
    return imageLoad(gi_gradient_img, giGradFilterAddress(tile, size, 0));
#endif
}

void main() {
    ivec2 tile = ivec2(gl_GlobalInvocationID.xy), size = textureSize(colortex14, 0);
    if (!giGradTileValid(tile, size)) return;
    ivec2 outputPos = giGradFilterAddress(tile, size, GI_GRAD_PASS);
    if (any(greaterThanEqual(outputPos, imageSize(gi_gradient_img)))) return;
    vec4 center = imageLoad(gi_gradient_img, giGradAddress(tile, frameCounter & 1, 3));
    vec4 result = vec4(0.0);
    if (center.w > 0.0 && center.w <= 6.0) {
        vec3 normal = giGradFaceNormal(int(center.w) - 1);
        float depth = abs((gbufferModelView * vec4(center.xyz, 1.0)).z);
        float pixelSize = max(depth * gbufferProjectionInverse[1].y * 2.0 / float(size.y), 0.001);
        int stride = 1 << GI_GRAD_PASS;
        float reach = max(pixelSize * float(stride) * 6.0, 0.06);
        float sum = 0.0;
        float invReach = 1.0 / (reach * reach);
        float invPlane = 1.0 / max(pixelSize * 0.5, 0.025);
        for (int j = 0; j < 9; j++) {
            ivec2 o = ivec2(j % 3, j / 3) - 1;
            ivec2 tap = tile + o * stride;
            if (!giGradTileValid(tap, size)) continue;
            vec4 pos = imageLoad(gi_gradient_img, giGradAddress(tap, frameCounter & 1, 3));
            if (pos.w != center.w) continue;
            vec3 d = pos.xyz - center.xyz;
            float planeWeight = clamp(1.0 - abs(dot(d, normal)) * invPlane, 0.0, 1.0);
            if (planeWeight <= 0.0) continue;

            vec4 grad = giGradientInput(tap, size);
            if (!(grad.w > 0.0) || any(isnan(grad)) || any(isinf(grad))) continue;

            float w = float((2 - abs(o.x)) * (2 - abs(o.y))) * exp(-dot(d, d) * invReach) * planeWeight;
            result += grad * w;
            sum += w;
        }
        if (sum > 0.0) result /= sum;
    }
    imageStore(gi_gradient_img, outputPos, result);
}
#else
void main() {}
#endif
