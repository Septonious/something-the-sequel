// Sparse correlated voxel-radiance probes (Schied et al., 2018 inspired).
// Three persistent probe texels per parity, plus three transient filter texels.
layout(rgba32f) uniform image2D gi_gradient_img;
// Each 3x3 GI stratum owns a disjoint 3x3 storage tile.
ivec2 giGradSlot(ivec2 tile, int slot) {
    return tile * 3 + ivec2(slot % 3, slot / 3);
}
ivec2 giGradFilterAddress(ivec2 tile, ivec2 giSize, int pass) {
    // Pass 1 overwrites the raw gradient after pass 0 has consumed it.
    return giGradSlot(tile, pass == 0 ? 8 : 7);
}

ivec2 giGradAddress(ivec2 tile, int parity, int slot) {
    return giGradSlot(tile, slot < 3 ? parity * 3 + slot : slot + 3);
}

bool giGradTileValid(ivec2 tile, ivec2 giSize) {
    return all(greaterThanEqual(tile, ivec2(0))) &&
           all(lessThan(tile, (giSize + 2) / 3)) &&
           all(lessThan(giGradSlot(tile, 8), imageSize(gi_gradient_img)));
}

float giGradStamp(int frame) { return float((frame & 8191) + 1); }

vec3 giGradFaceNormal(int face) {
    return vec3(equal(ivec3(face >> 1), ivec3(0, 1, 2))) * (1.0 - 2.0 * float(face & 1));
}

float giGradMax(vec3 v) { return max(v.x, max(v.y, v.z)); }

// Reconstruct signed RGB differences and their normalization using geometry-aware weights.
float giGradConfidence(ivec2 pixel, ivec2 giSize, vec3 worldPos, vec3 normal, float pixelSize, int face) {
    vec3 delta = vec3(0.0);
    float magnitude = 0.0;
    float support = 0.0;
    ivec2 tile = pixel / 3;
    float reach = max(pixelSize * 7.0, 0.12);
    float invReach = 1.0 / (reach * reach);
    float invPlane = 1.0 / max(pixelSize * 0.5, 0.025);
    for (int j = 0; j < 9; j++) {
        ivec2 t = tile + ivec2(j % 3, j / 3) - 1;
        if (!giGradTileValid(t, giSize)) continue;
        vec4 pos = imageLoad(gi_gradient_img, giGradAddress(t, frameCounter & 1, 3));
        if (pos.w != float(face + 1)) continue;

        vec3 offset = pos.xyz - worldPos;
        float planeWeight = clamp(1.0 - abs(dot(offset, normal)) * invPlane, 0.0, 1.0);
        if (planeWeight <= 0.0) continue;

        vec4 grad = imageLoad(gi_gradient_img, giGradFilterAddress(t, giSize, 1));
        if (grad.w <= 0.0 || any(isnan(grad)) || any(isinf(grad))) continue;

        float w = exp(-dot(offset, offset) * invReach) * planeWeight;
        delta += grad.rgb * w;
        magnitude += grad.w * w;
        support += w;
    }
    if (support < 0.02) return 0.0;
    float coherence = giGradMax(abs(delta)) / max(magnitude, 0.004 * support);
    // Reject low-energy changes and isolated reconstructed gradients.
    return smoothstep(0.22, 0.85, coherence) * smoothstep(0.04, 0.65, support);
}
