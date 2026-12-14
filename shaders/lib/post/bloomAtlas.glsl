#ifndef BLOOM_ATLAS_GLSL
#define BLOOM_ATLAS_GLSL

// Every pass uses the same integer texel rectangles. Fractional atlas edges
// otherwise disagree between rasterization, blur bounds and reconstruction.
// xy is inclusive; zw is exclusive.
ivec4 bloomTileBounds(int index, ivec2 size) {
    float width = exp2(-float(index));
    float scale = 0.5 * width;
    vec2 offset = vec2(1.0 - width, float(index & 1) * (1.0 - scale));
    ivec2 lo = min(ivec2(vec2(size) * offset), size - 1);
    ivec2 hi = max(ivec2(vec2(size) * (offset + scale)), lo + 1);
    return ivec4(lo, min(hi, size));
}

vec4 bloomSampleBounds(ivec4 bounds, ivec2 size) {
    vec2 lo = vec2(bounds.xy) + 0.5;
    vec2 hi = vec2(bounds.zw) - 0.5;
    // Keep normalized-coordinate rounding from crossing into a neighboring
    // tile. The sub-texel inset is below filtering precision at normal sizes.
    vec2 inset = min((hi - lo) * 0.5, max(vec2(0.001), vec2(size) * 0.0000005));
    return vec4(lo + inset, hi - inset);
}

int bloomTileAt(ivec2 pixel, ivec2 size) {
    for (int index = 0; index < 6; ++index) {
        ivec4 bounds = bloomTileBounds(index, size);
        if (pixel.x < bounds.z) {
            return pixel.x >= bounds.x && pixel.y >= bounds.y && pixel.y < bounds.w ? index : -1;
        }
    }
    return -1;
}

#endif
