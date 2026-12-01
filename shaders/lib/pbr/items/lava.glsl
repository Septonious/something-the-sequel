else if (pbrItemId == 12) {
    emission = pow3(lAlbedo) * float(albedo.r > 0.5 && albedo.b < 0.4);
}