float getWaterHeightMap(vec3 worldPos, vec2 offset, vec2 wind) {
    float noise = 0.0;

    offset /= 256.0;
    worldPos.xz -= worldPos.y * 0.2;

    #if WATER_NORMALS == 1
    float noiseA = texture2D(noisetex,(worldPos.xz - wind) / 256.0 + offset).g;
    float noiseB = texture2D(noisetex,(worldPos.xz + wind) / 64.0 + offset).g;
    #elif WATER_NORMALS == 2
    float noiseA = texture2D(noisetex,(worldPos.xz - wind) / 256.0 + offset).r;
    float noiseB = texture2D(noisetex,(worldPos.xz + wind) / 96.0 + offset).r;
    noiseA *= noiseA;
    noiseB *= noiseB;
    #endif

    #if WATER_NORMALS > 0
    noise = mix(noiseA, noiseB, WATER_NORMAL_DETAIL);
    #endif

    return noise * (WATER_NORMAL_BUMP + wetness * 0.5);
}

vec3 getParallaxWaves(vec3 waterPos, vec2 wind) {
    vec3 parallaxPos = waterPos;

    for (int i = 0; i < 2; i++) {
        float height = -1.25 * getWaterHeightMap(parallaxPos, vec2(0.0), wind) + 0.25;
        parallaxPos.xz += 2.0 * height * viewVector.xy / max(viewDistance, 0.1);
    }

    return parallaxPos;
}

void getWaterNormal(inout vec3 newNormal, vec3 worldPos, in float fresnel) {
    vec2 wind = vec2(frameTimeCounter) * 0.5 * WATER_NORMAL_SPEED;
    vec3 waterPos = getParallaxWaves(worldPos + cameraPosition, wind);

    float h0 = getWaterHeightMap(waterPos, vec2(WATER_NORMAL_OFFSET, 0.0), wind);
    float h1 = getWaterHeightMap(waterPos, vec2(-WATER_NORMAL_OFFSET, 0.0), wind);
    float h2 = getWaterHeightMap(waterPos, vec2(0.0, WATER_NORMAL_OFFSET), wind);
    float h3 = getWaterHeightMap(waterPos, vec2(0.0, -WATER_NORMAL_OFFSET), wind);

    float xDelta = (h1 - h0) / WATER_NORMAL_OFFSET;
    float yDelta = (h3 - h2) / WATER_NORMAL_OFFSET;

    vec3 normalMap = vec3(xDelta, yDelta, 1.0 - (xDelta * xDelta + yDelta * yDelta));

    mat3 tbnMatrix = mat3(tangent.x, binormal.x, normal.x,
                            tangent.y, binormal.y, normal.y,
                            tangent.z, binormal.z, normal.z);

    newNormal = clamp(normalize(normalMap * tbnMatrix), vec3(-1.0), vec3(1.0));
}
