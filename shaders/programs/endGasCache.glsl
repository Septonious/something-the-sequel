#include "/lib/common.glsl"

layout(local_size_x = 8, local_size_y = 8) in;
#ifdef END_GAS_CACHE
const ivec3 workGroups = ivec3(256, 136, 1);
layout(rgba8) uniform writeonly image2D end_gas_img;
uniform sampler2D noisetex;
#include "/lib/atmosphere/endGasAtlas.glsl"
#include "/lib/atmosphere/endEvents.glsl"
#include "/lib/atmosphere/endGasField.glsl"
#else
const ivec3 workGroups = ivec3(1, 1, 1);
#endif

void main() {
    #ifdef END_GAS_CACHE
    ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
    ivec2 size = imageSize(end_gas_img);
    if (any(greaterThanEqual(pixel, size))) return;
    if (pixel.y >= END_GAS_FIELD_SIZE.y) {
        #ifdef END_GAS_PERSISTENT
        // setup1 precedes setup2. Both run again on resize, but fixed images
        // and storage survive it. Only a fresh pool initializes intact gas.
        if (endEventControl.x == END_EVENT_MAGIC && endEventInput.z > 0.5) return;
        #endif
        imageStore(end_gas_img, pixel, vec4(1.0));
        return;
    }
    vec3 direction = endGasAtlasDirection((vec2(pixel) + 0.5) / vec2(END_GAS_FIELD_SIZE));
    imageStore(end_gas_img, pixel, evaluateEndGasField(direction));
    #endif
}
