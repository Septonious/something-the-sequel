#ifndef SOLAS_END_NEBULA_SYSTEM
#define SOLAS_END_NEBULA_SYSTEM

#include "/lib/atmosphere/endGas.glsl"
#include "/lib/atmosphere/endEvents.glsl"
#include "/lib/atmosphere/endGasMotion.glsl"
#include "/lib/atmosphere/brightStar.glsl"

#ifndef END_GAS_PERSISTENT
struct EndNebulaEvent {
    vec4 axisAge;
    vec4 evolution;
    vec4 tintSeed;
    vec4 timers;
};
#endif

// Every event instances the same gas field in its own immutable frame. An
// expanded remnant must never become the background pattern at its location.
mat3 endGasEventFrame(float seed) {
    float angle = seed * 6.28318530718 + 1.173;
    float height = fract(seed * 7.137 + 0.217) * 1.6 - 0.8;
    float horizontal = sqrt(max(1.0 - height * height, 0.0));
    vec3 axis = vec3(cos(angle) * horizontal, height, sin(angle) * horizontal);
    vec3 tangent = normalize(cross(vec3(0, 1, 0), axis));
    vec3 bitangent = cross(axis, tangent);
    float twist = seed * 11.737 + 0.67;
    tangent = tangent * cos(twist) + bitangent * sin(twist);
    return mat3(tangent, cross(axis, tangent), axis);
}

vec3 endGasMaterialDirection(vec3 local, float radius, float seed) {
    float advection = 0.46 / max(radius, 0.02);
    vec3 material = normalize(vec3(local.xy * advection,
                                  1.0 + (local.z - 1.0) * advection));
    return endGasEventFrame(seed) * material;
}

float endGasEnvelope(float distanceFromSource, float front, float radius, float width) {
    // Compact trailing support. There is exactly zero gas ahead of the front;
    // a symmetric Gaussian would reveal a faint finished cloud in advance.
    float behind = (front - distanceFromSource) / max(width, 0.0001);
    float envelope = smoothstep(0.0, 0.40, behind)
                   * (1.0 - smoothstep(1.0, 2.4, behind));
    return envelope * smoothstep(radius * 0.12, radius * 0.45, distanceFromSource);
}

// Four diffraction rays belong to the emitting star, not to the gas renderer.
// Once excitation ends, it uses the native large-star profile in the same pool.
vec3 endGasStar(vec3 d, EndNebulaEvent event, float footprint, float retention) {
    vec3 axis = event.axisAge.xyz;
    float radiusSquared = max(2.0 * (1.0 - dot(d, axis)), 0.0);
    if (radiusSquared > 0.36) return vec3(0.0);
    bool isLive = event.evolution.w < 1.5 && endFlashIntensity > 0.0;
    float progress = event.evolution.z;
    float burst = isLive ? exp2(-progress * 5.0) * (1.0 - smoothstep(0.72, 1.0, progress)) : 0.0;
    float ignition = isLive ? 1.0 - smoothstep(0.012, 0.095, progress) : 0.0;
    float quiescent = isLive ? smoothstep(0.60, 1.0, progress) : 1.0;
    quiescent *= retention;
    vec3 reference = abs(axis.y) < 0.9 ? vec3(0, 1, 0) : vec3(1, 0, 0);
    vec3 tangent = normalize(cross(reference, axis));
    vec2 local = vec2(dot(d, tangent), dot(d, cross(axis, tangent)));
    vec3 flash = vec3(0.0);
    // Cooled stars retain the native bright-star profile below. Their burst
    // terms are exactly zero, so do not evaluate the old flash arms and halo.
    if (burst > 0.0 || ignition > 0.0) {
        vec2 twinkle = sin(progress * vec2(431.0, 173.0));
        float flicker = 1.0 - dot(twinkle * twinkle, vec2(0.20, 0.12)) * exp2(-progress * 3.0);
        // The initial core, halo and diffraction arms are 1.5 times wider.
        const float burstScale = 1.5;
        vec2 armLength = (vec2(0.035, 0.030) + vec2(0.205, 0.175) * sqrt(burst))
                       * (burst * burstScale);
        armLength = max(armLength, vec2(0.0001));
        vec2 taper = max(1.0 - abs(local) / armLength, vec2(0.0));
        vec2 width = (vec2(0.00025) + taper * taper * taper * (0.010 * burst)) * burstScale;
        vec2 resolved = sqrt(width * width + vec2(footprint * footprint * 0.36));
        vec2 across = local.yx / resolved;
        vec2 arms = exp2(-across * across) * taper * taper * width / resolved;
        float sourceRadius = (0.0012 + 0.0053 * burst) * burstScale;
        float resolvedRadius = max(sourceRadius, footprint * 0.60);
        float core = exp2(-radiusSquared / (resolvedRadius * resolvedRadius));
        core *= min(1.0, sourceRadius * sourceRadius / (resolvedRadius * resolvedRadius));
        float halo = exp2(-radiusSquared / (0.0072 * burstScale * burstScale)) * (3.2 * ignition);
        vec3 hot = mix(event.tintSeed.rgb, vec3(maxOf(event.tintSeed.rgb)), 0.72);
        flash = hot * ((core * 12.0 + (arms.x + arms.y) * 7.0) * burst * flicker + halo);
    }
    vec3 quiet = mix(endNebulaGoldColor, endNebulaGreenColor, event.tintSeed.a);
    quiet = mix(quiet, vec3(0.84, 0.90, 0.98), 0.88);
    float quietRows = floor(100.0 * STAR_SCALE * 0.5 / 0.6 + 0.5);
    float quietScale = quietRows / 3.14159265359;
    float quietAA = clamp(footprint * quietScale * 0.60, 0.003, 0.18);
    // Fade radiance without shrinking the arms into an ordinary point star.
    // The rank stays in the bright population, even as the event gets older.
    float quietRank = mix(0.80, 0.95, event.tintSeed.a);
    quiet *= brightStarProfile(local * quietScale, quietAA, quietRank)
           * (1.5625 * (STAR_BRIGHTNESS / 2.5)) * quiescent;
    return flash * END_FLASH_BRIGHTNESS + quiet;
}

// Accumulate optical mass and its source term, then perform one integral.
// Overlapping ejecta do not depend on event order or keep HDR flash history.
void accumulateEndGas(inout vec3 sourceSum, inout float opticalDepth,
                      vec4 gas, float mass, vec3 tint, float excitation) {
    float tau = max(gas.r * mass, 0.0) * 2.4;
    vec3 source = endGasSource(gas, tint, excitation);
    sourceSum += source * tau;
    opticalDepth += tau;
}

void renderEndNebula(inout vec3 color, out vec3 eventStars, vec3 direction, float footprint) {
    vec3 d = normalize(direction);
    eventStars = vec3(0.0);
    if (footprint <= 0.0) footprint = max(length(dFdx(d)), length(dFdy(d)));
    vec3 sourceSum = vec3(0.0);
    float opticalDepth = 0.0;
    vec4 background = vec4(0.0);
    #ifdef END_NEBULA
    background = sampleEndGas(d, footprint);
    #if defined END_GAS_PERSISTENT && defined END_FLASH_SKY
    // Displaced background gas is permanently cleared in the small persistent
    // mask. Ejecta always samples the pristine field and cannot refill it.
    background.rg *= sampleEndGasBackgroundMask(endGasSampler, d);
    #endif
    #endif

    #ifdef END_FLASH_SKY
    #ifdef END_GAS_PERSISTENT
    for (int slot = 0; slot < END_EVENT_CAPACITY; slot++) {
        EndNebulaEvent event = endNebulaEvents[slot];
        if (event.evolution.w == 0.0) continue;
    #else
    for (int slot = 0; slot < 1 && endFlashIntensity > 0.0; slot++) {
        float progress = clamp(endFlashProgress, 0.0, 1.0);
        float expansion = pow(clamp((progress - 0.035) / 0.965, 0.0, 1.0), 0.65);
        EndNebulaEvent event = EndNebulaEvent(
            vec4(normalize(mat3(gbufferModelViewInverse) * getEndFlashViewDirection()), 0.0),
            vec4(mix(endGasBirthRadius, endGasBurstRadius, expansion),
                 mix(0.022, endGasBurstWidth, expansion), progress, 1.0),
            vec4(endFlashTint, 0.0), vec4(0.0));
    #endif
        float offAge = event.timers.x;
        bool isLive = event.evolution.w < 1.5 && endFlashIntensity > 0.0;
        float retention = exp2(-offAge / 32.0) * (1.0 - smoothstep(150.0, 180.0, offAge));
        if (retention <= 0.0 && !isLive) continue;
        float alignment = clamp(dot(d, event.axisAge.xyz), -1.0, 1.0);
        float radiusSquared = max(2.0 * (1.0 - alignment), 0.0);
        float radius = event.evolution.x;
        float width = event.evolution.y;
        // The opening star is wider than its newly born gas cloud.
        eventStars += endGasStar(d, event, footprint, retention);
        float reach = radius * 1.22;
        if (radiusSquared > reach * reach) continue;

        float distanceFromSource = sqrt(radiusSquared);
        float launch = smoothstep(0.035, 0.12, event.evolution.z);
        if (launch <= 0.0) continue;
        vec3 reference = abs(event.axisAge.y) < 0.9 ? vec3(0, 1, 0) : vec3(1, 0, 0);
        vec3 tangent = normalize(cross(reference, event.axisAge.xyz));
        vec3 local = vec3(dot(d, tangent), dot(d, cross(event.axisAge.xyz, tangent)), alignment);
        float front = endGasFront(local.xy, radius, event.tintSeed.a);
        if (distanceFromSource >= front) continue;
        float envelope = endGasEnvelope(distanceFromSource, front, radius, width);
        if (envelope <= 0.0) continue;

        // Backtrace material coordinates, not a static final cloud mask.
        // The small launch radius is filtered using its larger footprint.
        float advection = 0.46 / max(radius, 0.02);
        vec3 gasDirection = endGasMaterialDirection(local, radius, event.tintSeed.a);
        vec4 gas = sampleEndEjecta(gasDirection, footprint * advection);
        float mass = envelope * launch * retention * 2.0;
        // Spherical expansion dilutes the same injected mass after the flash.
        mass *= min(1.0, endGasBurstRadius * endGasBurstRadius / max(radius * radius, 0.0001));
        float cooling = isLive ? exp2(-event.evolution.z * 3.0)
                      * (1.0 - smoothstep(0.65, 1.0, event.evolution.z)) : 0.0;
        vec3 hotTint = mix(event.tintSeed.rgb, vec3(maxOf(event.tintSeed.rgb)), 0.20);
        accumulateEndGas(sourceSum, opticalDepth, gas, mass, hotTint,
                          cooling * END_FLASH_BRIGHTNESS * 1.10);

    }
    #endif

    #ifdef END_NEBULA
    accumulateEndGas(sourceSum, opticalDepth, background, endNebulaBrightness, vec3(0.0), 0.0);
    #endif
    float transmittance = exp2(-opticalDepth * 1.442695);
    vec3 source = sourceSum / max(opticalDepth, 0.000001);
    color = color * mix(1.0, transmittance, 0.22) + source * (1.0 - transmittance);
}

#endif
