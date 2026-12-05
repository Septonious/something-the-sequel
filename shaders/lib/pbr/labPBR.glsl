#ifndef SOLAS_LABPBR
#define SOLAS_LABPBR
const vec4 labPBRDefaultNormal = vec4(127.0 / 255.0, 127.0 / 255.0, 1.0, 1.0);

bool labPBRMaterial(vec4 specularMap, vec4 normalMap) {
    return specularMap != vec4(0.0) || any(greaterThan(abs(normalMap - labPBRDefaultNormal), vec4(0.5 / 255.0)));
}

void labPBRSpecular(vec4 specularMap, out float smoothness, out float metalness, out float f0) {
    float reflectance = specularMap.g * 255.0;
    smoothness = specularMap.r;
    metalness = float(reflectance > 229.5);
    f0 = metalness > 0.5 ? 0.04 : max(reflectance / 255.0, 0.04);
}

vec3 labPBRNormal(vec4 normalMap, vec3 normal, vec3 tangent, vec3 binormal) {
    vec2 slope = normalMap.xy * 2.0 - 1.0;
    slope = sign(slope) * max(abs(slope) - 1.0 / 255.0, 0.0);

    if (dot(tangent, tangent) > 0.5 && dot(binormal, binormal) > 0.5)
        return normalize(mat3(tangent, binormal, normal) * vec3(slope, sqrt(max(1.0 - dot(slope, slope), 0.0))));
    return normal;
}
#endif
