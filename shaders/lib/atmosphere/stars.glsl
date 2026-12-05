#ifndef SOLAS_STARS
#define SOLAS_STARS
float getStarNoise(vec2 pos) {
    vec3 p3 = fract(vec3(pos.xyx) * vec3(0.1031, 0.1030, 0.0973));
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

vec3 getStarColor(float value) {
    if (value < 0.50) return vec3(0.68, 0.80, 1.00);

    if (value < 0.74) return vec3(0.84, 0.90, 1.00);

    if (value < 0.95) return vec3(1.00, 0.98, 0.92);

    if (value < 0.97) return vec3(1.00, 0.86, 0.64);
    return vec3(1.00, 0.68, 0.46);
}

// A second, sparser angular grid lets bright stars have long diffraction arms
// without increasing the size of ordinary stars or crossing grid boundaries.
vec2 starCell(float latitude, float longitude, float rows, out vec2 local) {
    float lat = latitude * rows;
    float row = clamp(floor(lat), 0.0, rows - 1.0);
    float rowLat = ((row + 0.5) / rows - 0.5) * 3.14159265359;
    float cols = max(1.0, floor(2.0 * rows * cos(rowLat) + 0.5));
    float col = fract(longitude) * cols;
    local = vec2(fract(col) - 0.5, lat - row - 0.5);
    return vec2(floor(col), row);
}

void drawStars(inout vec3 color, in vec3 worldPos, in vec3 sunVec, in float VoU, in float VoS, in float caveFactor, in float atmosphereHardMixFactor, in float occlusion, float size, float footprintOverride) {
    #ifdef OVERWORLD
    float spaceFactor = clamp(cameraPosition.y / KARMAN_LINE, 0.0, 1.0);
    float visibility = fmix((1.0 - sunVisibility) * (1.0 - wetness) * sqrt(max(VoU, 0.0)), 1.0 - atmosphereHardMixFactor, spaceFactor) * (1.0 - occlusion) * caveFactor;
    #else
    float visibility = 1.25;
    #endif
    vec3 d = normalize(worldPos);
    float latitude = asin(clamp(d.y, -1.0, 1.0)) / 3.14159265359 + 0.5;
    float longitude = atan(d.z, d.x + 1e-12) / 6.28318530718 + 0.5;

    // Reflection capture may update only a subset of pixels; use a fixed
    // angular footprint there instead of undefined derivatives in divergent flow.
    float angularFootprint = footprintOverride;

    if (footprintOverride <= 0.0) angularFootprint = max(length(dFdx(d)), length(dFdy(d))) / 3.14159265359;

    if (visibility <= 0.0) return;
    float intensity = visibility * visibility * (STAR_BRIGHTNESS / 2.5);
    float rows = floor(640.0 * STAR_SCALE * size / 0.6 + 0.5);
    vec2 local;
    vec2 cell = starCell(latitude, longitude, rows, local);
    float spawn = getStarNoise(cell + vec2(17.0, 53.0));
    #ifdef END
    if (spawn > 0.920) {
    #else
    if (spawn > 0.965) {
    #endif
        float rank = getStarNoise(cell + vec2(233.0, 71.0));
        float tint = getStarNoise(cell + vec2(359.0, 131.0));
        float radius = 0.045 + 0.105 * pow(rank, 2.4);
        float aa = clamp(angularFootprint * rows * 0.60, 0.006, 0.18);
        float core = 1.0 - smoothstep(max(0.0, radius - aa), radius + aa, length(local));
        float coverage = min(1.0, pow(radius / max(aa, 0.001), 2.0));
        float edge = 1.0 - smoothstep(0.44, 0.50, max(abs(local.x), abs(local.y)));
        color += core * coverage * (0.25 + 0.70 * rank * rank) * edge * getStarColor(tint) * intensity;
    }

    rows = floor(100.0 * STAR_SCALE * size / 0.6 + 0.5);
    cell = starCell(latitude, longitude, rows, local) + vec2(1391.0, 769.0);

    if (getStarNoise(cell + vec2(17.0, 53.0)) > 0.984) {
        float rank = getStarNoise(cell + vec2(233.0, 71.0));
        float tint = getStarNoise(cell + vec2(359.0, 131.0));
        float radius = mix(0.025, 0.045, rank);
        float aa = clamp(angularFootprint * rows * 0.60, 0.003, 0.18);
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
        color += (core * coverage + spike + glow) * edge * mix(getStarColor(tint), vec3(1.0), 0.35) * intensity;
    }
}
#endif
