else if (material2 == 314) { // Other Planks
    smoothness = mix(0.025, 0.095, surfacePolish * surfacePolish);
} else if (material2 == 315) { // Dark Oak & Spruce Planks
    smoothness = mix(0.035, 0.12, surfacePolish * surfacePolish);
}