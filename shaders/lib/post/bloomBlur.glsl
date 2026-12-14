// A normalized separable Gaussian. Pair adjacent weights into linear samples:
// five texture reads reproduce the previous seven/nine-tap interior kernels.
vec3 blurBloomTile(ivec2 pixel, ivec4 bounds, vec2 direction) {
    vec2 size = vec2(textureSize(colortex0, 0));
    vec2 center = vec2(pixel) + 0.5;
    vec4 sampleBounds = bloomSampleBounds(bounds, ivec2(size));
    vec2 lo = sampleBounds.xy;
    vec2 hi = sampleBounds.zw;

    const float innerOffset = 1.3333333333;
    #if BLOOM_FILTER_QUALITY == 1
    const float outerOffset = 3.1111111111;
    #else
    const float outerOffset = 3.0;
    #endif

    vec3 bloom = texelFetch(colortex0, pixel, 0).rgb * 0.2734375;
    bloom += texture2DLod(colortex0, clamp(center + direction * innerOffset, lo, hi) / size, 0.0).rgb * 0.328125;
    bloom += texture2DLod(colortex0, clamp(center - direction * innerOffset, lo, hi) / size, 0.0).rgb * 0.328125;
    bloom += texture2DLod(colortex0, clamp(center + direction * outerOffset, lo, hi) / size, 0.0).rgb * 0.03515625;
    bloom += texture2DLod(colortex0, clamp(center - direction * outerOffset, lo, hi) / size, 0.0).rgb * 0.03515625;
    return bloom;
}
