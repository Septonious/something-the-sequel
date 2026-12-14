#include "/lib/common.glsl"

#define COMPOSITE12

#ifdef FSH

uniform sampler2D colortex0;

#include "/lib/post/bloomAtlas.glsl"
#include "/lib/post/bloomBlur.glsl"

void main() {
    ivec2 pixel = ivec2(gl_FragCoord.xy);
    ivec2 size = textureSize(colortex0, 0);
    int tile = bloomTileAt(pixel, size);
    if (tile < 0) discard;

    vec3 bloom = blurBloomTile(pixel, bloomTileBounds(tile, size), vec2(1.0, 0.0));
    /* DRAWBUFFERS:0 */
    gl_FragData[0] = vec4(bloom, 1.0);
}

#endif

#ifdef VSH

void main() {
    gl_Position = vec4(gl_Vertex.xy * 2.0 - 1.0, 0.0, 1.0);
}

#endif
