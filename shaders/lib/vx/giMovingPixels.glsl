#ifndef SOLAS_GI_MOVING_PIXELS
#define SOLAS_GI_MOVING_PIXELS
uniform sampler2D colortex11, depthtex0, depthtex1;
uniform vec3 cameraPosition;
uniform mat4 gbufferProjectionInverse, gbufferModelViewInverse;
uniform int frameCounter;
#ifdef GENERATED_MATERIAL_DATA
uniform sampler2D colortex7;
uniform mat4 gbufferModelView;
#endif
#include "/lib/util/ToView.glsl"
#include "/lib/util/ToWorld.glsl"
#include "/lib/vx/voxelization.glsl"
#include "/lib/vx/giNormal.glsl"
#include "/lib/vx/giMovingEmission.glsl"
// Exact source pixel, including translucent sprite depth. No palette substitution.
vec3 giMovingPixel(ivec2 p) {
    vec4 m=texelFetch(colortex11,p,0);
    bool particle=m.r>0.995;
    if (!particle && !giIsMovingEmitter(m.r)) return vec3(0.0);
    vec3 radiance=giUnpackMovingEmission(m.a);
    if(maxOf(radiance)<=0.0) return vec3(0.0);
    float z=particle?giUnpackMovingDepth(m.gb):texelFetch(depthtex1,p,0).r;
    if(!(z>0.56 && z<1.0)) return vec3(0.0);
    vec3 view=giToView(vec3((vec2(p)+0.5)/vec2(textureSize(depthtex0,0)),z));
    if(!isInsideVoxelVolume(worldToVoxel(ToWorld(view)))) return vec3(0.0);
    // Projected world-space pixel area is proportional to squared view depth.
    return radiance * (giMovingScale / giMovingAreaReference) * (view.z * view.z);
}
ivec2 giMovingTileSize(ivec2 base) {return max(base/16,ivec2(1));}
void giMovingTileBounds(ivec2 tile,ivec2 base,ivec2 tiles,out ivec2 lo,out ivec2 hi) {lo=tile*base/tiles;hi=(tile+1)*base/tiles;}
float giMovingWeight(vec3 c) {return dot(max(c,vec3(0.0)),vec3(1.0));}
// Encode a positive tile sum in exact integer digits of the existing R11G11B10 target.
// Dropping 12 low mantissa bits keeps relative error below 2^-11 without range loss.
vec3 giPackMovingWeight(float w) {
    uint bits = floatBitsToUint(max(w, 0.0)) >> 12u;
    return vec3(bits & 127u, (bits >> 7u) & 127u, bits >> 14u);
}
float giUnpackMovingWeight(vec3 v) {
    uvec3 b = uvec3(v + 0.5);
    return uintBitsToFloat((b.x | (b.y << 7u) | (b.z << 14u)) << 12u);
}
#endif
