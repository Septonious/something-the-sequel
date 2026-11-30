#include "/lib/common.glsl"

layout(local_size_x = 8, local_size_y = 8) in;
#if GI_RESOLUTION == 1
const vec2 workGroupsRender = vec2(0.334, 0.334);
#elif GI_RESOLUTION == 2
const vec2 workGroupsRender = vec2(0.167, 0.167);
#else
const vec2 workGroupsRender = vec2(0.084, 0.084);
#endif
#if defined GI && defined GI_ASVGF
uniform mat4 gbufferProjection;

uniform int frameCounter;

uniform float timeAngle, timeBrightness, wetness;
uniform float shadowFade;
uniform float frameTime;

uniform vec3 cameraPosition, previousCameraPosition;

uniform sampler2D depthtex0;
uniform sampler2D colortex0;
uniform sampler2D colortex10;
uniform sampler2D colortex11;
uniform sampler2D colortex13;
uniform sampler2D colortex14;
uniform sampler2D colortex15;
uniform sampler2D shadowtex1;

uniform sampler3D floodfillSampler, floodfillSamplerCopy;
uniform sampler3D giCacheSampler;
uniform usampler3D voxelGiSampler;
uniform usampler3D lightGridSampler;
uniform usampler3D quadPoolSampler;
uniform usampler3D quadHashSampler;

uniform mat4 gbufferProjectionInverse;
uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;
uniform mat4 gbufferPreviousProjection;
uniform mat4 gbufferPreviousModelView;
uniform mat4 shadowProjection;
uniform mat4 shadowModelView;

const vec2 sunRotationData = vec2(cos(sunPathRotation * 0.01745329251994), -sin(sunPathRotation * 0.01745329251994));
float fractTimeAngle = fract(timeAngle - 0.25);
float ang = (fractTimeAngle + (cos(fractTimeAngle * 3.14159265358979) * -0.5 + 0.5 - fractTimeAngle) / 3.0) * 6.28318530717959;
vec3 sunVec = normalize((gbufferModelView * vec4(vec3(-sin(ang), cos(ang) * sunRotationData) * 2000.0, 1.0)).xyz);
vec3 upVec = normalize(gbufferModelView[1].xyz);
float sunVisibility = clamp((dot(sunVec, upVec) + 0.15) * 3.0, 0.0, 1.0);
vec3 lightVec = sunVec * ((timeAngle < 0.5325 || timeAngle > 0.9675) ? 1.0 : -1.0);

#include "/lib/util/transformMacros.glsl"
#include "/lib/util/ToView.glsl"
#include "/lib/util/ToWorld.glsl"
#include "/lib/util/ToShadow.glsl"
#include "/lib/color/lightColor.glsl"
#include "/lib/vx/voxelization.glsl"
#include "/lib/vx/giVoxel.glsl"
#include "/lib/vx/giWanted.glsl"

vec4 giCacheFetch(ivec3 cell) {
    if (any(lessThan(cell, ivec3(0))) || any(greaterThanEqual(cell, ivec3(voxelVolumeSize)))) return vec4(0.0, 0.0, 0.0, -1.0);

    giWantedMark(cell);

    return texelFetch(giCacheSampler, cell + ivec3(0, (1 - (frameCounter & 1)) * (VOXEL_VOLUME_SIZE / 2), 0), 0);
}

#if defined VC_SHADOWS && defined VOLUMETRIC_CLOUDS && defined OVERWORLD
uniform float frameTimeCounter;

#include "/lib/lighting/cloudShadows.glsl"
#endif

#define GI_GRADIENT_TRACE
#include "/lib/vx/giTrace.glsl"
#include "/lib/vx/giNormal.glsl"

#include "/lib/vx/giGradient.glsl"

bool giProbeSurface(ivec2 pixel, ivec2 giSize, out vec3 worldPos, out vec3 normal, out int face) {
    vec2 viewSize = vec2(textureSize(depthtex0, 0));
    vec2 uv = (vec2(pixel) + 0.5) / vec2(giSize);
    uv = (floor(uv * viewSize - 0.5) + 0.5) / viewSize;
    float z = texture2D(depthtex0, uv).r;
    if (z <= 0.56 || z >= 1.0 || giIsFoliage(texture2D(colortex11, uv).r)) return false;
    vec3 view = giToView(vec3(uv, z));
    worldPos = ToWorld(view);
    normal = mat3(gbufferModelViewInverse) * giViewNormal(uv, view);
    if (any(isnan(normal)) || any(isinf(normal)) || any(isnan(worldPos)) || any(isinf(worldPos))) return false;
    face = giFace(normal);
    return dot(normal, giGradFaceNormal(face)) > 0.95 &&
           all(greaterThan(worldToVoxel(worldPos), vec3(1.0))) &&
           all(lessThan(worldToVoxel(worldPos), voxelVolumeSize - 1.0));
}

uint giProbeSeed(ivec2 tile, int frame) {
    return uint(tile.x) * 1973u + uint(tile.y) * 9277u + uint(frame) * 26699u + 14917u;
}

vec4 giProbeTrace(vec3 surface, int face, vec3 direction, uint seed) {
    giSeed = seed;
    giHitBlockLuminance = 0.0;
    giPassLight = vec3(0.0);
    vec3 origin = worldToVoxel(surface) + giGradFaceNormal(face) * 0.05;
    vec4 value = giTraceRadiance(origin, direction, mat3(gbufferModelViewInverse) * lightVec);
    vec3 rgb = value.rgb * GI_STRENGTH + ambientCol * value.a;
    if (any(isnan(rgb)) || any(isinf(rgb))) return vec4(-1.0);
    return vec4(max(rgb, vec3(0.0)), 1.0);
}

void giGradientMain() {
    ivec2 tile = ivec2(gl_GlobalInvocationID.xy);
    ivec2 giSize = textureSize(colortex14, 0);
    if (!giGradTileValid(tile, giSize)) return;
    int parity = frameCounter & 1;
    imageStore(gi_gradient_img, giGradAddress(tile, parity, 0), vec4(0.0));
    imageStore(gi_gradient_img, giGradAddress(tile, parity, 3), vec4(0.0));
    imageStore(gi_gradient_img, giGradAddress(tile, parity, 4), vec4(0.0));
    uint seed = giProbeSeed(tile, frameCounter);
    giSeed = seed;
    int offsetX = int(giRandom() * 3.0);
    int offsetY = int(giRandom() * 3.0);
    ivec2 pixel = min(tile * 3 + ivec2(offsetX, offsetY), giSize - 1);
    vec3 worldPos, normal;
    int face;
    if (!giProbeSurface(pixel, giSize, worldPos, normal, face)) return;
    // Back-project the new stratum, then forward-project the exact stored receiver.
    // No interpolated radiance or newly randomized direction is used for the pair.
    vec4 prevClip = gbufferPreviousProjection * gbufferPreviousModelView *
        vec4(worldPos + cameraPosition - previousCameraPosition, 1.0);
    if (frameCounter > 0 && prevClip.w > 0.0) {
        vec2 prevUV = prevClip.xy / prevClip.w * 0.5 + 0.5 + giJitterUV(frameCounter - 1);
        if (all(greaterThanEqual(prevUV, vec2(0.0))) && all(lessThan(prevUV, vec2(1.0)))) {
            ivec2 previousTile = ivec2(prevUV * vec2(giSize)) / 3;
            if (giGradTileValid(previousTile, giSize)) {
                vec4 oldPos = imageLoad(gi_gradient_img, giGradAddress(previousTile, 1 - parity, 0));
                vec4 oldDir = imageLoad(gi_gradient_img, giGradAddress(previousTile, 1 - parity, 1));
                vec4 oldValue = imageLoad(gi_gradient_img, giGradAddress(previousTile, 1 - parity, 2));
                if (oldPos.w == giGradStamp(frameCounter - 1) && oldDir.w >= 0.0 && oldDir.w < 6.0 && oldValue.a == 1.0 &&
                    !any(isnan(oldPos)) && !any(isinf(oldPos)) && !any(isnan(oldDir)) && !any(isinf(oldDir)) &&
                    !any(isnan(oldValue)) && !any(isinf(oldValue)) && abs(dot(oldDir.xyz, oldDir.xyz) - 1.0) < 0.02) {
                    vec3 reprojected = oldPos.xyz + previousCameraPosition - cameraPosition;
                    vec4 clip = gbufferProjection * gbufferModelView * vec4(reprojected, 1.0);
                    if (clip.w > 0.0) {
                        vec2 uv = clip.xy / clip.w * 0.5 + 0.5 + giJitterUV(frameCounter);
                        if (all(greaterThanEqual(uv, vec2(0.0))) && all(lessThan(uv, vec2(1.0)))) {
                            ivec2 projectedPixel = ivec2(uv * vec2(giSize));
                            vec3 visiblePos, visibleNormal;
                            int visibleFace;
                            if (projectedPixel / 3 == tile &&
                                giProbeSurface(projectedPixel, giSize, visiblePos, visibleNormal, visibleFace) &&
                                visibleFace == int(oldDir.w) &&
                                all(greaterThan(worldToVoxel(reprojected), vec3(1.0))) &&
                                all(lessThan(worldToVoxel(reprojected), voxelVolumeSize - 1.0)) &&
                                distance(visiblePos, reprojected) < max(0.08, clip.w * gbufferProjectionInverse[1].y * 3.0 / float(giSize.y)) &&
                                abs(dot(visiblePos - reprojected, visibleNormal)) < 0.025 + clip.w * 0.0005) {
                                vec4 now = giProbeTrace(reprojected, visibleFace, oldDir.xyz, giProbeSeed(previousTile, frameCounter - 1) ^ 0x2c9277b5u);
                                if (now.a == 1.0) {
                                    imageStore(gi_gradient_img, giGradAddress(tile, parity, 3), vec4(reprojected, float(visibleFace + 1)));
                                    imageStore(gi_gradient_img, giGradAddress(tile, parity, 4), vec4(now.rgb - oldValue.rgb, max(max(giGradMax(oldValue.rgb), giGradMax(now.rgb)), 0.000001)));
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    // New independent probe for the next frame. Store the direction explicitly:
    // changes in the stochastic lamp-list order cannot alter its replay.
    giSeed = seed ^ 0x7f4a7c15u;
    vec3 direction = giCosineDirection(normal);
    if (giRandom() < 0.5) {
        ivec3 lamp;
        vec3 origin = worldToVoxel(worldPos) + giGradFaceNormal(face) * 0.05;
        if (giLampPick(origin, normal, lamp) > 0.0) {
            vec3 axis;
            float size = giCellCone(lamp, origin, axis);
            float rx = giRandom();
            float ry = giRandom();
            vec3 aimed = giConeDirection(axis, size, vec2(rx, ry));
            if (dot(aimed, normal) > 0.0) direction = aimed;
        }
    }
    vec4 value = giProbeTrace(worldPos, face, direction, seed ^ 0x2c9277b5u);
    if (value.a != 1.0) return;
    imageStore(gi_gradient_img, giGradAddress(tile, parity, 1), vec4(direction, float(face)));
    imageStore(gi_gradient_img, giGradAddress(tile, parity, 2), value);
    imageStore(gi_gradient_img, giGradAddress(tile, parity, 0), vec4(worldPos, giGradStamp(frameCounter)));
}
#endif

void main() {
#if defined GI && defined GI_ASVGF
    giGradientMain();
#endif
}
