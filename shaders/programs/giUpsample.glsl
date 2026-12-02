#include "/lib/common.glsl"

layout (local_size_x = 16, local_size_y = 16) in;

const vec2 workGroupsRender = vec2(1.0, 1.0);

#ifdef GI
uniform int frameCounter;

uniform sampler2D depthtex0;
uniform sampler2D colortex11;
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

const int giTileSize = 16 / GI_RESOLUTION + 14;

shared vec4 giTileLight[giTileSize * giTileSize];
shared vec4 giTileView[giTileSize * giTileSize];
shared int giTileFace[giTileSize * giTileSize];

void giUpsampleTap(vec2 giTap, float tentScale, bool nearTap, ivec2 tileBase, vec2 giPos, vec3 giView, vec3 giViewNormalPlane, bool giFoliage, float tolerance, int giPixelFace, inout vec4 gi, inout float giContact, inout float giWeight, inout vec4 giFallback, inout float fallbackContact, inout float fallbackWeight, inout float giNearest) {
    vec2 tent = max(1.0 - abs(giTap - giPos) * tentScale, 0.0);
    if (tent.x <= 0.0 || tent.y <= 0.0) return;
    ivec2 tileTap = ivec2(giTap) - tileBase;
    int tileIndex = tileTap.x + tileTap.y * giTileSize;
    int tapFace = giTileFace[tileIndex];
    if (tapFace < 0) return;
    vec4 tapData = giTileView[tileIndex];
    vec3 tapView = tapData.xyz;
    float dz = giFoliage ? distance(tapView, giView) : abs(dot(tapView - giView, giViewNormalPlane));
    float weight = tent.x * tent.y / (0.01 + dz / -giView.z);
    float localWeight = weight * exp(-dz / tolerance);
    vec4 tapGi = giTileLight[tileIndex];
    // Use a depth-local fallback only when the desired class is undersampled.
    giFallback += tapGi * localWeight;
    fallbackContact += tapData.w * localWeight;
    fallbackWeight += localWeight;
    if (tapFace != giPixelFace) return;
    gi += tapGi * localWeight;
    giContact += tapData.w * localWeight;
    giWeight += localWeight;
    if (nearTap) giNearest = max(giNearest, localWeight);
}
#endif

void main() {
    #ifdef GI
    ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
    ivec2 screenSize = textureSize(depthtex0, 0);
    vec2 giSize = vec2(textureSize(colortex14, 0));
    #ifdef GI_REUSE
    ivec2 shownSize = textureSize(giFarSampler, 0) / ivec2(4, 3);
    ivec2 shownOffset = shownSize * ivec2(3, 2);
    #endif
    ivec2 tileBase = ivec2(floor((vec2(gl_WorkGroupID.xy * gl_WorkGroupSize.xy) - (float(GI_RESOLUTION / 4) + 0.5)) / float(GI_RESOLUTION))) - 6;

    for (int i = int(gl_LocalInvocationIndex); i < giTileSize * giTileSize; i += 256) {
        ivec2 giTexel = ivec2(clamp(vec2(tileBase + ivec2(i % giTileSize, i / giTileSize)), vec2(0.0), giSize - 1.0));
        vec4 giTapSurface = texelFetch(colortex15, giTexel, 0);
        #ifdef GI_REUSE
        vec4 tapGi = texelFetch(giFarSampler, min(giTexel, shownSize - 1) + shownOffset, 0);
        #else
        vec4 tapGi = texelFetch(colortex14, giTexel, 0);
        #endif
        vec2 tapUV = giDepthCoord((vec2(giTexel) + 0.5) / giSize) - giJitterUV(frameCounter);
        bool valid = !(abs(giTapSurface.g) < 0.5 || any(isnan(giTapSurface)) || any(isinf(giTapSurface))) && !(any(isnan(tapGi)) || any(isinf(tapGi)));

        giTileLight[i] = tapGi;
        giTileView[i] = vec4((tapUV * 2.0 - 1.0) * vec2(gbufferProjectionInverse[0].x, gbufferProjectionInverse[1].y) * abs(giTapSurface.r), -abs(giTapSurface.r), abs(giTapSurface.a));
        giTileFace[i] = valid ? giStoredFace(giTapSurface) : -1;
    }

    barrier();

    if (any(greaterThanEqual(pixel, screenSize))) return;

    vec2 texCoord = (vec2(pixel) + 0.5) / vec2(screenSize);
    float z0 = texture2D(depthtex0, texCoord).r;
    vec3 giView = giToView(vec3(texCoord, z0));
    float giFade = giVolumeWeight(worldToVoxel(ToWorld(giView)));
    vec4 gi = vec4(0.0);

    if (z0 > 0.56 && giFade > 0.0) {
        float marker = texelFetch(colortex11, pixel, 0).r;
        vec2 giPos = (texCoord * vec2(screenSize) - (float(GI_RESOLUTION / 4) + 0.5)) / float(GI_RESOLUTION);
        vec2 giBase = floor(giPos) - 1.0;
        float giContact = 0.0;
        float giWeight = 0.0;
        bool giThin;
        vec3 giPixelNormal = mat3(gbufferModelViewInverse) * giViewNormal(texCoord, giView, giThin);
        bool giFoliage = giThin || giIsFoliage(marker);
        int giPixelFace = giFoliage ? 6 : giFace(giPixelNormal);
        vec4 giFallback = vec4(0.0);
        float fallbackContact = 0.0;
        float fallbackWeight = 0.0;
        float giNearest = 0.0;
        vec3 giViewNormalPlane = mat3(gbufferModelView) * giPixelNormal;
        float pixelSize = -giView.z * gbufferProjectionInverse[1].y * 2.0 / giSize.y;
        float tolerance = giFoliage ? max(0.35, pixelSize * 3.0) : max(0.04, pixelSize * 2.0);

        for (int y = 0; y < 4; y++) {
            for (int x = 0; x < 4; x++) giUpsampleTap(giBase + vec2(x, y), 0.5, true, tileBase, giPos, giView, giViewNormalPlane, giFoliage, tolerance, giPixelFace, gi, giContact, giWeight, giFallback, fallbackContact, fallbackWeight, giNearest);
        }

        if (giNearest < 5.0) {
            for (int i = 0; i < 25; i++) {
                if (i != 12) giUpsampleTap(giBase + 1.0 + vec2(i % 5 - 2, i / 5 - 2) * 3.0, 0.125, false, tileBase, giPos, giView, giViewNormalPlane, giFoliage, tolerance, giPixelFace, gi, giContact, giWeight, giFallback, fallbackContact, fallbackWeight, giNearest);
            }
        }
        float match = smoothstep(0.03, 0.45, giWeight / max(fallbackWeight, 0.000001));
        vec4 fallback = fallbackWeight > 0.00001 ? giFallback / fallbackWeight : vec4(0.0, 0.0, 0.0, 1.0);
        gi = mix(fallback, gi / max(giWeight, 0.000001), match);
        giContact = mix(fallbackContact / max(fallbackWeight, 0.000001), giContact / max(giWeight, 0.000001), match);
        if (GI_FILTER <= 0.0 && GI_RESOLUTION == 1) {
            ivec2 rawPixel = clamp(pixel, ivec2(0), ivec2(giSize) - 1);
            #ifdef GI_REUSE
            gi = texelFetch(giFarSampler, min(rawPixel, shownSize - 1) + shownOffset, 0);
            #else
            gi = texelFetch(colortex14, rawPixel, 0);
            #endif
            giContact = abs(texelFetch(colortex15, rawPixel, 0).a);
        }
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
