#include "/lib/common.glsl"

#if defined GI && !defined GI_VOLUME_TILING && VOXEL_VOLUME_SIZE >= 192 && VOXEL_VOLUME_SIZE <= 256
#define LPV_COMPACT_GROUP
// Keep the full cell/ray budget while reducing the per-group live working set.
layout(local_size_x = 8, local_size_y = 4, local_size_z = 4) in;
#if VOXEL_VOLUME_SIZE == 192
const ivec3 workGroups = ivec3(24, 24, 48);
#elif VOXEL_VOLUME_SIZE == 256
const ivec3 workGroups = ivec3(32, 32, 64);
#endif
#else
layout(local_size_x = 8, local_size_y = 8, local_size_z = 8) in;
#if VOXEL_VOLUME_SIZE == 128
const ivec3 workGroups = ivec3(16, 8, 16);
#elif VOXEL_VOLUME_SIZE == 192
const ivec3 workGroups = ivec3(24, 12, 24);
#elif VOXEL_VOLUME_SIZE == 256
const ivec3 workGroups = ivec3(32, 16, 32);
#elif VOXEL_VOLUME_SIZE == 384
const ivec3 workGroups = ivec3(48, 24, 48);
#elif VOXEL_VOLUME_SIZE == 512
const ivec3 workGroups = ivec3(64, 32, 64);
#endif
#endif

uniform int frameCounter;

#ifdef OVERWORLD
uniform float wetness;
#endif

uniform usampler3D voxelSampler;
writeonly uniform image3D floodfill_img, floodfill_img_copy;
uniform sampler3D floodfillSampler, floodfillSamplerCopy;

#ifdef GI
layout(r32ui) uniform uimage3D light_grid_img;
#endif

uniform vec3 cameraPosition;
uniform vec3 previousCameraPosition;

uniform float frameTimeCounter;

const ivec3 offsets[6] = ivec3[6](
    ivec3(1, 0, 0),
    ivec3(0, 1, 0),
    ivec3(0, 0, 1),
    ivec3(-1, 0, 0),
    ivec3(0, -1, 0),
    ivec3(0, 0, -1)
);

#if defined GI && defined GI_VOLUME_TILING
shared vec3 floodTile[512];

vec3 floodPreviousTap(sampler3D image, ivec3 previousPos, ivec3 offset, ivec3 upper) {
    ivec3 target = clamp(previousPos + offset, ivec3(0), upper);
    ivec3 local = ivec3(gl_LocalInvocationID) + target - previousPos;

    if (all(greaterThanEqual(local, ivec3(0))) && all(lessThan(local, ivec3(8))))
        return floodTile[local.x + 8 * (local.y + 8 * local.z)];
    return texelFetch(image, target, 0).rgb;
}

#else
vec3 floodPreviousTap(sampler3D image, ivec3 previousPos, ivec3 offset, ivec3 upper) {
    return texelFetch(image, clamp(previousPos + offset, ivec3(0), upper), 0).rgb;
}
#endif

vec3 getFloodfill(sampler3D image, ivec3 previousPos, vec3 centreLight) {
    ivec3 upper = textureSize(image, 0) - 1;
    #ifndef LPV_COMPACT_GROUP
    if (any(lessThan(previousPos, ivec3(0))) || any(greaterThan(previousPos, upper))) return vec3(0.0);
    #endif
    vec3 light = centreLight;

    #ifdef LPV_COMPACT_GROUP
    // The caller already validated the centre. Each of the six neighbors
    // changes just one axis, so share those clamps and preserve addition order.
    ivec3 next = min(previousPos + 1, upper);
    ivec3 prior = max(previousPos - 1, ivec3(0));
    light += texelFetch(image, ivec3(next.x, previousPos.yz), 0).rgb;
    light += texelFetch(image, ivec3(previousPos.x, next.y, previousPos.z), 0).rgb;
    light += texelFetch(image, ivec3(previousPos.xy, next.z), 0).rgb;
    light += texelFetch(image, ivec3(prior.x, previousPos.yz), 0).rgb;
    light += texelFetch(image, ivec3(previousPos.x, prior.y, previousPos.z), 0).rgb;
    light += texelFetch(image, ivec3(previousPos.xy, prior.z), 0).rgb;
    #else
    light += floodPreviousTap(image, previousPos, offsets[0], upper);
    light += floodPreviousTap(image, previousPos, offsets[1], upper);
    light += floodPreviousTap(image, previousPos, offsets[2], upper);
    light += floodPreviousTap(image, previousPos, offsets[3], upper);
    light += floodPreviousTap(image, previousPos, offsets[4], upper);
    light += floodPreviousTap(image, previousPos, offsets[5], upper);
    #endif
    return light / 7.01;
}

// Lighting data
#include "/lib/vx/blocklightColor.glsl"
#include "/lib/vx/voxelization.glsl"

void main() {
    ivec3 pos = ivec3(gl_GlobalInvocationID);
    ivec3 previousPos = pos + ivec3(floor(cameraPosition) - floor(previousCameraPosition));
    uint voxel = texelFetch(voxelSampler, pos, 0).r;
    vec3 light = vec3(0.0);
    bool doFloodfill = voxel == 0 || (voxel >= 200 && voxel <= 216) || voxel == 1;

    bool previousValid = all(greaterThanEqual(previousPos, ivec3(0))) && all(lessThan(previousPos, ivec3(textureSize(floodfillSampler, 0))));
    vec4 old = vec4(0.0);
    bool readPrevious = doFloodfill;
    #if defined GI && defined GI_EDIT_RECOVERY
    readPrevious = readPrevious || frameCounter > 1;
    #endif

    #if defined GI && defined GI_VOLUME_TILING
    // Every invocation participates in the barrier, including solids and newly exposed cells.
    if (previousValid) old = (frameCounter & 1) == 0 ? texelFetch(floodfillSampler, previousPos, 0) : texelFetch(floodfillSamplerCopy, previousPos, 0);
    floodTile[gl_LocalInvocationIndex] = old.rgb;
    barrier();
    #else
    if (previousValid && readPrevious) old = (frameCounter & 1) == 0 ? texelFetch(floodfillSampler, previousPos, 0) : texelFetch(floodfillSamplerCopy, previousPos, 0);
    #endif

    if (previousValid && doFloodfill) {
        if ((frameCounter & 1) == 0) light = getFloodfill(floodfillSampler, previousPos, old.rgb);
        else light = getFloodfill(floodfillSamplerCopy, previousPos, old.rgb);
    }

    if (voxel >= 200 && voxel <= 216) {
        vec3 tint = blocklightTintArray[min(voxel - 200u, blocklightTintArray.length() - 1u)];
        light *= pow(tint, vec3(FLOODFILL_RADIUS));
    }

    if (!doFloodfill) {
        vec3 color = getBlocklightColor(int(voxel) + 1);
        light = pow(color, vec3(FLOODFILL_RADIUS));

        #ifdef GI
        if (maxOf(color) > 0.0) {
            ivec3 gridCell = pos >> 4;
            uint slot = imageAtomicAdd(light_grid_img, ivec3(gridCell.x * GI_LIGHT_STRIDE, gridCell.yz), 1u);

            if (slot >= 15u) {
                uint pick = (uint(pos.x) * 73856093u) ^ (uint(pos.y) * 19349663u)
                          ^ (uint(pos.z) * 83492791u) ^ (uint(frameCounter) * 2654435761u);
                pick ^= pick >> 15u;
                pick *= 2246822519u;
                pick ^= pick >> 13u;

                slot = pick % (slot + 1u);
            }

            // Pack three 10-bit position fields and a 2-bit light level.
            if (slot < 15u)
                imageStore(
                    light_grid_img,
                    ivec3(gridCell.x * GI_LIGHT_STRIDE + 1 + int(slot), gridCell.yz),
                    uvec4(
                        uint(pos.x) | (uint(pos.y) << 10u) | (uint(pos.z) << 20u)
                        | (uint(clamp(maxOf(color) * 3.0 + 0.5, 1.0, 3.0)) << 30u),
                        0u, 0u, 0u
                    )
                );
        }
        #endif

        #ifdef OVERWORLD
        if (voxel >= 34 && voxel <= 39) {
            light *= 1.0 - wetness;
        }
        #endif
    }

    #if defined GI && defined GI_EDIT_RECOVERY
    // Compare exact emitter identity at the same world voxel. Ignore newly exposed
    // volume boundaries; sampling the previous floodfill outside the volume is invalid.
    if (frameCounter > 1 && previousValid && all(lessThan(previousPos, ivec3(voxelVolumeSize)))) {
        uint oldId = uint(max(old.a, 0.0) + 0.5);
        bool wasEmitter = oldId > 1u && (oldId < 200u || oldId > 216u) && maxOf(old.rgb) > 0.0;
        bool isEmitter = !doFloodfill && maxOf(light) > 0.0;

        // Changes between emissive block IDs, or between different glass IDs.
        bool glassEdit = oldId != voxel && ((oldId >= 200u && oldId <= 216u) || (voxel >= 200u && voxel <= 216u));

        if ((wasEmitter != isEmitter) || (isEmitter && oldId != voxel) || glassEdit)
            imageAtomicOr(light_grid_img, ivec3((pos.x >> 4) * GI_LIGHT_STRIDE + 16, pos.yz >> 4), 1u);
    }
    #endif

    if ((frameCounter & 1) == 0) {
        imageStore(floodfill_img_copy, pos, vec4(light, voxel));
    } else {
        imageStore(floodfill_img, pos, vec4(light, voxel));
    }
}
