#ifndef SOLAS_END_GAS_FIELD
#define SOLAS_END_GAS_FIELD

#include "/lib/atmosphere/nebulaNoise.glsl"

uniform sampler2D cloudNoiseSampler;

vec3 endGasRotate(vec3 p) {
    return vec3(dot(p, vec3(0.80, 0.0, 0.60)),
                dot(p, vec3(-0.36, 0.80, 0.48)),
                dot(p, vec3(-0.48, -0.60, 0.64)));
}

// Reuse the cloud volume's adjacent BA slices, with the same layout as
// CloudValue3D. A is B shifted by +97 texels in both axes. No hash or lattice
// noise is generated here, and the authored source textures remain unchanged.
float endGasVolume(vec3 p) {
    float slice = floor(p.z);
    vec2 uv = (p.xy - vec2(97.0 * slice)) / 512.0;
    vec2 adjacent = textureLod(cloudNoiseSampler, uv, 0.0).ba;
    float value = mix(adjacent.x, adjacent.y, fract(p.z));
    return value * value * (3.0 - 2.0 * value);
}

// Project the authored coherent R/G fields continuously onto each depth
// stratum. R already contains the portal's medium/fine fractal structure;
// G supplies correlated dust/colour variation. Blue noise is never density.
vec2 endGasCoherent(vec3 p, vec3 direction) {
    vec3 weight = direction * direction;
    weight *= weight;
    weight /= max(dot(weight, vec3(1.0)), 0.000001);
    vec2 mean = vec2(0.500004, 0.414543);
    vec2 value = (nebulaNoiseRG(p.yz) - mean) * weight.x
               + (nebulaNoiseRG(p.zx) - mean) * weight.y
               + (nebulaNoiseRG(p.xy) - mean) * weight.z;
    return clamp(mean + value * inversesqrt(dot(weight, weight)), vec2(0.0), vec2(1.0));
}

vec4 evaluateEndGasField(vec3 direction) {
    vec3 d = normalize(direction);
    vec3 p = d * 3.6 + vec3(7.13, 19.47, 3.71);
    float parent = endGasVolume(p);
    float branch = endGasVolume(endGasRotate(p * 1.97) + vec3(3.1, 7.7, 1.9));
    vec3 complexDirection = endGasRotate(d);
    vec3 complexOffset = vec3(0.13, 0.47, 0.71);
    float complex = endGasCoherent(complexDirection * 0.12 + complexOffset,
                                   complexDirection).r;
    // Let the authored broadband field shape the complex itself, not just
    // decorate a smooth volume lobe. The packed volume only varies its depth.
    float cluster = (complex - 0.500004) * 4.8
                  + (parent * 0.68 + branch * 0.32 - 0.5) * 0.45 + 0.055;
    float core = max(cluster, 0.0);
    float envelope = core * core * 2.8;
    // Faint gas connects dense pieces within each complex. It has a soft
    // outer boundary and does not lay a positive fog floor over the full sky.
    float bridge = smoothstep(-0.10, 0.06, cluster) * 0.004;

    vec3 facing = normalize(endNebulaLightDirection);
    vec3 aheadDirection = endGasRotate(normalize(d + facing * 0.035));
    float ahead = endGasCoherent(aheadDirection * 0.12 + complexOffset, aheadDirection).r;
    float incident = clamp(0.78 + (complex - ahead) * 9.0, 0.28, 1.0);
    vec3 layerDirection = endGasRotate(d);
    vec3 detailDirection = endGasRotate(layerDirection);
    vec2 mass = vec2(bridge);
    float lightMass = bridge * incident;
    // Composition is independent of optical depth. Reusing the absorbing
    // dust channel for this made green regions systematically darker, while
    // every dense cloud selected the brightest rust pigment.
    vec3 paletteDirection = endGasRotate(complexDirection);
    float palette = endGasCoherent(paletteDirection * 0.19
                    + vec3(0.57, 0.13, 0.72), paletteDirection).g;
    float foreground = 0.0;

    // Three related depth strata share one cluster envelope. Their texture
    // features overlap but are offset in depth; dense front folds attenuate
    // the rear strata rather than all layers being added at equal brightness.
    for (int layer = 0; layer < 3; layer++) {
        float depth = float(layer);
        float weight = layer == 0 ? 0.52 : (layer == 1 ? 0.32 : 0.16);
        vec3 offset = vec3(0.13, 0.47, 0.71) + depth * vec3(0.019, -0.013, 0.023);
        vec2 folds = endGasCoherent(layerDirection * (0.42 + depth * 0.018) + offset,
                                    layerDirection);
        // Keep the fine ridges correlated through depth. Independent fine
        // projections averaged away into a blur when the strata overlapped.
        vec3 detailOffset = vec3(0.78, 0.78, 0.56)
                          + depth * vec3(-0.002, 0.0025, 0.0015);
        vec2 wisps = endGasCoherent(detailDirection * 0.75 + detailOffset, detailDirection);
        // The middle and fine folds participate in density before lighting.
        // Related strata retain connected folds instead of averaging them.
        float body = max(1.0 + (folds.r - 0.500004) * 12.0, 0.0);
        float guide = envelope * weight * body * body / 1.20;
        float fineFold = (wisps.r - 0.500004) * 5.0;
        float detail = 1.0 + 0.28 * fineFold * inversesqrt(1.0 + fineFold * fineFold);
        float dust = 1.0 - smoothstep(0.43, 0.54, folds.r);
        float transmission = exp2(-foreground * 2.2 - dust * 0.48);
        float ridge = exp2(-pow((wisps.r - 0.515) * 30.0, 2.0));
        float light = incident * transmission
                    * (0.54 + 0.26 * detail + 0.20 * ridge);
        mass += vec2(guide * detail, guide);
        lightMass += guide * light;
        foreground += guide * (0.65 + dust * 1.35);
    }

    float light = lightMass / max(mass.g, 0.000001);
    // A soft shoulder preserves dense-core contrast instead of clipping it
    // flat in the RGBA8 cache. G retains the middle folds when R is minified.
    mass = mass / (vec2(1.0) + mass * 0.65);
    return vec4(sqrt(clamp(mass, vec2(0.0), vec2(1.0))), light, palette);
}

#endif
