// Monotonic, partially corrected cubic reconstruction. The caller validates
// geometry before using it. Bounds prevent new HDR extrema and negative light.
vec4 giBoundedHistoryReconstruct(vec4 a, vec4 b, vec4 c, vec4 d, float t, vec4 low, vec4 high) {
    vec4 linear = mix(b, c, t);
    vec4 correction = 0.5 * t * (1.0 - t) * mix(2.0 * b - a - c, 2.0 * c - b - d, t);
    return clamp(linear + 0.8 * correction, low, high);
}
