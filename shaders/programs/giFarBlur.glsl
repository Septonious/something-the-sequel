#include "/lib/common.glsl"
#ifdef FSH
/* RENDERTARGETS: 3 */
#if defined GI && defined GI_FAR_COLOR_BLUR
uniform sampler2D depthtex0, colortex11, colortex3, colortex0;
uniform vec3 cameraPosition, previousCameraPosition;
uniform int frameCounter;
uniform mat4 gbufferProjectionInverse, gbufferModelViewInverse, gbufferProjection;
uniform mat4 gbufferPreviousProjection, gbufferPreviousModelView;
#include "/lib/util/ToView.glsl"
#include "/lib/util/ToWorld.glsl"
#include "/lib/vx/voxelization.glsl"
#ifdef TAA
#include "/lib/antialiasing/jitterPattern.glsl"
#endif

vec2 giJitterUV(int frame) {
#ifdef TAA
    return jitterOffsets8[0] * 0.5 / vec2(textureSize(depthtex0, 0));
#else
    return vec2(0.0);
#endif
}

vec3 giToView(vec3 p) {
    return ToView(vec3(p.xy - giJitterUV(frameCounter), p.z));
}
#include "/lib/vx/giEmission.glsl"
#include "/lib/vx/giFarSource.glsl"
#include "/lib/vx/giFarKernel.glsl"
#endif

void main() {
#if defined GI && defined GI_FAR_COLOR_BLUR
    ivec2 q = ivec2(gl_FragCoord.xy), full = textureSize(depthtex0, 0), size = textureSize(colortex3, 0);

    if (any(greaterThanEqual(q, size))) discard;
    ivec2 lo = q * full / size, hi = (q + 1) * full / size;
    vec2 uv = (vec2(q) + 0.5) / vec2(size);
    float z = texture2D(depthtex0, uv).r;
    vec3 view = giToView(vec3(uv, z));
    float depth = z >= 1.0 ? 128.0 : -view.z;
    vec3 seed = vec3(0.0);

    // Exact pooling, not a center-pixel sample: tiny lamps never disappear
    // just because they cross a low-resolution pixel boundary.
    for (int y = lo.y; y < hi.y; ++y) for (int x = lo.x; x < hi.x; ++x) {
        ivec2 p = ivec2(x, y);
        vec4 data = texelFetch(colortex11, p, 0);

        if (!giFarVanillaSource(data.r)) continue;

        // The source classification is independent of the PBR emission mask.
        // colortex0 is still unlit material albedo at this stage. Use it as
        // a color seed if a vanilla emitter has no PBR radiance.
        vec3 emission = giEmissionValid(data.a) ? giUnpackEmission(data.a) / max(EMISSION_STRENGTH, 0.001) : vec3(0.0);

        if (maxOf(emission) <= 0.0) {
            vec3 albedo = clamp(texelFetch(colortex0, p, 0).rgb, vec3(0.0), vec3(1.0));
            emission = pow(albedo, vec3(2.2));
        }

        seed += emission;
    }

    seed /= float(max((hi.x - lo.x) * (hi.y - lo.y), 1));

    // Reproject the persistent field in the same manner as BSL. A sky sample
    // uses rotation only; the fixed TAA jitter is removed and restored.
    vec3 world = ToWorld(view);

    // Only the exterior and its transition neighborhood need a field.
    if (z < 1.0 && z > 0.56 && giVoxelBorder(worldToVoxel(world)) > 32.0 && maxOf(seed) == 0.0) {
        gl_FragData[0] = vec4(0.0, 0.0, 0.0, 1.0);

        return;
    }

    vec3 prevWorld = world + (z < 1.0 && z > 0.56 ? cameraPosition - previousCameraPosition : vec3(0.0));
    vec4 clip = gbufferPreviousProjection * gbufferPreviousModelView * vec4(prevWorld, 1.0);
    vec2 prev = clip.xy / max(clip.w, 0.0001) * 0.5 + 0.5 + giJitterUV(frameCounter);
    vec3 prior = vec3(0.0);

    if (frameCounter > 0 && clip.w > 0.0 && z > 0.56 && all(lessThanEqual(abs(prev - 0.5), vec2(0.5))) && length(cameraPosition - previousCameraPosition) < 32.0) {
        vec2 radius = giFarRadius(depth, gbufferProjection[1][1], vec2(size));

        // Four opposed directions avoid a biased one-sided diffusion; rotate
        // coherently over frames rather than introducing per-pixel randomness.
        float phase = float(frameCounter & 7) * 0.19634954;
        vec2 d = vec2(cos(phase), sin(phase));

        for (int i = 0; i < 4; ++i) {
            vec2 off = d * radius;
            vec2 tap = prev + off, current = uv + off;

            if (all(lessThanEqual(abs(tap - 0.5), vec2(0.5))) && all(lessThanEqual(abs(current - 0.5), vec2(0.5)))) {
                float nz = texture2D(depthtex0, current).r;
                float w = (z < 1.0 && nz > 0.56 && nz < 1.0) ? giFarDepthWeight(depth, -giToView(vec3(current, nz)).z) : 1.0;
                vec3 h = giFarField(colortex3, tap);

                if (!any(isnan(h)) && !any(isinf(h))) prior += clamp(h, vec3(0.0), vec3(4.0)) * w;
            }

            d = vec2(-d.y, d.x);
        }

        prior *= 0.25;
    }

    // BSL-style injection in squared space: stable propagation, no additional
    // irradiance. The vanilla lightmap gates the eventual receiver contribution.
    vec3 field = sqrt(0.90 * prior * prior + seed);
    gl_FragData[0] = vec4(min(field, vec3(4.0)), 1.0);
#else
    gl_FragData[0] = vec4(0.0);
#endif
}
#endif
#ifdef VSH
void main() {
    gl_Position = ftransform();
}
#endif
