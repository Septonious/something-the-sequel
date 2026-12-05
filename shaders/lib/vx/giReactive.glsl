// World-volume coarse edit confidence, interpolated explicitly to avoid sampler-state assumptions.
uniform sampler3D giReactiveSampler;

float giEditConfidenceBank(vec3 voxelPos, int bank) {
    ivec3 size = textureSize(giReactiveSampler, 0) / ivec3(3, 1, 1);
    vec3 pos = voxelPos / 16.0 - 0.5;
    ivec3 base = ivec3(floor(pos));
    vec3 f = fract(pos);
    float result = 0.0;

    for (int i = 0; i < 8; i++) {
        ivec3 o = ivec3(i & 1,(i >> 1) & 1, i >> 2);
        vec3 w = mix(1.0 - f, f, vec3(o));
        result += texelFetch(giReactiveSampler, clamp(base + o, ivec3(0), size - 1) + ivec3(bank * size.x, 0, 0), 0).r * w.x * w.y * w.z;
    }

    return clamp(result, 0.0, 1.0);
}

float giEditConfidence(vec3 voxelPos) {
    return giEditConfidenceBank(voxelPos, 0);
}
