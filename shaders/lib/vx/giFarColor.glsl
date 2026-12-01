// Shared by opaque deferred receivers and late particle sprites. No history.
uniform sampler2D colortex3;
vec3 giFarTint(vec3 vanilla, vec2 uv, float depth) {
    if (depth <= 0.0) return vanilla;
    ivec2 size = max(textureSize(colortex3, 0)/8,ivec2(1));
    vec2 p = uv * vec2(size) - 0.5;
    ivec2 base = ivec2(floor(p));
    vec2 f = fract(p);
    vec3 sum = vec3(0.0); float weights = 0.0;
    for (int i = 0; i < 4; ++i) {
        ivec2 off = ivec2(i & 1, i >> 1), q = base + off;
        if (any(lessThan(q, ivec2(0))) || any(greaterThanEqual(q,size))) continue;
        vec4 tap = texelFetch(colortex3,q,0);
        if (tap.a <= 0.0 || abs(tap.a-depth) >= 4.0) continue;
        vec2 k = mix(1.0-f,f,vec2(off));
        float w = k.x*k.y*(1.0-smoothstep(0.5,4.0,abs(tap.a-depth)));
        sum += tap.rgb*w; weights += w;
    }
    // Current-frame colored irradiance, independent of the vanilla Manhattan
    // lightmap. Preserve the offscreen lightmap fallback where no source is seen.
    vec3 light = sum/max(weights,0.00001) * clamp(weights,0.0,1.0);
    light *= GI_STRENGTH * 0.25;
    float peak = maxOf(light);
    float confidence = peak / (peak + max(maxOf(vanilla),0.12));
    return vanilla*(1.0-confidence)+min(light,vec3(32.0));
}
