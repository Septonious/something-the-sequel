// Share the center samples of an 8x8 compute workgroup. Neighboring tiles
// are accessed on demand, so sky and unfiltered pixels incur no halo reads.
const int giTileWidth = int(gl_WorkGroupSize.x);
const int giTileHeight = int(gl_WorkGroupSize.y);
const int giTileStride = giTileWidth + 2;
const int giTileCount = giTileStride * (giTileHeight + 2);
shared vec4 giTileSurface[giTileCount];
shared vec4 giTileLight[giTileCount];
shared vec2 giTileVariance[giTileCount];
#ifdef GI_MATERIAL_NORMALS
shared vec4 giTileMaterialNormals[giTileCount];
#endif
#ifdef END
shared vec4 giTileFlash[giTileCount];
#endif

int giTileIndex(ivec2 localPixel) {
    return localPixel.x + 1 + (localPixel.y + 1) * giTileStride;
}

bool giTileContains(ivec2 localPixel) {
    return all(greaterThanEqual(localPixel, ivec2(-1))) && all(lessThan(localPixel, ivec2(giTileWidth + 1, giTileHeight + 1)));
}

void giLoadShowTile(ivec2 validSize, ivec2 scratch) {
    ivec2 origin = ivec2(gl_WorkGroupID.xy * gl_WorkGroupSize.xy) - 1;

    for (int i = int(gl_LocalInvocationIndex); i < giTileCount; i += giTileWidth * giTileHeight) {
        ivec2 p = origin + ivec2(i % giTileStride, i / giTileStride);
        bool valid = all(greaterThanEqual(p, ivec2(0))) && all(lessThan(p, validSize));
        giTileSurface[i] = valid ? texelFetch(colortex15, p, 0) : vec4(0.0);
        giTileLight[i] = valid ? imageLoad(gi_far_img, p + scratch) : vec4(0.0);
        giTileVariance[i] = valid && abs(giTileSurface[i].g) >= 0.5 ? giVarianceRead(p, frameCounter) : vec2(0.0);
        #ifdef GI_MATERIAL_NORMALS
        vec2 uv = giDepthCoord((vec2(p) + 0.5) / vec2(textureSize(colortex14, 0)));
        ivec2 normalPixel = clamp(ivec2(uv * vec2(textureSize(colortex9, 0))), ivec2(0), textureSize(colortex9, 0) - 1);
        giTileMaterialNormals[i] = valid && abs(giTileSurface[i].g) >= 0.5 ? texelFetch(colortex9, normalPixel, 0) : vec4(0.0);
        #endif
        #ifdef END
        giTileFlash[i] = valid && getEndFlashStrength() > 0.0 ? imageLoad(gi_far_img, giFlashHistoryAddress(p, imageSize(gi_far_img) / ivec2(4, 3), frameCounter)) : vec4(0.0);
        #endif
    }

    barrier();
}
