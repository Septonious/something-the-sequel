// Bounded multi-bounce world-space reflection using the PTGI voxel hierarchy.
vec3 pbrSkyRadiance(vec3 direction, float sky);
vec3 pbrWorldRay(vec3 worldPos, vec3 geometryNormal, vec3 direction, float sky, float roughness) {
    vec3 origin = worldToVoxel(worldPos + geometryNormal * 0.035);
    if (any(lessThan(origin, vec3(0.0))) || any(greaterThanEqual(origin, voxelVolumeSize))) return pbrSkyRadiance(direction, sky);
    uint startWord = texelFetch(voxelGiSampler, ivec3(floor(origin)), 0).r;
    if (startWord != 0u && !giVoxelNonFull(startWord) && !giVoxelSeeThrough(startWord) && !giVoxelPlant(startWord)) return vec3(0.0);
    vec3 accumulated = vec3(0.0), throughput = vec3(1.0);
    float traveled = length(worldPos);
    for (int bounce = 0; bounce < 3; ++bounce) {
        ivec3 hitCell, hitFace; float hitDistance; uint hitWord;
        if (!voxelReflectionHit(origin, direction, hitCell, hitFace, hitDistance, hitWord))
            return accumulated + throughput * (pbrSkyRadiance(direction, sky) * giPassTint + giPassLight);
        vec3 hitPos = origin + direction * hitDistance;
        traveled += hitDistance;
        vec3 albedo = reflectionHitAlbedo(reflectionAtlas, hitFace, hitPos, hitWord, traveled * 2.0 / max(gbufferProjection[1][1] * viewHeight, 1.0));
        vec3 radiance = giHitRadianceWithAlbedo(hitCell, hitFace, hitPos, hitWord, mat3(gbufferModelViewInverse) * lightVec, 1.0, albedo);
        // Off-screen generated conductor class; no new voxel allocation. Avoid tracing
        // extra rays for ordinary rough materials and for faint secondary lobes.
        if (bounce == 2 || !giVoxelReflective(hitWord) || roughness > 0.55 || !giReflectionTextureValid)
            return max(accumulated + throughput * (radiance + giPassLight), vec3(0.0));
        vec3 n = giHitNormal;
        float lum = clamp(length(pow(max(albedo, vec3(0.0)), vec3(1.0 / 2.2))), 0.0, 1.0);
        vec3 f0 = mix(vec3(0.04), clamp(albedo * 0.86, vec3(0.0), vec3(0.88)), mix(0.72, 0.90, lum));
        vec3 fresnel = mix(f0, vec3(1.0), pow5(clamp(1.0 + dot(n, direction), 0.0, 1.0))) * 0.82;
        accumulated += throughput * (radiance * (1.0 - fresnel) + giPassLight);
        throughput *= fresnel * giPassTint;
        if (maxOf(throughput) < 0.025) return accumulated;
        sky = min(sky, giVoxelSkyLight(hitWord));
        direction = normalize(reflect(direction, n));
        origin = hitPos + n * 0.035;
        if (!isInsideVoxelVolume(origin)) return accumulated + throughput * pbrSkyRadiance(direction, sky);
    }
    return accumulated;
}

vec3 pbrReflectionDirection(vec3 incident, vec3 shading, vec3 geometry) {
    vec3 direction = reflect(incident, shading);
    if (dot(direction, geometry) <= 0.001) direction = reflect(incident, geometry);
    return normalize(direction);
}

// GGX visible-normal sampling in the shading frame. A fixed quadrature
// avoids adding a second noisy temporal estimator to the diffuse denoiser.
vec3 pbrRoughDirection(vec3 incident, vec3 normal, vec3 geometry, float smoothness, int ray, int rays, out float visibility) {
    vec3 mirror = pbrReflectionDirection(incident, normal, geometry);
    float alpha = max(pow2(1.0 - smoothness), 0.002);
    visibility = 1.0;
    if (rays == 1) return mirror; // Low-cost cone-footprint approximation.
    vec3 tangent = normalize(cross(abs(normal.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0), normal));
    vec3 bitangent = cross(normal, tangent);
    vec3 view = -incident;
    vec3 v = vec3(dot(view, tangent), dot(view, bitangent), max(dot(view, normal), 0.001));
    vec3 vh = normalize(vec3(alpha * v.xy, v.z));
    float lensq = dot(vh.xy, vh.xy);
    vec3 t1 = lensq > 0.000001 ? vec3(-vh.y, vh.x, 0.0) * inversesqrt(lensq) : vec3(1.0, 0.0, 0.0);
    vec3 t2 = cross(vh, t1);
    float radius = sqrt((float(ray) + 0.5) / float(rays));
    float angle = float(ray) * 2.39996323;
    vec2 disk = radius * vec2(cos(angle), sin(angle));
    disk.y = mix(sqrt(max(1.0 - disk.x * disk.x, 0.0)), disk.y, 0.5 * (1.0 + vh.z));
    vec3 nh = disk.x * t1 + disk.y * t2 + sqrt(max(1.0 - dot(disk, disk), 0.0)) * vh;
    vec3 h = normalize(vec3(alpha * nh.xy, max(nh.z, 0.0)));
    h = tangent * h.x + bitangent * h.y + normal * h.z;
    vec3 direction = reflect(incident, h);
    float noL = dot(normal, direction);
    if (dot(direction, geometry) <= 0.001 || noL <= 0.001) {
        visibility = 0.0;
        return mirror;
    }
    visibility = 2.0 * noL / (noL + sqrt(alpha * alpha + (1.0 - alpha * alpha) * noL * noL));
    return normalize(direction);
}
