#ifndef SOLAS_GI_FAR_KERNEL
#define SOLAS_GI_FAR_KERNEL
// Explicit bilinear lookup; independent of sampler filtering state.
vec3 giFarField(sampler2D field, vec2 uv) {
    ivec2 size = textureSize(field, 0);
    vec2 p = uv * vec2(size) - 0.5;
    ivec2 base = ivec2(floor(p));
    vec2 f = fract(p);
    vec3 sum = vec3(0.0);

    for (int i = 0; i < 4; ++i) {
        ivec2 o = ivec2(i & 1, i >> 1);
        vec2 w = mix(1.0 - f, f, vec2(o));
        sum += texelFetch(field, clamp(base + o, ivec2(0), size - 1), 0).rgb * w.x * w.y;
    }

    return sum;
}

vec2 giFarRadius(float depth, float projectionY, vec2 size) {
    // BSL's depth-scaled normalized footprint, enlarged to compensate for
    // quarter-resolution storage and a full vanilla lightmap radius.
    return max(vec2(size.y / size.x, 1.0) * (2.5 * abs(projectionY) / (1.37 * clamp(depth, 2.0, 128.0))), 1.5 / size);
}

float giFarDepthWeight(float a, float b) {
    // Do not cut diffusion at an intermediate sky tile. Soft rejection for
    // unrelated finite depth layers; final receivers are vanilla-light gated.
    float d = clamp(abs(a - b) / 8.0, 0.0, 1.0);
    return mix(1.0, 0.15, d * d);
}
#endif
