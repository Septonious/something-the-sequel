#ifndef SOLAS_END_GAS_ATLAS
#define SOLAS_END_GAS_ATLAS

const ivec2 END_GAS_FIELD_SIZE = ivec2(2048, 1024);
const ivec2 END_GAS_MASK_SIZE = ivec2(512, 256);
// Four 512x64 latitude bands share one 2048x64 strip below the pristine field.
// This adds 0.52 MB to the existing RGBA8 image without another image binding.
const int END_GAS_MASK_BAND_HEIGHT = 64;

vec2 endGasDirectionUV(vec3 direction) {
    vec3 d = normalize(direction);
    float longitude = dot(d.xz, d.xz) > 0.00000001 ? atan(d.z, d.x) : 0.0;
    return vec2(longitude * 0.15915494309 + 0.5,
                asin(clamp(d.y, -1.0, 1.0)) * 0.31830988618 + 0.5);
}

vec3 endGasAtlasDirection(vec2 uv) {
    vec2 angles = (uv - 0.5) * vec2(6.28318530718, 3.14159265359);
    float latitudeCos = cos(angles.y);
    return vec3(cos(angles.x) * latitudeCos, sin(angles.y), sin(angles.x) * latitudeCos);
}

ivec2 endGasMaskAddress(ivec2 logicalPixel) {
    int x = (logicalPixel.x % END_GAS_MASK_SIZE.x + END_GAS_MASK_SIZE.x) % END_GAS_MASK_SIZE.x;
    int y = clamp(logicalPixel.y, 0, END_GAS_MASK_SIZE.y - 1);
    return ivec2(x + (y / END_GAS_MASK_BAND_HEIGHT) * END_GAS_MASK_SIZE.x,
                 END_GAS_FIELD_SIZE.y + y % END_GAS_MASK_BAND_HEIGHT);
}

vec4 sampleEndGasAtlasField(sampler2D atlas, vec3 direction) {
    vec2 uv = endGasDirectionUV(direction);
    vec2 fieldSize = vec2(END_GAS_FIELD_SIZE);
    vec2 atlasSize = vec2(textureSize(atlas, 0));
    uv.y = clamp(uv.y, 0.5 / fieldSize.y, 1.0 - 0.5 / fieldSize.y);
    // Keep the bottom field texel's interpolation support out of the mask.
    uv *= fieldSize / atlasSize;
    if (uv.x < 0.5 / fieldSize.x || uv.x > 1.0 - 0.5 / fieldSize.x) {
        vec4 a = textureLod(atlas, vec2(1.0 - 0.5 / fieldSize.x, uv.y), 0.0);
        vec4 b = textureLod(atlas, vec2(0.5 / fieldSize.x, uv.y), 0.0);
        return mix(a, b, fract(uv.x * fieldSize.x + 0.5));
    }
    return textureLod(atlas, uv, 0.0);
}

float sampleEndGasBackgroundMask(sampler2D atlas, vec3 direction) {
    vec2 uv = endGasDirectionUV(direction);
    vec2 logical = uv * vec2(END_GAS_MASK_SIZE) - 0.5;
    logical.y = clamp(logical.y, 0.0, float(END_GAS_MASK_SIZE.y - 1));
    ivec2 base = ivec2(floor(logical));
    vec2 fraction = fract(logical);
    bool longitudeSeam = base.x < 0 || base.x >= END_GAS_MASK_SIZE.x - 1;
    bool bandSeam = base.y < END_GAS_MASK_SIZE.y - 1
                 && base.y % END_GAS_MASK_BAND_HEIGHT == END_GAS_MASK_BAND_HEIGHT - 1;
    if (!longitudeSeam && !bandSeam) {
        // Gather at the center of this quad so hardware coordinate rounding
        // cannot select the next quad when a fractional weight approaches one.
        vec2 atlasPixel = vec2(endGasMaskAddress(base)) + 1.0;
        vec4 taps = textureGather(atlas, atlasPixel / vec2(textureSize(atlas, 0)), 0).wzxy;
        return mix(mix(taps.x, taps.y, fraction.x), mix(taps.z, taps.w, fraction.x), fraction.y);
    }
    // A band join is an atlas seam, not a discontinuity in the sky. Explicit
    // interpolation is only needed there and at the wrapped longitude edge.
    float a = texelFetch(atlas, endGasMaskAddress(base), 0).r;
    float b = texelFetch(atlas, endGasMaskAddress(base + ivec2(1, 0)), 0).r;
    float c = texelFetch(atlas, endGasMaskAddress(base + ivec2(0, 1)), 0).r;
    float e = texelFetch(atlas, endGasMaskAddress(base + ivec2(1, 1)), 0).r;
    return mix(mix(a, b, fraction.x), mix(c, e, fraction.x), fraction.y);
}

#endif
