#ifndef SOLAS_VANILLA_EMISSION
#define SOLAS_VANILLA_EMISSION
float vanillaEmissionMask(int id, vec3 c) {
    float p = max(c.r, max(c.g, c.b));

    if (id == 95) return smoothstep(0.18, 0.65, p) * 0.85;

    if (id >= 96 && id <= 99) return smoothstep(0.40, 0.85, c.r) * smoothstep(0.10, 0.38, c.r - c.b) * (id == 96 ? 1.0 : id == 97 ? 0.8 : id == 98 ? 0.5333 : 0.2667);

    // Only the green eye emits; neither the yellow latch nor the dark casing.
    if (id == 100) return smoothstep(0.45, 0.85, c.g) * smoothstep(0.05, 0.3, c.g - c.r) * 0.12;

    if (id == 101) return smoothstep(0.4, 0.8, c.b) * 0.7;

    if (id == 102) return smoothstep(0.40, 0.78, c.g) * smoothstep(0.03, 0.18, c.g - c.r) * 0.4;

    if (id == 103 || id == 104) return smoothstep(0.52, 0.92, p) * 0.07;

    if (id == 105 || id == 106) return smoothstep(0.3, 0.8, p) * 0.067;

    if (id == 107 || id == 142 || id == 143 || id == 144 || id == 145 || id == 146 || id == 149 || id == 150) return smoothstep(0.45, 0.9, p) * smoothstep(0.08, 0.25, abs(c.r - c.b)) * (id == 107 || id == 149 ? 0.4 : id == 142 || id == 150 ? 0.8 : id == 143 || id == 145 ? 0.267 : 0.533);

    if (id == 108) return smoothstep(0.5, 0.9, c.g) * 0.067;

    if (id == 109) return smoothstep(0.65, 0.95, p) * 0.133;

    if (id >= 110 && id <= 124) return 0.0; // invisible light blocks
    if (id >= 125 && id <= 128) return smoothstep(0.45, 0.85, c.g) * float(id - 123) * 0.2;

    if (id >= 129 && id <= 132) return 0.0; // the flame emits, not the candle wax/cake
    if (id >= 133 && id <= 136) return smoothstep(0.25, 0.65, c.b) * smoothstep(0.08, 0.35, c.b - c.g) * (id == 133 ? 0.2 : id == 134 ? 0.467 : id == 135 ? 0.733 : 1.0);

    if (id >= 137 && id <= 140) return smoothstep(0.25, 0.85, p) * (id == 137 ? 0.067 : id == 138 ? 0.133 : id == 139 ? 0.267 : 0.333);

    if (id == 141) return smoothstep(0.1, 0.8, p);

    if (id == 147) return smoothstep(0.45, 0.85, c.r) * smoothstep(0.18, 0.55, c.r - max(c.g, c.b)) * 0.6;

    if (id == 148) return smoothstep(0.55, 0.9, c.r) * smoothstep(0.15, 0.5, c.r - c.b) * 0.87;

    if (id == 83 || id == 84) return smoothstep(0.50, 0.90, c.g) * smoothstep(0.04, 0.24, c.g - c.r) * smoothstep(0.01, 0.20, c.g - c.b) * 0.85;

    return -1.0;
}
#endif
