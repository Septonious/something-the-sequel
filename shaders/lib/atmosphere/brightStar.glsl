#ifndef SOLAS_BRIGHT_STAR
#define SOLAS_BRIGHT_STAR

// The sparse bright-star population and cooled supernova remnants share
// one four-arm profile. Angular scale is supplied by the caller.
float brightStarProfile(vec2 local, float aa, float rank) {
    float radius = mix(0.025, 0.045, rank);
    vec2 q = abs(local);
    float dist = length(local);
    float axial = max(q.x, q.y), crossWidth = min(q.x, q.y);
    float armLength = 0.15 + 0.50 * rank * rank;
    float width = 0.0045 + 0.011 * (1.0 - clamp(axial / armLength, 0.0, 1.0));
    float spike = (1.0 - smoothstep(width, width + aa, crossWidth)) * pow(max(1.0 - axial / armLength, 0.0), 1.15);
    spike *= min(1.0, width / max(aa, 0.001));
    float core = 1.0 - smoothstep(max(0.0, radius - aa), radius + aa, dist);
    float coverage = min(1.0, pow(radius / max(aa, 0.001), 2.0));
    float glow = exp2(-dist * dist * 105.0) * 0.20 + exp2(-dist * dist * 550.0) * 0.11;
    float edge = 1.0 - smoothstep(0.44, 0.50, axial);
    return (core * coverage + spike + glow) * edge;
}

#endif
