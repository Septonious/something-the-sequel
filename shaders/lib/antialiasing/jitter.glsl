#ifdef GI
uniform int frameCounter;
#else
uniform float framemod8;
#endif
#include "/lib/antialiasing/jitterPattern.glsl"

vec2 TAAJitter(vec2 coord, float w) {
    #ifdef GI
    int jitterFrame = frameCounter & 7;
    #else
    int jitterFrame = int(framemod8);
    #endif
    vec2 offset = jitterOffsets8[jitterFrame] * (w / vec2(viewWidth, viewHeight));
    return coord + offset;
}
