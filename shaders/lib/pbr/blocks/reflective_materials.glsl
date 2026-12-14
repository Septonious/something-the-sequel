else if (material2 == 301) { // Metal storage blocks and plates
    smoothness = mix(0.68, 0.86, surfacePolish);
    metalness = max(metalness, mix(0.62, 0.80, surfacePolish));
} else if (material2 == 325) { // Diamond, emerald and crystalline storage blocks
    smoothness = mix(0.46, 0.72, surfacePolish);
    metalness = 0.0;
} else if (material2 == 326) { // Lapis: polished mineral, not a conductor
    smoothness = mix(0.24, 0.43, surfacePolish);
    metalness = 0.0;
} else if (material2 == 299) { // Solid ice: a smooth dielectric surface
    smoothness = mix(0.78, 0.88, surfacePolish);
    subsurface = 0.6;
}
