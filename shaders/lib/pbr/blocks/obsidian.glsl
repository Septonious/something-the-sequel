else if (material2 == 321 || material == 11) {
    smoothness = mix(0.48, 0.75, lAlbedo);

    if (material == 11) {
        emission = lAlbedo * lAlbedo * 0.5;
    }
}