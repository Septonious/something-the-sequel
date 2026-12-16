#ifndef SOLAS_END_SKY
#define SOLAS_END_SKY

// Shared sky evaluation for the End background and water reflections
#if defined END_NEBULA || defined END_FLASH_SKY
#include "/lib/atmosphere/endNebulaSystem.glsl"
#endif

#ifdef END_STARS
#include "/lib/atmosphere/stars.glsl"
#endif

vec3 getEndSky(vec3 worldDirection, float footprintOverride) {
    vec3 direction = normalize(worldDirection);
    vec3 color = vec3(0.027, 0.023, 0.029);
    vec3 eventStars = vec3(0.0);

    #if defined END_NEBULA || defined END_FLASH_SKY
    renderEndNebula(color, eventStars, direction, footprintOverride * 3.14159265359);
    #endif

    #ifdef END_STARS
    drawStars(color, direction, vec3(0.0), direction.y, 0.0, 1.0, 0.0, 0.0, 0.5, footprintOverride);
    #endif

    color += eventStars;

    return max(color, vec3(0.0));
}
#endif
