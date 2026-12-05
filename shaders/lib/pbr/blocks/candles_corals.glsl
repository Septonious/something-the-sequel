else if ((material >= 43 && material <= 59) || (material >= 90 && material <= 94)) {
    emission = pow8(lAlbedo) * 0.05 * (material >= 90 ? 0.25 : 1.0);

    if (material == 56) {
        emission *= float(albedo.r - albedo.g < 0.11);
    }
}