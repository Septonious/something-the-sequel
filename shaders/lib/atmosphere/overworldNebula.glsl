#ifndef SOLAS_NEBULA
#define SOLAS_NEBULA
// Shape basis: end skybox snippet 2 (72c0f21b), using the original coherent
// noisetex G/R/R octaves, 1:4:16 frequency ratio and multiplicative envelope.
// Explicit wrapped bilinear reconstruction: independent of Iris sampler state.
// A gather returns the four unfiltered texels in one texture instruction.
// Handle repeat boundaries explicitly, so neither filtering nor wrap state
// can reintroduce a grid or a discontinuity at the edge of the source image.
float nebulaNoise(vec2 uv, const int channel) {
    ivec2 size = textureSize(noisetex, 0);
    vec2 wrapped = fract(uv);
    vec2 p = wrapped * vec2(size) - 0.5;
    ivec2 i = ivec2(floor(p));
    vec2 f = fract(p);
    vec4 n;

    if (any(lessThan(i, ivec2(0))) || any(greaterThanEqual(i, size - 1))) {
        ivec2 a = (i + size) % size;
        ivec2 b = (a + 1) % size;
        n = vec4(texelFetch(noisetex, a, 0)[channel],
                 texelFetch(noisetex, ivec2(b.x, a.y), 0)[channel],
                 texelFetch(noisetex, ivec2(a.x, b.y), 0)[channel],
                 texelFetch(noisetex, b, 0)[channel]);
    } else {
        // OpenGL gather order is top-left, top-right, bottom-right, bottom-left.
        if (channel == 0) n = textureGather(noisetex, wrapped, 0).wzxy;
        else n = textureGather(noisetex, wrapped, 1).wzxy;
    }

    return mix(mix(n.x, n.y, f.x), mix(n.z, n.w, f.x), f.y);
}

vec2 nebulaNoiseRG(vec2 uv) {
    return vec2(nebulaNoise(uv, 0), nebulaNoise(uv, 1));
}

// Three nonparallel orthographic projections of a signed 3D position.
// Each octave has a different projection: no common collapsed axis, no
// abs(y), longitude wrap, pole singularity or camera-relative translation.
vec2 nebulaProjectA(vec3 p) {
    return vec2(dot(p, vec3(0.8660254, 0.0, 0.5)), dot(p, vec3(-0.25, 0.8660254, 0.4330127)));
}

vec2 nebulaProjectB(vec3 p) {
    return vec2(dot(p, vec3(0.7071068, 0.7071068, 0.0)), dot(p, vec3(-0.4082483, 0.4082483, 0.8164966)));
}

vec2 nebulaProjectC(vec3 p) {
    return vec2(dot(p, vec3(0.0, 0.6, 0.8)), dot(p, vec3(0.8, -0.48, 0.36)));
}

#ifdef END
// Lift the original coherent R/G texture into a continuous volume: adjacent
// slices use translated copies of the SAME noise texture, not white-noise
// lattice cells or independent planar sky projections. The slice spacing is
// comparable to the source texture's autocorrelation length (about 8 texels).
float endNebulaVolume(vec3 p, const int channel) {
    float z = p.z * 64.0;
    float cell = floor(z), f = fract(z);
    f = f * f * (3.0 - 2.0 * f);
    vec2 shift = vec2(0.2734375, 0.419921875);
    float a = nebulaNoise(p.xy + cell * shift, channel);
    float b = nebulaNoise(p.xy + (cell + 1.0) * shift, channel);
    return mix(a, b, f);
}

vec3 endNebulaRotate(vec3 p) {
    return vec3(dot(p, vec3(0.80, 0.0, 0.60)),
                dot(p, vec3(-0.36, 0.80, 0.48)),
                dot(p, vec3(-0.48, -0.60, 0.64)));
}

// The commit's three original G/R/R octaves and exact density envelope.
// A small extra octave modulates detail only; no ridged fractal replacement.
vec3 endNebulaOctaves(vec3 p) {
    float base = endNebulaVolume(p * 0.125, 1);
    float mid = endNebulaVolume(p * 0.50, 0);
    float detail = endNebulaVolume(p * 2.0, 0);
    return max(vec3(base, mid, detail) - vec3(0.20, 0.175, 0.075), vec3(0.0));
}

float endNebulaField(vec3 o) {
    return (0.25 + 0.75 * o.x) * o.y * (0.25 + 0.75 * o.z) * 4.0;
}

// Coarse optical density used by the directional light taps. Keeping the
// high-frequency detail constant on these taps avoids harsh contour lighting.
float endNebulaCoarse(vec3 p, float detail) {
    float base = max(endNebulaVolume(p * 0.125, 1) - 0.20, 0.0);
    float mid = max(endNebulaVolume(p * 0.50, 0) - 0.175, 0.0);
    return endNebulaField(vec3(base, mid, detail));
}

void drawOverworldNebula(inout vec3 color, in vec3 worldPos, in float VoU, in float VoM, in float caveFactor) {
    vec3 d = normalize(worldPos);
    vec3 ray = endNebulaRotate(d);
    vec3 lightDir = endNebulaRotate(normalize(endLightDirection));

    // Signed direction, original angular scale (~0.5), no horizon fold or
    // singular plane division. Fixed offset does not move with the camera.
    vec3 anchor = ray * 0.5 + vec3(0.31, 0.47, 0.19);

    // Small smooth displacement, not a recurrent warp or anisotropic scale.
    vec3 warp = vec3(endNebulaVolume(anchor * 0.28 + vec3(0.61, 0.21, 0.37), 1),
                   endNebulaVolume(anchor * 0.28 + vec3(0.13, 0.83, 0.57), 1),
                   endNebulaVolume(anchor * 0.28 + vec3(0.37, 0.42, 0.91), 1)) - 0.415;
    vec3 p0 = anchor + warp * 0.065;

    // Sparse cloud complexes gate stronger distortion, not a global stretch.
    float complexMask = endNebulaVolume(anchor * 0.17 + vec3(0.19, 0.73, 0.38), 1);
    float localWarp = smoothstep(0.49, 0.66, complexMask);
    vec3 axial = lightDir * dot(p0, lightDir);
    vec3 pillarCoord = (p0 - axial * 0.62) * 0.82 + vec3(0.43, 0.16, 0.57);
    float trunk = endNebulaVolume(pillarCoord, 0);
    float branch = endNebulaVolume(endNebulaRotate(pillarCoord) * 1.8 + vec3(0.23, 0.57, 0.11), 0);
    vec3 sideWarp = warp - lightDir * dot(warp, lightDir);
    vec3 sculpt = lightDir * ((trunk - 0.50) * 0.095) + sideWarp * ((branch - 0.35) * 0.16);
    p0 += sculpt * localWarp;

    // Secondary elongated density modulation creates small branching
    // dust fingers within a complex, without replacing the base envelope.
    float pillar = smoothstep(0.38, 0.68, trunk + 0.20 * (branch - 0.5));

    // A coherent, independent chroma field is shared by the shallow ray.
    // Green occupancy is controlled without changing the density or geometry.
    float greenField = endNebulaVolume(p0 * 0.34 + vec3(0.57, 0.13, 0.72), 1);
    float greenMix = smoothstep(endNebulaGreenThreshold - endNebulaGreenTransition,
                               endNebulaGreenThreshold + endNebulaGreenTransition, greenField);
    float fine = endNebulaVolume(endNebulaRotate(p0) * 4.0 + vec3(0.2, 0.7, 0.4), 0);
    float micro = endNebulaVolume(endNebulaRotate(p0) * 8.0 + vec3(0.4, 0.1, 0.8), 0);

    // Original shape and emission curve, with the original nonlinear color
    // drivers remapped to warm dust, gold and olive instead of blue.
    vec3 radiance = vec3(0.0);
    float trans = 1.0;
    const int steps = 8;
    const float thickness = 0.024;

    for (int i = 0; i < steps; ++i) {
        float t = (float(i) + 0.5) / float(steps);
        vec3 p = p0 + ray * ((t - 0.5) * thickness);
        vec3 o = endNebulaOctaves(p);
             o.z = max(o.z + 0.42 * (fine - 0.50) + 0.21 * (micro - 0.50), 0.0);
        float sculptDensity = mix(1.0, 0.73 + 0.52 * pillar, localWarp * 0.65);
        float field = endNebulaField(o) * sculptDensity;

        // Smooth low-density cutoff; no clipped contrast expansion.
        field *= 0.88;
        float gas = smoothstep(0.18, 0.46, field);
        float core = field * field;
              core = core * core * 12.0;
        float red = max(o.x * o.y * (1.0 - o.y * 2.75), 0.0) * 50.0;
        float gold = o.y * o.y * o.y * (8.0 + o.z * 8.0);
        float olive = max(0.75 - o.y * o.x, 0.0) * 1.5;

        // Irregular warm and green regions. The green mask is independent of
        // density; fine internal chroma still follows the original octaves.
        float rustMix = smoothstep(0.24, 0.85, red);
        float goldMix = smoothstep(0.28, 0.84, gold);
        float oliveMix = smoothstep(0.19, 0.41, o.x) * smoothstep(0.25, 0.39, o.y);
        vec3 tint = mix(endNebulaDustColor, endNebulaRustColor, rustMix);
             tint = mix(tint, endNebulaGoldColor, goldMix * 0.82);
        vec3 greenTint = mix(endNebulaGreenColor, endNebulaOliveColor, oliveMix * clamp(olive, 0.0, 1.0));
        tint = mix(tint, greenTint, greenMix) * (1.0 + pow4(length(tint)));

        // Directional density gradient and short light optical-depth estimate
        // along the same world direction that illuminates End terrain.
        float nearD = endNebulaCoarse(p + lightDir * 0.014, o.z) * sculptDensity;
        float farD = endNebulaCoarse(p + lightDir * 0.034, o.z) * sculptDensity;
        float gradient = clamp(0.50 + (field - nearD) * 8.0, 0.0, 1.0);
        float sunlight = exp(-2.1 * (nearD + farD));
        float phase = 0.78 + 0.22 * dot(d, normalize(endLightDirection));
        float lit = 0.23 + 0.77 * sunlight * (0.35 + 0.65 * gradient) * phase;
        float density = gas * (0.22 + field * 1.08) * 3.4 * t * (1.0 - t);
        float alpha = 1.0 - exp(-density * (1.8 / float(steps)));
        vec3 source = tint * (0.11 + 1.00 * (field + core * 0.75) * lit);

        // Warm illuminated cloud rims emerge from the actual directional
        // density difference rather than an arbitrary edge-color ramp.
        source += endNebulaRimColor * 4.0 * max(field - nearD, 0.0) * sunlight;
        radiance += trans * alpha * source;
        trans *= 1.0 - alpha;
    }

    color = color * mix(1.0, trans, 0.22) + radiance * endNebulaBrightness;
}
#else
void drawOverworldNebula(inout vec3 color, in vec3 worldPos, in float VoU, in float VoM, in float caveFactor) {
    float elevation = clamp(VoU, 0.0, 1.0);
    float visibility = (1.0 - wetness) * caveFactor * moonVisibility * elevation * pow(1.0 - elevation, 1.5 - clamp(VoM, 0.0, 1.0) * 0.5) * 3.0 * OVERWORLD_NEBULA_BRIGHTNESS;
    const vec3 warmSqrt = overworldNebulaWarmRGB * (overworldNebulaWarmIntensity / 255.0);
    const vec3 coolSqrt = overworldNebulaCoolRGB * (overworldNebulaCoolIntensity / 255.0);

    if (visibility <= 0.0) return;

    vec3 d = normalize(worldPos);
    vec3 anchor = d * 0.5;

    // Low amplitude, continuous two-scale warp. The ray is bent gently,
    // rather than folding a clipped high-contrast lattice back onto itself.
    vec2 wa = nebulaNoiseRG(nebulaProjectA(anchor) * 0.19 + vec2(0.31, 0.62));
    vec2 wb = nebulaNoiseRG(nebulaProjectB(anchor) * 0.34 + vec2(0.71, 0.12));
    vec3 warp = vec3(wa.g - 0.42, wb.g - 0.42,(wa.r - wb.r) * 1.5) * 0.12;
    vec3 warm = warmSqrt * warmSqrt, cool = coolSqrt * coolSqrt;
    vec3 radiance = vec3(0.0);
    float transmittance = 1.0;

    // Fixed midpoint quadrature through a shallow, spherical sky volume.
    // Preserve angular scale of the reference (radius ~0.5), while depth
    // changes the projected texture coordinates and produces actual layers.
    const int steps = 8;
    const float thickness = 0.18;

    for (int i = 0; i < steps; ++i) {
        float t = (float(i) + 0.5) / float(steps);
        vec3 p = d * (0.41 + thickness * t) + warp * (0.75 + 0.5 * t);
        vec2 uvA = nebulaProjectA(p) + vec2(0.27, 0.61);
        vec2 uvB = nebulaProjectB(p) + vec2(0.57, 0.14);
        vec2 uvC = nebulaProjectC(p) + vec2(0.13, 0.83);
        float baseRaw = nebulaNoise(uvA * 0.125, 1);
        float midRaw = nebulaNoise(uvB * 0.50 + vec2(0.018, -0.012) * (baseRaw - 0.42), 0);
        float detailRaw = nebulaNoise(uvC * 2.0 + vec2(0.035, -0.028) * (midRaw - 0.5), 0);

        // Original offsets and multiplicative structure. The R channel has
        // narrow dynamic range: expand gently around its actual mean.
        float baseOctave = max(baseRaw - 0.2, 0.0);
        float midOctave = max(0.5 + (midRaw - 0.5) * 2.8 - 0.175, 0.0);
        float detailOctave = max(0.5 + (detailRaw - 0.5) * 2.0 - 0.075, 0.0);
        float field = (0.25 + 0.75 * baseOctave) * midOctave * (0.25 + 0.75 * detailOctave) * 4.0;

        // Fine, decorrelated erosion is deliberately weak; preserve wisps
        // instead of producing high-contrast checkerboard cells.
        vec2 fineSample = nebulaNoiseRG(nebulaProjectA(p) * 4.1 + vec2(0.41, 0.19));
        float fine = fineSample.r;
        float erosion = (fine - 0.5) * 0.24 + (fineSample.g - 0.42) * 0.075;

        // Sample the coarse field toward a fixed virtual light direction.
        // This is a continuous local density gradient, not a second march.
        float litBase = nebulaNoise(uvA * 0.125 + vec2(0.0034, 0.0021), 1);
        float shade = clamp(0.50 + (baseRaw - litBase) * 5.0, 0.0, 1.0);
        float cloud = smoothstep(0.17, 0.60, field + erosion);
        float dust = smoothstep(0.27, 0.60, baseRaw) * (1.0 - smoothstep(0.38, 0.52, midRaw));
        float edge = smoothstep(0.16, 0.42, field) * (1.0 - smoothstep(0.42, 0.74, field));
        float envelope = 4.0 * t * (1.0 - t);
        float density = (0.04 + cloud * 0.72 + dust * 0.58) * envelope;
        float ion = smoothstep(0.41, 0.72, baseRaw + 0.9 * (detailRaw - 0.5));
        vec3 gas = mix(warm, cool, ion);

        // Broad emission and narrow bright boundaries, with absorbing dust.
        float filaments = edge * smoothstep(0.46, 0.58, detailRaw + 0.4 * (fine - 0.5) + 0.06 * (fineSample.g - 0.42));
        vec3 source = gas * (0.035 + (0.10 + 0.20 * shade) * cloud) * (1.0 - 0.72 * dust);
        source += mix(gas, vec3(dot(gas, vec3(0.333333))), 0.20) * filaments * (0.07 + 0.30 * shade);
        float alpha = 1.0 - exp(-density * (2.0 / float(steps)));
        radiance += transmittance * alpha * source;
        transmittance *= 1.0 - alpha;
    }

    color += radiance * visibility;
}
#endif
#endif
