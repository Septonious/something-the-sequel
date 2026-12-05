else if (material2 == 301) { // Iron, Gold, Emerald, Diamond, Copper & Plates
    smoothness = mix(0.48, 0.82, lAlbedo);
    metalness = max(metalness, mix(0.72, 0.90, lAlbedo));
} else if (material2 == 299) {
    smoothness = pow3(lAlbedo) * 0.65;
    subsurface = 0.6;
}