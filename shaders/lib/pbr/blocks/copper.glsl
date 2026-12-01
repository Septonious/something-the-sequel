else if (material2 == 320) { //Copper
    smoothness = mix(0.38, 0.72, lAlbedo);
    metalness = max(metalness, mix(0.55, 0.82, lAlbedo));
}