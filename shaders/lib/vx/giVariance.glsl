// One packed uint per GI pixel per temporal bank. Standard deviation of
// path radiance and squared temporal weight sum (1 / effective sample count).
// Never mix display-filtered radiance into this uncertainty state.
layout(r32ui) uniform uimage2D gi_variance_img;

ivec2 giVarianceBankSize() {
    return imageSize(gi_variance_img) / ivec2(1, 2);
}

ivec2 giVarianceAddress(ivec2 p, int frame) {
    ivec2 size = giVarianceBankSize();
    return clamp(p, ivec2(0), size - 1) + ivec2(0,(frame & 1) * size.y);
}

vec2 giVarianceRead(ivec2 p, int frame) {
    if (frame < 0 || any(lessThan(p, ivec2(0))) || any(greaterThanEqual(p, giVarianceBankSize()))) return vec2(0.0);
    vec2 v = unpackHalf2x16(imageLoad(gi_variance_img, giVarianceAddress(p, frame)).r);

    return (any(isnan(v)) || any(isinf(v)) || v.x < 0.0 || v.y <= 0.0 || v.y > 1.0) ? vec2(0.0) : v;
}

void giVarianceWrite(ivec2 p, int frame, vec2 v) {
    if (any(greaterThanEqual(p, giVarianceBankSize())) || any(lessThan(p, ivec2(0)))) return;

    if (any(isnan(v)) || any(isinf(v))) v = vec2(0.0);
    imageStore(gi_variance_img, giVarianceAddress(p, frame), uvec4(packHalf2x16(clamp(v, vec2(0.0), vec2(60000.0, 1.0))), 0u, 0u, 0u));
}

vec2 giVarianceLimit(vec2 v, float age, float luma) {
    if (v.y <= 0.0) return vec2(max(luma, 0.015), 1.0 / max(min(age, 4.0), 1.0));
    v.y = max(v.y, 1.0 / max(age, 1.0));

    return v;
}

vec2 giVarianceUpdate(vec2 v, float oldLuma, float sampleLuma, float a, float age) {
    if (age < 0.5 || a >= 0.999) return vec2(max(sampleLuma, 0.015), 1.0);
    v = giVarianceLimit(v, age, oldLuma);

    // Track variance faster than the radiance mean to react to visibility changes.
    float t = a > 0.0 ? max(a, 0.035) : 0.0;
    float d = clamp(sampleLuma - oldLuma, -60000.0, 60000.0);
    float var = mix(v.x * v.x, d * d * (1.0 - min(a, 0.95)), t);
    return vec2(sqrt(max(var, 0.0)), clamp((1.0 - a) * (1.0 - a) * v.y + a * a, 1.0 / 512.0, 1.0));
}

float giVarianceNoise(vec2 v, float age, float luma) {
    // Missing/offscreen cache moments are deliberately conservative.
    if (v.y <= 0.0) return pow(max(luma * 0.25, 0.003), 2.0);
    return max(v.x * v.x * max(v.y, 1.0 / max(age, 1.0)), pow(0.002 + 0.025 * luma, 2.0));
}
