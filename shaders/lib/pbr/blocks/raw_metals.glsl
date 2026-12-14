else if (material2 == 298) { //Raw metal ores
    smoothness = mix(0.16, 0.34, surfacePolish);
    metalness = max(metalness, mix(0.32, 0.48, surfacePolish));
}