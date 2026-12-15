#include "/lib/common.glsl"

#define SHADOW

#ifdef FSH

// VSH Data
in vec4 color;
in vec2 texCoord;
#ifndef SHADOW_TERRAIN_OPAQUE
in vec3 worldPos;
in vec2 lmCoord;
flat in int mat;
#endif

// Uniforms
#ifdef WATER_CAUSTICS
uniform float frameTimeCounter;

uniform vec3 cameraPosition;

uniform sampler2D noisetex;
#endif

uniform sampler2D tex;

// Clear RGB keeps empty-map transmission neutral. Alpha is a focusing field,
// so empty texels must not interpolate a caustic at water-map boundaries.
const vec4 shadowcolor0ClearColor = vec4(1.0, 1.0, 1.0, 0.0);

// Includes
#ifdef WATER_CAUSTICS
#include "/lib/water/waterCaustics.glsl"
#endif

// Main //
void main() {
    vec4 albedo = texture2D(tex, texCoord) * color;

    #ifndef SHADOW_TERRAIN_OPAQUE
    float tintedGlass = float(mat >= 10201 && mat <= 10216);
    #endif

    if (albedo.a < 0.01) discard;

    #ifdef SHADOW_COLOR
    albedo.rgb = mix(vec3(1.0), albedo.rgb, albedo.a);
    albedo.rgb *= albedo.rgb;
    albedo.rgb *= 1.0 - pow32(albedo.a);

    // RGB remains the material transmission used by terrain lighting.
    // Alpha carries water caustics only; ordinary translucent materials must
    // never become underwater shaft emitters. No other consumer reads alpha.
    float causticLight = 0.0;

    #if defined WATER_CAUSTICS && !defined SHADOW_TERRAIN_OPAQUE
    if (mat == 10001) {
        float caustics = getWaterCaustics(worldPos + cameraPosition);
        causticLight = clamp(caustics * (0.7 * WATER_CAUSTICS_STRENGTH) * lmCoord.y, 0.0, 1.0);
        // Retain a neutral 0.75^2 direct-light floor between caustics. Water
        // absorption/recoloring belongs to the shared RGB medium, not here.
        albedo.rgb = vec3(min(0.75 + causticLight, 1.0));
    }
    #endif

    #ifndef SHADOW_TERRAIN_OPAQUE
    if (tintedGlass > 0.5 && albedo.a < 0.35) discard;
    #endif
    albedo.a = causticLight;
    #endif

    gl_FragData[0] = albedo;
}

#endif

/////////////////////////////////////////////////////////////////////////////////////

#ifdef VSH

// VSH Data
out vec4 color;
out vec2 texCoord;
#ifdef SHADOW_TERRAIN_OPAQUE
vec3 worldPos;
vec2 lmCoord;
int mat;
#else
out vec3 worldPos;
out vec2 lmCoord;
flat out int mat;
#endif

// Uniforms
#ifdef VX_SUPPORT
uniform int renderStage;

writeonly uniform uimage3D voxel_img;

#if AO_TYPE == 0 && !defined GI
layout(r32ui) uniform uimage3D ao_lattice_img;
#endif
#endif

#ifdef GI
uniform int frameCounter;
uniform int blockEntityId;

uniform vec3 previousCameraPosition;

uniform sampler2D tex;

uniform usampler3D voxelShapeSampler;

layout(r8ui) writeonly uniform uimage3D voxel_shape_img;

layout(r32ui) uniform uimage3D voxel_gi_img;
layout(r32ui) uniform uimage3D quad_hash_img;

#endif

#ifndef VX_SUPPORT
uniform int renderStage;
#endif

#ifndef GI
uniform sampler2D tex;
#endif

#if defined WAVING_LEAVES || defined WAVING_PLANTS
uniform float frameTimeCounter, rainStrength;

uniform mat4 shadowProjection;
uniform mat4 shadowModelView;
#endif

#ifdef WAVING_LEAVES
uniform float viewHeight;

uniform mat4 gbufferProjection;
#endif

uniform vec3 cameraPosition;

uniform mat4 shadowProjectionInverse;
uniform mat4 shadowModelViewInverse;

// Attributes //
attribute vec3 at_midBlock;
attribute vec4 mc_midTexCoord;
attribute vec4 mc_Entity;
attribute vec4 at_tangent;

// Includes
#ifdef VX_SUPPORT
#include "/lib/vx/voxelization.glsl"

#if AO_TYPE == 0 && !defined GI
#include "/lib/lighting/aoLattice.glsl"
#endif
#endif

#ifdef GI
#include "/lib/vx/giVoxel.glsl"
#endif

#if defined WAVING_LEAVES || defined WAVING_PLANTS
#include "/lib/pbr/waving.glsl"
#endif

// Main //
void main() {
    texCoord = gl_MultiTexCoord0.xy;

    lmCoord = (gl_TextureMatrix[1] * gl_MultiTexCoord1).xy;
    lmCoord = clamp((lmCoord - 0.03125) * 1.06667, vec2(0.0), vec2(0.9333, 1.0));

    mat = int(mc_Entity.x);

    // Voxelization //
    #ifdef VX_SUPPORT
    if (gl_VertexID % 4 == 0) updateVoxelMap(int(max(mc_Entity.x - 10000, 0)));

    #if AO_TYPE == 0 && !defined GI
    updateAoLattice();
    #endif
    #endif

    #ifdef GI
    updateVoxelGi(mat, lmCoord.y);
    #endif

    #ifdef END
    // Voxel geometry and emitters above must still be published on quiet
    // frames. Only shadow-map rasterization is redundant without a flash.
    if (getEndFlashStrength() <= 0.0) {
        gl_Position = vec4(-10.0, -10.0, -10.0, 1.0);
        return;
    }
    #endif

    //Color & Position //
    color = gl_Color;

    gl_Position = ftransform();

    worldPos = (shadowModelViewInverse * (shadowProjectionInverse * gl_Position)).xyz;

    #if defined WAVING_PLANTS || defined WAVING_LEAVES
    float istopv = gl_MultiTexCoord0.t < mc_midTexCoord.t ? 1.0 : 0.0;
    worldPos = getWavingBlocks(worldPos, istopv, lmCoord.y);
    gl_Position = shadowProjection * (shadowModelView * vec4(worldPos, 1.0));
    #endif

    float dist = sqrt(gl_Position.x * gl_Position.x + gl_Position.y * gl_Position.y);
    float distortFactor = dist * shadowMapBias + (1.0 - shadowMapBias);

    gl_Position.xy *= 1.0 / distortFactor;
    gl_Position.z = gl_Position.z * 0.2;

    #ifdef GI
    if (renderStage == MC_RENDER_STAGE_ENTITIES && blockEntityId != 0) gl_Position = vec4(-10.0, -10.0, -10.0, 1.0);
    #endif

    if ((renderStage == MC_RENDER_STAGE_TERRAIN_SOLID || renderStage == MC_RENDER_STAGE_TERRAIN_CUTOUT || renderStage == MC_RENDER_STAGE_TERRAIN_CUTOUT_MIPPED) && (gl_NormalMatrix * gl_Normal).z < -0.001 && textureQueryLevels(tex) > 4 && texture2DLod(tex, mc_midTexCoord.xy, 4.0).a > 0.999) gl_Position = vec4(-10.0, -10.0, -10.0, 1.0);
}

#endif
