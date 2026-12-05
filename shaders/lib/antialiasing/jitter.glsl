#include "/lib/antialiasing/jitterPattern.glsl"

vec2 TAAJitter(vec2 coord, float w) {
    vec2 offset = jitterOffsets8[0] * (w / vec2(viewWidth, viewHeight));

    return coord + offset;
}
