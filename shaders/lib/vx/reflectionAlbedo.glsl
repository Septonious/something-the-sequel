// Sample the Minecraft atlas at a verified world-space hit. UV rectangles use integer texels.
float reflectionHitAlpha = -1.0;

vec3 reflectionHitAlbedo(sampler2D atlas, ivec3 face, vec3 hitPos, uint word, float footprint) {
    giReflectionTextureValid = false;
    reflectionHitAlpha = -1.0;
    vec3 fallback = giVoxelAlbedo(word);
    vec2 low, high, uv;
    bool tinted = false;

    if (reflectionQuadIndex != 0xffffffffu) {
        uint index = reflectionQuadIndex;
        ivec3 address = ivec3(int(index & 63u) * GI_QUAD_STRIDE, int((index >> 6u) & 63u), int(index >> 12u) + giQuadHalf(frameCounter + GI_QUAD_REFRESH));
        uint lo = texelFetch(quadHashSampler, address + ivec3(13, 0, 0), 0).r;
        uint hi = texelFetch(quadHashSampler, address + ivec3(14, 0, 0), 0).r;
        low = vec2(lo & 65535u, lo >> 16u);
        high = vec2(hi & 65535u, hi >> 16u);
        uv = reflectionQuadUV;
    } else {
        uint sprite = texelFetch(voxelGiSampler, ivec3(VOXEL_VOLUME_SIZE * 3 + giHitOwner.x * 3 + (face.y > 0 ? 0 : (face.y < 0 ? 1 : 2)), giHitOwner.yz), 0).r;

        if (sprite == 0u) return fallback;
        low = vec2((sprite >> 17u) & 8191u,(sprite >> 4u) & 8191u);
        high = low + float(1u << (sprite & 15u));
        vec3 local = clamp(hitPos - vec3(giHitOwner), 0.0, 1.0);
        uv = face.y != 0 ? vec2(local.x, face.y > 0 ? local.z : 1.0 - local.z) : vec2(face.x != 0 ? (face.x > 0 ? 1.0 - local.z : local.z) : (face.z > 0 ? local.x : 1.0 - local.x), 1.0 - local.y);
        tinted = ((sprite >> 30u) & 1u) != 0u;
    }

    vec2 size = vec2(textureSize(atlas, 0));
    vec2 extent = high - low;

    if (any(lessThan(extent, vec2(1.0))) || any(greaterThan(high, size))) return fallback;

    // Use the nearest available mip, only if the rectangle is aligned to that mip.
    int lod = int(clamp(floor(log2(max(footprint * max(extent.x, extent.y), 1.0))), 0.0, min(4.0, floor(log2(min(extent.x, extent.y))))));
    int scale = 1 << lod;

    if (any(notEqual(ivec2(low) % scale, ivec2(0))) || any(notEqual(ivec2(high) % scale, ivec2(0)))) {
        lod = 0;
        scale = 1;
    }

    vec2 mipLow = low / float(scale), mipHigh = high / float(scale);
    vec2 texel = clamp(mix(mipLow, mipHigh, clamp(uv, 0.0, 1.0)), mipLow + 0.5, mipHigh - 0.5);
    vec4 colour = textureLod(atlas, texel * float(scale) / size, float(lod));
    reflectionHitAlpha = colour.a;

    if (colour.a < 0.1) return fallback;

    if (tinted) {
        vec3 average = textureLod(atlas,(low + high) * 0.5 / size, min(4.0, floor(log2(min(extent.x, extent.y))))).rgb;
        colour.rgb *= clamp(pow(fallback, vec3(1.0 / 2.2)) / max(average, vec3(1.0 / 127.0)), 0.0, 1.0);
    }

    giReflectionTextureValid = true;
    return pow(colour.rgb, vec3(2.2));
}
