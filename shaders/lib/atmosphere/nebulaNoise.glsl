#ifndef SOLAS_NEBULA_NOISE
#define SOLAS_NEBULA_NOISE

// Explicit wrapped bilinear reconstruction: independent of Iris sampler state.
// A gather returns the four unfiltered texels in one texture instruction.
// Handle repeat boundaries explicitly, so neither filtering nor wrap state
// can reintroduce a grid or a discontinuity at the edge of the source image.
float nebulaNoise(vec2 uv, const int channel) {
    ivec2 size = textureSize(noisetex, 0);
    vec2 wrapped = fract(uv);
    vec2 p = wrapped * vec2(size) - 0.5;
    ivec2 i = ivec2(floor(p));
    vec2 f = fract(p);
    vec4 n;

    if (any(lessThan(i, ivec2(0))) || any(greaterThanEqual(i, size - 1))) {
        ivec2 a = (i + size) % size;
        ivec2 b = (a + 1) % size;
        n = vec4(texelFetch(noisetex, a, 0)[channel],
                 texelFetch(noisetex, ivec2(b.x, a.y), 0)[channel],
                 texelFetch(noisetex, ivec2(a.x, b.y), 0)[channel],
                 texelFetch(noisetex, b, 0)[channel]);
    } else {
        // OpenGL gather order is top-left, top-right, bottom-right, bottom-left.
        if (channel == 0) n = textureGather(noisetex, wrapped, 0).wzxy;
        else n = textureGather(noisetex, wrapped, 1).wzxy;
    }

    return mix(mix(n.x, n.y, f.x), mix(n.z, n.w, f.x), f.y);
}

vec2 nebulaNoiseRG(vec2 uv) {
    return vec2(nebulaNoise(uv, 0), nebulaNoise(uv, 1));
}

#endif
