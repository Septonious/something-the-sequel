uniform float framemod8;
#include "/lib/antialiasing/jitterPattern.glsl"

vec2 TAAJitter(vec2 coord, float w) {
    vec2 offset = jitterOffsets8[int(framemod8)] * (w / vec2(viewWidth, viewHeight));
    return coord + offset;
}
