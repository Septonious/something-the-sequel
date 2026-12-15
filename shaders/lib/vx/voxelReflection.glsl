vec3 getSkyCapture(vec3 direction);

vec4 voxelReflectionTrace(sampler2D atlas, vec3 origin, vec3 direction, vec3 lightDirection, float cameraDistance, out float hitDistance) {
    vec3 accumulated = vec3(0.0), throughput = vec3(1.0);
    hitDistance = 0.0;
    float skyVisibility = 1.0;
    int layers = 0;

    for (int bounce = 0; bounce < 3; ++bounce) {
    ivec3 hitCell, hitFace;
    uint hitWord;
    float segment;

    if (!voxelReflectionHit(origin, direction, hitCell, hitFace, segment, hitWord)) {
        hitDistance += segment;

        if (bounce == 0 && layers == 0) return vec4(giPassLight, 1.0);
        #ifdef END
        vec3 sky = getSkyCapture(direction);
        #else
        vec3 sky = direction.y > 0.0 ? getSkyCapture(direction) : vec3(0.0);
        #endif
        return vec4(accumulated + throughput * pow(max(sky, vec3(0.0)), vec3(2.2)) * giPassTint * pow4(skyVisibility), 0.0);
    }

    hitDistance += segment;

    vec3 hitPos = origin + direction * segment;
    vec2 screenUv;
    float screenWeight = voxelHitScreen(depthtex1, hitPos, hitFace, screenUv);
    vec3 screenColour = vec3(0.0);

    if (screenWeight > 0.0) screenColour = pow(max(texture2D(gaux1, screenUv).rgb, vec3(0.0)), vec3(2.2));

    // Do not substitute screen radiance for an emissive hit; its texture determines glow.
    vec4 source = (frameCounter & 1) == 0 ? texelFetch(floodfillSamplerCopy, giHitOwner, 0) : texelFetch(floodfillSampler, giHitOwner, 0);

    if (source.a > 1.5 && (source.a < 199.5 || source.a > 216.5) && maxOf(source.rgb) > 0.0) screenWeight = 0.0;
    else screenWeight *= 0.65;

    vec3 albedo = reflectionHitAlbedo(atlas, hitFace, hitPos, hitWord,(cameraDistance + hitDistance) * 2.0 / max(gbufferProjection[1][1] * viewHeight, 1.0));
    vec3 shadedLinear = max(giHitRadianceWithAlbedo(hitCell, hitFace, hitPos, hitWord, lightDirection, 1.0, albedo) + giPassLight, vec3(0.0));

    if (giVoxelSeeThrough(hitWord)) {
        if (++layers > 4) return vec4(accumulated, 0.0);
        float alpha = max(reflectionHitAlpha, 0.0);
        accumulated += throughput * shadedLinear * alpha;
        throughput *= giPassTint * (reflectionHitAlpha < 0.0 ? reflectionGlassTint(hitWord) : vec3(1.0 - alpha));
        origin = hitPos + direction * 0.01;
        --bounce;

        continue;
    }

    if (bounce < 2 && giVoxelReflective(hitWord) && giReflectionTextureValid) {
        skyVisibility = min(skyVisibility, giVoxelSkyLight(hitWord));
        vec3 n = giHitNormal;
        float lum = clamp(length(pow(max(albedo, vec3(0.0)), vec3(1.0 / 2.2))), 0.0, 1.0);
        vec3 f0 = mix(vec3(0.04), clamp(albedo * 0.86, vec3(0.0), vec3(0.88)), mix(0.72, 0.90, lum));
        vec3 f = mix(f0, vec3(1.0), pow5(clamp(1.0 + dot(n, direction), 0.0, 1.0))) * 0.82;
        accumulated += throughput * shadedLinear * (1.0 - f);
        throughput *= f * giPassTint;

        if (maxOf(throughput) < 0.025) return vec4(accumulated, 0.0);
        direction = normalize(reflect(direction, n));
        origin = hitPos + n * 0.035;

        continue;
    }

    vec3 shaded = pow(shadedLinear, vec3(1.0 / 2.2));
    vec3 hitWorldPos = voxelToWorld(hitPos);
    vec3 hitViewPos = mat3(gbufferModelView) * hitWorldPos + gbufferModelView[3].xyz;
    float hitHardMixFactor = 0.0;
    #ifdef END
    Fog(shaded, hitViewPos, endAmbientColSqrt * 0.175, 0.0);
    #else
    Fog(shaded, hitViewPos, getAtmosphere(hitViewPos, hitWorldPos, hitHardMixFactor), 0.0);
    #endif
    return vec4(accumulated + throughput * mix(pow(shaded, vec3(2.2)), screenColour * giPassTint + giPassLight, screenWeight), 0.0);
    }

    return vec4(accumulated, 0.0);
}
