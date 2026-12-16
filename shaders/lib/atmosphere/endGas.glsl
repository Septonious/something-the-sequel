#ifndef SOLAS_END_GAS
#define SOLAS_END_GAS

#include "/lib/atmosphere/endGasDetail.glsl"

#ifdef END_GAS_CACHE
uniform sampler2D endGasSampler;
#include "/lib/atmosphere/endGasAtlas.glsl"

vec4 sampleEndGasBase(vec3 direction, float footprint) {
    vec4 gas = sampleEndGasAtlasField(endGasSampler, normalize(direction));
    gas.rg *= gas.rg;
    gas.r = mix(gas.r, gas.g, smoothstep(0.004, 0.018, footprint));
    return gas;
}
#else
#include "/lib/atmosphere/endGasField.glsl"

vec4 sampleEndGasBase(vec3 direction, float footprint) {
    vec4 gas = evaluateEndGasField(normalize(direction));
    gas.rg *= gas.rg;
    gas.r = mix(gas.r, gas.g, smoothstep(0.004, 0.018, footprint));
    return gas;
}
#endif

vec4 sampleEndGas(vec3 direction, float footprint) {
    return applyEndGasDetail(sampleEndGasBase(direction, footprint), direction, footprint);
}

vec4 sampleEndEjecta(vec3 direction, float footprint) {
    vec4 gas = sampleEndGasBase(direction, footprint);
    // An exploding source emits material even when its immutable material
    // frame happens to fall in a sparse part of the background field. The
    // authored coherent folds supply that body, rather than a uniform glow.
    float fold = endGasDetailSample(normalize(direction), 0.42, vec3(0.31, 0.73, 0.19));
    float body = pow(max(0.55 + fold * 14.0, 0.0), 2.0) * 0.10 + 0.004;
    gas.rg += vec2(body);
    gas.b = max(gas.b, clamp(0.56 + fold * 3.0, 0.25, 0.85));
    return applyEndGasDetail(gas, direction, footprint);
}

// Shared optical-depth and illumination model for background and injected gas.
// Each caller supplies mass and transient excitation, never a separate texture.
vec3 endGasTint(vec4 gas) {
    // Broad, continuous abundance mixing. A narrow smoothstep turned the
    // authored colour field into separate rust/green regions with hard rims.
    float abundance = gas.a - endNebulaGreenThreshold;
    float transition = max(endNebulaGreenTransition, 0.001);
    float green = abundance * inversesqrt(abundance * abundance + transition * transition);
    float coreGlow = gas.b * (1.0 - gas.g);
    vec3 dust = mix(endNebulaDustColor, endNebulaRustColor, smoothstep(0.04, 0.24, gas.g) * 0.68);
    vec3 warm = mix(dust, endNebulaGoldColor, coreGlow);
    vec3 cool = mix(endNebulaGreenColor, endNebulaOliveColor, 0.35 + coreGlow * 0.40);
    return mix(warm, cool, green);
}

//Initially pink gas cloud flying from the supernova source, then cooling and turning into the regular green and brown colors
vec3 endGasSource(vec4 gas, vec3 excitationColor, float excitation) {
    vec3 tint = endGasTint(gas) * END_NEBULA_BRIGHTNESS;
    vec3 radiance = tint * (0.12 + gas.b * 0.50);
    float litWisp = gas.b * smoothstep(0.01, 0.08, gas.r) * (1.0 - smoothstep(0.08, 0.28, gas.r));
    radiance += endNebulaRimColor * pow(litWisp, 1.25) * 0.125;
    // Excitation illuminates the same layered gas. A uniform HDR source
    // erased its dark lanes and flattened the denser clouds during flashes.
    radiance += excitationColor * (max(excitation, 0.0) * (0.18 + gas.b * 0.82)) * 2.0;
    return radiance;
}

#endif
