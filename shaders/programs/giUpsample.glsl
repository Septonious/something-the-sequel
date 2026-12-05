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

#ifdef GI_REUSE
uniform sampler2D giFarSampler;
#endif

uniform usampler3D voxelGiSampler;

uniform mat4 gbufferProjectionInverse;
uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;

uniform vec3 cameraPosition;

layout(rgba16f) writeonly uniform image2D colorimg1;

#include "/lib/util/ToView.glsl"
#include "/lib/util/ToWorld.glsl"
#include "/lib/vx/voxelization.glsl"
#include "/lib/vx/giVoxel.glsl"
#define GI_VOXEL_NORMALS
#include "/lib/vx/giNormal.glsl"

#define GI_UPSAMPLE_TILE
#include "/lib/vx/giUpsample.glsl"
#endif

void main() {
    #ifdef GI
    ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
    ivec2 screenSize = textureSize(depthtex0, 0);
    giUpsampleLoadTile(screenSize, textureSize(colortex14, 0));

    if (any(greaterThanEqual(pixel, screenSize))) return;

    vec2 texCoord = (vec2(pixel) + 0.5) / vec2(screenSize);
    float z0 = texture2D(depthtex0, texCoord).r;
    vec3 giView = giToView(vec3(texCoord, z0));
    float giFade = giVolumeWeight(worldToVoxel(ToWorld(giView)));
    vec4 gi = vec4(0.0);
    bool shaded = z0 > 0.56 && z0 < 1.0;

    #ifndef GI_SCREEN_TRACE
    shaded = shaded && giFade > 0.0;
    #endif

    if (shaded) {
        vec4 meta = texelFetch(colortex11, pixel, 0);
        bool thin;
        #ifdef GI_MATERIAL_NORMALS
        vec3 n = giSurfaceNormal(texCoord, giView, texelFetch(colortex9, pixel, 0), meta, thin);
        #else
        vec3 n = giViewNormal(texCoord, giView, thin);
        #endif
        vec3 worldN = mat3(gbufferModelViewInverse) * n;
        bool foliage = thin || giIsFoliage(meta.r);
        float giContact;
        gi = giReconstructLighting(texCoord, giView, n, foliage ? 6 : giFace(worldN), foliage, giIsCanopy(meta.r), giContact);
        giContact = 1.0 - 0.3 * smoothstep(0.3, 1.5, giContact);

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

    imageStore(colorimg1, pixel, gi);
    #endif
}
