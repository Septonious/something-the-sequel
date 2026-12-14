else if (material2 == 321 || material == 11) {
    smoothness = mix(0.43, 0.61, surfacePolish);

    if (material == 11) {
        emission = lAlbedo * lAlbedo * 0.5;
    }
}