else if (material2 == 307 || material2 == 308) { //Prismarine
    float polish = 0.55 * surfacePolish + 0.45 * albedo.b;
    smoothness = material2 == 308 ? mix(0.05, 0.19, polish) : mix(0.08, 0.32, polish);
}