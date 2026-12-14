// World-volume coarse edit confidence, interpolated explicitly to avoid sampler-state assumptions.
#ifdef GI_EDIT_RECOVERY
uniform sampler3D giReactiveSampler;
#endif

vec2 giEditStateBank(vec3 voxelPos, int bank) {
    #ifdef GI_EDIT_RECOVERY
    ivec3 size = textureSize(giReactiveSampler, 0) / ivec3(3, 1, 1);
    vec3 pos = voxelPos / 16.0 - 0.5;
    ivec3 base = ivec3(floor(pos));
    vec3 f = fract(pos);
    vec2 result = vec2(0.0);

    for (int i = 0; i < 8; i++) {
        ivec3 o = ivec3(i & 1,(i >> 1) & 1, i >> 2);
        vec3 w = mix(1.0 - f, f, vec3(o));
        float weight = w.x * w.y * w.z;

        if (weight <= 0.0) continue;
        vec2 value = texelFetch(giReactiveSampler, clamp(base + o, ivec3(0), size - 1) + ivec3(bank * size.x, 0, 0), 0).rg;

        if (!isnan(value.r) && !isinf(value.r)) result.r += value.r * weight;
        if (!isnan(value.g) && !isinf(value.g)) result.g = max(result.g, value.g);
    }

    return vec2(clamp(result.r, 0.0, 1.0), max(result.g, 0.0));
    #else
    return vec2(0.0);
    #endif
}

vec2 giEditState(vec3 voxelPos) {
    return giEditStateBank(voxelPos, 0);
}

float giEditConfidenceBank(vec3 voxelPos, int bank) {
    return giEditStateBank(voxelPos, bank).r;
}

float giEditConfidence(vec3 voxelPos) {
    return giEditState(voxelPos).r;
}

// Archive validation needs the last confirmed edit even after recovery fades.
// The current grid and both recovery banks share this world-aligned timestamp.
float giLastEditFrame(vec3 voxelPos) {
    return giEditState(voxelPos).g;
}
