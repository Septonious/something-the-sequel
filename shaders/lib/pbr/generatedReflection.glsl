// Bounded multi-bounce world-space reflection using the PTGI voxel hierarchy.
vec3 pbrSkyRadiance(vec3 direction, float sky);

#ifdef SOLAS_LATE_REFLECTION
// A depth crossing in the *front* layer before the voxel hit can represent
// water or glass. These are deliberately not inserted into the voxel volume.
vec3 pbrLateRayUV(vec3 view) {
    vec4 clip = gbufferProjection * vec4(view, 1.0);

    if (clip.w <= 0.0) return vec3(-1.0);
    return vec3(clip.xy / clip.w * 0.5 + 0.5 + pbrJitterUV(), clip.z / clip.w * 0.5 + 0.5);
}

bool pbrLateDepth(vec3 p, out vec2 uv, out float behind) {
    vec3 screen = pbrLateRayUV(p);
    uv = screen.xy;

    if (any(lessThanEqual(uv, vec2(0.0))) || any(greaterThanEqual(uv, vec2(1.0)))) return false;
    float d = texture2D(depthtex0, uv).r;
    behind = d >= 1.0 ? -1e5 : ToView(vec3(uv - pbrJitterUV(), d)).z - p.z;

    return d > 0.56;
}

vec4 pbrTranslucentHit(vec3 origin, vec3 direction, float limit) {
    float reach = min(limit, 48.0);

    if (reach <= 0.25) return vec4(0.0);
    vec3 start = mat3(gbufferModelView) * voxelToWorld(origin) + gbufferModelView[3].xyz;
    vec3 ray = mat3(gbufferModelView) * direction;
    float last = 0.10;
    bool front = false;

    for (int i = 1; i <= 8; ++i) {
        float f = float(i) / 8.0;
        float t = mix(0.10, reach, f * f);
        vec2 uv;
        float behind;

        if (!pbrLateDepth(start + ray * t, uv, behind)) break;

        if (behind < 0.0) front = true;
        else if (front) {
            float lo = last, hi = t;

            for (int j = 0; j < 4; ++j) {
                float m = (lo + hi) * 0.5;
                vec2 u;
                float b;

                if (!pbrLateDepth(start + ray * m, u, b)) return vec4(0.0);

                if (b < 0.0) lo = m;
                else hi = m;
            }

            vec3 p = start + ray * hi;

            if (!pbrLateDepth(p, uv, behind)) return vec4(0.0);
            float d = texture2D(depthtex0, uv).r, opaque = texture2D(depthtex1, uv).r;
            float tolerance = max(0.08, -p.z * 0.006);

            if (d > 0.56 && d < opaque && behind < tolerance) {
                ivec2 pix = ivec2(uv * vec2(textureSize(colortex7, 0)));
                vec4 data = texelFetch(colortex7, pix, 0);

                // Match the exact water/glass metadata written by gbuffers_water.
                if (abs(data.b - 0.8) < 0.012) {
                    vec2 edge = min(uv, 1.0 - uv);
                    float confidence = clamp(min(edge.x, edge.y) * 20.0, 0.0, 1.0) * (1.0 - smoothstep(tolerance * 0.5, tolerance, behind));
                    return vec4(pow(max(texture2D(colortex0, uv).rgb, vec3(0.0)), vec3(2.2)), confidence);
                }
            }

            // Never march past the first visible opaque obstruction.
            return vec4(0.0);
        }

        last = t;
    }

    return vec4(0.0);
}
#endif
float pbrRayDistance = 1024.0;

vec3 pbrWorldRay(vec3 worldPos, vec3 geometryNormal, vec3 direction, float sky, float roughness) {
    pbrRayDistance = 1024.0;
    vec3 origin = worldToVoxel(worldPos + geometryNormal * 0.035);

    if (any(lessThan(origin, vec3(0.0))) || any(greaterThanEqual(origin, voxelVolumeSize))) return pbrSkyRadiance(direction, sky);
    uint startWord = texelFetch(voxelGiSampler, ivec3(floor(origin)), 0).r;

    if (startWord != 0u && !giVoxelNonFull(startWord) && !giVoxelSeeThrough(startWord) && !giVoxelPlant(startWord)) return vec3(0.0);
    vec3 accumulated = vec3(0.0), throughput = vec3(1.0);
    float traveled = length(worldPos);
    int layers = 0;

    for (int bounce = 0; bounce < 3; ++bounce) {
        ivec3 hitCell, hitFace;
        float hitDistance;
        uint hitWord;
        bool hit = voxelReflectionHit(origin, direction, hitCell, hitFace, hitDistance, hitWord);

        if (bounce == 0 && layers == 0 && hit) pbrRayDistance = hitDistance;
#ifdef SOLAS_LATE_REFLECTION
        // Only smooth primary specular lobes pay for the bounded screen search.
        if (bounce == 0 && roughness < 0.30) {
            vec4 trans = pbrTranslucentHit(origin, direction, hitDistance);
            accumulated += throughput * trans.rgb * trans.a;
            throughput *= 1.0 - trans.a;

            if (trans.a >= 0.999) return accumulated;
        }
#endif
        if (!hit) return accumulated + throughput * (pbrSkyRadiance(direction, 1.0) * caveFactor * giPassTint + giPassLight);
        vec3 hitPos = origin + direction * hitDistance;
        traveled += hitDistance;
#ifdef SOLAS_LATE_REFLECTION
        vec2 screenUV = vec2(0.0);
        float screenWeight = !giVoxelReflective(hitWord) && !giVoxelSeeThrough(hitWord) ? voxelHitScreen(depthtex0, hitPos, hitFace, screenUV) * 0.85 : 0.0;
        vec3 screenVisible = screenWeight > 0.0 ? pow(max(texture2D(colortex0, screenUV).rgb, vec3(0.0)), vec3(2.2)) : vec3(0.0);
#endif
        // Filter only the hit texture's raster footprint here. The late pass
        // applies its bounded roughness blur once after the stable mirror trace;
        // a roughness mip bias here would soften the source texture twice.
        float pixelFootprint = traveled * 2.0 / max(gbufferProjection[1][1] * viewHeight, 1.0);
        vec3 albedo = reflectionHitAlbedo(reflectionAtlas, hitFace, hitPos, hitWord, pixelFootprint);
        vec3 radiance = giHitRadianceWithAlbedo(hitCell, hitFace, hitPos, hitWord, mat3(gbufferModelViewInverse) * lightVec, 1.0, albedo);

        if (giVoxelSeeThrough(hitWord)) {
            if (++layers > 4) return accumulated;
            float alpha = max(reflectionHitAlpha, 0.0);
            accumulated += throughput * radiance * alpha;
            throughput *= giPassTint * (reflectionHitAlpha < 0.0 ? reflectionGlassTint(hitWord) : vec3(1.0 - alpha));
            origin = hitPos + direction * 0.01;
            --bounce;

            continue;
        }

        // Off-screen generated conductor class; no new voxel allocation. Avoid tracing
        // extra rays for ordinary rough materials and for faint secondary lobes.
        if (bounce == 2 || !giVoxelReflective(hitWord) || roughness > 0.55 || !giReflectionTextureValid) {
#ifdef SOLAS_LATE_REFLECTION
            // The currently rendered diffuse GI is already accumulated. Use it
            // when the voxel hit is actually visible at the matching surface.
            if (!giVoxelReflective(hitWord)) {
                if (screenWeight > 0.0) radiance = mix(radiance, screenVisible * giPassTint, screenWeight);
            }
#endif
            return max(accumulated + throughput * (radiance + giPassLight), vec3(0.0));
        }

        vec3 n = giHitNormal;
        float lum = smoothstep(0.08, 0.92, dot(pow(max(albedo, vec3(0.0)), vec3(1.0 / 2.2)), vec3(0.2126, 0.7152, 0.0722)));
        vec3 f0 = mix(vec3(0.04), clamp(albedo * 0.86, vec3(0.0), vec3(0.88)), mix(0.62, 0.80, lum));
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
