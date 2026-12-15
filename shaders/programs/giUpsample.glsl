#include "/lib/common.glsl"

layout(local_size_x = 16, local_size_y = 16) in;

const vec2 workGroupsRender = vec2(1.0, 1.0);

#ifdef GI
uniform int frameCounter;

uniform sampler2D depthtex0;
uniform sampler2D colortex11;
#ifdef GI_MATERIAL_NORMALS
uniform sampler2D colortex9;
#endif
uniform sampler2D colortex14;
uniform sampler2D colortex15;

#if defined GI_REUSE || defined END
uniform sampler2D giFarSampler;
#endif

uniform usampler3D voxelGiSampler;

uniform mat4 gbufferProjectionInverse;
uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;

uniform vec3 cameraPosition;

layout(rgba16f) writeonly uniform image2D colorimg1;
#if GI_RESOLUTION > 1
uniform mat4 gbufferPreviousModelView;
uniform mat4 gbufferPreviousProjection;

uniform vec3 previousCameraPosition;

layout(rgba32f) uniform image2D gi_seen_img;

#define GI_SEEN_HISTORY
#endif

#include "/lib/util/ToView.glsl"
#include "/lib/util/ToWorld.glsl"
#include "/lib/vx/voxelization.glsl"
#include "/lib/vx/giVoxel.glsl"
#include "/lib/vx/giReactive.glsl"
#define GI_VOXEL_NORMALS
#include "/lib/vx/giNormal.glsl"

#define GI_UPSAMPLE_TILE
#include "/lib/vx/giUpsample.glsl"
#endif

void main() {
    #ifdef GI
    ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
    ivec2 screenSize = textureSize(depthtex0, 0);
    // This condition is uniform across the workgroup, including its barrier.
    // The full-resolution unfiltered path reads only its own raw sample.
    if (GI_FILTER > 0.0 || GI_RESOLUTION > 1) giUpsampleLoadTile(screenSize, textureSize(colortex14, 0));

    if (any(greaterThanEqual(pixel, screenSize))) return;

    vec2 texCoord = (vec2(pixel) + 0.5) / vec2(screenSize);
    float z0 = texture2D(depthtex0, texCoord).r;
    vec4 gi = vec4(0.0);
    bool shaded = z0 > 0.56 && z0 < 1.0;
    vec3 giView = vec3(0.0), giWorld = vec3(0.0);
    float giFade = 0.0;
    #if GI_RESOLUTION > 1
    vec4 seenStore = vec4(0.0);
    #endif

    if (shaded) {
        giView = giToView(vec3(texCoord, z0));
        giWorld = ToWorld(giView);
        giFade = giVolumeWeight(worldToVoxel(giWorld));

        #ifndef GI_SCREEN_TRACE
        shaded = giFade > 0.0;
        #endif
    }

    if (shaded) {
        vec4 meta = texelFetch(colortex11, pixel, 0);
        bool thin;
        vec4 receiverNormals = vec4(0.0);
        #ifdef GI_MATERIAL_NORMALS
        receiverNormals = texelFetch(colortex9, pixel, 0);
        vec3 n = giSurfaceNormal(texCoord, giView, receiverNormals, meta, thin);
        #else
        vec3 n = giViewNormal(texCoord, giView, thin);
        #endif
        vec3 worldN = mat3(gbufferModelViewInverse) * n;
        bool foliage = thin || giIsFoliage(meta.r);
        int receiverFace = foliage ? 6 : giFace(worldN);
        float giContact;
        gi = giReconstructLighting(texCoord, giView, n, receiverFace, foliage, giIsCanopy(meta.r), receiverNormals, giContact);
        giContact = 1.0 - 0.3 * smoothstep(0.3, 1.5, giContact);

        #if GI_RESOLUTION > 1
        vec3 receiverVoxel = worldToVoxel(giWorld);
        vec2 editState = isInsideVoxelVolume(receiverVoxel) ? giEditState(receiverVoxel) : vec2(0.0);
        // This cache is a display reconstruction, not an independent source of
        // light. Never let a particle depth or a pre-edit value seed raw GI.
        bool keepSeenHistory = GI_ACCUMULATION > 0.0 && frameCounter > 1 && !giIsTransientSurface(meta.r) && editState.r <= 0.08 && editState.g < float(frameCounter);

        if (keepSeenHistory) {
            vec4 seenView = gbufferPreviousModelView * vec4(giWorld + (cameraPosition - previousCameraPosition), 1.0);
            vec4 seenClip = gbufferPreviousProjection * seenView;
            vec2 seenCoord = seenClip.xy / max(seenClip.w, 0.00001) * 0.5 + 0.5 + giJitterUV(frameCounter - 1);
            vec4 seenLight;
            float seenCount;
            vec3 seenNormal = mat3(gbufferPreviousModelView) * worldN;
            bool seenFound = seenClip.w > 0.0 && clamp(seenCoord, 0.0, 1.0) == seenCoord && giSeenFetch(seenCoord, seenView.xyz, seenNormal, receiverFace, seenLight, seenCount);

            if (seenFound) {
                seenCount *= giFootprintKeep(worldN, giView, foliage ? vec3(0.0, 0.0, 1.0) : n, seenView.xyz, foliage ? vec3(0.0, 0.0, 1.0) : seenNormal, gbufferProjectionInverse[1].y * gbufferPreviousProjection[1].y);
                gi = mix(seenLight, gi, giUpsampleTrust > 0.0 ? max(0.1 * giUpsampleTrust, 1.0 / (seenCount + 1.0)) : (seenCount > 0.0 ? 0.01 : 0.1));
                seenCount = giUpsampleTrust > 0.0 ? min(seenCount + 1.0, 63.0) : seenCount;
            } else {
                seenCount = giUpsampleTrust * 31.0;
            }

            seenStore = giSeenPack(gi, -giView.z, receiverFace, seenCount);
        }
        #endif

        #ifdef END
        // Add the live flash only after the stable seen-history value is packed.
        // A zero pulse extinguishes it immediately, regardless of history age.
        gi.rgb += giUpsampleFlash * getEndFlashStrength();
        #endif

        #if GI_DEBUG == 4
        gi = vec4(0.0);
        #endif

        #if AO_TYPE == 3
        // Near-hit contact is a bounded visibility proxy, not a second diffuse shadow.
        gi.a *= pow(giContact, AO_STRENGTH * giFade);
        #else
        gi *= giContact;
        #endif
    }

    #if GI_RESOLUTION > 1
    imageStore(gi_seen_img, pixel + ivec2(0, (frameCounter & 1) * screenSize.y), seenStore);
    #endif
    imageStore(colorimg1, pixel, gi);
    #endif
}
