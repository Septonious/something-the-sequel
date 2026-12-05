// Incoming radiance from the same world-space PTGI cache used by GI rays.
vec3 giParticleBlockLight(vec3 worldPos, vec2 uvScreen, float viewDepth, vec3 vanilla) {
    vec3 voxel = worldToVoxel(worldPos);
    vec3 farLight = vanilla * GI_FALLBACK_STRENGTH;
    #ifdef GI_FAR_COLOR_BLUR
    if (giVolumeWeight(voxel) < 1.0) farLight = giFarTint(farLight, uvScreen, viewDepth);
    #endif
    if (!isInsideVoxelVolume(voxel)) {
        return farLight;
    }

    vec3 base = floor(voxel - 0.5), blend = fract(voxel - 0.5);
    vec3 sum = vec3(0.0);
    float weight = 0.0;

    for (int i = 0; i < 8; i++) {
        ivec3 off = ivec3(i & 1,(i >> 1) & 1,(i >> 2) & 1);
        ivec3 pos = ivec3(base) + off;

        if (any(lessThan(pos, ivec3(0))) || any(greaterThanEqual(pos, ivec3(voxelVolumeSize)))) continue;
        vec4 c = texelFetch(giCacheSampler, giCacheAddressAt(pos, frameCounter), 0);

        if (c.a < 0.0 || any(isnan(c)) || any(isinf(c))) continue;
        vec3 w = mix(1.0 - blend, blend, vec3(off));
        float k = w.x * w.y * w.z;
        sum += clamp(c.rgb, vec3(0.0), vec3(32.0)) * k;
        weight += k;
    }

    float coverage = smoothstep(0.15, 0.8, weight);
    vec3 light = sum / max(weight, 0.001) * GI_STRENGTH;

    if (coverage < 1.0) {
        vec3 uv = clamp(voxel, vec3(0.5), voxelVolumeSize - 0.5) / voxelVolumeSize;
        vec3 flood = (frameCounter & 1) == 0 ? texture3D(floodfillSamplerCopy, uv).rgb : texture3D(floodfillSampler, uv).rgb;
        vec3 fallback = any(isnan(flood)) || any(isinf(flood)) ? vanilla : pow(max(flood, vec3(0.0)), vec3(1.0 / FLOODFILL_RADIUS)) * FLOODFILL_BRIGHTNESS * 0.55 * (GI_STRENGTH / 2.0);
        light = mix(fallback, light, coverage);
    }

    return mix(farLight, light, giVolumeWeight(voxel));
}
