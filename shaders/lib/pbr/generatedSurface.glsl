#ifndef SOLAS_GENERATED_SURFACE_GLSL
#define SOLAS_GENERATED_SURFACE_GLSL

// Texture brightness modulates polish within each material's own range. The
// previous length(rgb) saturated a neutral texture at only 0.58, turning much
// of the texture into the same highly polished surface. Emission keeps its
// separate legacy brightness calculation in generatedPBR.
float generatedTextureResponse(vec3 albedo) {
    return smoothstep(0.08, 0.92, dot(clamp(albedo, 0.0, 1.0), vec3(0.2126, 0.7152, 0.0722)));
}

float generatedCopperOxidation(vec3 albedo) {
    return smoothstep(0.02, 0.22, max(albedo.g, albedo.b) - albedo.r);
}

// Roughness and conductor coverage are independent. In particular gemstones
// and pearls must not become metals just because they have a polished finish.
void generatedItemSurface(vec3 albedo, int itemId, inout float smoothness, inout float metalness) {
    float polish = generatedTextureResponse(albedo);
    float wood = float(albedo.r > albedo.g * 1.08 && albedo.g > albedo.b * 1.18 && albedo.r < 0.62 && albedo.g < 0.48 && albedo.b < 0.32);
    float surface = 1.0 - wood;
    float roughFinish = 0.0, conductor = 0.0;

    if (itemId == 1502) { // Iron tools, armor and ingots
        roughFinish = mix(0.62, 0.80, polish);
        conductor = 0.72;
    } else if (itemId == 1503) { // Gold; avoid binary high-power brightness masks
        roughFinish = mix(0.68, 0.86, polish);
        conductor = 0.78;
    } else if (itemId == 1504) { // Diamond / emerald tools, armor and gems
        roughFinish = mix(0.50, 0.74, polish);
    } else if (itemId == 1505) { // Pearl / eye: a dielectric coating
        roughFinish = mix(0.42, 0.60, polish);
        surface = 1.0;
    } else if (itemId == 1506 || itemId == 1510) { // Copper, including oxidized variants
        float oxide = generatedCopperOxidation(albedo);
        roughFinish = mix(mix(0.62, 0.82, polish), mix(0.16, 0.31, polish), oxide);
        conductor = mix(0.72, 0.05, oxide);
    } else if (itemId == 1507) { // Utility iron: cast and worked rather than polished
        roughFinish = mix(0.28, 0.48, polish);
        conductor = 0.52;
        surface = 1.0;
    } else if (itemId == 1508) {
        roughFinish = mix(0.68, 0.86, polish);
        conductor = 0.75;
        surface = 1.0;
    } else if (itemId == 1509) { // Gemstone storage blocks
        roughFinish = mix(0.46, 0.72, polish);
        surface = 1.0;
    } else if (itemId == 1511) { // Raw ore: small exposed metal grains
        roughFinish = mix(0.16, 0.34, polish);
        conductor = mix(0.32, 0.48, polish);
        surface = 1.0;
    } else if (itemId == 1512) { // Weathered dark alloy
        roughFinish = mix(0.26, 0.46, polish);
        conductor = 0.58;
    }

    smoothness = max(smoothness, roughFinish * surface);
    metalness = max(metalness, conductor * surface);
}
#endif
