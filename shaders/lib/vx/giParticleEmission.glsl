#ifndef SOLAS_GI_PARTICLE_EMISSION
#define SOLAS_GI_PARTICLE_EMISSION
// Small particle atlas, neutral base texture and tinted sprite (as in Complementary
// IPBR); full block light is additional evidence for colored fireworks.
float giParticleEmission(vec4 raw, vec4 tint, vec2 lm, int atlasWidth) {
    #if MC_VERSION >= 12000
    const int atlasLimit = 1100;
    #else
    const int atlasLimit = 900;
    #endif
    if (atlasWidth >= atlasLimit || raw.a * tint.a <= 0.02) return 0.0;
    vec3 c = raw.rgb * tint.rgb;
    float peak = maxOf(c), low = minOf(c);
    bool gray = max(abs(raw.r - raw.b), abs(raw.b - raw.g)) < 0.025;
    bool colored = maxOf(tint.rgb) - minOf(tint.rgb) > 0.035;
    bool fullbright = lm.x >= 0.92;

    // Complementary-style ender/redstone/crying obsidian and lava recognition.
    bool enderRed = gray && dot(c, c) > 0.25 && c.g < 0.5 && ((c.b > c.r * 1.1 && c.r > 0.3) || c.r > (c.g + c.b) * 3.0);
    bool lava = c.r > 0.83 && c.g > 0.23 && c.b < 0.4;

    // Firework colors may be dark or fully saturated; no sky-light or white-peak gate.
    if (fullbright && gray && colored && peak > 0.035) return 1.0;

    if (enderRed || lava) return 0.35;

    // Untinted white particles are ambiguous, so do not light the scene white.
    return 0.0;
}
#endif
