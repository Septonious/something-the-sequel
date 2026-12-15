#ifndef SOLAS_END_GAS_DETAIL
#define SOLAS_END_GAS_DETAIL

#include "/lib/atmosphere/nebulaNoise.glsl"

// The large-scale field is cached, but its angular resolution is finite.
// Resolve authored coherent folds at magnified views. Smooth triplanar weights
// avoid seams and any preferred diagonal; no generated density noise is used.
float endGasDetailSample(vec3 direction, float scale, vec3 offset) {
    vec3 weight = direction * direction;
    weight *= weight;
    weight /= max(dot(weight, vec3(1.0)), 0.000001);
    vec3 p = direction * scale + offset;
    vec3 folds = vec3(nebulaNoise(p.yz, 0), nebulaNoise(p.zx, 0),
                      nebulaNoise(p.xy, 0)) - vec3(0.500004);
    return dot(folds, weight) * inversesqrt(dot(weight, weight));
}

vec4 applyEndGasDetail(vec4 gas, vec3 direction, float footprint) {
    // No new mass is introduced: a cleared cell or empty background stays
    // empty. Ejecta calls this with its backtraced material coordinates too.
    if (gas.r <= 0.000001) return gas;
    vec3 d = normalize(direction);
    d = vec3(dot(d, vec3(-0.36, 0.80, 0.48)),
             dot(d, vec3(-0.48, -0.60, 0.64)),
             dot(d, vec3(0.80, 0.0, 0.60)));
    float texelFootprint = max(footprint, 0.0) * float(textureSize(noisetex, 0).x);
    // Remove unresolved frequencies before sampling. The ordinary sky and
    // the reflection capture do not pay for magnified-only fine structure.
    vec2 resolved = 1.0 - smoothstep(vec2(0.45), vec2(1.25),
                                    texelFootprint * vec2(1.25, 3.8));
    float detail = 0.0;
    if (resolved.x > 0.0) {
        float fold = endGasDetailSample(d, 1.25, vec3(0.23, 0.67, 0.41));
        detail += fold * (5.0 * resolved.x);
    }
    if (resolved.y > 0.0) {
        float fold = endGasDetailSample(d, 3.8, vec3(0.61, 0.29, 0.83));
        detail += fold * (3.0 * resolved.y);
    }
    // Fine structure modulates existing gas rather than cutting holes through
    // it. Smooth bounded shoulders avoid the hard clipping of the old field.
    // Density stays within 72--128% and illumination within 40--160% of the
    // coarse sample; zero density and zero light remain exactly zero.
    float modulation = detail * inversesqrt(1.0 + detail * detail);
    gas.r *= 1.0 + 0.28 * modulation;
    gas.b *= 1.0 + 0.60 * modulation;
    return gas;
}

#endif
