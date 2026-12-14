#include "/lib/common.glsl"
#include "/lib/post/bloomAtlas.glsl"

uniform float viewWidth, viewHeight;

#ifdef FSH

in vec2 texCoord;

#if BLOOM_TILE_INDEX == 0
uniform sampler2D colortex1;
#define BLOOM_SOURCE colortex1
#else
uniform sampler2D colortex0;
#define BLOOM_SOURCE colortex0
#endif

vec3 sampleBloomSource(vec2 pixel, vec4 bounds, vec2 inverseSize) {
    // Clamp each footprint to the source tile's texel centers. Do not crop a
    // three-texel strip from every level or sample its neighboring atlas tile.
    return texture2DLod(BLOOM_SOURCE, clamp(pixel, bounds.xy, bounds.zw) * inverseSize, 0.0).rgb;
}

void main() {
    ivec2 size = ivec2(viewWidth, viewHeight);
    vec2 inverseSize = 1.0 / vec2(size);
    #if BLOOM_TILE_INDEX == 0
    ivec4 source = ivec4(0, 0, size);
    #else
    ivec4 source = bloomTileBounds(BLOOM_TILE_INDEX - 1, size);
    #endif

    vec2 center = vec2(source.xy) + texCoord * vec2(source.zw - source.xy);
    vec4 bounds = bloomSampleBounds(source, size);
    vec3 bloom = sampleBloomSource(center, bounds, inverseSize) * 0.125;
    bloom += sampleBloomSource(center + vec2( 1.0,  1.0), bounds, inverseSize) * 0.125;
    bloom += sampleBloomSource(center + vec2(-1.0,  1.0), bounds, inverseSize) * 0.125;
    bloom += sampleBloomSource(center + vec2( 1.0, -1.0), bounds, inverseSize) * 0.125;
    bloom += sampleBloomSource(center + vec2(-1.0, -1.0), bounds, inverseSize) * 0.125;

    #if BLOOM_FILTER_QUALITY == 1
    const float outerWeight = 0.0625;
    #else
    const float outerWeight = 0.09375;
    #endif
    bloom += sampleBloomSource(center + vec2( 2.0,  0.0), bounds, inverseSize) * outerWeight;
    bloom += sampleBloomSource(center + vec2(-2.0,  0.0), bounds, inverseSize) * outerWeight;
    bloom += sampleBloomSource(center + vec2( 0.0,  2.0), bounds, inverseSize) * outerWeight;
    bloom += sampleBloomSource(center + vec2( 0.0, -2.0), bounds, inverseSize) * outerWeight;

    #if BLOOM_FILTER_QUALITY == 1
    bloom += sampleBloomSource(center + vec2( 2.0,  2.0), bounds, inverseSize) * 0.03125;
    bloom += sampleBloomSource(center + vec2(-2.0,  2.0), bounds, inverseSize) * 0.03125;
    bloom += sampleBloomSource(center + vec2( 2.0, -2.0), bounds, inverseSize) * 0.03125;
    bloom += sampleBloomSource(center + vec2(-2.0, -2.0), bounds, inverseSize) * 0.03125;
    #endif

    /* DRAWBUFFERS:0 */
    gl_FragData[0] = vec4(bloom, 1.0);
}

#endif

#ifdef VSH

out vec2 texCoord;

void main() {
    texCoord = gl_MultiTexCoord0.xy;
    vec2 size = vec2(viewWidth, viewHeight);
    ivec4 bounds = bloomTileBounds(BLOOM_TILE_INDEX, ivec2(size));
    vec2 position = mix(vec2(bounds.xy), vec2(bounds.zw), gl_Vertex.xy) / size;
    gl_Position = vec4(position * 2.0 - 1.0, 0.0, 1.0);
}

#endif
