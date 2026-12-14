#include "/lib/post/bloomAtlas.glsl"

vec3 sampleBloomTile(vec2 coord, int index, bool cubic) {
    vec2 size = vec2(textureSize(colortex0, 0));
    ivec4 bounds = bloomTileBounds(index, ivec2(size));
    vec4 sampleBounds = bloomSampleBounds(bounds, ivec2(size));
    vec2 lo = sampleBounds.xy;
    vec2 hi = sampleBounds.zw;
    vec2 pixel = vec2(bounds.xy) + coord * vec2(bounds.zw - bounds.xy);

    if (!cubic) return texture2DLod(colortex0, clamp(pixel, lo, hi) / size, 0.0).rgb;

    // A positive cubic B-spline uses four bilinear reads. Its continuous slope
    // removes the large pixel grid of the coarse bloom levels, without HDR
    // ringing or negative lobes around the flash. All footprints stay in tile.
    vec2 p = pixel - 0.5;
    vec2 base = floor(p);
    vec2 f = p - base;
    vec2 f2 = f * f;
    vec2 f3 = f2 * f;
    vec2 inverseF = 1.0 - f;
    vec2 w0 = inverseF * inverseF * inverseF / 6.0;
    vec2 w1 = (4.0 - 6.0 * f2 + 3.0 * f3) / 6.0;
    vec2 w2 = (1.0 + 3.0 * f + 3.0 * f2 - 3.0 * f3) / 6.0;
    vec2 w3 = f3 / 6.0;
    vec2 g0 = w0 + w1;
    vec2 g1 = w2 + w3;
    vec2 a = clamp(base - 0.5 + w1 / g0, lo, hi) / size;
    vec2 b = clamp(base + 1.5 + w3 / g1, lo, hi) / size;

    vec3 lower = mix(texture2DLod(colortex0, a, 0.0).rgb,
                     texture2DLod(colortex0, vec2(b.x, a.y), 0.0).rgb, g1.x);
    vec3 upper = mix(texture2DLod(colortex0, vec2(a.x, b.y), 0.0).rgb,
                     texture2DLod(colortex0, b, 0.0).rgb, g1.x);
    return mix(lower, upper, g1.y);
}

void getBloom(inout vec3 color, vec2 coord) {
    vec3 bloom = vec3(0.0);
    float bloomIntensity = 0.125 * BLOOM_STRENGTH;
    #ifdef END
    bloomIntensity *= 1.50;
    #elif defined NETHER
    bloomIntensity *= 1.25;
    #endif

    #ifdef OVERWORLD
    bloomIntensity *= 1.0 + wetness * eBS + caveFactor;
    #endif

    // Fine levels need only one bilinear lookup; spend cubic reconstruction on
    // the coarse levels where a single texel covers a visible rectangle.
    bloom += sampleBloomTile(coord, 0, false);
    bloom += sampleBloomTile(coord, 1, false);
    bloom += sampleBloomTile(coord, 2, false);
    #if BLOOM_FILTER_QUALITY == 1
    bloom += sampleBloomTile(coord, 3, true);
    #else
    bloom += sampleBloomTile(coord, 3, false);
    #endif
    bloom += sampleBloomTile(coord, 4, true);
    bloom += sampleBloomTile(coord, 5, true);
    bloom *= 1.0 / 6.0;
    color = mix(color, bloom, bloomIntensity);
}
