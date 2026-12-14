#ifndef SOLAS_GI_MOVING_PT
#define SOLAS_GI_MOVING_PT
#define GI_MOVING_ACCESS readonly
#include "/lib/vx/giMovingBuffer.glsl"
bool giMovingActive() {
    return movingHeader.x > 0.0;
}

vec2 giMovingUV(vec3 p) {
    vec2 scale = vec2(gbufferProjectionInverse[0].x, gbufferProjectionInverse[1].y);

    return p.xy / (-p.z * scale) * 0.5 + 0.5 + giJitterUV(frameCounter);
}

bool giMovingScreen(vec2 uv) {
    return all(greaterThan(uv, vec2(0.0))) && all(lessThan(uv, vec2(1.0)));
}

bool giMovingSource(int index, out vec3 pos, out vec3 flux) {
    vec4 source = movingRecords[index * 2];
    pos = source.xyz;
    flux = movingRecords[index * 2 + 1].rgb;

    return source.a > 0.5 && maxOf(flux) > 0.0;
}

// Bounded screen-space segment test. Depth thickness avoids claiming arbitrary
// foreground depth as a solid object stretching to infinity behind it.
float giMovingVisibility(vec3 a, vec3 b, vec3 receiver, vec3 normal) {
    vec3 delta = b - a;
    float len = length(delta);

    if (len <= 0.08) return 1.0;
    ivec2 sz = textureSize(depthtex1, 0);
    float occlusion = 0.0;

    for (int i = 1; i <= 8; ++i) {
        float t = float(i) / 9.0;
        vec3 p = a + delta * t;

        if (p.z >= -0.05) continue;
        vec2 uv = giMovingUV(p);

        if (!giMovingScreen(uv)) continue;
        vec2 pixel = uv * vec2(sz) - 0.5;
        ivec2 base = ivec2(floor(pixel));
        vec2 fraction = fract(pixel);
        float coverage = 0.0;

        // One hardware gather supplies the four unfiltered depths.
        vec4 depths = textureGather(depthtex1, uv, 0).wzxy;

        // Evaluate each depth independently before interpolating its occlusion.
        // Filtering depth itself would invent opaque surfaces at silhouettes.
        for (int j = 0; j < 4; ++j) {
            ivec2 offset = ivec2(j & 1, j >> 1), px = base + offset;

            if (any(lessThan(px, ivec2(0))) || any(greaterThanEqual(px, sz))) continue;
            float z = depths[j];

            if (z <= 0.56 || z >= 1.0) continue;
            vec3 surface = giToView(vec3((vec2(px) + 0.5) / vec2(sz), z));

            // Do not mistake the receiver's own planar surface for a blocker
            // when its projected ray runs nearly parallel to that surface.
            float planeWeight = smoothstep(0.012, 0.035, abs(dot(surface - receiver, normal)));

            if (planeWeight <= 0.0) continue;
            float gap = surface.z - p.z;

            // Do not turn a coarse screen-depth sample into a multi-block slab.
            float thickness = clamp(len / 8.0, 0.20, 0.50);
            float blocker = planeWeight * smoothstep(0.035, 0.085, gap) * (1.0 - smoothstep(thickness * 0.75, thickness, gap));

            // Only fetch source metadata for a potential blocker near the endpoint.
            if (blocker > 0.0) {
                vec3 toSource = surface - b;
                float sourceDistance2 = dot(toSource, toSource);

                // All pixels of a moving emitter model (not only luminous texels)
                // are tagged. The low-sample screen-space connection cannot
                // resolve self-shadowing within that model reliably.
                if (sourceDistance2 < 1.0 && giIsMovingEmitter(texelFetch(colortex11, px, 0).r))
                    blocker *= smoothstep(0.65, 1.0, sqrt(sourceDistance2));
            }

            vec2 w = mix(1.0 - fraction, fraction, vec2(offset));
            coverage += w.x * w.y * blocker;
        }

        // Max instead of repeated multiplication: the same surface can span
        // multiple taps. This avoids artificial dark bands on long segments.
        occlusion = max(occlusion, coverage);

        if (occlusion >= 0.9999) return 0.0;
    }

    return 1.0 - clamp(occlusion, 0.0, 1.0);
}

vec3 giMovingConnect(vec3 p, vec3 geometryNormal, vec3 shadingNormal, vec3 source, vec3 flux) {
    vec3 d = source - p;
    float r2 = dot(d, d);

    if (r2 >= 144.0 || r2 < 0.0025) return vec3(0.0);
    vec3 direction = d * inversesqrt(r2);
    if (dot(geometryNormal, direction) <= 0.0) return vec3(0.0);
    float cosine = max(dot(shadingNormal, direction), 0.0);

    if (cosine <= 0.0) return vec3(0.0);
    float visibility = giMovingVisibility(p + geometryNormal * 0.035, source, p, geometryNormal);

    if (visibility <= 0.0) return vec3(0.0);

    // Finite pixel footprint regularizes near-contact contributions. No voxel cell radius.
    return flux * (visibility * cosine / (3.14159265 * (r2 + 0.04))) * (1.0 - smoothstep(8.0, 12.0, sqrt(r2)));
}

// Direct current-frame emissive-pixel paths. No fixed secondary direction or history.
vec3 giMovingPathLight(vec3 p, vec3 geometryNormal, vec3 shadingNormal) {
    if (!isInsideVoxelVolume(worldToVoxel(ToWorld(p)))) return vec3(0.0);
    vec3 result = vec3(0.0);

    // Sorted CDF strata can select the same tiny spark repeatedly. Merge adjacent
    // equal positions before tracing; the connection is linear in emitted flux.
    vec3 lastSource = vec3(0.0), lastFlux = vec3(0.0);
    bool pending = false;

    for (int i = 0; i < giMovingSamples; ++i) {
        vec3 source, flux;

        if (!giMovingSource(i, source, flux)) continue;

        if (pending && source == lastSource) {
            lastFlux += flux;

            continue;
        }

        if (pending) result += giMovingConnect(p, geometryNormal, shadingNormal, lastSource, lastFlux);
        lastSource = source;
        lastFlux = flux;
        pending = true;
    }

    if (pending) result += giMovingConnect(p, geometryNormal, shadingNormal, lastSource, lastFlux);
    return min(result * (GI_STRENGTH / float(giMovingSamples)), vec3(32.0));
}
#endif
