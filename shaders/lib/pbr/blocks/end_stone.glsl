else if (material2 == 305) { // End stone and its brick variants
    // Complementary's texture-dependent polish: bright grains reflect more
    // strongly, while the dark pores stay rough. Keep dielectric Fresnel.
    smoothness = 0.65 * pow4(clamp(albedo.r, 0.0, 1.0));
}
