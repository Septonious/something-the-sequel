else if (material2 == 320) { // Clean copper and its nonmetallic oxide coating
    float oxide = generatedCopperOxidation(albedo.rgb);
    smoothness = mix(mix(0.62, 0.82, surfacePolish), mix(0.16, 0.31, surfacePolish), oxide);
    metalness = max(metalness, mix(0.72, 0.05, oxide));
}
