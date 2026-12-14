#include "/lib/common.glsl"

layout(local_size_x = 8, local_size_y = 8) in;
#if defined END_GAS_PERSISTENT && defined END_NEBULA && defined END_FLASH_SKY
const ivec3 workGroups = ivec3(64, 32, 1);
layout(rgba8) uniform image2D end_gas_img;
#include "/lib/atmosphere/endGasAtlas.glsl"
#include "/lib/atmosphere/endGasMotion.glsl"
#include "/lib/atmosphere/endEvents.glsl"
#else
const ivec3 workGroups = ivec3(1, 1, 1);
#endif

void main() {
    #if defined END_GAS_PERSISTENT && defined END_NEBULA && defined END_FLASH_SKY
    if (!(endFlashIntensity > 0.0) || endEventControl.x != END_EVENT_MAGIC
            || endEventInput.z < 0.5 || endEventControl.w == 0u
            || endEventControl.w > uint(END_EVENT_CAPACITY)) return;
    EndNebulaEvent event = endNebulaEvents[int(endEventControl.w) - 1];
    if (event.evolution.w != 1.0 || !(event.evolution.x > 0.0)
            || any(isnan(event.axisAge)) || any(isinf(event.axisAge))
            || any(isnan(event.evolution)) || any(isinf(event.evolution))) return;
    ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
    if (any(greaterThanEqual(pixel, END_GAS_MASK_SIZE))) return;
    vec3 d = endGasAtlasDirection((vec2(pixel) + 0.5) / vec2(END_GAS_MASK_SIZE));
    float distanceSquared = max(2.0 * (1.0 - dot(d, event.axisAge.xyz)), 0.0);
    float radius = event.evolution.x;
    if (distanceSquared >= radius * radius * (1.22 * 1.22)) return;

    vec3 local = endGasLocalDirection(d, event.axisAge.xyz);
    // A bilinear tap reaches a full texel in both longitude and latitude.
    // sqrt(2)*pi/256 bounds that spherical footprint; the extra margin also
    // covers finite-precision angular projection at mask sampling time.
    const float support = 0.018;
    float supportedFront = endGasSupportedFront(local, radius, event.tintSeed.a, support);
    float behind = supportedFront - sqrt(distanceSquared) - support;
    if (!(behind > 0.0)) return;

    float launch = smoothstep(0.035, 0.12, event.evolution.z);
    float removed = launch * smoothstep(0.0, max(event.evolution.y, 0.0001), behind);
    float target = 1.0 - removed;
    ivec2 address = endGasMaskAddress(pixel);
    float previous = imageLoad(end_gas_img, address).r;
    // Each invocation owns exactly one texel. It reads no neighboring value,
    // needs no ping-pong, and can never refill an earlier evacuated region.
    if (target < previous) imageStore(end_gas_img, address, vec4(target));
    #endif
}
