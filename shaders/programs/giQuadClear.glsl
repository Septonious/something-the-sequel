#include "/lib/common.glsl"

layout(local_size_x = 256) in;

const ivec3 workGroups = ivec3(1024, 1, 1);

#if defined GI && VOXEL_VOLUME_SIZE <= 256 && GI_QUAD_REFRESH > 1
uniform int frameCounter;

uniform vec3 cameraPosition;

layout(r32ui) uniform uimage3D quad_hash_img;

layout(std430, binding = 3) buffer giQuadAnchors {
    ivec4 giQuadAnchor[2];
};
#endif

void main() {
    #if defined GI && VOXEL_VOLUME_SIZE <= 256 && GI_QUAD_REFRESH > 1
    if ((frameCounter + 1) % GI_QUAD_REFRESH != 0) return;

    int nextHalf = ((frameCounter + 1) / GI_QUAD_REFRESH) & 1;
    ivec3 size = imageSize(quad_hash_img) / ivec3(1, 1, 2);
    int texels = size.x * size.y * size.z;

    if (gl_GlobalInvocationID.x == 0u) giQuadAnchor[nextHalf] = ivec4(ivec3(floor(cameraPosition)), 1);

    // Initialize each half in full before relying on its empty-key invariant.
    if (frameCounter < GI_QUAD_REFRESH * 2) {
        for (int i = int(gl_GlobalInvocationID.x); i < texels; i += 1024 * 256) {
            imageStore(quad_hash_img, ivec3(i % size.x,(i / size.x) % size.y, i / (size.x * size.y) + nextHalf * size.z), uvec4(0u));
        }
        return;
    }

    // Voxelization claims key A before writing any other word. A zero key
    // therefore identifies a wholly untouched, already-zero record. Retire
    // all words of occupied records, including alpha masks and reflection UVs.
    int slots = texels / GI_QUAD_STRIDE;
    int rowSlots = size.x / GI_QUAD_STRIDE;

    for (int slot = int(gl_GlobalInvocationID.x); slot < slots; slot += 1024 * 256) {
        ivec3 base = ivec3((slot % rowSlots) * GI_QUAD_STRIDE,(slot / rowSlots) % size.y, slot / (rowSlots * size.y) + nextHalf * size.z);

        if (imageLoad(quad_hash_img, base).r == 0u) continue;

        for (int word = 0; word < GI_QUAD_STRIDE; word++) {
            imageStore(quad_hash_img, base + ivec3(word, 0, 0), uvec4(0u));
        }
    }
    #endif
}
