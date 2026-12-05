// Specialized forward passes share the same lighting evaluation as deferred opaques.
#include "/lib/lighting/surfaceLighting.glsl"

// Forward-only compatibility outputs; opaque deferred shading uses the result directly.
vec3 directLighting = vec3(0.0), occludableLighting = vec3(0.0);
#ifdef GI
vec3 giEmission = vec3(0.0), giReceptor = vec3(0.0);
vec2 giSurface = vec2(0.0);
float giFarBlockIntensity = 0.0;
#endif

void gbuffersLighting(inout vec4 albedo, vec3 screenPos, vec3 viewPos, vec3 worldPos,
                      vec3 newNormal, inout vec3 shadow, vec2 lightmap,
                      float NoU, float NoL, float NoE, float subsurface, float emission,
                      float smoothness, float metalness, float f0) {
    #if defined GI_PARTICLE_PASS
    float vanillaAo = 1.0;
    #elif defined GBUFFERS_TERRAIN && AO_TYPE == 0 && defined VX_SUPPORT && !defined GI
    float vanillaAo = pow2(getAoLattice(worldPos));
    #else
    float vanillaAo = color.a * color.a;
    #endif
    #if defined GBUFFERS_TERRAIN
    const int kind = 1;
    #elif defined GBUFFERS_ENTITIES
    const int kind = 2;
    #elif defined GBUFFERS_BLOCK
    const int kind = 3;
    #else
    const int kind = 0;
    #endif
    SurfaceLightingResult result = evaluateSurfaceLighting(albedo.rgb, screenPos, viewPos, worldPos,
        newNormal, normal, shadow, lightmap, NoU, NoL, NoE, subsurface, emission,
        smoothness, metalness, f0, color.a, vanillaAo, kind);
    directLighting = result.direct;
    occludableLighting = result.occludable;
    #ifdef GI
    giEmission = result.emission;
    giReceptor = result.receptor;
    giSurface = result.surface;
    giFarBlockIntensity = result.farIntensity;
    #endif
    albedo.rgb = pow(result.radiance, vec3(1.0 / 2.2));
}
