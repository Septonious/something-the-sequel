#include "/lib/common.glsl"
layout(local_size_x = 64) in;
const ivec3 workGroups = ivec3(1, 1, 1);
#if defined GI && defined GI_DYNAMIC_LIGHTS
#include "/lib/vx/giMovingPixels.glsl"
#define GI_MOVING_ACCESS
#include "/lib/vx/giMovingBuffer.glsl"
#include "/lib/vx/giMovingSeen.glsl"
shared float prefix[64];
shared float totalFlux;

// CDF over contiguous groups of tiles, followed by exact selection within a tile.
bool movingChoose(float u, ivec2 base, ivec2 tiles, int chunk, out ivec2 p, out vec3 weighted) {
    p = ivec2(0);
    weighted = vec3(0.0);

    if (totalFlux <= 0.0) return false;
    float target = min(u * totalFlux, totalFlux * (1.0 - 1e-7));
    int group = 0;

    while (group < 63 && target >= prefix[group])++ group;
    float cdf = group > 0 ? prefix[group - 1] : 0.0;
    float w = 0.0;
    int chosen = -1;

    for (int i = group * chunk; i < min((group + 1) * chunk, tiles.x * tiles.y); ++i) {
        float a = movingWeights[i];

        if (a > 0.0 && target < cdf + a) {
            chosen = i;
            w = a;

            break;
        }

        cdf += a;
    }

    if (chosen < 0) return false;
    u = clamp((target - cdf) / w, 0.0, 0.99999994);
    float pdfTile = w / totalFlux;
    ivec2 lo, hi;
    giMovingTileBounds(ivec2(chosen % tiles.x, chosen / tiles.x), base, tiles, lo, hi);
    float total = 0.0;

    for (int y = lo.y; y < hi.y; ++y) for (int x = lo.x; x < hi.x; ++x)
        total += giMovingWeight(giMovingPixel(ivec2(x, y)));
    if (total <= 0.0) return false;
    target = min(u * total, total * (1.0 - 1e-7));
    cdf = 0.0;

    for (int y = lo.y; y < hi.y; ++y) for (int x = lo.x; x < hi.x; ++x) {
        ivec2 q = ivec2(x, y);
        vec3 e = giMovingPixel(q);
        float a = giMovingWeight(e);

        if (a > 0.0 && target < cdf + a) {
            p = q;
            weighted = e / max(pdfTile * (a / total) * float(base.x * base.y), 1e-20);

            return true;
        }

        cdf += a;
    }

    return false;
}
#endif

void main() {
#if defined GI && defined GI_DYNAMIC_LIGHTS
    ivec2 base = textureSize(depthtex0, 0), tiles = giMovingTileSize(base);
    int lane = int(gl_LocalInvocationIndex), count = tiles.x * tiles.y, chunk = (count + 63) / 64;
    bool seen = giMovingSeen != 0u;
    barrier();

    if (lane == 0) giMovingSeen = 0u;

    if (!seen) {
        if (lane == 0) movingHeader = vec4(0.0);

        if (lane < giMovingSamples) {
            movingRecords[lane * 2] = vec4(0.0);
            movingRecords[lane * 2 + 1] = vec4(0.0);
        }

        return;
    }

    float sum = 0.0;

    for (int i = lane * chunk; i < min((lane + 1) * chunk, count); ++i) sum += movingWeights[i];
    prefix[lane] = sum;
    barrier();

    if (lane == 0) {
        for (int i = 1; i < 64; ++i) prefix[i] += prefix[i - 1];
        totalFlux = prefix[63];
        movingHeader = vec4(totalFlux, 0.0, 0.0, 0.0);
    }

    barrier();

    if (lane >= giMovingSamples) return;
    ivec2 p;
    vec3 weighted;
    bool valid = movingChoose((float(lane) + 0.5) / float(giMovingSamples), base, tiles, chunk, p, weighted);
    vec4 pos = vec4(0.0);
    vec3 flux = vec3(0.0);

    if (valid) {
        vec4 m = texelFetch(colortex11, p, 0);
        float z = m.r > 0.995 ? giUnpackMovingDepth(m.gb) : texelFetch(depthtex1, p, 0).r;

        if (z > 0.56 && z < 1.0) {
            pos = vec4(giToView(vec3((vec2(p) + 0.5) / vec2(base), z)), 1.0);
            vec2 scale = abs(vec2(gbufferProjectionInverse[0].x, gbufferProjectionInverse[1].y));
            flux = weighted * (4.0 * scale.x * scale.y * giMovingAreaReference / giMovingScale);
        }
    }

    movingRecords[lane * 2] = pos;
    movingRecords[lane * 2 + 1] = vec4(flux, 0.0);
#endif
}
