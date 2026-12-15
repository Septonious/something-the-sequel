// Deferred7 is the only opaque direct-light evaluation. GI gather/filter and
// the far tint diffusion run earlier and consume only marker/emission metadata.
vec3 opaqueViewPosition(vec2 uv, float depth) {
    #ifdef TAA
    uv -= jitterOffsets8[0] * 0.5 / vec2(textureSize(depthtex0, 0));
    #endif
    return ToView(vec3(uv, depth));
}
#ifdef GI
vec3 opaqueHeadBounce(vec3 viewPos, vec3 worldPos, vec3 shading, SurfaceLightingResult result) {
    vec3 cachePos = worldToVoxel(worldPos) + mat3(gbufferModelViewInverse) * shading * 0.5 - 0.5;
    vec3 blend = fract(cachePos);
    vec4 gi = vec4(0.0);
    float total = 0.0;

    for (int i = 0; i < 8; i++) {
        ivec3 corner = ivec3(i & 1,(i >> 1) & 1, i >> 2);
        ivec3 cell = ivec3(floor(cachePos)) + corner;

        if (any(lessThan(cell, ivec3(0))) || any(greaterThanEqual(cell, ivec3(voxelVolumeSize)))) continue;
        vec4 cached = texelFetch(giCacheSampler, giCacheAddressAt(cell, frameCounter), 0);

        if (cached.a < 0.0) continue;
        vec3 side = mix(1.0 - blend, blend, vec3(corner));
        float w = side.x * side.y * side.z;
        gi += cached * w;
        total += w;
    }

    if (total <= 0.01) return vec3(0.0);
    gi /= total;

    return result.receptor * result.receptor * giVolumeFade(worldPos, cameraPosition) *
        ((1.0 - result.surface.y) * giAmbientDelta(gi, result.surface.x, 1.0, viewPos) + result.surface.y * gi.rgb * GI_STRENGTH);
}
#endif

vec3 resolveOpaqueSurface(vec3 albedo, vec2 uv, float depth, vec3 viewPos, vec3 worldPos, OpaqueMaterial m, vec4 metadata,
    out vec4 surface, out vec4 receptor, out vec3 direct, out vec3 ambient) {
    vec3 shadow = vec3(0.0);
    int kind = m.flags & 3;
    bool special = (m.flags & MATERIAL_LEAF_OR_HEAD) != 0;
    bool foliage = (m.flags & MATERIAL_FOLIAGE) != 0;
    float f0 = (m.flags & MATERIAL_F0) != 0 ? m.f0 : 0.0;
    SurfaceLightingResult result = evaluateSurfaceLighting(albedo, vec3(uv, depth), viewPos, worldPos, m.shadingNormal, m.geometryNormal, shadow,
        m.lightmap, clamp(dot(m.shadingNormal, upVec), -1.0, 1.0), clamp(dot(m.shadingNormal, lightVec), 0.0, 1.0),
        clamp(dot(m.shadingNormal, eastVec), -1.0, 1.0), m.subsurface, m.emission, m.smoothness, m.metalness, f0, m.vertexAlpha, m.vanillaAo, kind);
    vec3 radiance = result.radiance;
    direct = max(result.direct, vec3(0.0)) * float(!(kind == MATERIAL_TERRAIN && special));
    ambient = max(result.occludable, vec3(0.0)) * (foliage ? 0.65 : 1.0);
    #ifdef GI
    if (kind == MATERIAL_BLOCK && special) radiance = max(radiance + opaqueHeadBounce(viewPos, worldPos, m.shadingNormal, result), vec3(0.0));

    // Match the existing UNORM consumer precision while using the result immediately.
    surface = vec4(metadata.r, floor(clamp(result.surface, 0.0, 1.0) * 65535.0 + 0.5) / 65535.0, metadata.a);
    receptor = floor(clamp(vec4(result.receptor, result.farIntensity), 0.0, 1.0) * 255.0 + 0.5) / 255.0;
    #else
    surface = vec4(0.0);
    receptor = vec4(0.0);
    #endif
    return radiance;
}
