else if (material2 == 298) { //Raw metal ores
    smoothness = mix(0.28, 0.50, lAlbedo);
    metalness = max(metalness, 0.65);
}