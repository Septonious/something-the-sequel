// The irradiance cache stores one value per open voxel. On a continuous flat
// surface its tangential lattice can be interpolated without crossing a wall.
bool giReflectionCacheValid(vec4 v) {
    return v.a >= 0.0 && !any(isnan(v)) && !any(isinf(v));
}

bool giReflectionCacheSolid(uint word) {
    return word != 0u && !giVoxelNonFull(word) && !giVoxelSeeThrough(word) && !giVoxelLeaves(word) && !giVoxelPlant(word);
}

vec4 giReflectionCache(ivec3 cell, ivec3 face, vec3 hit, uint word) {
    ivec3 center = cell + face;
    vec4 own = giCacheFetch(center);

    if (!giReflectionCacheSolid(word) || abs(face.x) + abs(face.y) + abs(face.z) != 1) return own;

    if (!isInsideVoxelVolume(vec3(center)) || texelFetch(voxelGiSampler, center, 0).r != 0u) return own;
    ivec3 u = face.x != 0 ? ivec3(0, 1, 0) : ivec3(1, 0, 0);
    ivec3 v = face.z != 0 ? ivec3(0, 1, 0) : ivec3(0, 0, 1);
    vec2 delta = vec2(dot(hit - vec3(cell) - 0.5, vec3(u)), dot(hit - vec3(cell) - 0.5, vec3(v)));
    vec2 f = clamp(abs(delta), 0.0, 0.5);
    u *= delta.x < 0.0 ? -1 : 1;
    v *= delta.y < 0.0 ? -1 : 1;
    vec4 total = vec4(0.0);
    float weight = 0.0;
    bvec2 axial = bvec2(false);

    for (int i = 0; i < 4; ++i) {
        ivec2 o = ivec2(i & 1, i >> 1);
        vec2 w = mix(1.0 - f, f, vec2(o));
        float k = w.x * w.y;

        if (k <= 0.0) continue;
        vec4 value = own;

        if (i != 0) {
            ivec3 p = center + u * o.x + v * o.y;
            ivec3 support = p - face;

            // Do not interpolate across an unsupported edge, a different
            // depth layer, or a cell occupied by transparent/solid geometry.
            bool connected = (i != 3 || all(axial)) && isInsideVoxelVolume(vec3(p)) && isInsideVoxelVolume(vec3(support)) &&
                texelFetch(voxelGiSampler, p, 0).r == 0u && giReflectionCacheSolid(texelFetch(voxelGiSampler, support, 0).r);
            if (i == 1) axial.x = connected;

            if (i == 2) axial.y = connected;

            if (connected) value = giCacheFetch(p);
        }

        if (!giReflectionCacheValid(value)) continue;
        total += value * k;
        weight += k;
    }

    if (weight <= 0.0) return own;

    // Normalize only initialized samples. Fade the estimate when coverage is
    // very small; this avoids a jump at the edge of an uninitialized region.
    return total / weight * smoothstep(0.0, 0.125, weight);
}
