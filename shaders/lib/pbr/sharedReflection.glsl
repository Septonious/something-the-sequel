// Half-rate radiance tracing for rough planar surfaces. The final BRDF,
// material normal, Fresnel and fog are still evaluated at full resolution.
// colortex9 is dead after opaque resolve and reused here until transient PT.
#ifndef SOLAS_REFLECTION_PREPASS
uniform sampler2D colortex9;
#endif
bool pbrSharedEligible(vec4 material) {
    float smoothness = pbrSmoothness(material);
    return smoothness > 0.10 && smoothness <= 0.65 && pbrPuddle(material) == 0.0 &&
        pbrGeometryNormal(material) != vec3(0.0);
}
#ifndef SOLAS_REFLECTION_PREPASS
bool pbrSharedResolve(ivec2 pixel, vec4 material, vec3 viewPos, vec3 normal, vec3 geometryNormal, out vec3 result) {
    // The scaled viewport writes the lower-left floor(size / 2) rectangle.
    // Never read its unwritten odd-resolution border or previous-frame data.
    ivec2 full = textureSize(depthtex0, 0), reduced = full / 2;
    vec2 sampleCoord = vec2(pixel) * 0.5;
    ivec2 base = ivec2(floor(sampleCoord));
    vec2 blend = fract(sampleCoord);
    vec3 sum = vec3(0.0); float total = 0.0;
    vec3 face = pbrGeometryNormal(material);
    for (int i = 0; i < 4; ++i) {
        ivec2 off = ivec2(i & 1, i >> 1), tile = base + off;
        vec2 w = mix(1.0 - blend, blend, vec2(off));
        float k = w.x * w.y;
        if (k <= 0.0 || any(greaterThanEqual(tile, reduced))) continue;
        vec4 light = texelFetch(colortex9, tile, 0);
        if (light.a < 0.5 || any(isnan(light)) || any(isinf(light))) continue;
        ivec2 p = tile * 2;
        vec4 m = texelFetch(colortex7, p, 0);
        if (pbrGeometryNormal(m) != face || abs(pbrSmoothness(m) - pbrSmoothness(material)) > 0.04 ||
            abs(pbrSky(m) - pbrSky(material)) > 0.033 || dot(pbrDecodeNormal(m), normal) < 0.995) continue;
        float depth = texelFetch(depthtex0, p, 0).r;
        vec3 delta = ToView(vec3((vec2(p) + 0.5) / vec2(full) - pbrJitterUV(), depth)) - viewPos;
        // Both normal-plane separation and absolute world separation matter:
        // avoid crossing nearby parallel geometry or large distant footprints.
        if (abs(dot(delta, geometryNormal)) > max(0.005, -viewPos.z * 0.0005) || dot(delta, delta) > 0.25 * 0.25) continue;
        sum += light.rgb * k; total += k;
    }
    if (total < 0.5) {
        result = vec3(0.0); // full-resolution fallback starts with no cached contribution
        return false;
    }
    result = sum / total;
    return true;
}
#endif
