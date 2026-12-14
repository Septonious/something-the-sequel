#ifndef SOLAS_END_GAS
#define SOLAS_END_GAS

#include "/lib/atmosphere/endGasDetail.glsl"

#ifdef END_GAS_CACHE
uniform sampler2D endGasSampler;
#include "/lib/atmosphere/endGasAtlas.glsl"

vec4 sampleEndGas(vec3 direction, float footprint) {
    vec4 gas = sampleEndGasAtlasField(endGasSampler, normalize(direction));
    gas.rg *= gas.rg;
    gas.r = mix(gas.r, gas.g, smoothstep(0.004, 0.018, footprint));
    return applyEndGasDetail(gas, direction, footprint);
}
#else
#include "/lib/atmosphere/endGasField.glsl"

vec4 sampleEndGas(vec3 direction, float footprint) {
    vec4 gas = evaluateEndGasField(normalize(direction));
    gas.rg *= gas.rg;
    gas.r = mix(gas.r, gas.g, smoothstep(0.004, 0.018, footprint));
    return applyEndGasDetail(gas, direction, footprint);
}
#endif

// Shared optical-depth and illumination model for background and injected gas.
// Each caller supplies mass and transient excitation, never a separate texture.
vec3 endGasTint(vec4 gas) {
    // Broad, continuous abundance mixing. A narrow smoothstep turned the
    // authored colour field into separate rust/green regions with hard rims.
    float abundance = gas.a - endNebulaGreenThreshold;
    float transition = max(endNebulaGreenTransition, 0.001);
    float green = 0.5 + 0.5 * abundance
                * inversesqrt(abundance * abundance + transition * transition);
    float edgeLight = gas.b * (1.0 - smoothstep(0.08, 0.45, gas.g));
    vec3 dust = mix(endNebulaDustColor, endNebulaRustColor, smoothstep(0.06, 0.35, gas.g));
    vec3 warm = mix(dust, endNebulaGoldColor, edgeLight * 0.38);
    vec3 cool = mix(endNebulaGreenColor, endNebulaOliveColor, 0.35 + edgeLight * 0.40);
    return mix(warm, cool, green * 0.80);
}

vec3 endGasSource(vec4 gas, vec3 excitationColor, float excitation) {
    vec3 tint = endGasTint(gas);
    vec3 radiance = tint * (0.14 + gas.b * 0.62);
    float litWisp = gas.b * smoothstep(0.01, 0.08, gas.r)
                    * (1.0 - smoothstep(0.08, 0.28, gas.r));
    radiance += endNebulaRimColor * litWisp * 0.10;
    // Excitation illuminates the same layered gas. A uniform HDR source
    // erased its dark lanes and flattened the denser clouds during flashes.
    radiance += excitationColor * (max(excitation, 0.0) * (0.18 + gas.b * 0.82));
    return radiance;
}

#endif
