#include "/lib/common.glsl"
#include "/lib/post/bloomAtlas.glsl"

uniform float viewWidth, viewHeight;

#ifdef FSH

uniform sampler2D colortex0;

void main() {
    ivec2 pixel = ivec2(gl_FragCoord.xy);
    int tile = bloomTileAt(pixel, ivec2(viewWidth, viewHeight));
    if (tile < 0 || (tile & 1) == 0) discard;

    // The flip target already holds even levels. Complete the atlas with the
    // odd levels from the other side without touching unwritten padding.
    /* DRAWBUFFERS:0 */
    gl_FragData[0] = vec4(texelFetch(colortex0, pixel, 0).rgb, 1.0);
}

#endif

#ifdef VSH

void main() {
    vec2 size = vec2(viewWidth, viewHeight);
    ivec4 bounds = bloomTileBounds(1, ivec2(size));
    vec2 position = mix(vec2(bounds.xy), size, gl_Vertex.xy) / size;
    gl_Position = vec4(position * 2.0 - 1.0, 0.0, 1.0);
}

#endif
