// Generated normals based on Emin's Complementary Shaders, as in Solas V3.
float getAlbedoDifference(float lAlbedo, vec2 offsetCoord) {
    float albedoDifference = lAlbedo - length(texture2D(texture, offsetCoord).rgb);
    return sign(albedoDifference) * min(max(abs(albedoDifference) - 0.05, 0.0), NORMAL_THRESHOLD);
}

void generateNormals(inout vec3 newNormal, vec3 albedo, vec3 viewPos, int mat) {
    float NoU = clamp(dot(newNormal, upVec), 0.0, 1.0);
    float disableNormal = float(mat == 30000) * NoU + clamp(length(viewPos) * 0.01, 0.0, 1.0);
    float fade = 1.0 - smoothstep(0.55, 0.75, disableNormal);

    if (fade <= 0.0 || any(lessThanEqual(absMidCoordPos, vec2(0.0)))) return;

    float lAlbedo = length(albedo);
    vec2 resolutionOffset = (16.0 / vec2(textureSize(texture, 0))) / NORMAL_RESOLUTION;
    vec2 minCoord = midCoord - absMidCoordPos;
    vec2 maxCoord = midCoord + absMidCoordPos;
    vec2 offsetCoord = texCoord + vec2(resolutionOffset.x, 0.0);
    vec3 normalMap = vec3(0.0, 0.0, 1.0);

    if (offsetCoord.x < maxCoord.x) normalMap.x += getAlbedoDifference(lAlbedo, offsetCoord);
    offsetCoord = texCoord - vec2(resolutionOffset.x, 0.0);

    if (offsetCoord.x > minCoord.x) normalMap.x -= getAlbedoDifference(lAlbedo, offsetCoord);
    offsetCoord = texCoord + vec2(0.0, resolutionOffset.y);

    if (offsetCoord.y < maxCoord.y) normalMap.y += getAlbedoDifference(lAlbedo, offsetCoord);
    offsetCoord = texCoord - vec2(0.0, resolutionOffset.y);

    if (offsetCoord.y > minCoord.y) normalMap.y -= getAlbedoDifference(lAlbedo, offsetCoord);
    normalMap.xy = clamp(normalMap.xy * NORMAL_STRENGTH, -0.5, 0.5) * fade;

    if (dot(tangent, tangent) > 0.5 && dot(binormal, binormal) > 0.5)
        newNormal = normalize(mat3(tangent, binormal, normal) * normalMap);
}
