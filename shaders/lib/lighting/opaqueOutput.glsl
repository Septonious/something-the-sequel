#include "/lib/lighting/opaqueMaterial.glsl"
#ifdef GI
#include "/lib/vx/giEmission.glsl"
#ifdef GBUFFERS_ENTITIES
#include "/lib/vx/giMovingEmission.glsl"
#endif
#endif
// Write all staging attachments. Every opaque depth writer must overwrite the tag.
void writeOpaqueMaterial(vec4 albedo, vec3 shading, vec3 geometry, vec2 lightmap,
    float vertexAlpha, float vanillaAo, float emission, float smoothness, float metalness, float f0,
    float subsurface, int flags, float marker, float packedEmission, float puddle, vec4 reflectionData) {
    gl_FragData[0] = albedo;
    gl_FragData[1] = materialNormals(shading, geometry);
    gl_FragData[2] = vec4(emission, 1.0 - length(shading), subsurface, 1.0);
    gl_FragData[3] = vec4(marker, materialSmoothness(smoothness, puddle), materialFlags(flags, metalness, f0), packedEmission);
    #ifdef END
    lightmap.y = 1.0;
    #endif
    gl_FragData[4] = vec4(lightmap, vertexAlpha, vanillaAo);
    #ifndef OPAQUE_TERRAIN_OUTPUT
    #ifdef GENERATED_MATERIAL_DATA
    gl_FragData[5] = reflectionData;
    gl_FragData[6] = vec4(0.0);
    #else
    gl_FragData[5] = vec4(0.0);
    #endif
    #endif
}
#ifdef GI
vec3 opaqueEmission(vec3 albedo, float emission) {
    return pow(max(albedo, vec3(0.0)), vec3(2.2)) * clamp(emission, 0.0, 1.0) * EMISSION_STRENGTH;
}
#endif
