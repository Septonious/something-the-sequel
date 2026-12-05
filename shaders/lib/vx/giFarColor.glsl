// RGB tint only: the vanilla lightmap remains the intensity source.
uniform sampler2D colortex3;
#include "/lib/vx/giFarKernel.glsl"
vec3 giFarTint(vec3 vanilla, vec2 uv, float depth) {
    const vec3 luma = vec3(0.2126, 0.7152, 0.0722);
    float intensity = dot(vanilla, luma);

    if (depth <= 0.0 || intensity <= 0.0) return vanilla;
    vec3 field = giFarField(colortex3, uv);
    float peak = maxOf(field);

    if (peak <= 0.000001) return vanilla;
    vec3 hue = field / peak;
    hue = mix(vec3(1.0), hue * hue, 0.875);
    hue *= intensity / max(dot(hue, luma), 0.001);
    return mix(vanilla, hue, clamp(2048.0 * dot(field, vec3(1.0)), 0.0, 1.0));
}
