#ifndef SOLAS_END_SKY
#define SOLAS_END_SKY
// Shared sky evaluation for the End background and water reflections.
#ifdef END_NEBULA
#include "/lib/atmosphere/overworldNebula.glsl"
#endif
#ifdef END_STARS
#include "/lib/atmosphere/stars.glsl"
#endif
vec3 getEndSky(vec3 worldDirection, float footprintOverride) {
    vec3 direction = normalize(worldDirection);
    vec3 color = endAmbientColSqrt * 0.175;
    #ifdef END_NEBULA
    drawOverworldNebula(color, direction, direction.y, 0.5, 1.0);
    #endif
    #ifdef END_STARS
    drawStars(color, direction, vec3(0.0), direction.y, 0.0, 1.0, 0.0, 0.0, 0.5, footprintOverride);
    #endif
    return max(color, vec3(0.0));
}
#endif
