// The irradiance cache stores one value per open voxel. On a continuous flat
// surface its tangential lattice can be interpolated without crossing a wall.
bool giReflectionCacheValid(vec4 v) {
    return v.a >= 0.0 && !any(isnan(v)) && !any(isinf(v));
}

const ivec2 giReflectionCacheTaps[21] = ivec2[21](
    ivec2(0, 0),
    ivec2(1, 0), ivec2(-1, 0), ivec2(0, 1), ivec2(0, -1),
    ivec2(1, 1), ivec2(-1, 1), ivec2(1, -1), ivec2(-1, -1), ivec2(2, 0), ivec2(-2, 0), ivec2(0, 2), ivec2(0, -2),
    ivec2(2, 1), ivec2(2, -1), ivec2(-2, 1), ivec2(-2, -1), ivec2(1, 2), ivec2(-1, 2), ivec2(1, -2), ivec2(-1, -2)
);

vec4 giReflectionCache(ivec3 cell, ivec3 face, vec3 hit) {
    ivec3 center = cell + face;
    if (abs(face.x) + abs(face.y) + abs(face.z) != 1) return giCacheFetch(center);
    ivec3 u = face.x != 0 ? ivec3(0,1,0) : ivec3(1,0,0);
    ivec3 v = face.z != 0 ? ivec3(0,1,0) : ivec3(0,0,1);
    vec2 delta = vec2(dot(hit-vec3(cell)-0.5, vec3(u)), dot(hit-vec3(cell)-0.5, vec3(v)));
    uint open = 1u << 12u;
    vec4 total = vec4(0.0);
    float weight = 0.0, full = 0.0;
    for (int i=0; i<21; ++i) {
        ivec2 o = giReflectionCacheTaps[i];
        ivec2 s = sign(o), a = abs(o);
        bool alongU = ((open >> uint(o.x-s.x+2 + (o.y+2)*5)) & 1u) != 0u;
        bool alongV = ((open >> uint(o.x+2 + (o.y-s.y+2)*5)) & 1u) != 0u;
        float k = max(1.0 - length(vec2(o)-delta) / 2.12, 0.0);
        full += k;
        // Do not interpolate across an unsupported edge, a different
        // depth layer, or a cell occupied by transparent/solid geometry.
        if (!(a.x > a.y ? alongU : (a.x < a.y ? alongV : alongU && alongV))) continue;
        vec4 value = giCacheFetch(center + u*o.x + v*o.y);
        if (!giReflectionCacheValid(value)) continue;
        open |= 1u << uint(o.x+2 + (o.y+2)*5);
        total += value*k;
        weight += k;
    }
    if (weight <= 0.0) return vec4(0.0, 0.0, 0.0, -1.0);
    // Normalize only initialized samples. Fade the estimate when coverage is
    // very small; this avoids a jump at the edge of an uninitialized region.
    return total / weight * smoothstep(0.0, 0.125, weight / full);
}
